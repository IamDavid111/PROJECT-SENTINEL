do $$
declare existing_job record;
begin
  for existing_job in
    select jobid from cron.job
    where jobname in ('lessons-learned-audit', 'lessons-learned-notification-queue')
  loop
    perform cron.unschedule(existing_job.jobid);
  end loop;
end;
$$;

drop trigger if exists lessons_learned_activity_queue_before_insert on public.activity_logs;
drop trigger if exists lessons_learned_notification_queue_before_insert on public.lessons_learned_notifications;
drop trigger if exists lessons_learned_audit_queue_before_insert on public.lessons_learned_audit;

drop function if exists sentinel_private.process_lessons_learned_notification_queue();
drop function if exists sentinel_private.process_lessons_learned_audit_queue();
drop function if exists sentinel_private.drop_queued_lesson_activity();
drop function if exists sentinel_private.queue_lessons_learned_notification();
drop function if exists sentinel_private.queue_lessons_learned_audit();

drop table if exists sentinel_private.lessons_learned_notification_queue;
drop table if exists sentinel_private.lessons_learned_audit_queue;

grant update on public.lessons_learned to authenticated;

notify pgrst, 'reload schema';
