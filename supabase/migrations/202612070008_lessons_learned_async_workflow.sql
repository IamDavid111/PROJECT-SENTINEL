revoke update on public.lessons_learned from authenticated;
grant select on public.lessons_learned to authenticated;

create table sentinel_private.lessons_learned_audit_queue (
  id bigint generated always as identity primary key,
  organization_id uuid not null,
  lesson_id uuid not null,
  actor_id uuid,
  action text not null,
  from_status text,
  to_status text,
  details jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now()
);

create table sentinel_private.lessons_learned_notification_queue (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null,
  lesson_id uuid not null,
  user_id uuid not null,
  notification_type text not null,
  message text not null,
  created_at timestamptz not null default now()
);

alter table sentinel_private.lessons_learned_audit_queue enable row level security;
alter table sentinel_private.lessons_learned_audit_queue force row level security;
alter table sentinel_private.lessons_learned_notification_queue enable row level security;
alter table sentinel_private.lessons_learned_notification_queue force row level security;
revoke all on sentinel_private.lessons_learned_audit_queue
  from public, anon, authenticated, service_role;
revoke all on sentinel_private.lessons_learned_notification_queue
  from public, anon, authenticated, service_role;

create index lessons_learned_audit_queue_created_idx
  on sentinel_private.lessons_learned_audit_queue(created_at, id);
create index lessons_learned_notification_queue_created_idx
  on sentinel_private.lessons_learned_notification_queue(created_at, id);

create function sentinel_private.queue_lessons_learned_audit()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog, sentinel_private, public
as $$
begin
  if coalesce(current_setting('lessons_learned.processing_audit', true), '') = 'on' then
    return new;
  end if;
  insert into sentinel_private.lessons_learned_audit_queue(
    organization_id, lesson_id, actor_id, action,
    from_status, to_status, details, created_at
  ) values (
    new.organization_id, new.lesson_id, new.actor_id, new.action,
    new.from_status, new.to_status, new.details, new.created_at
  );
  return null;
end;
$$;

create function sentinel_private.queue_lessons_learned_notification()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog, sentinel_private, public
as $$
begin
  if coalesce(current_setting('lessons_learned.processing_notification', true), '') = 'on' then
    return new;
  end if;
  insert into sentinel_private.lessons_learned_notification_queue(
    organization_id, lesson_id, user_id, notification_type, message, created_at
  ) values (
    new.organization_id, new.lesson_id, new.user_id,
    new.notification_type, new.message, new.created_at
  );
  return null;
end;
$$;

create function sentinel_private.drop_queued_lesson_activity()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog
as $$
begin
  if coalesce(current_setting('lessons_learned.processing_audit', true), '') <> 'on'
    and new.activity in (
      'Lesson learned edited',
      'Lesson learned approved',
      'Lesson learned rejected',
      'Lesson learned unpublished',
      'Lesson learned attachment unlinked'
    ) then
    return null;
  end if;
  return new;
end;
$$;

revoke all on function sentinel_private.queue_lessons_learned_audit()
  from public, anon, authenticated, service_role;
revoke all on function sentinel_private.queue_lessons_learned_notification()
  from public, anon, authenticated, service_role;
revoke all on function sentinel_private.drop_queued_lesson_activity()
  from public, anon, authenticated, service_role;

create trigger lessons_learned_audit_queue_before_insert
before insert on public.lessons_learned_audit
for each row execute function sentinel_private.queue_lessons_learned_audit();
create trigger lessons_learned_notification_queue_before_insert
before insert on public.lessons_learned_notifications
for each row execute function sentinel_private.queue_lessons_learned_notification();
create trigger lessons_learned_activity_queue_before_insert
before insert on public.activity_logs
for each row execute function sentinel_private.drop_queued_lesson_activity();

create function sentinel_private.process_lessons_learned_audit_queue()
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
  audit_inserted as (
    insert into public.lessons_learned_audit(
      organization_id, lesson_id, actor_id, action,
      from_status, to_status, details, created_at
    )
    select
      batch.organization_id,
      batch.lesson_id,
      batch.actor_id,
      batch.action,
      batch.from_status,
      batch.to_status,
      batch.details,
      batch.created_at
    from batch
    returning 1
  ),
  activity_inserted as (
    insert into public.activity_logs(
      organization_id, user_id, activity, metadata, created_at
    )
    select
      batch.organization_id,
      batch.actor_id,
      case batch.action
        when 'edited' then 'Lesson learned edited'
        when 'approved' then 'Lesson learned approved'
        when 'rejected' then 'Lesson learned rejected'
        when 'unpublished' then 'Lesson learned unpublished'
        when 'attachment_removed' then 'Lesson learned attachment unlinked'
      end,
      batch.details || jsonb_build_object('lesson_id', batch.lesson_id),
      batch.created_at
    from batch
    returning 1
  )
  select (select count(*) from audit_inserted)::integer into processed;
  return processed;
end;
$$;

create function sentinel_private.process_lessons_learned_notification_queue()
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
  inserted as (
    insert into public.lessons_learned_notifications(
      organization_id, lesson_id, user_id,
      notification_type, message, created_at
    )
    select
      batch.organization_id,
      batch.lesson_id,
      batch.user_id,
      batch.notification_type,
      batch.message,
      batch.created_at
    from batch
    returning 1
  )
  select count(*)::integer into processed from inserted;
  return processed;
end;
$$;

revoke all on function sentinel_private.process_lessons_learned_audit_queue()
  from public, anon, authenticated, service_role;
revoke all on function sentinel_private.process_lessons_learned_notification_queue()
  from public, anon, authenticated, service_role;

create extension if not exists pg_cron with schema pg_catalog;
do $$
declare existing_job record;
begin
  for existing_job in
    select jobid from cron.job
    where jobname in ('lessons-learned-audit', 'lessons-learned-notification-queue')
  loop
    perform cron.unschedule(existing_job.jobid);
  end loop;
  perform cron.schedule(
    'lessons-learned-audit',
    '* * * * *',
    'select sentinel_private.process_lessons_learned_audit_queue()'
  );
  perform cron.schedule(
    'lessons-learned-notification-queue',
    '* * * * *',
    'select sentinel_private.process_lessons_learned_notification_queue()'
  );
end;
$$;

create or replace function public.list_pending_lessons(
  p_organization_id uuid,
  p_search text default null,
  p_page integer default 1,
  p_page_size integer default 20
)
returns table (
  id uuid,
  title text,
  category text,
  severity text,
  site_name text,
  department_id text,
  facility text,
  incident_date timestamptz,
  created_at timestamptz,
  attachment_count bigint,
  total_count bigint
)
language sql
stable
security definer
set search_path = pg_catalog, public
as $$
  with authorized as (
    select public.can_approve_lessons_learned(p_organization_id) as allowed
  ),
  filtered as (
    select
      lesson.id,
      lesson.title,
      lesson.category,
      lesson.severity,
      site.name as site_name,
      lesson.department_id,
      lesson.facility,
      lesson.incident_date,
      lesson.created_at
    from public.lessons_learned lesson
    left join public.sites site
      on site.id = lesson.site_id
     and site.organization_id = lesson.organization_id
    cross join authorized
    where authorized.allowed
      and lesson.organization_id = p_organization_id
      and lesson.status = 'pending_approval'
      and (
        nullif(btrim(coalesce(p_search, '')), '') is null
        or lesson.title ilike '%' || btrim(p_search) || '%'
      )
  ),
  attachment_counts as (
    select attachment.lesson_id, count(*)::bigint as attachment_count
    from public.lessons_learned_attachments attachment
    join filtered on filtered.id = attachment.lesson_id
    group by attachment.lesson_id
  )
  select
    filtered.id,
    filtered.title,
    filtered.category,
    filtered.severity,
    filtered.site_name,
    filtered.department_id,
    filtered.facility,
    filtered.incident_date,
    filtered.created_at,
    coalesce(attachment_counts.attachment_count, 0)::bigint,
    count(*) over ()::bigint
  from filtered
  left join attachment_counts on attachment_counts.lesson_id = filtered.id
  order by filtered.created_at desc, filtered.id desc
  offset (greatest(coalesce(p_page, 1), 1) - 1)
    * least(greatest(coalesce(p_page_size, 20), 1), 100)
  limit least(greatest(coalesce(p_page_size, 20), 1), 100);
$$;

revoke all on function public.list_pending_lessons(uuid, text, integer, integer)
  from public, anon;
grant execute on function public.list_pending_lessons(uuid, text, integer, integer)
  to authenticated;

notify pgrst, 'reload schema';
