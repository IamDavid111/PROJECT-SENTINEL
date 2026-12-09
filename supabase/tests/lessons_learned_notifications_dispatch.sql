begin;

do $$
declare
  test_org uuid;
  approver_id uuid;
  scoped_user_id uuid;
  unrelated_user_id uuid;
  investigation_id uuid;
  test_site_id uuid;
  test_site_name text;
  test_lesson_id uuid;
  notification_count bigint;
  email_count bigint;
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
    raise exception 'No Super Administrator is available';
  end if;

  select site.id, site.name into test_site_id, test_site_name
  from public.sites site
  where site.organization_id = test_org
  order by site.created_at
  limit 1;
  if test_site_id is null then
    raise exception 'No site is available for scoped notification verification';
  end if;

  select first_profile.id, second_profile.id
    into scoped_user_id, unrelated_user_id
  from (
    select profile.id
    from public.profiles profile
    join public.memberships membership
      on membership.user_id = profile.id
     and membership.organization_id = profile.organization_id
    where profile.organization_id = test_org
      and profile.account_status = 'active'
      and profile.id <> approver_id
    order by profile.id
    limit 1
  ) first_profile
  cross join lateral (
    select profile.id
    from public.profiles profile
    join public.memberships membership
      on membership.user_id = profile.id
     and membership.organization_id = profile.organization_id
    where profile.organization_id = test_org
      and profile.account_status = 'active'
      and profile.id not in (approver_id, first_profile.id)
    order by profile.id desc
    limit 1
  ) second_profile;
  if unrelated_user_id is null then
    raise exception 'Two scoped recipient accounts are required';
  end if;

  update public.profiles
  set site_location = test_site_name
  where id = scoped_user_id;
  update public.profiles
  set site_location = 'Batch 5E outside site'
  where id = unrelated_user_id;

  select investigation.id into investigation_id
  from public.investigations investigation
  left join public.lessons_learned lesson
    on lesson.investigation_id = investigation.id
  where investigation.organization_id = test_org
    and investigation.status = 'completed'
    and lesson.id is null
    and investigation.created_by = approver_id
  limit 1;
  if investigation_id is null then
    raise exception 'No completed investigation owned by the approver is available';
  end if;

  insert into public.lessons_learned(
    organization_id,
    investigation_id,
    title,
    status,
    site_id,
    published_at,
    approved_by
  ) values (
    test_org,
    investigation_id,
    'Batch 5E notification test',
    'published',
    test_site_id,
    now(),
    approver_id
  ) returning id into test_lesson_id;

  insert into public.lessons_learned_notification_settings(
    organization_id, publish_notifications_enabled, updated_by
  ) values (test_org, true, approver_id)
  on conflict (organization_id) do update
  set publish_notifications_enabled = true;

  insert into sentinel_private.lessons_learned_notification_outbox(
    organization_id, lesson_id, event_type, event_key
  ) values (
    test_org,
    test_lesson_id,
    'published',
    'batch5e-test:' || test_lesson_id::text
  );

  perform sentinel_private.process_lessons_learned_publication_outbox();
  perform sentinel_private.process_lessons_learned_publication_outbox();
  perform sentinel_private.process_lessons_learned_notification_queue();

  if exists (
    select 1
    from public.lessons_learned_notifications notification
    where notification.lesson_id = test_lesson_id
      and notification.user_id = unrelated_user_id
  ) then
    raise exception 'An unrelated-site user received the publication notification';
  end if;
  if not exists (
    select 1
    from public.lessons_learned_notifications notification
    where notification.lesson_id = test_lesson_id
      and notification.user_id = scoped_user_id
      and notification.message = 'New lesson learned: Batch 5E notification test. Please read and acknowledge.'
  ) then
    raise exception 'The site-scoped user did not receive the publication notification';
  end if;
  if not exists (
    select 1
    from public.lessons_learned_notifications notification
    where notification.lesson_id = test_lesson_id
      and notification.user_id = approver_id
  ) then
    raise exception 'The investigator did not receive approval notification';
  end if;

  select count(*) into notification_count
  from public.lessons_learned_notifications notification
  where notification.lesson_id = test_lesson_id
    and notification.user_id = scoped_user_id;
  select count(*) into email_count
  from sentinel_private.lessons_learned_email_outbox email_job
  where email_job.lesson_id = test_lesson_id
    and email_job.recipient_id = scoped_user_id;
  if notification_count <> 1 or email_count <> 1 then
    raise exception 'Publication dispatch is not duplicate-safe';
  end if;

  perform set_config('request.jwt.claims', json_build_object(
    'sub', approver_id::text,
    'role', 'authenticated'
  )::text, true);
  set local role authenticated;
  if public.get_lessons_learned_notification_settings(test_org) is distinct from true then
    raise exception 'Publish notification setting could not be read';
  end if;
  perform public.set_lessons_learned_publish_notifications(test_org, false);
  if public.get_lessons_learned_notification_settings(test_org) is not false then
    raise exception 'Publish notification setting could not be disabled';
  end if;
  reset role;

  perform set_config('request.jwt.claims', json_build_object(
    'sub', unrelated_user_id::text,
    'role', 'authenticated'
  )::text, true);
  set local role authenticated;
  begin
    perform public.set_lessons_learned_publish_notifications(test_org, true);
    raise exception 'A normal user changed publish notification settings';
  exception when insufficient_privilege then null;
  end;
  reset role;
end;
$$;

rollback;
