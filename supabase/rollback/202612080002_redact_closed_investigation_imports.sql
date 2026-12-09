drop function if exists public.redact_closed_investigation_lesson_batch(integer);
drop function if exists public.import_closed_investigation_lessons(integer);
alter function if exists public.import_closed_investigation_lessons_raw(integer)
  rename to import_closed_investigation_lessons;
drop function if exists sentinel_private.redact_lesson_identity_text(uuid, uuid, text);

notify pgrst, 'reload schema';
