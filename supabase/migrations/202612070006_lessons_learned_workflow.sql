create table public.lessons_learned_audit (
  id bigint generated always as identity primary key,
  organization_id uuid not null references public.organizations(id) on delete cascade,
  lesson_id uuid not null references public.lessons_learned(id) on delete cascade,
  actor_id uuid references auth.users(id) on delete set null,
  action text not null
    check (action in ('edited', 'approved', 'rejected', 'unpublished', 'attachment_removed')),
  from_status text,
  to_status text,
  details jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now()
);

create table public.lessons_learned_notifications (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id) on delete cascade,
  lesson_id uuid not null references public.lessons_learned(id) on delete cascade,
  user_id uuid not null,
  notification_type text not null
    check (notification_type in ('published', 'rejected', 'unpublished')),
  message text not null,
  read_at timestamptz,
  created_at timestamptz not null default now(),
  foreign key (user_id, organization_id)
    references public.profiles(id, organization_id)
    on delete cascade
);

create table sentinel_private.lessons_learned_notification_outbox (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id) on delete cascade,
  lesson_id uuid not null references public.lessons_learned(id) on delete cascade,
  event_type text not null
    check (event_type in ('published', 'rejected', 'unpublished')),
  event_key text not null unique,
  created_at timestamptz not null default now()
);

create index lessons_learned_audit_lesson_created_idx
  on public.lessons_learned_audit (lesson_id, created_at desc);
create index lessons_learned_notifications_user_read_created_idx
  on public.lessons_learned_notifications (user_id, read_at, created_at desc);
create index lessons_learned_notification_outbox_created_idx
  on sentinel_private.lessons_learned_notification_outbox (created_at, id);

alter table public.lessons_learned_audit enable row level security;
alter table public.lessons_learned_audit force row level security;
alter table public.lessons_learned_notifications enable row level security;
alter table public.lessons_learned_notifications force row level security;
alter table sentinel_private.lessons_learned_notification_outbox enable row level security;
alter table sentinel_private.lessons_learned_notification_outbox force row level security;

revoke all on public.lessons_learned_audit from public, anon, authenticated, service_role;
revoke all on public.lessons_learned_notifications from public, anon, authenticated, service_role;
revoke all on sentinel_private.lessons_learned_notification_outbox
  from public, anon, authenticated, service_role;
grant select on public.lessons_learned_audit to authenticated;
grant select, update on public.lessons_learned_notifications to authenticated;

create policy lessons_learned_audit_select_authorized
  on public.lessons_learned_audit for select to authenticated
  using (
    public.can_approve_lessons_learned(organization_id)
    or public.can_view_lesson_learned(lesson_id)
  );

create policy lessons_learned_notifications_select_self
  on public.lessons_learned_notifications for select to authenticated
  using (user_id = (select auth.uid()));
create policy lessons_learned_notifications_update_self
  on public.lessons_learned_notifications for update to authenticated
  using (user_id = (select auth.uid()))
  with check (user_id = (select auth.uid()));

create function public.list_pending_lessons(
  p_organization_id uuid,
  p_search text default null,
  p_page integer default 1,
  p_page_size integer default 20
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
  total_count bigint
)
language sql
stable
security definer
set search_path = pg_catalog, public
as $$
  with authorized as (
    select public.can_approve_lessons_learned(p_organization_id) as allowed
  ),
  filtered as (
    select
      lesson.id,
      lesson.title,
      lesson.category,
      lesson.severity,
      site.name as site_name,
      lesson.department_id,
      lesson.facility,
      lesson.incident_date,
      lesson.created_at
    from public.lessons_learned lesson
    left join public.sites site
      on site.id = lesson.site_id
     and site.organization_id = lesson.organization_id
    cross join authorized
    where authorized.allowed
      and lesson.organization_id = p_organization_id
      and lesson.status = 'pending_approval'
      and (
        nullif(btrim(coalesce(p_search, '')), '') is null
        or lesson.title ilike '%' || btrim(p_search) || '%'
      )
  )
  select
    filtered.id,
    filtered.title,
    filtered.category,
    filtered.severity,
    filtered.site_name,
    filtered.department_id,
    filtered.facility,
    filtered.incident_date,
    filtered.created_at,
    (
      select count(*)
      from public.lessons_learned_attachments attachment
      where attachment.lesson_id = filtered.id
    ) as attachment_count,
    count(*) over () as total_count
  from filtered
  order by filtered.created_at desc, filtered.id desc
  offset (greatest(coalesce(p_page, 1), 1) - 1)
    * least(greatest(coalesce(p_page_size, 20), 1), 100)
  limit least(greatest(coalesce(p_page_size, 20), 1), 100);
$$;

create function public.edit_lesson(
  p_lesson_id uuid,
  p_fields jsonb
)
returns public.lessons_learned
language plpgsql
security definer
set search_path = pg_catalog, public, pg_temp
as $$
declare
  current_lesson public.lessons_learned;
  updated_lesson public.lessons_learned;
  changed_fields jsonb;
begin
  if auth.uid() is null or jsonb_typeof(p_fields) is distinct from 'object' then
    raise exception 'A valid lesson edit is required' using errcode = '22023';
  end if;
  if exists (
    select 1
    from jsonb_object_keys(p_fields) supplied(key)
    where supplied.key <> all(array[
      'title', 'category', 'severity', 'site_id', 'department_id',
      'facility', 'incident_date', 'scope_summary', 'conclusions',
      'immediate_causes', 'recommendations', 'lessons_learned_text',
      'what_happened', 'what_went_wrong'
    ]::text[])
  ) then
    raise exception 'Unsupported lesson field' using errcode = '22023';
  end if;

  select lesson.* into current_lesson
  from public.lessons_learned lesson
  where lesson.id = p_lesson_id
  for update;
  if not found or not public.can_approve_lessons_learned(current_lesson.organization_id) then
    raise exception 'Lessons Learned approval permission is required' using errcode = '42501';
  end if;
  if p_fields ? 'title'
    and nullif(btrim(coalesce(p_fields->>'title', '')), '') is null then
    raise exception 'Lesson title is required' using errcode = '22023';
  end if;
  if p_fields ? 'site_id'
    and p_fields->>'site_id' is not null
    and not exists (
      select 1
      from public.sites site
      where site.id = (p_fields->>'site_id')::uuid
        and site.organization_id = current_lesson.organization_id
    ) then
    raise exception 'Selected site does not belong to the organization' using errcode = '22023';
  end if;

  update public.lessons_learned
  set
    title = case when p_fields ? 'title'
      then btrim(p_fields->>'title') else title end,
    category = case when p_fields ? 'category'
      then nullif(btrim(p_fields->>'category'), '') else category end,
    severity = case when p_fields ? 'severity'
      then nullif(btrim(p_fields->>'severity'), '') else severity end,
    site_id = case when p_fields ? 'site_id'
      then nullif(p_fields->>'site_id', '')::uuid else site_id end,
    department_id = case when p_fields ? 'department_id'
      then nullif(btrim(p_fields->>'department_id'), '') else department_id end,
    facility = case when p_fields ? 'facility'
      then nullif(btrim(p_fields->>'facility'), '') else facility end,
    incident_date = case when p_fields ? 'incident_date'
      then nullif(p_fields->>'incident_date', '')::timestamptz else incident_date end,
    scope_summary = case when p_fields ? 'scope_summary'
      then nullif(btrim(p_fields->>'scope_summary'), '') else scope_summary end,
    conclusions = case when p_fields ? 'conclusions'
      then nullif(btrim(p_fields->>'conclusions'), '') else conclusions end,
    immediate_causes = case when p_fields ? 'immediate_causes'
      then nullif(btrim(p_fields->>'immediate_causes'), '') else immediate_causes end,
    recommendations = case when p_fields ? 'recommendations'
      then nullif(btrim(p_fields->>'recommendations'), '') else recommendations end,
    lessons_learned_text = case when p_fields ? 'lessons_learned_text'
      then nullif(btrim(p_fields->>'lessons_learned_text'), '') else lessons_learned_text end,
    what_happened = case when p_fields ? 'what_happened'
      then nullif(btrim(p_fields->>'what_happened'), '') else what_happened end,
    what_went_wrong = case when p_fields ? 'what_went_wrong'
      then nullif(btrim(p_fields->>'what_went_wrong'), '') else what_went_wrong end
  where id = p_lesson_id
  returning * into updated_lesson;

  select coalesce(jsonb_agg(key order by key), '[]'::jsonb)
    into changed_fields
  from jsonb_object_keys(p_fields) key;

  insert into public.lessons_learned_audit(
    organization_id, lesson_id, actor_id, action, from_status, to_status, details
  ) values (
    updated_lesson.organization_id,
    updated_lesson.id,
    auth.uid(),
    'edited',
    updated_lesson.status,
    updated_lesson.status,
    jsonb_build_object('changed_fields', changed_fields)
  );
  insert into public.activity_logs(organization_id, user_id, activity, metadata)
  values (
    updated_lesson.organization_id,
    auth.uid(),
    'Lesson learned edited',
    jsonb_build_object(
      'lesson_id', updated_lesson.id,
      'changed_fields', changed_fields
    )
  );

  return updated_lesson;
end;
$$;

create function public.approve_lesson(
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
    updated_lesson.organization_id,
    updated_lesson.id,
    auth.uid(),
    'approved',
    current_lesson.status,
    updated_lesson.status,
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
    updated_lesson.organization_id,
    auth.uid(),
    'Lesson learned approved',
    jsonb_build_object(
      'lesson_id', updated_lesson.id,
      'event_code', 'lesson_published',
      'attachments_reviewed', true,
      'from_status', current_lesson.status
    )
  );
  insert into sentinel_private.lessons_learned_notification_outbox(
    organization_id, lesson_id, event_type, event_key
  ) values (
    updated_lesson.organization_id,
    updated_lesson.id,
    'published',
    'lesson_published:' || updated_lesson.id::text || ':' || gen_random_uuid()::text
  );

  return updated_lesson;
end;
$$;

create function public.reject_lesson(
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
  insert into public.activity_logs(organization_id, user_id, activity, metadata)
  values (
    updated_lesson.organization_id,
    auth.uid(),
    'Lesson learned rejected',
    jsonb_build_object(
      'lesson_id', updated_lesson.id,
      'event_code', 'lesson_rejected'
    )
  );

  return updated_lesson;
end;
$$;

create function public.unpublish_lesson(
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
    raise exception 'An unpublish reason is required' using errcode = '22023';
  end if;
  select lesson.* into current_lesson
  from public.lessons_learned lesson
  where lesson.id = p_lesson_id
  for update;
  if not found or not public.can_approve_lessons_learned(current_lesson.organization_id) then
    raise exception 'Lessons Learned approval permission is required' using errcode = '42501';
  end if;
  if current_lesson.status <> 'published' then
    raise exception 'Only a published lesson can be unpublished' using errcode = '22023';
  end if;

  update public.lessons_learned
  set status = 'unpublished',
      unpublished_reason = btrim(p_reason),
      unpublished_by = auth.uid(),
      published_at = null
  where id = p_lesson_id
  returning * into updated_lesson;

  insert into public.lessons_learned_audit(
    organization_id, lesson_id, actor_id, action, from_status, to_status, details
  ) values (
    updated_lesson.organization_id, updated_lesson.id, auth.uid(),
    'unpublished', current_lesson.status, updated_lesson.status,
    jsonb_build_object('reason', updated_lesson.unpublished_reason)
  );
  insert into public.activity_logs(organization_id, user_id, activity, metadata)
  values (
    updated_lesson.organization_id,
    auth.uid(),
    'Lesson learned unpublished',
    jsonb_build_object(
      'lesson_id', updated_lesson.id,
      'event_code', 'lesson_unpublished'
    )
  );

  return updated_lesson;
end;
$$;

create function public.remove_attachment_from_lesson(
  p_lesson_id uuid,
  p_attachment_id uuid
)
returns void
language plpgsql
security definer
set search_path = pg_catalog, public, pg_temp
as $$
declare
  target_lesson public.lessons_learned;
  attachment_deleted public.lessons_learned_attachments;
begin
  select lesson.* into target_lesson
  from public.lessons_learned lesson
  where lesson.id = p_lesson_id;
  if not found or not public.can_approve_lessons_learned(target_lesson.organization_id) then
    raise exception 'Lessons Learned approval permission is required' using errcode = '42501';
  end if;

  delete from public.lessons_learned_attachments
  where id = p_attachment_id
    and lesson_id = p_lesson_id
  returning * into attachment_deleted;
  if not found then
    raise exception 'Lesson attachment not found' using errcode = 'P0002';
  end if;

  insert into public.lessons_learned_audit(
    organization_id, lesson_id, actor_id, action, from_status, to_status, details
  ) values (
    target_lesson.organization_id,
    target_lesson.id,
    auth.uid(),
    'attachment_removed',
    target_lesson.status,
    target_lesson.status,
    jsonb_build_object(
      'attachment_id', attachment_deleted.id,
      'incident_evidence_id', attachment_deleted.incident_evidence_id
    )
  );
  insert into public.activity_logs(organization_id, user_id, activity, metadata)
  values (
    target_lesson.organization_id,
    auth.uid(),
    'Lesson learned attachment unlinked',
    jsonb_build_object(
      'lesson_id', target_lesson.id,
      'attachment_id', attachment_deleted.id
    )
  );
end;
$$;

create function public.mark_lesson_read(p_lesson_id uuid)
returns timestamptz
language plpgsql
security definer
set search_path = pg_catalog, public, pg_temp
as $$
declare read_at timestamptz;
begin
  if auth.uid() is null or not public.can_view_lesson_learned(p_lesson_id) then
    raise exception 'Lesson is unavailable' using errcode = '42501';
  end if;
  insert into public.lessons_learned_reads(lesson_id, user_id)
  values (p_lesson_id, auth.uid())
  on conflict (lesson_id, user_id) do nothing
  returning lessons_learned_reads.read_at into read_at;
  if read_at is null then
    select lesson_read.read_at into read_at
    from public.lessons_learned_reads lesson_read
    where lesson_read.lesson_id = p_lesson_id
      and lesson_read.user_id = auth.uid();
  end if;
  return read_at;
end;
$$;

create function public.get_lesson_counts()
returns jsonb
language sql
stable
security definer
set search_path = pg_catalog, public, pg_temp
as $$
  with actor as (
    select
      profile.organization_id,
      coalesce(user_state.last_visited_at, to_timestamp(0)) as last_visited_at,
      public.can_approve_lessons_learned(profile.organization_id) as can_approve
    from public.profiles profile
    left join public.lessons_learned_user_state user_state
      on user_state.user_id = profile.id
    where profile.id = (select auth.uid())
      and profile.account_status = 'active'
  )
  select jsonb_build_object(
    'newPublished', coalesce((
      select count(*)
      from public.lessons_learned lesson
      cross join actor
      where lesson.organization_id = actor.organization_id
        and lesson.status = 'published'
        and lesson.published_at > actor.last_visited_at
    ), 0),
    'pendingApproval', coalesce((
      select count(*)
      from public.lessons_learned lesson
      cross join actor
      where actor.can_approve
        and lesson.organization_id = actor.organization_id
        and lesson.status = 'pending_approval'
    ), 0)
  );
$$;

revoke all on function public.list_pending_lessons(uuid, text, integer, integer)
  from public, anon;
revoke all on function public.edit_lesson(uuid, jsonb)
  from public, anon;
revoke all on function public.approve_lesson(uuid, boolean)
  from public, anon;
revoke all on function public.reject_lesson(uuid, text)
  from public, anon;
revoke all on function public.unpublish_lesson(uuid, text)
  from public, anon;
revoke all on function public.remove_attachment_from_lesson(uuid, uuid)
  from public, anon;
revoke all on function public.mark_lesson_read(uuid)
  from public, anon;
revoke all on function public.get_lesson_counts()
  from public, anon;

grant execute on function public.list_pending_lessons(uuid, text, integer, integer)
  to authenticated;
grant execute on function public.edit_lesson(uuid, jsonb)
  to authenticated;
grant execute on function public.approve_lesson(uuid, boolean)
  to authenticated;
grant execute on function public.reject_lesson(uuid, text)
  to authenticated;
grant execute on function public.unpublish_lesson(uuid, text)
  to authenticated;
grant execute on function public.remove_attachment_from_lesson(uuid, uuid)
  to authenticated;
grant execute on function public.mark_lesson_read(uuid)
  to authenticated;
grant execute on function public.get_lesson_counts()
  to authenticated;

notify pgrst, 'reload schema';
