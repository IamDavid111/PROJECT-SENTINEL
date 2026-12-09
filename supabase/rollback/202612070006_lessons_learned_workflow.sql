drop function if exists public.get_lesson_counts();
drop function if exists public.mark_lesson_read(uuid);
drop function if exists public.remove_attachment_from_lesson(uuid, uuid);
drop function if exists public.unpublish_lesson(uuid, text);
drop function if exists public.reject_lesson(uuid, text);
drop function if exists public.approve_lesson(uuid, boolean);
drop function if exists public.edit_lesson(uuid, jsonb);
drop function if exists public.list_pending_lessons(uuid, text, integer, integer);

drop table if exists sentinel_private.lessons_learned_notification_outbox;
drop table if exists public.lessons_learned_notifications;
drop table if exists public.lessons_learned_audit;

notify pgrst, 'reload schema';
