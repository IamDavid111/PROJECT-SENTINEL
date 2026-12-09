begin;

do $$
declare
  test_organization_id uuid := '25ad3a5c-514b-4097-96a6-a712c715d92b'::uuid;
  approver_id uuid := 'a4e14589-4f05-498a-aa66-81b46a099d51'::uuid;
  normal_user_id uuid;
  approve_lesson_id uuid;
  reject_lesson_id uuid;
  approve_attachment_id uuid;
begin
  select profile.id into normal_user_id
  from public.profiles profile
  join public.memberships membership
    on membership.user_id = profile.id
   and membership.organization_id = profile.organization_id
  where profile.organization_id = test_organization_id
    and profile.account_status = 'active'
    and membership.role <> 'Super Administrator'
  order by profile.id
  limit 1;
  if normal_user_id is null then
    raise exception 'No normal user is available for imported lesson verification';
  end if;

  select lesson.id, attachment.id
    into approve_lesson_id, approve_attachment_id
  from public.lessons_learned lesson
  join public.lessons_learned_attachments attachment
    on attachment.lesson_id = lesson.id
  where lesson.organization_id = test_organization_id
    and lesson.status = 'pending_approval'
  order by lesson.created_at
  limit 1;
  if approve_lesson_id is null then
    raise exception 'No imported lesson with an attachment is available';
  end if;

  select lesson.id into reject_lesson_id
  from public.lessons_learned lesson
  where lesson.organization_id = test_organization_id
    and lesson.status = 'pending_approval'
    and lesson.id <> approve_lesson_id
  order by lesson.created_at
  limit 1;

  perform set_config('request.jwt.claims', json_build_object(
    'sub', normal_user_id::text,
    'role', 'authenticated'
  )::text, true);
  set local role authenticated;
  if public.get_lesson_attachment_url_context(approve_attachment_id) is not null then
    raise exception 'Normal user can access an imported pending lesson attachment';
  end if;
  begin
    perform public.get_lesson_detail(approve_lesson_id);
    raise exception 'Normal user can view an imported pending lesson';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.approve_lesson(approve_lesson_id, true);
    raise exception 'Normal user can approve an imported lesson';
  exception when insufficient_privilege then null;
  end;
  reset role;

  perform set_config('request.jwt.claims', json_build_object(
    'sub', approver_id::text,
    'role', 'authenticated'
  )::text, true);
  set local role authenticated;
  perform public.approve_lesson(approve_lesson_id, true);
  perform public.reject_lesson(reject_lesson_id, 'Please clarify the system-control lesson.');
  if (
    select lesson.status from public.lessons_learned lesson
    where lesson.id = approve_lesson_id
  ) <> 'published' then
    raise exception 'Imported lesson approval failed';
  end if;
  if (
    select lesson.status from public.lessons_learned lesson
    where lesson.id = reject_lesson_id
  ) <> 'rejected'
  or (
    select lesson.rejected_reason from public.lessons_learned lesson
    where lesson.id = reject_lesson_id
  ) <> 'Please clarify the system-control lesson.' then
    raise exception 'Imported lesson rejection failed';
  end if;
  reset role;
end;
$$;

rollback;
