begin;

do $$
declare
  test_investigation public.investigations;
  test_org_member uuid;
  test_other_member uuid;
  test_investigator uuid;
  test_lesson_id uuid;
  test_evidence_id uuid;
begin
  select investigation.*
    into test_investigation
  from public.investigations investigation
  join public.incidents incident
    on incident.id = investigation.incident_id
   and incident.organization_id = investigation.organization_id
  where investigation.status = 'in_progress'
    and incident.is_anonymous = false
    and not exists (
      select 1
      from public.lessons_learned lesson
      where lesson.investigation_id = investigation.id
    )
    and not exists (
      select 1
      from public.investigation_attachments linked
      where linked.investigation_id = investigation.id
        and linked.attachment_type = 'report'
    )
  limit 1;

  if test_investigation.id is null then
    raise exception 'No eligible in-progress investigation is available for the live transaction test';
  end if;

  select profile.id into test_org_member
  from public.profiles profile
  join public.memberships membership
    on membership.user_id = profile.id
   and membership.organization_id = profile.organization_id
  where profile.organization_id = test_investigation.organization_id
    and profile.account_status = 'active'
    and membership.role = 'Super Administrator'
  limit 1;

  select profile.id into test_other_member
  from public.profiles profile
  join public.memberships membership
    on membership.user_id = profile.id
   and membership.organization_id = profile.organization_id
  where profile.organization_id = test_investigation.organization_id
    and profile.account_status = 'active'
    and profile.id <> coalesce(test_org_member, '00000000-0000-0000-0000-000000000000'::uuid)
    and membership.role <> 'Super Administrator'
    and profile.id not in (
      coalesce(test_investigation.assigned_investigator_id, '00000000-0000-0000-0000-000000000000'::uuid),
      coalesce(test_investigation.investigation_lead_id, '00000000-0000-0000-0000-000000000000'::uuid),
      coalesce(test_investigation.claimed_by, '00000000-0000-0000-0000-000000000000'::uuid),
      coalesce(test_investigation.created_by, '00000000-0000-0000-0000-000000000000'::uuid)
    )
  limit 1;

  test_investigator := coalesce(
    test_investigation.claimed_by,
    test_investigation.assigned_investigator_id,
    test_investigation.investigation_lead_id,
    test_investigation.created_by
  );

  insert into public.incident_evidence (
    organization_id,
    incident_id,
    storage_path,
    original_filename,
    mime_type,
    file_size,
    uploaded_by
  ) values (
    test_investigation.organization_id,
    test_investigation.incident_id,
    test_investigation.organization_id::text || '/' ||
      test_investigation.incident_id::text || '/' ||
      test_org_member::text || '/' || gen_random_uuid()::text || '-report.pdf',
    'lesson-test-report.pdf',
    'application/pdf',
    1024,
    test_org_member
  ) returning id into test_evidence_id;

  insert into public.investigation_attachments(
    organization_id, investigation_id, incident_evidence_id, attachment_type
  ) values (
    test_investigation.organization_id,
    test_investigation.id,
    test_evidence_id,
    'report'
  ) on conflict (investigation_id, incident_evidence_id) do nothing;

  perform set_config('request.jwt.claims', json_build_object(
    'sub', test_org_member::text,
    'role', 'authenticated'
  )::text, true);

  update public.investigations
  set immediate_causes = 'Temporary verification immediate cause',
      root_cause_method = '5_whys',
      root_cause_breakdown = '{"method":"5_whys","answers":["Temporary verification root cause"]}'::jsonb,
      root_causes_summary = 'Temporary verification root cause',
      status = 'completed'
  where id = test_investigation.id;

  perform sentinel_private.process_lessons_learned_creation_queue();

  select lesson.id into test_lesson_id
  from public.lessons_learned lesson
  where lesson.investigation_id = test_investigation.id;

  if test_lesson_id is null then
    raise exception 'Lesson was not created';
  end if;
  if (select count(*) from public.lessons_learned where investigation_id = test_investigation.id) <> 1 then
    raise exception 'Lesson creation was not idempotent';
  end if;
  perform sentinel_private.process_lessons_learned_creation_queue();
  if (select count(*) from public.lessons_learned where investigation_id = test_investigation.id) <> 1 then
    raise exception 'Repeated lesson processing created a duplicate';
  end if;
  if not exists (
    select 1
    from public.lessons_learned_attachments attachment
    where attachment.lesson_id = test_lesson_id
      and attachment.incident_evidence_id = test_evidence_id
  ) then
    raise exception 'Investigation attachment was not linked';
  end if;
  if exists (
    select 1
    from public.lessons_learned lesson
    join public.incidents incident on incident.id = test_investigation.incident_id
    where lesson.id = test_lesson_id
      and (
        lesson.title is null
        or (lesson.incident_date is distinct from incident.occurred_at)
      )
  ) then
    raise exception 'Lesson field mapping failed';
  end if;
  if exists (
    select 1
    from information_schema.columns
    where table_schema = 'public'
      and table_name = 'lessons_learned'
      and column_name in (
        'reported_by',
        'created_by',
        'people_involved',
        'witnesses',
        'reporter_name'
      )
  ) then
    raise exception 'Lesson schema contains identity fields';
  end if;

  perform set_config('request.jwt.claims', json_build_object(
    'sub', test_other_member::text,
    'role', 'authenticated'
  )::text, true);
  set local role authenticated;

  if test_other_member is not null and exists (
    select 1 from public.lessons_learned lesson where lesson.id = test_lesson_id
  ) then
    raise exception 'An unrelated organization member can see a pending lesson';
  end if;

  reset role;
  perform set_config('request.jwt.claims', '{}'::text, true);

  if test_investigator is not null then
    perform set_config('request.jwt.claims', json_build_object(
      'sub', test_investigator::text,
      'role', 'authenticated'
    )::text, true);
    set local role authenticated;
    if not exists (
      select 1 from public.lessons_learned lesson where lesson.id = test_lesson_id
    ) then
      raise exception 'The investigation investigator cannot see the pending lesson';
    end if;
    reset role;
    perform set_config('request.jwt.claims', '{}'::text, true);
  end if;

  perform set_config('request.jwt.claims', json_build_object(
    'sub', test_other_member::text,
    'role', 'authenticated'
  )::text, true);
  set local role authenticated;
  if public.get_lesson_attachment_url_context(
    (select id from public.lessons_learned_attachments where lesson_id = test_lesson_id)
  ) is not null then
    raise exception 'An unrelated organization member received pending lesson attachment access';
  end if;
  reset role;
end;
$$;

rollback;
