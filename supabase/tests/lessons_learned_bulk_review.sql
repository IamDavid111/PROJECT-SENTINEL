begin;

do $$
declare
  test_org uuid := '25ad3a5c-514b-4097-96a6-a712c715d92b'::uuid;
  approver_id uuid := 'a4e14589-4f05-498a-aa66-81b46a099d51'::uuid;
  normal_user_id uuid;
  approve_ids uuid[];
  approve_attachment_id uuid;
  visible_ids uuid[];
  visible_attachment_id uuid;
  reject_ids uuid[];
  category_value text;
  category_count integer;
  outside_published_before integer;
  result jsonb;
  other_organization_lesson_id uuid;
begin
  select profile.id into normal_user_id
  from public.profiles profile
  join public.memberships membership
    on membership.user_id = profile.id
   and membership.organization_id = profile.organization_id
  where profile.organization_id = test_org
    and profile.account_status = 'active'
    and membership.role <> 'Super Administrator'
  order by profile.id
  limit 1;
  if normal_user_id is null then
    raise exception 'No normal user is available';
  end if;
  select lesson.id into other_organization_lesson_id
  from public.lessons_learned lesson
  where lesson.organization_id <> test_org
    and lesson.status = 'pending_approval'
  limit 1;

  select array_agg(lesson.id order by lesson.id)
    into approve_ids
  from (
    select distinct lesson.id
    from public.lessons_learned lesson
    join public.lessons_learned_attachments attachment on attachment.lesson_id = lesson.id
    where lesson.organization_id = test_org
      and lesson.status = 'pending_approval'
    order by lesson.id
    limit 5
  ) lesson;
  select attachment.id into approve_attachment_id
  from public.lessons_learned_attachments attachment
  where attachment.lesson_id = approve_ids[1]
  limit 1;
  if cardinality(approve_ids) <> 5 or approve_attachment_id is null then
    raise exception 'Not enough pending lessons with attachments are available';
  end if;

  select array_agg(lesson.id order by lesson.id)
    into visible_ids
  from (
    select distinct lesson.id
    from public.lessons_learned lesson
    join public.lessons_learned_attachments attachment
      on attachment.lesson_id = lesson.id
    where lesson.organization_id = test_org
      and lesson.status = 'pending_approval'
      and lesson.id <> all(approve_ids)
    order by lesson.id
    limit 1
  ) lesson;
  select attachment.id into visible_attachment_id
  from public.lessons_learned_attachments attachment
  where attachment.lesson_id = visible_ids[1]
  limit 1;
  if visible_attachment_id is null then
    raise exception 'No second attachment-backed lesson set is available';
  end if;

  select array_agg(lesson.id order by lesson.id) into reject_ids
  from (
    select lesson.id
    from public.lessons_learned lesson
    where lesson.organization_id = test_org
      and lesson.status = 'pending_approval'
      and lesson.id <> all(approve_ids || visible_ids)
    order by lesson.id
    limit 5
  ) lesson;

  perform set_config('request.jwt.claims', json_build_object(
    'sub', normal_user_id::text,
    'role', 'authenticated'
  )::text, true);
  set local role authenticated;
  begin
    perform public.bulk_approve_lessons(test_org, approve_ids, null, null, true, true);
    raise exception 'Normal user called bulk approval';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.bulk_reject_lessons(test_org, 'No permission', approve_ids, null, null);
    raise exception 'Normal user called bulk rejection';
  exception when insufficient_privilege then null;
  end;
  reset role;

  perform set_config('request.jwt.claims', json_build_object(
    'sub', approver_id::text,
    'role', 'authenticated'
  )::text, true);
  set local role authenticated;

  if other_organization_lesson_id is not null then
    begin
      perform public.bulk_approve_lessons(
        test_org, array[other_organization_lesson_id], null, null, true, false
      );
      raise exception 'Approver bulk approved a lesson from another organization';
    exception when insufficient_privilege then null;
    end;
  end if;

  begin
    perform public.bulk_approve_lessons(test_org, array[approve_ids[1]], null, null, false, true);
    raise exception 'Approval accepted without attachment review confirmation';
  exception when invalid_parameter_value then null;
  end;
  perform public.approve_lesson(approve_ids[1], true);

  result := public.bulk_approve_lessons(
    test_org, approve_ids, null, null, true, true
  );
  if (result->>'processed')::integer <> 4
    or (result->>'skipped')::integer <> 1 then
    raise exception 'Bulk approval did not independently skip the handled lesson';
  end if;
  select attachment.id into approve_attachment_id
  from public.lessons_learned_attachments attachment
  where attachment.lesson_id = approve_ids[2]
  limit 1;
  if exists (
    select 1
    from public.lessons_learned lesson
    where lesson.id = any(approve_ids[2:5])
      and (lesson.status <> 'published' or not lesson.attachments_hidden)
  ) then
    raise exception 'Bulk approval did not publish with hidden attachments';
  end if;

  reset role;
  perform set_config('request.jwt.claims', json_build_object(
    'sub', normal_user_id::text,
    'role', 'authenticated'
  )::text, true);
  set local role authenticated;
  if public.get_lesson_attachment_url_context(approve_attachment_id) is not null then
    raise exception 'Normal user accessed a hidden bulk attachment';
  end if;
  if jsonb_array_length(public.get_lesson_detail(approve_ids[2])->'attachments') <> 0 then
    raise exception 'Normal user received hidden bulk attachment metadata';
  end if;
  reset role;

  perform set_config('request.jwt.claims', json_build_object(
    'sub', approver_id::text,
    'role', 'authenticated'
  )::text, true);
  set local role authenticated;
  if public.get_lesson_attachment_url_context(approve_attachment_id) is null then
    raise exception 'Approver could not access a hidden bulk attachment';
  end if;
  perform public.set_lesson_attachments_hidden(approve_ids[2], false);
  reset role;
  perform set_config('request.jwt.claims', json_build_object(
    'sub', normal_user_id::text,
    'role', 'authenticated'
  )::text, true);
  set local role authenticated;
  if public.get_lesson_attachment_url_context(approve_attachment_id) is null then
    raise exception 'Approver could not publish hidden attachments individually';
  end if;
  reset role;
  perform set_config('request.jwt.claims', json_build_object(
    'sub', approver_id::text,
    'role', 'authenticated'
  )::text, true);
  set local role authenticated;

  perform public.bulk_approve_lessons(
    test_org, visible_ids, null, null, true, false
  );
  reset role;
  perform set_config('request.jwt.claims', json_build_object(
    'sub', normal_user_id::text,
    'role', 'authenticated'
  )::text, true);
  set local role authenticated;
  if public.get_lesson_attachment_url_context(visible_attachment_id) is null then
    raise exception 'Normal user could not access a published bulk attachment';
  end if;
  reset role;

  perform set_config('request.jwt.claims', json_build_object(
    'sub', approver_id::text,
    'role', 'authenticated'
  )::text, true);
  set local role authenticated;
  perform public.bulk_reject_lessons(
    test_org, 'Bulk review requires clearer controls.', reject_ids, null, null
  );
  reset role;
  perform sentinel_private.process_lessons_learned_bulk_notification_queue();
  perform sentinel_private.process_lessons_learned_notification_queue();
  perform set_config('request.jwt.claims', json_build_object(
    'sub', approver_id::text,
    'role', 'authenticated'
  )::text, true);
  set local role authenticated;
  if exists (
    select 1
    from public.lessons_learned lesson
    where lesson.id = any(reject_ids)
      and (
        lesson.status <> 'rejected'
        or lesson.rejected_reason is distinct from 'Bulk review requires clearer controls.'
      )
  ) then
    raise exception 'Bulk rejection did not store the reason on every lesson';
  end if;
  if exists (
    select 1
    from (
      select notification.user_id
      from public.lessons_learned_notifications notification
      where notification.notification_type = 'bulk_rejected'
        and notification.message like '%%Bulk review requires clearer controls.%%'
      group by notification.user_id
      having count(*) > 1
    ) duplicate_digests
  ) then
    raise exception 'An investigator received duplicate rejection digests';
  end if;
  reset role;
  if not exists (
    select 1
    from sentinel_private.lessons_learned_email_outbox email_job
    where email_job.event_type like 'bulk_%'
      and email_job.message is not null
  ) then
    raise exception 'Bulk digest email work was not queued: %', (
      select coalesce(last_error, status)
      from sentinel_private.lessons_learned_bulk_notification_queue
      order by created_at desc
      limit 1
    );
  end if;
  perform set_config('request.jwt.claims', json_build_object(
    'sub', approver_id::text,
    'role', 'authenticated'
  )::text, true);
  set local role authenticated;

  select lesson.category, count(*)::integer
    into category_value, category_count
  from public.lessons_learned lesson
  where lesson.organization_id = test_org
    and lesson.status = 'pending_approval'
    and lesson.category is not null
  group by lesson.category
  having count(*) <= 200
  order by count(*), lesson.category
  limit 1;
  result := public.get_bulk_pending_lesson_selection(
    test_org,
    null,
    jsonb_build_object('category', category_value)
  );
  if (result->>'count')::integer <> category_count then
    raise exception 'Filter-wide selection count is incorrect';
  end if;
  select count(*)::integer into outside_published_before
  from public.lessons_learned lesson
  where lesson.organization_id = test_org
    and lesson.category is distinct from category_value
    and lesson.status = 'published';
  result := public.bulk_approve_lessons(
    test_org,
    null,
    jsonb_build_object('category', category_value),
    null,
    true,
    true
  );
  if (result->>'processed')::integer <> category_count then
    raise exception 'Filter-wide bulk action touched the wrong number of lessons';
  end if;
  if exists (
    select 1
    from public.lessons_learned lesson
    where lesson.organization_id = test_org
      and lesson.category is distinct from category_value
      and lesson.status = 'published'
      and lesson.id <> all(approve_ids)
      and lesson.id <> all(visible_ids)
      and (select count(*) from public.lessons_learned other
        where other.organization_id = test_org
          and other.category is distinct from category_value
          and other.status = 'published') <> outside_published_before
  ) then
    raise exception 'Filter-wide bulk action touched lessons outside the filter';
  end if;
  reset role;
end;
$$;

rollback;
