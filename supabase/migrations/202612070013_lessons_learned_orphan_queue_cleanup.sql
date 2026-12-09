create or replace function sentinel_private.process_lessons_learned_audit_queue()
returns integer
language plpgsql
security definer
set search_path = pg_catalog, public, sentinel_private
as $$
declare processed integer;
begin
  perform set_config('lessons_learned.processing_audit', 'on', true);
  with batch as (
    delete from sentinel_private.lessons_learned_audit_queue queued
    where queued.id in (
      select next.id
      from sentinel_private.lessons_learned_audit_queue next
      order by next.id
      for update skip locked
      limit 500
    )
    returning queued.*
  ),
  valid_batch as (
    select batch.*
    from batch
    join public.lessons_learned lesson
      on lesson.id = batch.lesson_id
     and lesson.organization_id = batch.organization_id
  ),
  audit_inserted as (
    insert into public.lessons_learned_audit(
      organization_id, lesson_id, actor_id, action,
      from_status, to_status, details, created_at
    )
    select
      valid_batch.organization_id,
      valid_batch.lesson_id,
      valid_batch.actor_id,
      valid_batch.action,
      valid_batch.from_status,
      valid_batch.to_status,
      valid_batch.details,
      valid_batch.created_at
    from valid_batch
    returning 1
  ),
  activity_inserted as (
    insert into public.activity_logs(
      organization_id, user_id, activity, metadata, created_at
    )
    select
      valid_batch.organization_id,
      valid_batch.actor_id,
      case valid_batch.action
        when 'edited' then 'Lesson learned edited'
        when 'approved' then 'Lesson learned approved'
        when 'rejected' then 'Lesson learned rejected'
        when 'unpublished' then 'Lesson learned unpublished'
        when 'attachment_removed' then 'Lesson learned attachment unlinked'
      end,
      valid_batch.details || jsonb_build_object('lesson_id', valid_batch.lesson_id),
      valid_batch.created_at
    from valid_batch
    returning 1
  )
  select (select count(*) from audit_inserted)::integer into processed;
  return processed;
end;
$$;

create or replace function sentinel_private.process_lessons_learned_notification_queue()
returns integer
language plpgsql
security definer
set search_path = pg_catalog, public, sentinel_private
as $$
declare processed integer;
begin
  perform set_config('lessons_learned.processing_notification', 'on', true);
  with batch as (
    delete from sentinel_private.lessons_learned_notification_queue queued
    where queued.id in (
      select next.id
      from sentinel_private.lessons_learned_notification_queue next
      order by next.created_at, next.id
      for update skip locked
      limit 500
    )
    returning queued.*
  ),
  valid_batch as (
    select batch.*
    from batch
    join public.lessons_learned lesson
      on lesson.id = batch.lesson_id
     and lesson.organization_id = batch.organization_id
  ),
  inserted as (
    insert into public.lessons_learned_notifications(
      organization_id, lesson_id, user_id,
      notification_type, message, created_at
    )
    select
      valid_batch.organization_id,
      valid_batch.lesson_id,
      valid_batch.user_id,
      valid_batch.notification_type,
      valid_batch.message,
      valid_batch.created_at
    from valid_batch
    returning 1
  )
  select count(*)::integer into processed from inserted;
  return processed;
end;
$$;

delete from sentinel_private.lessons_learned_audit_queue queue
where not exists (
  select 1
  from public.lessons_learned lesson
  where lesson.id = queue.lesson_id
);
delete from sentinel_private.lessons_learned_notification_queue queue
where not exists (
  select 1
  from public.lessons_learned lesson
  where lesson.id = queue.lesson_id
);

revoke all on function sentinel_private.process_lessons_learned_audit_queue()
  from public, anon, authenticated, service_role;
revoke all on function sentinel_private.process_lessons_learned_notification_queue()
  from public, anon, authenticated, service_role;

notify pgrst, 'reload schema';
