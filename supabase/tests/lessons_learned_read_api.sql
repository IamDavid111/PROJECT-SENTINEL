begin;

do $$
declare
  test_org uuid;
  actor_id uuid;
  test_lesson_id uuid;
  before_count bigint;
begin
  select membership.organization_id, membership.user_id
    into test_org, actor_id
  from public.memberships membership
  where membership.role = 'Super Administrator'
  limit 1;
  if actor_id is null then
    raise exception 'No Super Administrator is available for the read API test';
  end if;

  select investigation.id into test_lesson_id
  from public.investigations investigation
  left join public.lessons_learned lesson
    on lesson.investigation_id = investigation.id
  where investigation.organization_id = test_org
    and lesson.id is null
    and investigation.status = 'completed'
  limit 1;
  if test_lesson_id is null then
    raise exception 'No completed investigation is available for the read API test';
  end if;

  insert into public.lessons_learned(
    organization_id,
    investigation_id,
    title,
    status,
    published_at,
    approved_by
  ) values (
    test_org,
    test_lesson_id,
    'Batch 5D read API test',
    'published',
    now() - interval '1 minute',
    actor_id
  ) returning id into test_lesson_id;

  perform set_config('request.jwt.claims', json_build_object(
    'sub', actor_id::text,
    'role', 'authenticated'
  )::text, true);
  set local role authenticated;

  if not exists (
    select 1
    from public.list_published_lessons(
      test_org, null, null, null, null, null, null, null, 1, 20
    ) listed
    where listed.id = test_lesson_id
  ) then
    raise exception 'Published lesson is missing from the paginated list';
  end if;
  if public.get_lesson_detail(test_lesson_id)->'lesson'->>'id' is distinct from test_lesson_id::text then
    raise exception 'Lesson detail API returned the wrong record';
  end if;
  if public.get_lesson_detail(test_lesson_id)->'attachments' is null then
    raise exception 'Lesson detail omitted attachment metadata';
  end if;
  perform public.get_lesson_readers(test_lesson_id);

  perform public.mark_lesson_read(test_lesson_id);
  perform public.mark_lesson_read(test_lesson_id);
  select count(*) into before_count
  from public.lessons_learned_reads
  where lessons_learned_reads.lesson_id = test_lesson_id
    and user_id = actor_id;
  if before_count <> 1 then
    raise exception 'Read tracking is not idempotent';
  end if;

  perform public.touch_lessons_learned_visit();
  if public.get_lesson_counts()->>'newPublished' is distinct from '0' then
    raise exception 'Visit timestamp did not reset the new lesson count';
  end if;
end;
$$;

rollback;
