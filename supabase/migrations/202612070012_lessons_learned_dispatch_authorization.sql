create or replace function public.validate_lessons_notification_dispatch_secret(p_secret text)
returns boolean
language sql
stable
security definer
set search_path = public, pg_temp
as $$
  select exists (
    select 1
    from vault.decrypted_secrets secret
    where secret.name = 'lessons_notification_dispatch_secret'
      and secret.decrypted_secret = p_secret
  );
$$;

create or replace function public.claim_lesson_notification_email()
returns table (
  job_id uuid,
  lesson_id uuid,
  recipient_id uuid,
  lesson_title text,
  organization_name text
)
language plpgsql
volatile
security definer
set search_path = public, pg_temp
as $$
begin
  return query
  update sentinel_private.lessons_learned_email_outbox job
  set status = 'sending',
      attempts = job.attempts + 1,
      locked_at = now()
  where job.id = (
    select pending.id
    from sentinel_private.lessons_learned_email_outbox pending
    join public.lessons_learned lesson
      on lesson.id = pending.lesson_id
     and lesson.organization_id = pending.organization_id
     and lesson.status = 'published'
    where pending.status = 'pending'
       or (
         pending.status = 'failed'
         and pending.attempts < 3
         and pending.next_attempt_at <= now()
       )
       or (
         pending.status = 'sending'
         and pending.locked_at < now() - interval '5 minutes'
         and pending.attempts < 3
       )
    order by pending.created_at
    for update skip locked
    limit 1
  )
  returning
    job.id,
    job.lesson_id,
    job.recipient_id,
    (
      select lesson.title
      from public.lessons_learned lesson
      where lesson.id = job.lesson_id
    ),
    (
      select organization.company_name
      from public.organizations organization
      where organization.id = job.organization_id
    );
end;
$$;

create or replace function public.complete_lesson_notification_email(
  p_job_id uuid,
  p_succeeded boolean,
  p_error text default null
)
returns void
language plpgsql
volatile
security definer
set search_path = public, pg_temp
as $$
begin
  update sentinel_private.lessons_learned_email_outbox
  set status = case when p_succeeded then 'sent' else 'failed' end,
      locked_at = null,
      next_attempt_at = case
        when p_succeeded then next_attempt_at
        else now() + interval '5 minutes'
      end,
      last_error = case
        when p_succeeded then null
        else left(coalesce(p_error, 'delivery_failed'), 1000)
      end,
      completed_at = case when p_succeeded then now() else null end
  where id = p_job_id
    and status = 'sending';
end;
$$;

revoke all on function public.validate_lessons_notification_dispatch_secret(text)
  from public, anon, authenticated;
revoke all on function public.claim_lesson_notification_email()
  from public, anon, authenticated;
revoke all on function public.complete_lesson_notification_email(uuid, boolean, text)
  from public, anon, authenticated;
grant execute on function public.validate_lessons_notification_dispatch_secret(text)
  to service_role;
grant execute on function public.claim_lesson_notification_email() to service_role;
grant execute on function public.complete_lesson_notification_email(uuid, boolean, text)
  to service_role;

notify pgrst, 'reload schema';
