create or replace function sentinel_private.queue_lessons_learned_audit()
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

create or replace function sentinel_private.queue_lessons_learned_notification()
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

notify pgrst, 'reload schema';
