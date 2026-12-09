create function public.list_published_lessons(
  p_organization_id uuid,
  p_search text default null,
  p_site_id uuid default null,
  p_department_id text default null,
  p_category text default null,
  p_severity text default null,
  p_date_from date default null,
  p_date_to date default null,
  p_page integer default 1,
  p_page_size integer default 20
)
returns table (
  id uuid,
  title text,
  published_at timestamptz,
  incident_date timestamptz,
  site_name text,
  department_id text,
  category text,
  severity text,
  is_read boolean,
  total_count bigint
)
language sql
stable
security definer
set search_path = pg_catalog, public
as $$
  with filtered as (
    select
      lesson.id,
      lesson.title,
      lesson.published_at,
      lesson.incident_date,
      site.name as site_name,
      lesson.department_id,
      lesson.category,
      lesson.severity,
      exists (
        select 1
        from public.lessons_learned_reads lesson_read
        where lesson_read.lesson_id = lesson.id
          and lesson_read.user_id = (select auth.uid())
      ) as is_read
    from public.lessons_learned lesson
    left join public.sites site
      on site.id = lesson.site_id
     and site.organization_id = lesson.organization_id
    where public.is_org_member(p_organization_id)
      and lesson.organization_id = p_organization_id
      and lesson.status = 'published'
      and (
        nullif(btrim(coalesce(p_search, '')), '') is null
        or lesson.title ilike '%' || btrim(p_search) || '%'
      )
      and (p_site_id is null or lesson.site_id = p_site_id)
      and (
        nullif(btrim(coalesce(p_department_id, '')), '') is null
        or lesson.department_id = p_department_id
      )
      and (
        nullif(btrim(coalesce(p_category, '')), '') is null
        or lesson.category = p_category
      )
      and (
        nullif(btrim(coalesce(p_severity, '')), '') is null
        or lesson.severity = p_severity
      )
      and (p_date_from is null or lesson.incident_date >= p_date_from::timestamptz)
      and (p_date_to is null or lesson.incident_date < (p_date_to + 1)::timestamptz)
  )
  select
    filtered.id,
    filtered.title,
    filtered.published_at,
    filtered.incident_date,
    filtered.site_name,
    filtered.department_id,
    filtered.category,
    filtered.severity,
    filtered.is_read,
    count(*) over ()::bigint
  from filtered
  order by filtered.published_at desc, filtered.id desc
  offset (greatest(coalesce(p_page, 1), 1) - 1)
    * least(greatest(coalesce(p_page_size, 20), 1), 100)
  limit least(greatest(coalesce(p_page_size, 20), 1), 100);
$$;

create function public.get_lesson_detail(p_lesson_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = pg_catalog, public
as $$
declare result jsonb;
begin
  if not public.can_view_lesson_learned(p_lesson_id) then
    raise exception 'Lesson is unavailable' using errcode = '42501';
  end if;

  select jsonb_build_object(
    'lesson', jsonb_build_object(
      'id', lesson.id,
      'organization_id', lesson.organization_id,
      'investigation_id', lesson.investigation_id,
      'title', lesson.title,
      'status', lesson.status,
      'category', lesson.category,
      'severity', lesson.severity,
      'site_id', lesson.site_id,
      'site_name', site.name,
      'department_id', lesson.department_id,
      'department_name', department_match.name,
      'facility', lesson.facility,
      'incident_date', lesson.incident_date,
      'scope_summary', lesson.scope_summary,
      'conclusions', lesson.conclusions,
      'immediate_causes', lesson.immediate_causes,
      'recommendations', lesson.recommendations,
      'lessons_learned_text', lesson.lessons_learned_text,
      'what_happened', lesson.what_happened,
      'what_went_wrong', lesson.what_went_wrong,
      'created_at', lesson.created_at,
      'published_at', lesson.published_at,
      'approved_by', lesson.approved_by,
      'rejected_reason', lesson.rejected_reason,
      'unpublished_reason', lesson.unpublished_reason
    ),
    'attachments', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', attachment.id,
        'file_name', attachment.file_name,
        'file_type', attachment.file_type
      ) order by attachment.created_at, attachment.id)
      from public.lessons_learned_attachments attachment
      where attachment.lesson_id = lesson.id
    ), '[]'::jsonb),
    'is_read', exists (
      select 1
      from public.lessons_learned_reads lesson_read
      where lesson_read.lesson_id = lesson.id
        and lesson_read.user_id = (select auth.uid())
    ),
    'read_at', (
      select lesson_read.read_at
      from public.lessons_learned_reads lesson_read
      where lesson_read.lesson_id = lesson.id
        and lesson_read.user_id = (select auth.uid())
      limit 1
    ),
    'can_approve', public.can_approve_lessons_learned(lesson.organization_id)
  )
  into result
  from public.lessons_learned lesson
  left join public.sites site
    on site.id = lesson.site_id
   and site.organization_id = lesson.organization_id
  left join public.company_settings settings
    on settings.organization_id = lesson.organization_id
  left join lateral (
    select item->>'name' as name
    from jsonb_array_elements(
      case
        when jsonb_typeof(settings.departments) = 'array' then settings.departments
        when jsonb_typeof(settings.departments->'items') = 'array' then settings.departments->'items'
        when jsonb_typeof(settings.departments->'departments') = 'array'
          then settings.departments->'departments'
        else '[]'::jsonb
      end
    ) item
    where coalesce(
      nullif(item->>'id', ''),
      'legacy:department:' || lower(btrim(item->>'name'))
    ) = lesson.department_id
    limit 1
  ) department_match on true
  where lesson.id = p_lesson_id;

  return result;
end;
$$;

create function public.get_lesson_readers(p_lesson_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = pg_catalog, public
as $$
declare
  lesson_row public.lessons_learned;
  department_name text;
  site_name text;
  result jsonb;
begin
  select lesson.* into lesson_row
  from public.lessons_learned lesson
  where lesson.id = p_lesson_id;
  if not found or not (
    public.can_approve_lessons_learned(lesson_row.organization_id)
    or public.has_org_permission(lesson_row.organization_id, 'manage_incidents')
  ) then
    raise exception 'Manager access is required' using errcode = '42501';
  end if;

  select site.name into site_name
  from public.sites site
  where site.id = lesson_row.site_id
    and site.organization_id = lesson_row.organization_id;

  select item->>'name' into department_name
  from public.company_settings settings
  cross join lateral jsonb_array_elements(
    case
      when jsonb_typeof(settings.departments) = 'array' then settings.departments
      when jsonb_typeof(settings.departments->'items') = 'array' then settings.departments->'items'
      when jsonb_typeof(settings.departments->'departments') = 'array'
        then settings.departments->'departments'
      else '[]'::jsonb
    end
  ) item
  where settings.organization_id = lesson_row.organization_id
    and coalesce(
      nullif(item->>'id', ''),
      'legacy:department:' || lower(btrim(item->>'name'))
    ) = lesson_row.department_id
  limit 1;

  select jsonb_build_object(
    'read_count', coalesce((
      select count(*)
      from public.lessons_learned_reads lesson_read
      where lesson_read.lesson_id = lesson_row.id
    ), 0),
    'total_users', case
      when site_name is not null then (
        select count(*)
        from public.profiles profile
        join public.memberships membership
          on membership.user_id = profile.id
         and membership.organization_id = profile.organization_id
        where profile.organization_id = lesson_row.organization_id
          and profile.account_status = 'active'
          and lower(btrim(profile.site_location)) = lower(btrim(site_name))
      )
      when department_name is not null then (
        select count(*)
        from public.profiles profile
        join public.memberships membership
          on membership.user_id = profile.id
         and membership.organization_id = profile.organization_id
        where profile.organization_id = lesson_row.organization_id
          and profile.account_status = 'active'
          and lower(btrim(profile.department)) = lower(btrim(department_name))
      )
      else null
    end,
    'scope_label', coalesce(site_name, department_name),
    'users', coalesce((
      select jsonb_agg(jsonb_build_object(
        'user_id', profile.id,
        'full_name', profile.full_name,
        'read_at', lesson_read.read_at
      ) order by profile.full_name)
      from public.lessons_learned_reads lesson_read
      join public.profiles profile
        on profile.id = lesson_read.user_id
       and profile.organization_id = lesson_row.organization_id
      where lesson_read.lesson_id = lesson_row.id
    ), '[]'::jsonb)
  ) into result;

  return result;
end;
$$;

create function public.touch_lessons_learned_visit()
returns timestamptz
language plpgsql
security definer
set search_path = pg_catalog, public, pg_temp
as $$
declare visited_at timestamptz := now();
begin
  if auth.uid() is null then
    raise exception 'Authentication is required' using errcode = '42501';
  end if;
  insert into public.lessons_learned_user_state(user_id, last_visited_at)
  values (auth.uid(), visited_at)
  on conflict (user_id) do update
  set last_visited_at = excluded.last_visited_at;
  return visited_at;
end;
$$;

revoke all on function public.list_published_lessons(uuid, text, uuid, text, text, text, date, date, integer, integer)
  from public, anon;
revoke all on function public.get_lesson_detail(uuid) from public, anon;
revoke all on function public.get_lesson_readers(uuid) from public, anon;
revoke all on function public.touch_lessons_learned_visit() from public, anon;

grant execute on function public.list_published_lessons(uuid, text, uuid, text, text, text, date, date, integer, integer)
  to authenticated;
grant execute on function public.get_lesson_detail(uuid) to authenticated;
grant execute on function public.get_lesson_readers(uuid) to authenticated;
grant execute on function public.touch_lessons_learned_visit() to authenticated;

notify pgrst, 'reload schema';
