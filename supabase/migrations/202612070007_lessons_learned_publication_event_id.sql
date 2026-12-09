create or replace function public.approve_lesson(
  p_lesson_id uuid,
  p_attachments_reviewed boolean
)
returns public.lessons_learned
language plpgsql
security definer
set search_path = pg_catalog, public, pg_temp
as $$
declare
  current_lesson public.lessons_learned;
  updated_lesson public.lessons_learned;
begin
  if p_attachments_reviewed is not true then
    raise exception 'Confirm that lesson attachments were reviewed for personal names'
      using errcode = '22023';
  end if;

  select lesson.* into current_lesson
  from public.lessons_learned lesson
  where lesson.id = p_lesson_id
  for update;
  if not found or not public.can_approve_lessons_learned(current_lesson.organization_id) then
    raise exception 'Lessons Learned approval permission is required' using errcode = '42501';
  end if;
  if current_lesson.status not in ('pending_approval', 'rejected', 'unpublished') then
    raise exception 'Only a pending, rejected, or unpublished lesson can be approved'
      using errcode = '22023';
  end if;

  update public.lessons_learned
  set status = 'published',
      published_at = now(),
      approved_by = auth.uid(),
      rejected_reason = null,
      unpublished_reason = null,
      unpublished_by = null
  where id = p_lesson_id
  returning * into updated_lesson;

  insert into public.lessons_learned_audit(
    organization_id, lesson_id, actor_id, action, from_status, to_status, details
  ) values (
    updated_lesson.organization_id,
    updated_lesson.id,
    auth.uid(),
    'approved',
    current_lesson.status,
    updated_lesson.status,
    jsonb_build_object(
      'attachments_reviewed', true,
      'approved_by', auth.uid(),
      'attachment_count', (
        select count(*)
        from public.lessons_learned_attachments attachment
        where attachment.lesson_id = updated_lesson.id
      )
    )
  );
  insert into public.activity_logs(organization_id, user_id, activity, metadata)
  values (
    updated_lesson.organization_id,
    auth.uid(),
    'Lesson learned approved',
    jsonb_build_object(
      'lesson_id', updated_lesson.id,
      'event_code', 'lesson_published',
      'attachments_reviewed', true,
      'from_status', current_lesson.status
    )
  );
  insert into sentinel_private.lessons_learned_notification_outbox(
    organization_id, lesson_id, event_type, event_key
  ) values (
    updated_lesson.organization_id,
    updated_lesson.id,
    'published',
    'lesson_published:' || updated_lesson.id::text || ':' || gen_random_uuid()::text
  );

  return updated_lesson;
end;
$$;

revoke all on function public.approve_lesson(uuid, boolean) from public, anon;
grant execute on function public.approve_lesson(uuid, boolean) to authenticated;

notify pgrst, 'reload schema';
