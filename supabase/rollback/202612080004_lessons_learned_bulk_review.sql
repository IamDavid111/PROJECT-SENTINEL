do $$
declare existing_job record;
begin
  for existing_job in
    select jobid from cron.job where jobname = 'lessons-learned-bulk-digest'
  loop
    perform cron.unschedule(existing_job.jobid);
  end loop;
end;
$$;

drop function if exists public.list_pending_lessons(uuid, text, integer, integer, uuid, text, text, text, date, date);
drop function if exists public.bulk_reject_lessons(uuid, text, uuid[], jsonb, uuid);
drop function if exists public.bulk_approve_lessons(uuid, uuid[], jsonb, uuid, boolean, boolean);
drop function if exists public.get_bulk_pending_lesson_selection(uuid, uuid[], jsonb);
drop function if exists sentinel_private.resolve_pending_lesson_selection(uuid, uuid[], jsonb, uuid, integer);
drop function if exists sentinel_private.process_lessons_learned_bulk_notification_queue();
drop function if exists public.set_lesson_attachments_hidden(uuid, boolean);
drop function if exists public.can_view_lesson_attachment(uuid);
drop table if exists sentinel_private.lessons_learned_bulk_notification_queue;

alter table sentinel_private.lessons_learned_email_outbox
  drop column if exists message,
  drop column if exists subject;
alter table public.lessons_learned
  drop column if exists attachments_hidden;

notify pgrst, 'reload schema';
