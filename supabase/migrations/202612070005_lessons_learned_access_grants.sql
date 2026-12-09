grant execute on function public.can_approve_lessons_learned(uuid) to authenticated;
grant execute on function public.is_lesson_investigator(uuid, uuid) to authenticated;
grant execute on function public.can_view_lesson_learned(uuid) to authenticated;
grant execute on function public.can_manage_lesson_reads(uuid) to authenticated;

notify pgrst, 'reload schema';
