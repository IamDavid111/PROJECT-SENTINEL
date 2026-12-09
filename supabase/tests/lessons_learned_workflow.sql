begin;

do $$
declare
  test_organization uuid;
  approver_id uuid;
  normal_user_id uuid;
  investigator_id uuid;
  target_investigation_id uuid;
  target_incident_id uuid;
  test_lesson_id uuid;
  attachment_id uuid;
  evidence_id uuid;
begin
  select membership.organization_id, membership.user_id
    into test_organization, approver_id
  from public.memberships membership
  where membership.role = 'Super Administrator'
  limit 1;
  if approver_id is null then
    raise exception 'No Super Administrator is available for the workflow test';
  end if;

  select profile.id into normal_user_id
  from public.profiles profile
  join public.memberships membership
    on membership.user_id = profile.id
   and membership.organization_id = profile.organization_id
  where profile.organization_id = test_organization
    and profile.account_status = 'active'
    and membership.role <> 'Super Administrator'
    and not exists (
      select 1
      from public.organization_builtin_role_settings role_setting
      where role_setting.organization_id = profile.organization_id
        and role_setting.role_key = membership.role
        and role_setting.permissions ? 'approve_lessons_learned'
    )
    and not exists (
      select 1
      from public.custom_roles custom_role
      where custom_role.organization_id = profile.organization_id
        and custom_role.name = membership.role
        and custom_role.permissions ? 'approve_lessons_learned'
    )
  limit 1;
  if normal_user_id is null then
    raise exception 'No normal user is available for the workflow test';
  end if;

  select investigation.id, investigation.incident_id,
    coalesce(
      investigation.claimed_by,
      investigation.assigned_investigator_id,
      investigation.investigation_lead_id,
      investigation.created_by
    )
  into target_investigation_id, target_incident_id, investigator_id
  from public.investigations investigation
  left join public.lessons_learned lesson on lesson.investigation_id = investigation.id
  where investigation.organization_id = test_organization
    and investigation.status = 'completed'
    and lesson.id is null
  limit 1;
  if target_investigation_id is null then
    raise exception 'No completed investigation without a lesson is available';
  end if;

  insert into public.lessons_learned(
    organization_id, investigation_id, title, status,
    category, severity, incident_date, scope_summary,
    conclusions, immediate_causes, recommendations, lessons_learned_text
  ) values (
    test_organization, target_investigation_id, 'Batch 5C transaction test',
    'pending_approval', 'Verification', 'Low', now(),
    'Scope', 'Conclusion', 'Immediate cause',
    'Recommendation', 'Lesson text'
  ) returning id into test_lesson_id;

  select evidence.id into evidence_id
  from public.investigation_attachments linked
  join public.incident_evidence evidence
    on evidence.id = linked.incident_evidence_id
   and evidence.organization_id = linked.organization_id
  where linked.investigation_id = target_investigation_id
    and linked.organization_id = test_organization
  limit 1;
  if evidence_id is null then
    insert into public.incident_evidence(
      organization_id, incident_id, storage_path, original_filename,
      mime_type, file_size, uploaded_by
    ) values (
      test_organization, target_incident_id,
      test_organization::text || '/' || target_incident_id::text || '/' ||
        approver_id::text || '/' || gen_random_uuid()::text || '-test.pdf',
      'batch-5c-test.pdf', 'application/pdf', 100, approver_id
    ) returning id into evidence_id;
  end if;
  insert into public.lessons_learned_attachments(
    lesson_id, incident_evidence_id, file_name, file_type
  ) values (
    test_lesson_id, evidence_id, 'batch-5c-test.pdf', 'application/pdf'
  ) returning id into attachment_id;

  perform set_config('request.jwt.claims', json_build_object(
    'sub', normal_user_id::text,
    'role', 'authenticated'
  )::text, true);
  set local role authenticated;

  begin
    perform public.approve_lesson(test_lesson_id, true);
    raise exception 'Normal user was able to approve a lesson';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.reject_lesson(test_lesson_id, 'Not allowed');
    raise exception 'Normal user was able to reject a lesson';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.unpublish_lesson(test_lesson_id, 'Not allowed');
    raise exception 'Normal user was able to unpublish a lesson';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.edit_lesson(test_lesson_id, '{"title":"Unauthorized"}'::jsonb);
    raise exception 'Normal user was able to edit a lesson';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.remove_attachment_from_lesson(test_lesson_id, attachment_id);
    raise exception 'Normal user was able to unlink an attachment';
  exception when insufficient_privilege then null;
  end;
  if exists (
    select 1
    from public.list_pending_lessons(test_organization, null, 1, 20) row
    where row.id = test_lesson_id
  ) then
    raise exception 'Normal user could list pending lessons';
  end if;
  if (public.get_lesson_counts()->>'pendingApproval')::integer <> 0 then
    raise exception 'Normal user received pending approval counts';
  end if;

  reset role;
  perform set_config('request.jwt.claims', json_build_object(
    'sub', approver_id::text,
    'role', 'authenticated'
  )::text, true);
  set local role authenticated;

  if not exists (
    select 1
    from public.list_pending_lessons(test_organization, 'Batch 5C', 1, 20) row
    where row.id = test_lesson_id
  ) then
    raise exception 'Approver cannot list the pending lesson';
  end if;
  begin
    update public.lessons_learned
    set status = 'published'
    where id = test_lesson_id;
    raise exception 'Approver bypassed the secure approval function with a direct update';
  exception when insufficient_privilege then null;
  end;

  begin
    perform public.approve_lesson(test_lesson_id, false);
    raise exception 'Approval accepted without attachment confirmation';
  exception when invalid_parameter_value then null;
  end;
  perform public.edit_lesson(
    test_lesson_id,
    '{"title":"Batch 5C approved title","what_went_wrong":"Rewritten by approver"}'::jsonb
  );
  perform public.reject_lesson(test_lesson_id, 'Please clarify the corrective wording.');
  if (
    select row.status
    from public.lessons_learned row
    where row.id = test_lesson_id
  ) <> 'rejected' then
    raise exception 'Lesson was not rejected';
  end if;
  reset role;
  perform sentinel_private.process_lessons_learned_audit_queue();
  perform sentinel_private.process_lessons_learned_notification_queue();
  if not exists (
    select 1
    from public.lessons_learned_notifications notification
    where notification.lesson_id = test_lesson_id
      and notification.notification_type = 'rejected'
      and notification.message like '%Please clarify the corrective wording.%'
  ) then
    raise exception 'Investigator rejection notification is missing';
  end if;
  perform set_config('request.jwt.claims', json_build_object(
    'sub', investigator_id::text,
    'role', 'authenticated'
  )::text, true);
  set local role authenticated;
  if (
    select row.rejected_reason
    from public.lessons_learned row
    where row.id = test_lesson_id
  ) is distinct from 'Please clarify the corrective wording.' then
    raise exception 'Investigator cannot read the rejection reason';
  end if;
  reset role;
  perform set_config('request.jwt.claims', json_build_object(
    'sub', approver_id::text,
    'role', 'authenticated'
  )::text, true);
  set local role authenticated;
  perform public.approve_lesson(test_lesson_id, true);
  if (
    select row.status
    from public.lessons_learned row
    where row.id = test_lesson_id
  ) <> 'published' then
    raise exception 'Lesson was not published';
  end if;
  perform public.mark_lesson_read(test_lesson_id);
  perform public.mark_lesson_read(test_lesson_id);
  if (select count(*) from public.lessons_learned_reads
      where lessons_learned_reads.lesson_id = test_lesson_id and user_id = approver_id) <> 1 then
    raise exception 'Read tracking is not idempotent';
  end if;
  perform public.unpublish_lesson(test_lesson_id, 'Needs correction');
  perform public.approve_lesson(test_lesson_id, true);
  perform public.remove_attachment_from_lesson(test_lesson_id, attachment_id);
  reset role;
  perform sentinel_private.process_lessons_learned_audit_queue();
  perform sentinel_private.process_lessons_learned_notification_queue();
  if not exists (
    select 1 from public.incident_evidence where id = evidence_id
  ) then
    raise exception 'Removing the lesson link deleted the original investigation file';
  end if;
  set local role authenticated;
  if exists (
    select 1 from public.lessons_learned_attachments where id = attachment_id
  ) then
    raise exception 'Lesson attachment link was not removed';
  end if;
  if not exists (
    select 1
    from public.lessons_learned_audit audit
    where audit.lesson_id = test_lesson_id
      and audit.action = 'edited'
      and audit.actor_id = approver_id
  ) then
    raise exception 'Edit audit entry is missing';
  end if;
  if not exists (
    select 1
    from public.lessons_learned_audit audit
    where audit.lesson_id = test_lesson_id
      and audit.action = 'approved'
      and audit.details->>'attachments_reviewed' = 'true'
  ) then
    raise exception 'Attachment review confirmation was not stored';
  end if;
  reset role;
  if not exists (
    select 1
    from sentinel_private.lessons_learned_notification_outbox outbox
    where outbox.lesson_id = test_lesson_id
      and outbox.event_type = 'published'
  ) then
    raise exception 'Publication notification was not queued';
  end if;
  set local role authenticated;
  if (public.get_lesson_counts()->>'pendingApproval')::integer <> 0 then
    raise exception 'Approver dashboard pending count is invalid after approval';
  end if;

  reset role;
end;
$$;

rollback;
