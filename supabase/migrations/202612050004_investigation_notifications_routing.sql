create table sentinel_private.investigation_email_outbox (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id) on delete cascade,
  recipient_id uuid not null,
  event_type text not null check (event_type in (
    'team_member_added', 'incident_team_assigned', 'incident_reporter_assigned', 'incident_reporter_closed'
  )),
  event_key text not null unique,
  incident_id uuid,
  severity text,
  incident_reference text,
  due_at timestamptz,
  status text not null default 'pending' check (status in ('pending', 'sending', 'sent', 'failed')),
  attempts integer not null default 0,
  locked_at timestamptz,
  next_attempt_at timestamptz not null default now(),
  last_error text,
  created_at timestamptz not null default now(),
  completed_at timestamptz,
  foreign key (recipient_id, organization_id)
    references public.profiles(id, organization_id) on delete cascade,
  foreign key (incident_id, organization_id)
    references public.incidents(id, organization_id) on delete cascade
);

alter table sentinel_private.investigation_email_outbox enable row level security;
alter table sentinel_private.investigation_email_outbox force row level security;
revoke all on sentinel_private.investigation_email_outbox from public, anon, authenticated, service_role;

create index investigation_email_outbox_dispatch_idx
  on sentinel_private.investigation_email_outbox (organization_id, status, next_attempt_at, created_at);

create function sentinel_private.enqueue_investigation_team_member_email()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog, public, sentinel_private
as $$
begin
  insert into sentinel_private.investigation_email_outbox(
    organization_id, recipient_id, event_type, event_key, severity
  ) values (
    new.organization_id, new.user_id, 'team_member_added',
    'team_member_added:' || new.id::text, new.severity_level
  )
  on conflict (event_key) do nothing;
  return new;
end;
$$;
revoke all on function sentinel_private.enqueue_investigation_team_member_email() from public, anon, authenticated, service_role;
create trigger investigation_team_member_email
  after insert on public.investigation_team_members
  for each row execute function sentinel_private.enqueue_investigation_team_member_email();

create function sentinel_private.enqueue_investigation_assignment_emails()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog, public, sentinel_private
as $$
declare
  incident_row public.incidents;
  reporter_id uuid;
begin
  select incident.* into incident_row
  from public.incidents incident
  where incident.id = new.incident_id
    and incident.organization_id = new.organization_id;

  insert into sentinel_private.investigation_email_outbox(
    organization_id, recipient_id, event_type, event_key,
    incident_id, severity, incident_reference, due_at
  )
  select new.organization_id, team.user_id, 'incident_team_assigned',
    'incident_team_assigned:' || new.id::text || ':' || team.user_id::text,
    new.incident_id, new.level, incident_row.reference_number, new.due_at
  from public.investigation_team_members team
  join public.profiles profile
    on profile.id = team.user_id
    and profile.organization_id = team.organization_id
    and profile.account_status = 'active'
  where team.organization_id = new.organization_id
    and team.severity_level = new.level
  on conflict (event_key) do nothing;

  reporter_id := case
    when incident_row.is_anonymous
      then sentinel_private.anonymous_notification_recipient(incident_row.id)
    else incident_row.reported_by
  end;
  if reporter_id is not null and new.no_team_assigned is false then
    insert into sentinel_private.investigation_email_outbox(
      organization_id, recipient_id, event_type, event_key,
      incident_id, severity, incident_reference, due_at
    ) values (
      new.organization_id, reporter_id, 'incident_reporter_assigned',
      'incident_reporter_assigned:' || new.id::text,
      new.incident_id, new.level, incident_row.reference_number, new.due_at
    )
    on conflict (event_key) do nothing;
  end if;
  return new;
end;
$$;
revoke all on function sentinel_private.enqueue_investigation_assignment_emails()
  from public, anon, authenticated, service_role;
create trigger investigation_assignment_emails
  after insert on public.investigations
  for each row execute function sentinel_private.enqueue_investigation_assignment_emails();

create function sentinel_private.enqueue_incident_closed_email()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog, public, sentinel_private
as $$
declare reporter_id uuid;
begin
  reporter_id := case
    when new.is_anonymous
      then sentinel_private.anonymous_notification_recipient(new.id)
    else new.reported_by
  end;
  if reporter_id is not null then
    insert into sentinel_private.investigation_email_outbox(
      organization_id, recipient_id, event_type, event_key,
      incident_id, severity, incident_reference
    ) values (
      new.organization_id, reporter_id, 'incident_reporter_closed',
      'incident_reporter_closed:' || new.id::text || ':' || txid_current()::text,
      new.id, new.severity, new.reference_number
    );
  end if;
  return new;
end;
$$;
revoke all on function sentinel_private.enqueue_incident_closed_email()
  from public, anon, authenticated, service_role;
create trigger incident_closed_email
  after update of status on public.incidents
  for each row
  when (new.status = 'closed' and old.status is distinct from new.status)
  execute function sentinel_private.enqueue_incident_closed_email();

create function public.claim_next_investigation_email()
returns table (
  job_id uuid,
  recipient_id uuid,
  event_type text,
  incident_reference text,
  severity text,
  due_at timestamptz,
  organization_name text
)
language plpgsql
volatile
security definer
set search_path = public, pg_temp
as $$
declare
  actor uuid := auth.uid();
  current_organization_id uuid;
begin
  select profile.organization_id into current_organization_id
  from public.profiles profile
  join public.memberships membership
    on membership.user_id = profile.id
    and membership.organization_id = profile.organization_id
  where profile.id = actor
    and profile.account_status = 'active';
  if current_organization_id is null then
    raise exception 'An active organization member is required' using errcode = '42501';
  end if;

  return query
  update sentinel_private.investigation_email_outbox job
  set status = 'sending',
    attempts = job.attempts + 1,
    locked_at = now()
  where job.id = (
    select pending.id
    from sentinel_private.investigation_email_outbox pending
    where pending.organization_id = current_organization_id
      and (
        pending.status = 'pending'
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
      )
    order by pending.created_at
    for update skip locked
    limit 1
  )
  returning job.id, job.recipient_id, job.event_type, job.incident_reference,
    job.severity, job.due_at,
    (select organization.company_name from public.organizations organization
     where organization.id = job.organization_id);
end;
$$;

create function public.complete_investigation_email(
  p_job_id uuid,
  p_succeeded boolean,
  p_error text default null
)
returns void
language plpgsql
volatile
security definer
set search_path = public, pg_temp
as $$
declare
  actor uuid := auth.uid();
  current_organization_id uuid;
begin
  select profile.organization_id into current_organization_id
  from public.profiles profile
  join public.memberships membership
    on membership.user_id = profile.id
    and membership.organization_id = profile.organization_id
  where profile.id = actor
    and profile.account_status = 'active';
  update sentinel_private.investigation_email_outbox
  set status = case
        when p_succeeded then 'sent'
        else 'failed'
      end,
      locked_at = null,
      next_attempt_at = case when p_succeeded then next_attempt_at else now() + interval '5 minutes' end,
      last_error = case when p_succeeded then null else left(coalesce(p_error, 'delivery_failed'), 500) end,
      completed_at = case when p_succeeded then now() else null end
  where id = p_job_id
    and organization_id = current_organization_id
    and status = 'sending';
end;
$$;

revoke all on function public.claim_next_investigation_email() from public, anon, service_role;
revoke all on function public.complete_investigation_email(uuid, boolean, text) from public, anon, service_role;
grant execute on function public.claim_next_investigation_email() to authenticated;
grant execute on function public.complete_investigation_email(uuid, boolean, text) to authenticated;

alter table public.investigation_timeline_events
  drop constraint investigation_timeline_events_event_type_check;
alter table public.investigation_timeline_events
  add constraint investigation_timeline_events_event_type_check
  check (event_type in (
    'created', 'assigned', 'started', 'finding_added', 'status_changed',
    'completed', 'verified', 'reopened', 'severity_changed'
  ));

create function sentinel_private.reroute_incident_severity()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog, public, sentinel_private
as $$
declare
  investigation_row public.investigations;
  deadline_hours integer;
  old_due_at timestamptz;
begin
  if old.status = 'draft' then return new; end if;
  if auth.uid() is not null and not public.has_org_permission(new.organization_id, 'manage_incidents') then
    raise exception 'You are not authorized to change incident severity' using errcode = '42501';
  end if;

  select investigation.* into investigation_row
  from public.investigations investigation
  where investigation.incident_id = new.id
    and investigation.organization_id = new.organization_id
  for update;
  if not found then return new; end if;

  old_due_at := investigation_row.due_at;
  select case lower(new.severity)
    when 'critical' then coalesce(deadlines.critical_hours, 24)
    when 'high' then coalesce(deadlines.high_hours, 72)
    when 'medium' then coalesce(deadlines.medium_hours, 168)
    when 'low' then coalesce(deadlines.low_hours, 336)
    else 72
  end
  into deadline_hours
  from (
    select max(critical_hours) critical_hours, max(high_hours) high_hours,
      max(medium_hours) medium_hours, max(low_hours) low_hours
    from public.investigation_deadlines
    where organization_id = new.organization_id
  ) deadlines;

  update public.investigations
  set level = new.severity,
      due_at = new.created_at + make_interval(hours => deadline_hours),
      claimed_by = case when status = 'completed' then claimed_by else null end,
      claimed_at = case when status = 'completed' then claimed_at else null end,
      no_team_assigned = not exists (
        select 1 from public.investigation_team_members team
        where team.organization_id = new.organization_id
          and team.severity_level = new.severity
      )
  where id = investigation_row.id;

  insert into public.investigation_timeline_events(
    organization_id, investigation_id, event_type, actor_id, details
  ) values (
    new.organization_id, investigation_row.id, 'severity_changed', auth.uid(),
    jsonb_build_object(
      'old_severity', old.severity,
      'new_severity', new.severity,
      'old_due_at', old_due_at,
      'new_due_at', new.created_at + make_interval(hours => deadline_hours)
    )
  );

  delete from public.investigation_notifications
  where investigation_id = investigation_row.id
    and notification_type = 'assigned'
    and user_id not in (
      select team.user_id
      from public.investigation_team_members team
      where team.organization_id = new.organization_id
        and team.severity_level = new.severity
    );
  insert into public.investigation_notifications(
    organization_id, user_id, investigation_id, incident_id,
    notification_type, severity, due_at
  )
  select new.organization_id, team.user_id, investigation_row.id, new.id,
    'assigned', new.severity, new.created_at + make_interval(hours => deadline_hours)
  from public.investigation_team_members team
  join public.profiles profile
    on profile.id = team.user_id
    and profile.organization_id = team.organization_id
    and profile.account_status = 'active'
  where team.organization_id = new.organization_id
    and team.severity_level = new.severity
  on conflict (investigation_id, user_id, notification_type) do update
  set severity = excluded.severity,
      due_at = excluded.due_at,
      created_at = now(),
      read_at = null;

  insert into sentinel_private.investigation_email_outbox(
    organization_id, recipient_id, event_type, event_key,
    incident_id, severity, incident_reference, due_at
  )
  select new.organization_id, team.user_id, 'incident_team_assigned',
    'incident_rerouted:' || investigation_row.id::text || ':' || new.severity || ':' || txid_current()::text || ':' || team.user_id::text,
    new.id, new.severity, new.reference_number,
    new.created_at + make_interval(hours => deadline_hours)
  from public.investigation_team_members team
  join public.profiles profile
    on profile.id = team.user_id
    and profile.organization_id = team.organization_id
    and profile.account_status = 'active'
  where team.organization_id = new.organization_id
    and team.severity_level = new.severity
  on conflict (event_key) do nothing;
  return new;
end;
$$;
revoke all on function sentinel_private.reroute_incident_severity()
  from public, anon, authenticated, service_role;
create trigger incident_severity_reroute
  after update of severity on public.incidents
  for each row
  when (new.severity is distinct from old.severity)
  execute function sentinel_private.reroute_incident_severity();

create function public.reset_reopened_investigation_claim()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  incident_created_at timestamptz;
  deadline_hours integer;
begin
  select incident.created_at into incident_created_at
  from public.incidents incident
  where incident.id = new.incident_id
    and incident.organization_id = new.organization_id;
  select case lower(new.level)
    when 'critical' then coalesce(max(deadlines.critical_hours), 24)
    when 'high' then coalesce(max(deadlines.high_hours), 72)
    when 'medium' then coalesce(max(deadlines.medium_hours), 168)
    when 'low' then coalesce(max(deadlines.low_hours), 336)
    else 72
  end
  into deadline_hours
  from public.investigation_deadlines deadlines
  where deadlines.organization_id = new.organization_id;
  new.claimed_by := null;
  new.claimed_at := null;
  new.due_at := incident_created_at + make_interval(hours => deadline_hours);
  return new;
end;
$$;
revoke all on function public.reset_reopened_investigation_claim()
  from public, anon, authenticated, service_role;
create trigger investigations_reset_reopened_claim
  before update of status on public.investigations
  for each row
  when (old.status = 'completed' and new.status = 'assigned')
  execute function public.reset_reopened_investigation_claim();

drop function if exists public.get_investigation_team_dashboard(text, integer, text);
create function public.get_investigation_team_dashboard(
  p_severity_level text,
  p_page integer default 1,
  p_view text default 'new'
)
returns jsonb
language plpgsql
stable
security definer
set search_path = public, pg_temp
as $$
declare
  actor uuid := auth.uid();
  current_organization_id uuid;
  page_number integer := greatest(coalesce(p_page, 1), 1);
  page_size integer := 20;
  selected_view text := lower(coalesce(p_view, 'new'));
begin
  if selected_view not in ('new', 'in_progress', 'completed') then
    raise exception 'Invalid investigation dashboard view' using errcode = '22023';
  end if;
  select team.organization_id into current_organization_id
  from public.investigation_team_members team
  join public.memberships membership
    on membership.user_id = team.user_id
    and membership.organization_id = team.organization_id
  join public.profiles member
    on member.id = team.user_id
    and member.organization_id = team.organization_id
    and member.account_status = 'active'
  where team.user_id = actor
    and lower(team.severity_level) = lower(btrim(coalesce(p_severity_level, '')))
  limit 1;
  if current_organization_id is null then
    raise exception 'Not authorized to view this investigation team' using errcode = '42501';
  end if;
  return (
    with deadlines as (
      select
        coalesce(max(critical_hours), 24) as critical_hours,
        coalesce(max(high_hours), 72) as high_hours,
        coalesce(max(medium_hours), 168) as medium_hours,
        coalesce(max(low_hours), 336) as low_hours
      from public.investigation_deadlines
      where organization_id = current_organization_id
    ),
    team_incidents as (
      select incident.*,
        investigation.id as investigation_id,
        investigation.status as investigation_status,
        investigation.claimed_by,
        investigation.claimed_at,
        owner.full_name as claimed_by_name,
        site.name as site_name,
        facility.name as facility_name,
        incident.created_at + make_interval(hours =>
          case lower(btrim(p_severity_level))
            when 'critical' then deadlines.critical_hours
            when 'high' then deadlines.high_hours
            when 'medium' then deadlines.medium_hours
            when 'low' then deadlines.low_hours
            else 72
          end
        ) as calculated_due_at,
        case
          when investigation.status = 'completed' then 'completed'
          when investigation.claimed_by is null
            and investigation.status in ('not_started', 'assigned') then 'new'
          else 'in_progress'
        end as dashboard_view
      from public.investigations investigation
      join public.incidents incident
        on incident.id = investigation.incident_id
        and incident.organization_id = investigation.organization_id
      left join public.profiles owner
        on owner.id = investigation.claimed_by
        and owner.organization_id = investigation.organization_id
      left join public.sites site
        on site.id = incident.site_id
        and site.organization_id = incident.organization_id
      left join public.facilities facility
        on facility.id = incident.facility_id
        and facility.organization_id = incident.organization_id
      cross join deadlines
      where investigation.organization_id = current_organization_id
        and lower(investigation.level) = lower(btrim(p_severity_level))
        and incident.status <> 'draft'
    ),
    selected as (
      select * from team_incidents where dashboard_view = selected_view
    )
    select jsonb_build_object(
      'severityLevel', p_severity_level,
      'view', selected_view,
      'page', page_number,
      'pageSize', page_size,
      'total', (select count(*) from selected),
      'viewCounts', jsonb_build_object(
        'new', (select count(*) from team_incidents where dashboard_view = 'new'),
        'inProgress', (select count(*) from team_incidents where dashboard_view = 'in_progress'),
        'completed', (select count(*) from team_incidents where dashboard_view = 'completed')
      ),
      'incidents', coalesce((
        select jsonb_agg(jsonb_build_object(
          'id', incident.id,
          'investigationId', incident.investigation_id,
          'referenceNumber', incident.reference_number,
          'title', case when incident.is_anonymous then 'Anonymous incident' else incident.title end,
          'incidentStatus', incident.status,
          'investigationStatus', incident.investigation_status,
          'category', incident.incident_category,
          'severity', incident.severity,
          'potentialSeverity', incident.potential_severity,
          'siteName', incident.site_name,
          'department', incident.department,
          'facilityName', incident.facility_name,
          'location', incident.location,
          'occurredAt', incident.occurred_at,
          'createdAt', incident.created_at,
          'dueAt', incident.calculated_due_at,
          'isOverdue', incident.investigation_status <> 'completed' and incident.calculated_due_at < now(),
          'claimedBy', incident.claimed_by,
          'claimedByName', incident.claimed_by_name,
          'claimedAt', incident.claimed_at,
          'claimedByCurrentUser', incident.claimed_by = actor
        ) order by incident.created_at desc, incident.id desc)
        from (
          select selected.* from selected
          order by created_at desc, id desc
          offset (page_number - 1) * page_size
          limit page_size
        ) incident
      ), '[]'::jsonb),
      'members', coalesce((
        select jsonb_agg(jsonb_build_object(
          'userId', profile.id,
          'fullName', profile.full_name,
          'accountStatus', profile.account_status
        ) order by profile.full_name)
        from public.investigation_team_members team
        join public.profiles profile
          on profile.id = team.user_id
          and profile.organization_id = team.organization_id
        where team.organization_id = current_organization_id
          and lower(team.severity_level) = lower(p_severity_level)
      ), '[]'::jsonb)
    )
  );
end;
$$;

revoke all on function public.get_investigation_team_dashboard(text, integer, text) from public, anon;
grant execute on function public.get_investigation_team_dashboard(text, integer, text) to authenticated;

notify pgrst, 'reload schema';
