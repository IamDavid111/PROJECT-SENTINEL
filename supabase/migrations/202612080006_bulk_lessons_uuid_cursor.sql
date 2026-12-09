create or replace function public.bulk_approve_lessons(
  p_organization_id uuid,
  p_lesson_ids uuid[] default null,
  p_filter jsonb default null,
  p_after_lesson_id uuid default null,
  p_attachments_reviewed boolean default false,
  p_publish_without_attachments boolean default false
)
returns jsonb
language plpgsql
volatile
security definer
set search_path = pg_catalog, public, sentinel_private
as $$
declare
  lesson_id uuid;
  processed_ids uuid[] := array[]::uuid[];
  skipped integer := 0;
  failed integer := 0;
  remaining integer := 0;
  next_id uuid;
begin
  if p_attachments_reviewed is not true then
    raise exception 'Confirm that lessons and attachments were reviewed for personal names'
      using errcode = '22023';
  end if;
  if not public.can_approve_lessons_learned(p_organization_id) then
    raise exception 'Lessons Learned approval permission is required' using errcode = '42501';
  end if;
  if coalesce(cardinality(p_lesson_ids), 0) > 200 then
    raise exception 'Bulk approval is limited to 200 lesson IDs per call' using errcode = '22023';
  end if;
  if exists (
    select 1
    from unnest(coalesce(p_lesson_ids, array[]::uuid[])) selected(id)
    join public.lessons_learned lesson on lesson.id = selected.id
    where lesson.organization_id <> p_organization_id
  ) then
    raise exception 'Lessons from another organization cannot be approved' using errcode = '42501';
  end if;
  select count(*)::integer into skipped
  from unnest(coalesce(p_lesson_ids, array[]::uuid[])) selected(id)
  left join public.lessons_learned lesson on lesson.id = selected.id
  where lesson.id is null or lesson.status is distinct from 'pending_approval';

  perform set_config('lessons_learned.bulk_operation', 'on', true);
  for lesson_id in
    select selected_id
    from sentinel_private.resolve_pending_lesson_selection(
      p_organization_id, p_lesson_ids, p_filter, p_after_lesson_id, 200
    ) selected_id
  loop
    begin
      perform public.approve_lesson(lesson_id, true);
      if p_publish_without_attachments then
        update public.lessons_learned
        set attachments_hidden = true
        where id = lesson_id;
      end if;
      processed_ids := array_append(processed_ids, lesson_id);
    exception when others then
      if sqlstate in ('22023', 'P0002') then skipped := skipped + 1;
      else failed := failed + 1;
      end if;
    end;
  end loop;

  if cardinality(processed_ids) > 0 then
    insert into sentinel_private.lessons_learned_bulk_notification_queue(
      organization_id, event_type, lesson_ids
    ) values (p_organization_id, 'approved', processed_ids);
  end if;
  select selected.id into next_id
  from unnest(processed_ids) selected(id)
  order by selected.id desc
  limit 1;
  select count(*)::integer into remaining
  from sentinel_private.resolve_pending_lesson_selection(
    p_organization_id,
    case when p_filter is null then p_lesson_ids else null end,
    p_filter,
    next_id,
    200
  );
  return jsonb_build_object(
    'processed', cardinality(processed_ids),
    'skipped', skipped,
    'failed', failed,
    'next_lesson_id', next_id,
    'has_more', remaining > 0
  );
end;
$$;

create or replace function public.bulk_reject_lessons(
  p_organization_id uuid,
  p_reason text,
  p_lesson_ids uuid[] default null,
  p_filter jsonb default null,
  p_after_lesson_id uuid default null
)
returns jsonb
language plpgsql
volatile
security definer
set search_path = pg_catalog, public, sentinel_private
as $$
declare
  lesson_id uuid;
  processed_ids uuid[] := array[]::uuid[];
  skipped integer := 0;
  failed integer := 0;
  remaining integer := 0;
  next_id uuid;
begin
  if nullif(btrim(coalesce(p_reason, '')), '') is null then
    raise exception 'A rejection reason is required' using errcode = '22023';
  end if;
  if not public.can_approve_lessons_learned(p_organization_id) then
    raise exception 'Lessons Learned approval permission is required' using errcode = '42501';
  end if;
  if coalesce(cardinality(p_lesson_ids), 0) > 200 then
    raise exception 'Bulk rejection is limited to 200 lesson IDs per call' using errcode = '22023';
  end if;
  if exists (
    select 1
    from unnest(coalesce(p_lesson_ids, array[]::uuid[])) selected(id)
    join public.lessons_learned lesson on lesson.id = selected.id
    where lesson.organization_id <> p_organization_id
  ) then
    raise exception 'Lessons from another organization cannot be rejected' using errcode = '42501';
  end if;
  select count(*)::integer into skipped
  from unnest(coalesce(p_lesson_ids, array[]::uuid[])) selected(id)
  left join public.lessons_learned lesson on lesson.id = selected.id
  where lesson.id is null or lesson.status is distinct from 'pending_approval';

  perform set_config('lessons_learned.bulk_operation', 'on', true);
  for lesson_id in
    select selected_id
    from sentinel_private.resolve_pending_lesson_selection(
      p_organization_id, p_lesson_ids, p_filter, p_after_lesson_id, 200
    ) selected_id
  loop
    begin
      perform public.reject_lesson(lesson_id, p_reason);
      processed_ids := array_append(processed_ids, lesson_id);
    exception when others then
      if sqlstate in ('22023', 'P0002') then skipped := skipped + 1;
      else failed := failed + 1;
      end if;
    end;
  end loop;

  if cardinality(processed_ids) > 0 then
    insert into sentinel_private.lessons_learned_bulk_notification_queue(
      organization_id, event_type, lesson_ids, reason
    ) values (p_organization_id, 'rejected', processed_ids, btrim(p_reason));
  end if;
  select selected.id into next_id
  from unnest(processed_ids) selected(id)
  order by selected.id desc
  limit 1;
  select count(*)::integer into remaining
  from sentinel_private.resolve_pending_lesson_selection(
    p_organization_id,
    case when p_filter is null then p_lesson_ids else null end,
    p_filter,
    next_id,
    200
  );
  return jsonb_build_object(
    'processed', cardinality(processed_ids),
    'skipped', skipped,
    'failed', failed,
    'next_lesson_id', next_id,
    'has_more', remaining > 0
  );
end;
$$;

revoke all on function public.bulk_approve_lessons(uuid, uuid[], jsonb, uuid, boolean, boolean)
  from public, anon;
revoke all on function public.bulk_reject_lessons(uuid, text, uuid[], jsonb, uuid)
  from public, anon;
grant execute on function public.bulk_approve_lessons(uuid, uuid[], jsonb, uuid, boolean, boolean)
  to authenticated;
grant execute on function public.bulk_reject_lessons(uuid, text, uuid[], jsonb, uuid)
  to authenticated;

notify pgrst, 'reload schema';
