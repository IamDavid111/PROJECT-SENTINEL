create index if not exists investigation_team_members_severity_lookup_idx
  on public.investigation_team_members (
    organization_id,
    user_id,
    lower(btrim(severity_level))
  );

create index if not exists investigations_organization_level_status_idx
  on public.investigations (
    organization_id,
    lower(btrim(level)),
    status
  );

create index if not exists incidents_organization_status_severity_idx
  on public.incidents (
    organization_id,
    status,
    lower(btrim(severity)),
    created_at desc
  )
  where status <> 'draft';

create index if not exists incidents_organization_status_potential_severity_idx
  on public.incidents (
    organization_id,
    status,
    lower(btrim(potential_severity)),
    created_at desc
  )
  where status <> 'draft' and potential_severity is not null;

create or replace function public.list_my_investigation_teams()
returns table (severity_level text)
language sql
stable
security definer
set search_path = public, pg_temp
as $$
  with configured_severities as (
    select
      settings.organization_id,
      case
        when jsonb_typeof(item.value) = 'string' then item.value #>> '{}'
        else item.value ->> 'name'
      end as severity_name,
      case
        when jsonb_typeof(item.value) = 'string' then true
        else coalesce((item.value ->> 'active')::boolean, true)
          and not coalesce((item.value ->> 'deleted')::boolean, false)
      end as is_active
    from public.company_settings settings
    cross join lateral jsonb_array_elements(
      case
        when jsonb_typeof(settings.severity_levels) = 'array' then settings.severity_levels
        when jsonb_typeof(settings.severity_levels -> 'items') = 'array' then settings.severity_levels -> 'items'
        when jsonb_typeof(settings.severity_levels -> 'levels') = 'array' then settings.severity_levels -> 'levels'
        when jsonb_typeof(settings.severity_levels -> 'severity_levels') = 'array' then settings.severity_levels -> 'severity_levels'
        else '[]'::jsonb
      end
    ) item
  )
  select distinct severity.severity_name
  from configured_severities severity
  join public.investigation_team_members team
    on team.organization_id = severity.organization_id
    and lower(btrim(team.severity_level)) = lower(btrim(severity.severity_name))
  join public.profiles member
    on member.id = team.user_id
    and member.organization_id = team.organization_id
    and member.account_status = 'active'
  join public.memberships membership
    on membership.user_id = member.id
    and membership.organization_id = member.organization_id
  where severity.is_active
    and severity.severity_name is not null
    and btrim(severity.severity_name) <> ''
    and team.user_id = (select auth.uid())
  order by severity.severity_name;
$$;

create or replace function sentinel_private.create_investigation_for_submitted_incident()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog, public, sentinel_private
as $$
declare
  investigation_level text := coalesce(
    nullif(btrim(new.severity), ''),
    nullif(btrim(new.potential_severity), '')
  );
  configured_level text;
  deadline_hours integer;
  team_count integer;
  created_investigation_id uuid;
begin
  select case
    when jsonb_typeof(item.value) = 'string' then item.value #>> '{}'
    else item.value ->> 'name'
  end
  into configured_level
  from public.company_settings settings
  cross join lateral jsonb_array_elements(
    case
      when jsonb_typeof(settings.severity_levels) = 'array' then settings.severity_levels
      when jsonb_typeof(settings.severity_levels -> 'items') = 'array' then settings.severity_levels -> 'items'
      when jsonb_typeof(settings.severity_levels -> 'levels') = 'array' then settings.severity_levels -> 'levels'
      when jsonb_typeof(settings.severity_levels -> 'severity_levels') = 'array' then settings.severity_levels -> 'severity_levels'
      else '[]'::jsonb
    end
  ) item
  where settings.organization_id = new.organization_id
    and lower(btrim(case
      when jsonb_typeof(item.value) = 'string' then item.value #>> '{}'
      else item.value ->> 'name'
    end)) = lower(btrim(investigation_level))
    and (
      jsonb_typeof(item.value) = 'string'
      or (
        coalesce((item.value ->> 'active')::boolean, true)
        and not coalesce((item.value ->> 'deleted')::boolean, false)
      )
    )
  limit 1;

  investigation_level := coalesce(configured_level, investigation_level);

  select case lower(investigation_level)
    when 'critical' then d.critical_hours
    when 'high' then d.high_hours
    when 'medium' then d.medium_hours
    when 'low' then d.low_hours
    else null
  end
  into deadline_hours
  from public.investigation_deadlines d
  where d.organization_id = new.organization_id;

  deadline_hours := coalesce(deadline_hours, case lower(investigation_level)
    when 'critical' then 24
    when 'high' then 72
    when 'medium' then 168
    when 'low' then 336
    else 72
  end);

  select count(*)::integer into team_count
  from public.investigation_team_members team
  join public.profiles member
    on member.id = team.user_id
    and member.organization_id = team.organization_id
    and member.account_status = 'active'
  join public.memberships membership
    on membership.user_id = member.id
    and membership.organization_id = member.organization_id
  where team.organization_id = new.organization_id
    and lower(btrim(team.severity_level)) = lower(btrim(investigation_level));

  insert into public.investigations (
    organization_id,
    incident_id,
    level,
    due_at,
    no_team_assigned,
    created_by
  )
  values (
    new.organization_id,
    new.id,
    investigation_level,
    coalesce(new.created_at, now()) + make_interval(hours => deadline_hours),
    team_count = 0,
    case when new.is_anonymous then null else coalesce(new.created_by, new.reported_by) end
  )
  on conflict (organization_id, incident_id) do nothing
  returning id into created_investigation_id;

  if created_investigation_id is null then
    return new;
  end if;

  insert into public.investigation_timeline_events (
    organization_id, investigation_id, event_type, actor_id, details
  )
  values (
    new.organization_id,
    created_investigation_id,
    'created',
    case when new.is_anonymous then null else coalesce(new.created_by, new.reported_by) end,
    jsonb_build_object(
      'severity', investigation_level,
      'due_at', coalesce(new.created_at, now()) + make_interval(hours => deadline_hours),
      'no_team_assigned', team_count = 0
    )
  );

  insert into public.investigation_notifications (
    organization_id, user_id, investigation_id, incident_id,
    notification_type, severity, due_at
  )
  select
    new.organization_id,
    team.user_id,
    created_investigation_id,
    new.id,
    'assigned',
    investigation_level,
    coalesce(new.created_at, now()) + make_interval(hours => deadline_hours)
  from public.investigation_team_members team
  join public.profiles member
    on member.id = team.user_id
    and member.organization_id = team.organization_id
    and member.account_status = 'active'
  join public.memberships membership
    on membership.user_id = member.id
    and membership.organization_id = member.organization_id
  where team.organization_id = new.organization_id
    and lower(btrim(team.severity_level)) = lower(btrim(investigation_level))
  on conflict (investigation_id, user_id, notification_type) do nothing;

  return new;
end;
$$;

insert into public.investigations (
  organization_id,
  incident_id,
  status,
  level,
  due_at,
  no_team_assigned,
  created_by,
  completed_at,
  closed_at
)
select
  incident.organization_id,
  incident.id,
  case
    when incident.status = 'closed' then 'completed'::public.investigation_status
    else 'not_started'::public.investigation_status
  end,
  coalesce(
    nullif(btrim(incident.severity), ''),
    nullif(btrim(incident.potential_severity), '')
  ),
  incident.created_at + make_interval(hours =>
    case lower(coalesce(
      nullif(btrim(incident.severity), ''),
      nullif(btrim(incident.potential_severity), '')
    ))
      when 'critical' then coalesce(deadlines.critical_hours, 24)
      when 'high' then coalesce(deadlines.high_hours, 72)
      when 'medium' then coalesce(deadlines.medium_hours, 168)
      when 'low' then coalesce(deadlines.low_hours, 336)
      else 72
    end
  ),
  not exists (
    select 1
    from public.investigation_team_members team
    join public.profiles member
      on member.id = team.user_id
      and member.organization_id = team.organization_id
      and member.account_status = 'active'
    join public.memberships membership
      on membership.user_id = member.id
      and membership.organization_id = member.organization_id
    where team.organization_id = incident.organization_id
      and lower(btrim(team.severity_level)) = lower(btrim(
        coalesce(
          nullif(btrim(incident.severity), ''),
          nullif(btrim(incident.potential_severity), '')
        )
      ))
  ),
  case when incident.is_anonymous then null
    else coalesce(incident.created_by, incident.reported_by) end,
  case when incident.status = 'closed' then coalesce(incident.updated_at, now()) end,
  case when incident.status = 'closed' then coalesce(incident.updated_at, now()) end
from public.incidents incident
left join public.investigation_deadlines deadlines
  on deadlines.organization_id = incident.organization_id
left join public.investigations existing
  on existing.organization_id = incident.organization_id
  and existing.incident_id = incident.id
where incident.status <> 'draft'
  and existing.id is null
on conflict (organization_id, incident_id) do nothing;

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
  canonical_severity text;
  page_number integer := greatest(coalesce(p_page, 1), 1);
  page_size integer := 20;
  selected_view text := lower(coalesce(p_view, 'new'));
begin
  if selected_view not in ('new', 'in_progress', 'completed') then
    raise exception 'Invalid investigation dashboard view' using errcode = '22023';
  end if;

  select team.organization_id, team.severity_level
  into current_organization_id, canonical_severity
  from public.investigation_team_members team
  join public.memberships membership
    on membership.user_id = team.user_id
    and membership.organization_id = team.organization_id
  join public.profiles member
    on member.id = team.user_id
    and member.organization_id = team.organization_id
    and member.account_status = 'active'
  where team.user_id = actor
    and lower(btrim(team.severity_level)) =
      lower(btrim(coalesce(p_severity_level, '')))
  order by team.added_at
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
      select
        incident.*,
        investigation.id as investigation_id,
        investigation.status as investigation_status,
        investigation.claimed_by,
        investigation.claimed_at,
        owner.full_name as claimed_by_name,
        site.name as site_name,
        facility.name as facility_name,
        incident.created_at + make_interval(hours =>
          case lower(btrim(canonical_severity))
            when 'critical' then deadlines.critical_hours
            when 'high' then deadlines.high_hours
            when 'medium' then deadlines.medium_hours
            when 'low' then deadlines.low_hours
            else 72
          end
        ) as calculated_due_at,
        case
          when incident.status = 'closed'
            or investigation.status = 'completed' then 'completed'
          when investigation.claimed_by is null
            and investigation.status in ('not_started', 'assigned') then 'new'
          else 'in_progress'
        end as dashboard_view
      from public.incidents incident
      left join public.investigations investigation
        on investigation.incident_id = incident.id
        and investigation.organization_id = incident.organization_id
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
      where incident.organization_id = current_organization_id
        and lower(btrim(coalesce(
          nullif(btrim(incident.severity), ''),
          nullif(btrim(incident.potential_severity), '')
        ))) =
          lower(btrim(canonical_severity))
        and incident.status <> 'draft'
    ),
    selected as (
      select *
      from team_incidents
      where dashboard_view = selected_view
    )
    select jsonb_build_object(
      'severityLevel', canonical_severity,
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
          'investigationStatus', coalesce(
            incident.investigation_status::text,
            case
              when incident.status = 'closed' then 'completed'
              else 'not_started'
            end
          ),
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
          'isOverdue', incident.status <> 'closed'
            and coalesce(incident.investigation_status::text, 'not_started') <> 'completed'
            and incident.calculated_due_at < now(),
          'claimedBy', incident.claimed_by,
          'claimedByName', incident.claimed_by_name,
          'claimedAt', incident.claimed_at,
          'claimedByCurrentUser', incident.claimed_by = actor
        ) order by incident.created_at desc, incident.id desc)
        from (
          select selected.*
          from selected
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
          and lower(btrim(team.severity_level)) = lower(btrim(canonical_severity))
      ), '[]'::jsonb)
    )
  );
end;
$$;

revoke all on function public.list_my_investigation_teams() from public, anon;
revoke all on function public.get_investigation_team_dashboard(text, integer, text)
  from public, anon;
grant execute on function public.list_my_investigation_teams() to authenticated;
grant execute on function public.get_investigation_team_dashboard(text, integer, text)
  to authenticated;

revoke all on function sentinel_private.create_investigation_for_submitted_incident()
  from public, anon, authenticated, service_role;

notify pgrst, 'reload schema';
