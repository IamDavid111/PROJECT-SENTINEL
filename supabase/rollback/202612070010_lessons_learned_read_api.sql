drop function if exists public.touch_lessons_learned_visit();
drop function if exists public.get_lesson_readers(uuid);
drop function if exists public.get_lesson_detail(uuid);
drop function if exists public.list_published_lessons(uuid, text, uuid, text, text, text, date, date, integer, integer);

notify pgrst, 'reload schema';
