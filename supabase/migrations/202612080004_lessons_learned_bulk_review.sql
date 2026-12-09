alter table public.lessons_learned
  add column attachments_hidden boolean not null default false;

alter table public.lessons_learned_notifications
  drop constraint if exists lessons_learned_notifications_notification_type_check;
alter table public.lessons_learned_notifications
  add constraint lessons_learned_notifications_notification_type_check
  check (notification_type in (
    'published', 'rejected', 'unpublished',
    'bulk_published', 'bulk_approved', 'bulk_rejected'
  ));

alter table sentinel_private.lessons_learned_email_outbox
  add column if not exists subject text,
  add column if not exists message text;

create table sentinel_private.lessons_learned_bulk_notification_queue (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id) on delete cascade,
  event_type text not null check (event_type in ('approved', 'rejected')),
  lesson_ids uuid[] not null check (cardinality(lesson_ids) between 1 and 200),
  reason text,
  attempts integer not null default 0,
  status text not null default 'pending'
    check (status in ('pending', 'processing', 'sent', 'failed')),
  locked_at timestamptz,
  next_attempt_at timestamptz not null default now(),
  last_error text,
  created_at timestamptz not null default now()
);

alter table sentinel_private.lessons_learned_bulk_notification_queue enable row level security;
alter table sentinel_private.lessons_learned_bulk_notification_queue force row level security;
revoke all on sentinel_private.lessons_learned_bulk_notification_queue
  from public, anon, authenticated, service_role;
create index lessons_bulk_notification_dispatch_idx
  on sentinel_private.lessons_learned_bulk_notification_queue(
    status, next_attempt_at, created_at
  );

create function public.can_view_lesson_attachment(p_attachment_id uuid)
returns boolean
language sql
stable
security definer
set search_path = public, pg_temp
as $$
  select exists (
    select 1
    from public.lessons_learned_attachments attachment
    join public.lessons_learned lesson on lesson.id = attachment.lesson_id
    where attachment.id = p_attachment_id
      and public.can_view_lesson_learned(lesson.id)
      and (
        not lesson.attachments_hidden
        or public.can_approve_lessons_learned(lesson.organization_id)
      )
  );
$$;

drop policy if exists lessons_learned_attachments_select_authorized
  on public.lessons_learned_attachments;
create policy lessons_learned_attachments_select_authorized
  on public.lessons_learned_attachments for select to authenticated
  using (public.can_view_lesson_attachment(id));

create or replace function public.get_lesson_attachment_url_context(p_attachment_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = pg_catalog, public
as $$
declare
  result jsonb;
begin
  if auth.uid() is null or not public.can_view_lesson_attachment(p_attachment_id) then
    return null;
  end if;
  select jsonb_build_object(
    'attachment_id', attachment.id,
    'storage_bucket', case
      when incident.is_anonymous and evidence.uploaded_by is null
        then 'anonymous-incident-evidence'
      else 'incident-evidence'
    end,
    'storage_path', evidence.storage_path,
    'file_name', attachment.file_name,
    'file_type', attachment.file_type
  )
  into result
  from public.lessons_learned_attachments attachment
  join public.lessons_learned lesson on lesson.id = attachment.lesson_id
  join public.incident_evidence evidence on evidence.id = attachment.incident_evidence_id
  join public.investigations investigation on investigation.id = lesson.investigation_id
  join public.incidents incident
    on incident.id = investigation.incident_id
   and incident.organization_id = lesson.organization_id
  where attachment.id = p_attachment_id;
  return result;
end;
$$;

create or replace function public.get_lesson_detail(p_lesson_id uuid)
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
      'attachments_hidden', lesson.attachments_hidden,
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
        and public.can_view_lesson_attachment(attachment.id)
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

create function public.set_lesson_attachments_hidden(
  p_lesson_id uuid,
  p_hidden boolean
)
returns public.lessons_learned
language plpgsql
security definer
set search_path = pg_catalog, public, pg_temp
as $$
declare result public.lessons_learned;
begin
  select lesson.* into result
  from public.lessons_learned lesson
  where lesson.id = p_lesson_id
  for update;
  if not found or not public.can_approve_lessons_learned(result.organization_id) then
    raise exception 'Lessons Learned approval permission is required' using errcode = '42501';
  end if;
  update public.lessons_learned
  set attachments_hidden = p_hidden
  where id = p_lesson_id
  returning * into result;
  insert into public.lessons_learned_audit(
    organization_id, lesson_id, actor_id, action,
    from_status, to_status, details
  ) values (
    result.organization_id, result.id, auth.uid(), 'edited',
    result.status, result.status,
    jsonb_build_object('attachments_hidden', p_hidden)
  );
  return result;
end;
$$;

create function sentinel_private.resolve_pending_lesson_selection(
  p_organization_id uuid,
  p_lesson_ids uuid[] default null,
  p_filter jsonb default null,
  p_after_lesson_id uuid default null,
  p_limit integer default 200
)
returns setof uuid
language sql
stable
security definer
set search_path = pg_catalog, public
as $$
  select lesson.id
  from public.lessons_learned lesson
  left join public.sites site
    on site.id = lesson.site_id
   and site.organization_id = lesson.organization_id
  where lesson.organization_id = p_organization_id
    and lesson.status = 'pending_approval'
    and (
      lesson.id = any(coalesce(p_lesson_ids, array[]::uuid[]))
      or (
        p_filter is not null
        and (
          nullif(btrim(coalesce(p_filter->>'search', '')), '') is null
          or lesson.title ilike '%' || btrim(p_filter->>'search') || '%'
        )
        and (
          nullif(p_filter->>'siteId', '') is null
          or lesson.site_id = nullif(p_filter->>'siteId', '')::uuid
        )
        and (
          nullif(p_filter->>'departmentId', '') is null
          or lesson.department_id = p_filter->>'departmentId'
        )
        and (
          nullif(p_filter->>'category', '') is null
          or lesson.category = p_filter->>'category'
        )
        and (
          nullif(p_filter->>'severity', '') is null
          or lesson.severity = p_filter->>'severity'
        )
        and (
          nullif(p_filter->>'dateFrom', '') is null
          or lesson.incident_date >= nullif(p_filter->>'dateFrom', '')::date::timestamptz
        )
        and (
          nullif(p_filter->>'dateTo', '') is null
          or lesson.incident_date < (nullif(p_filter->>'dateTo', '')::date + 1)::timestamptz
        )
      )
    )
    and (p_after_lesson_id is null or lesson.id > p_after_lesson_id)
  order by lesson.id
  limit least(greatest(coalesce(p_limit, 200), 1), 10000);
$$;

create function public.get_bulk_pending_lesson_selection(
  p_organization_id uuid,
  p_lesson_ids uuid[] default null,
  p_filter jsonb default null
)
returns jsonb
language plpgsql
stable
security definer
set search_path = pg_catalog, public, sentinel_private
as $$
begin
  if not public.can_approve_lessons_learned(p_organization_id) then
    raise exception 'Lessons Learned approval permission is required' using errcode = '42501';
  end if;
  if exists (
    select 1
    from unnest(coalesce(p_lesson_ids, array[]::uuid[])) selected(id)
    join public.lessons_learned lesson on lesson.id = selected.id
    where lesson.organization_id <> p_organization_id
  ) then
    raise exception 'Lessons from another organization cannot be selected' using errcode = '42501';
  end if;
  return (
    select jsonb_build_object(
      'count', count(*)::integer,
      'attachment_count', coalesce(sum((
        select count(*)
        from public.lessons_learned_attachments attachment
        where attachment.lesson_id = lesson.id
      )), 0)::integer,
      'lessons_with_attachments', count(*) filter (where exists (
        select 1
        from public.lessons_learned_attachments attachment
        where attachment.lesson_id = lesson.id
      ))::integer,
      'blank_key_fields', count(*) filter (where
        lesson.scope_summary is null
        or lesson.conclusions is null
        or lesson.immediate_causes is null
        or lesson.recommendations is null
        or lesson.lessons_learned_text is null
      )::integer
    )
    from public.lessons_learned lesson
    where lesson.id in (
      select selected_id
      from sentinel_private.resolve_pending_lesson_selection(
        p_organization_id, p_lesson_ids, p_filter, null, 10000
      ) selected_id
    )
  );
end;
$$;

create function public.bulk_approve_lessons(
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
  where lesson.id is null
     or lesson.status is distinct from 'pending_approval';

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

create function public.bulk_reject_lessons(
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
  where lesson.id is null
     or lesson.status is distinct from 'pending_approval';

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

create function public.list_pending_lessons(
  p_organization_id uuid,
  p_search text default null,
  p_page integer default 1,
  p_page_size integer default 20,
  p_site_id uuid default null,
  p_department_id text default null,
  p_category text default null,
  p_severity text default null,
  p_date_from date default null,
  p_date_to date default null
)
returns table (
  id uuid,
  title text,
  category text,
  severity text,
  site_name text,
  department_id text,
  facility text,
  incident_date timestamptz,
  created_at timestamptz,
  attachment_count bigint,
  blank_key_fields bigint,
  total_count bigint
)
language sql
stable
security definer
set search_path = pg_catalog, public, sentinel_private
as $$
  with filtered as (
    select lesson.*
    from public.lessons_learned lesson
    where public.can_approve_lessons_learned(p_organization_id)
      and lesson.organization_id = p_organization_id
      and lesson.status = 'pending_approval'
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
  ),
  attachment_counts as (
    select attachment.lesson_id, count(*)::bigint as attachment_count
    from public.lessons_learned_attachments attachment
    join filtered on filtered.id = attachment.lesson_id
    group by attachment.lesson_id
  )
  select
    filtered.id,
    filtered.title,
    filtered.category,
    filtered.severity,
    site.name,
    filtered.department_id,
    filtered.facility,
    filtered.incident_date,
    filtered.created_at,
    coalesce(attachment_counts.attachment_count, 0)::bigint,
    (filtered.scope_summary is null)::integer::bigint
      + (filtered.conclusions is null)::integer::bigint
      + (filtered.immediate_causes is null)::integer::bigint
      + (filtered.recommendations is null)::integer::bigint
      + (filtered.lessons_learned_text is null)::integer::bigint,
    count(*) over ()::bigint
  from filtered
  left join public.sites site
    on site.id = filtered.site_id
   and site.organization_id = filtered.organization_id
  left join attachment_counts on attachment_counts.lesson_id = filtered.id
  order by filtered.created_at desc, filtered.id desc
  offset (greatest(coalesce(p_page, 1), 1) - 1)
    * least(greatest(coalesce(p_page_size, 20), 1), 100)
  limit least(greatest(coalesce(p_page_size, 20), 1), 100);
$$;

create or replace function public.approve_lesson(
  p_lesson_id uuid,
  p_attachments_reviewed boolean
)
returns public.lessons_learned
language plpgsql
security definer
set search_path = pg_catalog, public, pg_temp
as $$
declare
  current_lesson public.lessons_learned;
  updated_lesson public.lessons_learned;
begin
  if p_attachments_reviewed is not true then
    raise exception 'Confirm that lesson attachments were reviewed for personal names'
      using errcode = '22023';
  end if;
  select lesson.* into current_lesson
  from public.lessons_learned lesson
  where lesson.id = p_lesson_id
  for update;
  if not found or not public.can_approve_lessons_learned(current_lesson.organization_id) then
    raise exception 'Lessons Learned approval permission is required' using errcode = '42501';
  end if;
  if current_lesson.status not in ('pending_approval', 'rejected', 'unpublished') then
    raise exception 'Only a pending, rejected, or unpublished lesson can be approved'
      using errcode = '22023';
  end if;
  update public.lessons_learned
  set status = 'published',
      published_at = now(),
      approved_by = auth.uid(),
      rejected_reason = null,
      unpublished_reason = null,
      unpublished_by = null
  where id = p_lesson_id
  returning * into updated_lesson;
  insert into public.lessons_learned_audit(
    organization_id, lesson_id, actor_id, action, from_status, to_status, details
  ) values (
    updated_lesson.organization_id, updated_lesson.id, auth.uid(),
    'approved', current_lesson.status, updated_lesson.status,
    jsonb_build_object(
      'attachments_reviewed', true,
      'approved_by', auth.uid(),
      'attachment_count', (
        select count(*)
        from public.lessons_learned_attachments attachment
        where attachment.lesson_id = updated_lesson.id
      )
    )
  );
  insert into public.activity_logs(organization_id, user_id, activity, metadata)
  values (
    updated_lesson.organization_id, auth.uid(), 'Lesson learned approved',
    jsonb_build_object(
      'lesson_id', updated_lesson.id,
      'event_code', 'lesson_published',
      'attachments_reviewed', true,
      'from_status', current_lesson.status
    )
  );
  if coalesce(current_setting('lessons_learned.bulk_operation', true), '') <> 'on' then
    begin
      insert into sentinel_private.lessons_learned_notification_outbox(
        organization_id, lesson_id, event_type, event_key
      ) values (
        updated_lesson.organization_id,
        updated_lesson.id,
        'published',
        'lesson_published:' || updated_lesson.id::text || ':' || gen_random_uuid()::text
      );
    exception when others then
      raise warning 'Unable to enqueue published Lessons Learned notification for lesson %',
        updated_lesson.id;
    end;
  end if;
  return updated_lesson;
end;
$$;

create or replace function public.reject_lesson(
  p_lesson_id uuid,
  p_reason text
)
returns public.lessons_learned
language plpgsql
security definer
set search_path = pg_catalog, public, pg_temp
as $$
declare
  current_lesson public.lessons_learned;
  updated_lesson public.lessons_learned;
begin
  if nullif(btrim(coalesce(p_reason, '')), '') is null then
    raise exception 'A rejection reason is required' using errcode = '22023';
  end if;
  select lesson.* into current_lesson
  from public.lessons_learned lesson
  where lesson.id = p_lesson_id
  for update;
  if not found or not public.can_approve_lessons_learned(current_lesson.organization_id) then
    raise exception 'Lessons Learned approval permission is required' using errcode = '42501';
  end if;
  if current_lesson.status <> 'pending_approval' then
    raise exception 'Only a pending lesson can be rejected' using errcode = '22023';
  end if;
  update public.lessons_learned
  set status = 'rejected',
      rejected_reason = btrim(p_reason),
      published_at = null,
      approved_by = null
  where id = p_lesson_id
  returning * into updated_lesson;
  insert into public.lessons_learned_audit(
    organization_id, lesson_id, actor_id, action, from_status, to_status, details
  ) values (
    updated_lesson.organization_id, updated_lesson.id, auth.uid(),
    'rejected', current_lesson.status, updated_lesson.status,
    jsonb_build_object('reason', updated_lesson.rejected_reason)
  );
  if coalesce(current_setting('lessons_learned.bulk_operation', true), '') <> 'on' then
    insert into public.lessons_learned_notifications(
      organization_id, lesson_id, user_id, notification_type, message
    )
    select
      updated_lesson.organization_id,
      updated_lesson.id,
      investigator_id,
      'rejected',
      'The lesson was returned for revision: ' || updated_lesson.rejected_reason
    from (
      select distinct recipient.id as investigator_id
      from public.investigations investigation
      cross join lateral unnest(array[
        investigation.assigned_investigator_id,
        investigation.investigation_lead_id,
        investigation.claimed_by,
        investigation.created_by
      ]) recipient_raw(id)
      join public.profiles recipient
        on recipient.id = recipient_raw.id
       and recipient.organization_id = updated_lesson.organization_id
      where investigation.id = updated_lesson.investigation_id
        and investigation.organization_id = updated_lesson.organization_id
        and recipient_raw.id is not null
    ) investigators;
  end if;
  insert into public.activity_logs(organization_id, user_id, activity, metadata)
  values (
    updated_lesson.organization_id, auth.uid(), 'Lesson learned rejected',
    jsonb_build_object(
      'lesson_id', updated_lesson.id,
      'event_code', 'lesson_rejected'
    )
  );
  return updated_lesson;
end;
$$;

create function sentinel_private.process_lessons_learned_bulk_notification_queue()
returns integer
language plpgsql
security definer
set search_path = pg_catalog, public, sentinel_private
as $$
declare
  job record;
  representative_lesson_id uuid;
  processed integer := 0;
begin
  for job in
    select queue.*
    from sentinel_private.lessons_learned_bulk_notification_queue queue
    where queue.status = 'pending'
       or (
         queue.status = 'failed'
         and queue.attempts < 3
         and queue.next_attempt_at <= now()
       )
       or (
         queue.status = 'processing'
         and queue.locked_at < now() - interval '5 minutes'
         and queue.attempts < 3
       )
    order by queue.created_at
    for update skip locked
    limit 20
  loop
    update sentinel_private.lessons_learned_bulk_notification_queue
    set status = 'processing', attempts = attempts + 1, locked_at = now()
    where id = job.id;
    begin
      select lesson.id into representative_lesson_id
      from public.lessons_learned lesson
      where lesson.id = any(job.lesson_ids)
      order by lesson.id
      limit 1;

      if job.event_type = 'approved' then
        insert into public.lessons_learned_notifications(
          organization_id, lesson_id, user_id, notification_type, message
        )
        select
          job.organization_id,
          representative_lesson_id,
          recipient.user_id,
          'bulk_published',
          count(*)::text || ' new lessons learned were published for your site or department. Please read and acknowledge.'
        from (
          select profile.id as user_id, lesson.id as lesson_id
          from public.lessons_learned lesson
          join public.profiles profile
            on profile.organization_id = lesson.organization_id
           and profile.account_status = 'active'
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
          where lesson.id = any(job.lesson_ids)
            and lesson.status = 'published'
            and (
              lesson.site_id is not null
                and lower(btrim(profile.site_location)) = lower(btrim(site.name))
              or lesson.department_id is not null
                and lower(btrim(profile.department)) = lower(btrim(department_match.name))
              or lesson.site_id is null and lesson.department_id is null
            )
            and not exists (
              select 1
              from public.lessons_learned investigator_lesson
              join public.investigations investigation
                on investigation.id = investigator_lesson.investigation_id
               and investigation.organization_id = investigator_lesson.organization_id
              where investigator_lesson.id = any(job.lesson_ids)
                and profile.id in (
                  investigation.assigned_investigator_id,
                  investigation.investigation_lead_id,
                  investigation.claimed_by,
                  investigation.created_by
                )
            )
        ) recipient
        group by recipient.user_id
        on conflict (lesson_id, user_id, notification_type) do nothing;

        insert into public.lessons_learned_notifications(
          organization_id, lesson_id, user_id, notification_type, message
        )
        select
          job.organization_id,
          representative_lesson_id,
          investigator.user_id,
          'bulk_approved',
          count(*)::text || ' of your lessons were approved.'
        from (
          select distinct profile.id as user_id, lesson.id as lesson_id
          from public.lessons_learned lesson
          join public.investigations investigation
            on investigation.id = lesson.investigation_id
           and investigation.organization_id = lesson.organization_id
          join public.profiles profile
            on profile.id in (
              investigation.assigned_investigator_id,
              investigation.investigation_lead_id,
              investigation.claimed_by,
              investigation.created_by
            )
           and profile.organization_id = lesson.organization_id
          where lesson.id = any(job.lesson_ids)
            and lesson.status = 'published'
        ) investigator
        group by investigator.user_id
        on conflict (lesson_id, user_id, notification_type) do nothing;

        insert into sentinel_private.lessons_learned_email_outbox(
          organization_id, lesson_id, recipient_id, event_type, subject, message
        )
        select
          job.organization_id,
          representative_lesson_id,
          recipient.user_id,
          'bulk_' || recipient.kind,
          recipient.subject,
          recipient.message
        from (
          select
            notification.user_id,
            case
              when notification.notification_type = 'bulk_published' then 'published'
              else 'approved'
            end as kind,
            case
              when notification.notification_type = 'bulk_published'
                then 'New Lessons Learned published'
              else 'Your Lessons Learned were approved'
            end as subject,
            notification.message
          from public.lessons_learned_notifications notification
          left join public.notification_preferences preference
            on preference.user_id = notification.user_id
          where notification.lesson_id = representative_lesson_id
            and notification.organization_id = job.organization_id
            and notification.notification_type in ('bulk_published', 'bulk_approved')
            and coalesce(preference.email, true)
        ) recipient
        on conflict (lesson_id, recipient_id, event_type) do nothing;
      else
        insert into public.lessons_learned_notifications(
          organization_id, lesson_id, user_id, notification_type, message
        )
        select
          job.organization_id,
          representative_lesson_id,
          investigator.user_id,
          'bulk_rejected',
          count(*)::text || ' of your lessons were rejected: ' || job.reason
        from (
          select distinct profile.id as user_id, lesson.id as lesson_id
          from public.lessons_learned lesson
          join public.investigations investigation
            on investigation.id = lesson.investigation_id
           and investigation.organization_id = lesson.organization_id
          join public.profiles profile
            on profile.id in (
              investigation.assigned_investigator_id,
              investigation.investigation_lead_id,
              investigation.claimed_by,
              investigation.created_by
            )
           and profile.organization_id = lesson.organization_id
          where lesson.id = any(job.lesson_ids)
            and lesson.status = 'rejected'
        ) investigator
        group by investigator.user_id
        on conflict (lesson_id, user_id, notification_type) do nothing;
      end if;

      delete from sentinel_private.lessons_learned_bulk_notification_queue
      where id = job.id;
      processed := processed + 1;
    exception when others then
      update sentinel_private.lessons_learned_bulk_notification_queue
      set status = 'failed',
          locked_at = null,
          next_attempt_at = now() + interval '5 minutes',
          last_error = left(sqlerrm, 1000)
      where id = job.id;
    end;
  end loop;
  return processed;
end;
$$;

drop function if exists public.claim_lesson_notification_email();
create function public.claim_lesson_notification_email()
returns table (
  job_id uuid,
  lesson_id uuid,
  recipient_id uuid,
  lesson_title text,
  organization_name text,
  subject text,
  message text
)
language plpgsql
volatile
security definer
set search_path = public, pg_temp
as $$
begin
  return query
  update sentinel_private.lessons_learned_email_outbox job
  set status = 'sending',
      attempts = job.attempts + 1,
      locked_at = now()
  where job.id = (
    select pending.id
    from sentinel_private.lessons_learned_email_outbox pending
    join public.lessons_learned lesson
      on lesson.id = pending.lesson_id
     and lesson.organization_id = pending.organization_id
     and lesson.status = 'published'
    where pending.status = 'pending'
       or (
         pending.status = 'failed'
         and pending.attempts < 3
         and pending.next_attempt_at <= now()
       )
       or (
         pending.status = 'sending'
         and pending.locked_at < now() - interval '5 minutes'
         and pending.attempts < 3
       )
    order by pending.created_at
    for update skip locked
    limit 1
  )
  returning
    job.id,
    job.lesson_id,
    job.recipient_id,
    (
      select lesson.title
      from public.lessons_learned lesson
      where lesson.id = job.lesson_id
    ),
    (
      select organization.company_name
      from public.organizations organization
      where organization.id = job.organization_id
    ),
    job.subject,
    job.message;
end;
$$;

revoke all on function sentinel_private.resolve_pending_lesson_selection(uuid, uuid[], jsonb, uuid, integer)
  from public, anon, authenticated, service_role;
revoke all on function sentinel_private.process_lessons_learned_bulk_notification_queue()
  from public, anon, authenticated, service_role;
revoke all on function public.can_view_lesson_attachment(uuid) from public, anon, authenticated, service_role;
revoke all on function public.claim_lesson_notification_email() from public, anon, authenticated;
revoke all on function public.get_lesson_attachment_url_context(uuid) from public, anon;
revoke all on function public.get_lesson_detail(uuid) from public, anon;
revoke all on function public.get_bulk_pending_lesson_selection(uuid, uuid[], jsonb) from public, anon;
revoke all on function public.bulk_approve_lessons(uuid, uuid[], jsonb, uuid, boolean, boolean)
  from public, anon;
revoke all on function public.bulk_reject_lessons(uuid, text, uuid[], jsonb, uuid)
  from public, anon;
revoke all on function public.set_lesson_attachments_hidden(uuid, boolean) from public, anon;
revoke all on function public.approve_lesson(uuid, boolean) from public, anon;
revoke all on function public.reject_lesson(uuid, text) from public, anon;
revoke all on function public.list_pending_lessons(
  uuid, text, integer, integer, uuid, text, text, text, date, date
) from public, anon;

grant execute on function public.can_view_lesson_attachment(uuid) to authenticated;
grant execute on function public.claim_lesson_notification_email() to service_role;
grant execute on function public.get_lesson_attachment_url_context(uuid) to authenticated;
grant execute on function public.get_lesson_detail(uuid) to authenticated;
grant execute on function public.get_bulk_pending_lesson_selection(uuid, uuid[], jsonb)
  to authenticated;
grant execute on function public.bulk_approve_lessons(uuid, uuid[], jsonb, uuid, boolean, boolean)
  to authenticated;
grant execute on function public.bulk_reject_lessons(uuid, text, uuid[], jsonb, uuid)
  to authenticated;
grant execute on function public.set_lesson_attachments_hidden(uuid, boolean) to authenticated;
grant execute on function public.approve_lesson(uuid, boolean) to authenticated;
grant execute on function public.reject_lesson(uuid, text) to authenticated;
grant execute on function public.list_pending_lessons(
  uuid, text, integer, integer, uuid, text, text, text, date, date
) to authenticated;

create extension if not exists pg_cron with schema pg_catalog;
do $$
declare existing_job record;
begin
  for existing_job in
    select jobid from cron.job where jobname = 'lessons-learned-bulk-digest'
  loop
    perform cron.unschedule(existing_job.jobid);
  end loop;
  perform cron.schedule(
    'lessons-learned-bulk-digest',
    '* * * * *',
    'select sentinel_private.process_lessons_learned_bulk_notification_queue()'
  );
end;
$$;

notify pgrst, 'reload schema';
