begin;

do $$
declare
  test_org uuid;
  approver_id uuid;
  normal_user_id uuid;
  test_investigation_id uuid;
  test_incident_id uuid;
  test_evidence_id uuid;
  test_lesson_id uuid;
  test_attachment_id uuid;
  anonymous_investigation_id uuid;
  anonymous_lesson_id uuid;
begin
  select membership.organization_id, membership.user_id
    into test_org, approver_id
  from public.memberships membership
  join public.profiles profile
    on profile.id = membership.user_id
   and profile.organization_id = membership.organization_id
  where membership.role = 'Super Administrator'
    and profile.account_status = 'active'
  limit 1;
  if approver_id is null then
    raise exception 'No approver is available';
  end if;

  select profile.id into normal_user_id
  from public.profiles profile
  join public.memberships membership
    on membership.user_id = profile.id
   and membership.organization_id = profile.organization_id
  where profile.organization_id = test_org
    and profile.account_status = 'active'
    and membership.role <> 'Super Administrator'
    and profile.id <> approver_id
  order by profile.id
  limit 1;
  if normal_user_id is null then
    raise exception 'No normal user is available';
  end if;

  select investigation.id, investigation.incident_id
    into test_investigation_id, test_incident_id
  from public.investigations investigation
  join public.incidents incident
    on incident.id = investigation.incident_id
   and incident.organization_id = investigation.organization_id
  left join public.lessons_learned lesson on lesson.investigation_id = investigation.id
  where investigation.organization_id = test_org
    and investigation.status = 'in_progress'
    and not incident.is_anonymous
    and lesson.id is null
    and not exists (
      select 1
      from public.investigation_attachments attachment
      where attachment.investigation_id = investigation.id
        and attachment.attachment_type = 'report'
    )
  limit 1;
  if test_investigation_id is null then
    raise exception 'No in-progress investigation is available';
  end if;

  insert into public.incident_evidence(
    organization_id, incident_id, storage_path,
    original_filename, mime_type, file_size, uploaded_by
  ) values (
    test_org,
    test_incident_id,
    test_org::text || '/' || test_incident_id::text || '/' ||
      approver_id::text || '/' || gen_random_uuid()::text || '-final.pdf',
    'Final E2E report.pdf',
    'application/pdf',
    2048,
    approver_id
  ) returning id into test_evidence_id;
  insert into public.investigation_attachments(
    organization_id, investigation_id, incident_evidence_id, attachment_type
  ) values (
    test_org, test_investigation_id, test_evidence_id, 'report'
  );

  perform set_config('request.jwt.claims', json_build_object(
    'sub', approver_id::text,
    'role', 'authenticated'
  )::text, true);
  update public.investigations
  set immediate_causes = 'Control failure discovered during final verification',
      root_cause_method = '5_whys',
      root_cause_breakdown = '{"method":"5_whys","answers":["Control design gap"]}'::jsonb,
      root_causes_summary = 'Control design gap',
      investigation_summary = 'Final verification scope',
      findings_summary = 'A control did not operate as intended',
      conclusions = 'Strengthen the control design',
      recommendations_summary = 'Add a pre-use verification',
      learning_from_incident = 'Verify system controls before work begins',
      status = 'completed'
  where id = test_investigation_id;

  perform sentinel_private.process_lessons_learned_creation_queue();
  select lesson.id into test_lesson_id
  from public.lessons_learned lesson
  where lesson.investigation_id = test_investigation_id;
  if test_lesson_id is null then
    raise exception 'Investigation completion did not create a pending lesson';
  end if;
  if (
    select lesson.status
    from public.lessons_learned lesson
    where lesson.id = test_lesson_id
  ) <> 'pending_approval' then
    raise exception 'Automatically created lesson is not pending approval';
  end if;
  select attachment.id into test_attachment_id
  from public.lessons_learned_attachments attachment
  where attachment.lesson_id = test_lesson_id;
  if test_attachment_id is null then
    raise exception 'Investigation report was not linked to the lesson';
  end if;

  perform set_config('request.jwt.claims', json_build_object(
    'sub', normal_user_id::text,
    'role', 'authenticated'
  )::text, true);
  set local role authenticated;
  if public.get_lesson_attachment_url_context(test_attachment_id) is not null then
    raise exception 'Normal user can access a pending lesson attachment';
  end if;
  begin
    perform public.get_lesson_detail(test_lesson_id);
    raise exception 'Normal user can view a pending lesson';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.approve_lesson(test_lesson_id, true);
    raise exception 'Normal user can call approve_lesson';
  exception when insufficient_privilege then null;
  end;
  reset role;

  perform set_config('request.jwt.claims', json_build_object(
    'sub', approver_id::text,
    'role', 'authenticated'
  )::text, true);
  set local role authenticated;
  if public.get_lesson_attachment_url_context(test_attachment_id) is null then
    raise exception 'Approver cannot access the pending lesson attachment';
  end if;
  perform public.edit_lesson(
    test_lesson_id,
    '{"title":"Verified Lesson E2E","what_went_wrong":"Control design did not prevent the error."}'::jsonb
  );
  perform public.approve_lesson(test_lesson_id, true);
  reset role;

  perform sentinel_private.process_lessons_learned_publication_outbox();
  perform sentinel_private.process_lessons_learned_notification_queue();
  perform sentinel_private.process_lessons_learned_audit_queue();

  perform set_config('request.jwt.claims', json_build_object(
    'sub', normal_user_id::text,
    'role', 'authenticated'
  )::text, true);
  set local role authenticated;
  if not exists (
    select 1 from public.lessons_learned lesson where lesson.id = test_lesson_id
  ) then
    raise exception 'Published lesson is not visible to a normal organization user';
  end if;
  if public.get_lesson_attachment_url_context(test_attachment_id) is null then
    raise exception 'Published lesson attachment is unavailable to a normal user';
  end if;
  perform public.mark_lesson_read(test_lesson_id);
  perform public.mark_lesson_read(test_lesson_id);
  if (
    select count(*)
    from public.lessons_learned_reads lesson_read
    where lesson_read.lesson_id = test_lesson_id
      and lesson_read.user_id = normal_user_id
  ) <> 1 then
    raise exception 'Read and understood is not idempotent';
  end if;
  reset role;

  perform set_config('request.jwt.claims', json_build_object(
    'sub', approver_id::text,
    'role', 'authenticated'
  )::text, true);
  set local role authenticated;
  if public.get_lesson_readers(test_lesson_id)->>'read_count' is distinct from '1' then
    raise exception 'Manager cannot see the normal user read confirmation';
  end if;
  perform public.unpublish_lesson(test_lesson_id, 'Final verification unpublish');
  reset role;

  perform set_config('request.jwt.claims', json_build_object(
    'sub', normal_user_id::text,
    'role', 'authenticated'
  )::text, true);
  set local role authenticated;
  if public.get_lesson_attachment_url_context(test_attachment_id) is not null then
    raise exception 'Normal user can access an unpublished lesson attachment';
  end if;
  if exists (
    select 1 from public.lessons_learned lesson where lesson.id = test_lesson_id
  ) then
    raise exception 'Normal user can still see an unpublished lesson';
  end if;
  reset role;

  select investigation.id into anonymous_investigation_id
  from public.investigations investigation
  join public.incidents incident
    on incident.id = investigation.incident_id
   and incident.organization_id = investigation.organization_id
  left join public.lessons_learned lesson on lesson.investigation_id = investigation.id
  where investigation.organization_id = test_org
    and investigation.status = 'completed'
    and incident.is_anonymous
    and lesson.id is null
  limit 1;
  if anonymous_investigation_id is not null then
    insert into sentinel_private.lessons_learned_creation_queue(
      investigation_id, organization_id
    ) values (
      anonymous_investigation_id, test_org
    ) on conflict (investigation_id) do nothing;
    perform sentinel_private.process_lessons_learned_creation_queue();
    select id into anonymous_lesson_id
    from public.lessons_learned
    where investigation_id = anonymous_investigation_id;
    if anonymous_lesson_id is null then
      raise exception 'Anonymous investigation did not create a lesson';
    end if;
    if exists (
      select 1
      from information_schema.columns
      where table_schema = 'public'
        and table_name = 'lessons_learned'
        and column_name in (
          'reported_by', 'created_by', 'reporter_name',
          'people_involved', 'witnesses'
        )
    ) then
      raise exception 'Lessons Learned schema contains identity fields';
    end if;
  end if;
end;
$$;

rollback;
