alter table public.investigations
  add column if not exists claimed_by uuid,
  add column if not exists claimed_at timestamptz;
do $$
begin
  if not exists (
    select 1 from pg_constraint where conname = 'investigations_claimed_by_same_organization'
  ) then
    alter table public.investigations
      add constraint investigations_claimed_by_same_organization
      foreign key (claimed_by, organization_id)
      references public.profiles(id, organization_id)
      on delete restrict;
  end if;
  if not exists (
    select 1 from pg_constraint where conname = 'investigations_claim_metadata'
  ) then
    alter table public.investigations
      add constraint investigations_claim_metadata
      check ((claimed_by is null and claimed_at is null) or (claimed_by is not null and claimed_at is not null));
  end if;
end;
$$;

create index if not exists investigations_organization_claimed_by_idx
  on public.investigations (organization_id, claimed_by)
  where claimed_by is not null;

drop function if exists public.get_investigation_team_dashboard(text, integer);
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

  select team.organization_id
  into current_organization_id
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
          when investigation.status = 'not_started' and investigation.claimed_by is null then 'new'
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
      select *
      from team_incidents
      where dashboard_view = selected_view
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
          and lower(team.severity_level) = lower(p_severity_level)
      ), '[]'::jsonb)
    )
  );
end;
$$;

create or replace function public.claim_investigation_team_incident(p_investigation_id uuid)
returns void
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  actor uuid := auth.uid();
  claimed_id uuid;
begin
  update public.investigations investigation
  set claimed_by = actor,
    claimed_at = now()
  where investigation.id = p_investigation_id
    and investigation.claimed_by is null
    and investigation.status <> 'completed'
    and exists (
      select 1
      from public.investigation_team_members team
      join public.memberships membership
        on membership.user_id = team.user_id
        and membership.organization_id = team.organization_id
      join public.profiles member
        on member.id = team.user_id
        and member.organization_id = team.organization_id
        and member.account_status = 'active'
      where team.user_id = actor
        and team.organization_id = investigation.organization_id
        and lower(team.severity_level) = lower(investigation.level)
    )
  returning investigation.id into claimed_id;

  if claimed_id is null then
    raise exception 'This incident has already been claimed or is unavailable to your team' using errcode = '42501';
  end if;
end;
$$;

revoke all on function public.get_investigation_team_dashboard(text, integer, text) from public, anon;
revoke all on function public.claim_investigation_team_incident(uuid) from public, anon;
grant execute on function public.get_investigation_team_dashboard(text, integer, text) to authenticated;
grant execute on function public.claim_investigation_team_incident(uuid) to authenticated;

notify pgrst, 'reload schema';
