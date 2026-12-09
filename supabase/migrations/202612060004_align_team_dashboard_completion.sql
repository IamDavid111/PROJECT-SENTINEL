create or replace function public.get_investigation_team_dashboard(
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
            and investigation.status = 'completed' then 'completed'
          when investigation.claimed_by is null
            and investigation.status in ('not_started', 'assigned') then 'new'
          else 'in_progress'
        end as dashboard_view
      from public.incidents incident
      join public.investigations investigation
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
        ))) = lower(btrim(canonical_severity))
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
          'title', case when incident.is_anonymous
            then 'Anonymous incident' else incident.title end,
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
          'isOverdue', incident.status <> 'closed'
            and incident.investigation_status <> 'completed'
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
          and lower(btrim(team.severity_level)) =
            lower(btrim(canonical_severity))
      ), '[]'::jsonb)
    )
  );
end;
$$;

revoke all on function public.get_investigation_team_dashboard(
  text, integer, text
) from public, anon;
grant execute on function public.get_investigation_team_dashboard(
  text, integer, text
) to authenticated;

notify pgrst, 'reload schema';
