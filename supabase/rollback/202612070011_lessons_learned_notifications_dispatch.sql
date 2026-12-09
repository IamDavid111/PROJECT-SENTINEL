do $$
declare existing_job record;
begin
  for existing_job in
    select jobid from cron.job
    where jobname in (
      'lessons-learned-publication-outbox',
      'lessons-learned-email-dispatch'
    )
  loop
    perform cron.unschedule(existing_job.jobid);
  end loop;
end;
$$;

drop function if exists sentinel_private.invoke_lessons_notification_email_dispatch();
drop function if exists public.validate_lessons_notification_dispatch_secret(text);
drop function if exists public.complete_lesson_notification_email(uuid, boolean, text);
drop function if exists public.claim_lesson_notification_email();
drop function if exists public.is_lesson_notification_dispatcher();
drop function if exists sentinel_private.process_lessons_learned_publication_outbox();
drop function if exists public.set_lessons_learned_publish_notifications(uuid, boolean);
drop function if exists public.get_lessons_learned_notification_settings(uuid);
drop table if exists sentinel_private.lessons_learned_email_outbox;
drop table if exists public.lessons_learned_notification_settings;

alter table sentinel_private.lessons_learned_notification_outbox
  drop column if exists last_error,
  drop column if exists next_attempt_at,
  drop column if exists locked_at,
  drop column if exists attempts,
  drop column if exists status;
drop index if exists lessons_learned_notifications_user_event_idx;

notify pgrst, 'reload schema';
