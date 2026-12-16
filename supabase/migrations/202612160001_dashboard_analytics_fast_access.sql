-- Dashboard analytics previously ran as the signed-in user, so row-level security checked
-- every incident (and its investigation) through per-row SECURITY DEFINER helper functions.
-- For organizations with ~1,000 incidents the aggregate took ~7.3 seconds and regularly hit
-- the authenticated statement_timeout (8s).
--
-- This version runs as the function owner, resolves the caller's permissions once, applies
-- the same incident/investigation visibility rules set-based, and inlines the lightweight
-- severity/status expressions. Response shape and access semantics are unchanged.
create or replace function public.get_dashboard_incident_analytics(
  p_organization_id uuid,
  p_since timestamptz default null,
  p_site_id uuid default null,
  p_department text default null,
  p_severity text default null,
  p_incident_categories text[] default null,
  p_shift text default null,
  p_date_basis text default 'occurred'
) returns jsonb language sql stable security definer set search_path to 'public', 'pg_temp' as $function$
  with caller_base as materialized (
    select
      profile.organization_id,
      (public.has_org_permission(profile.organization_id, 'view_all_incidents')
        or public.can_close_incidents(profile.organization_id)) as view_all,
      public.has_org_permission(profile.organization_id, 'view_own_reports') as view_own,
      (public.is_investigation_administrator(profile.organization_id)
        or public.can_close_incidents(profile.organization_id)) as investigation_admin,
      coalesce((
        select array_agg(team.severity_level::text)
        from public.investigation_team_members team
        where team.organization_id = profile.organization_id
          and team.user_id = profile.id
      ), array[]::text[]) as investigation_levels
    from public.profiles profile
    join public.memberships membership
      on membership.user_id = profile.id
     and membership.organization_id = profile.organization_id
    where profile.id = (select auth.uid())
      and profile.account_status = 'active'
      and profile.organization_id = p_organization_id
      and public.safety_policy_access_allowed(p_organization_id)
  ),
  caller as materialized (
    select
      caller_base.*,
      case when caller_base.view_own and not caller_base.view_all then coalesce((
        select array_agg(anonymous.incident_id)
        from sentinel_private.my_anonymous_incident_ids() as anonymous(incident_id)
      ), array[]::uuid[]) else array[]::uuid[] end as anonymous_ids
    from caller_base
  ),
  scoped as (
    select
      incident.id, incident.organization_id, incident.created_by, incident.reported_by,
      incident.report_type, incident.status, incident.occurred_at, incident.reported_at,
      incident.created_at, incident.updated_at, incident.site_id, incident.department,
      incident.shift, incident.incident_category, incident.severity, incident.potential_severity,
      incident.is_anonymous, incident.reference_number, incident.title, incident.location,
      regexp_replace(lower(btrim(coalesce(incident.severity, ''))), '[^a-z0-9]', '', 'g') as actual_label,
      regexp_replace(lower(btrim(coalesce(incident.potential_severity, ''))), '[^a-z0-9]', '', 'g') as potential_label
    from public.incidents incident
    join caller on true
    where incident.organization_id = p_organization_id
      and incident.status <> 'draft'
      and not (
        incident.organization_id <> '25ad3a5c-514b-4097-96a6-a712c715d92b'::uuid
        and incident.client_submission_id ~ '^(MOCK-.+-INCIDENTS-[0-9]{8})-[0-9]{4}$'
        and incident.digital_signature = ('MOCK:' || regexp_replace(incident.client_submission_id, '-[0-9]{4}$', ''))
      )
      and (caller.view_all or (caller.view_own and (
        incident.created_by = (select auth.uid())
        or incident.reported_by = (select auth.uid())
        or incident.id = any(caller.anonymous_ids)
      )))
      and (p_since is null or (case when p_date_basis = 'reported' then incident.reported_at else incident.occurred_at end) >= p_since)
      and (p_site_id is null or incident.site_id = p_site_id)
      and (p_department is null or incident.department = p_department)
      and (p_incident_categories is null or incident.incident_category = any(p_incident_categories))
      and (p_shift is null or incident.shift = p_shift)
  ),
  graded as (
    select
      ranked.*,
      greatest(actual_rank, potential_rank) as risk_rank
    from (
      select
        scoped.*,
        case when actual_label like '%critical%' then 4 when actual_label like '%high%' then 3 when actual_label like '%medium%' then 2 when actual_label in ('low', 'lowrisk', 'lowseverity') then 1 else 0 end as actual_rank,
        case when potential_label like '%critical%' then 4 when potential_label like '%high%' then 3 when potential_label like '%medium%' then 2 when potential_label in ('low', 'lowrisk', 'lowseverity') then 1 else 0 end as potential_rank
      from scoped
    ) ranked
  ),
  filtered as (
    select
      graded.id, graded.organization_id, graded.created_by, graded.reported_by,
      graded.report_type, graded.status, graded.occurred_at, graded.reported_at,
      graded.created_at, graded.updated_at, graded.site_id, graded.department,
      graded.shift, graded.incident_category, graded.severity, graded.potential_severity,
      graded.is_anonymous, graded.reference_number, graded.title, graded.location,
      case graded.risk_rank when 4 then 'Critical' when 3 then 'High' when 2 then 'Medium' when 1 then 'Low' end as effective_severity,
      (graded.status not in ('draft', 'closed')) as is_open,
      (graded.status = 'closed') as is_closed,
      (graded.status <> 'closed' and exists (
        select 1 from public.investigations investigation
        where investigation.organization_id = graded.organization_id
          and investigation.incident_id = graded.id
          and investigation.status = 'completed'
          and (caller.investigation_admin
            or investigation.assigned_investigator_id = (select auth.uid())
            or investigation.level::text = any(caller.investigation_levels))
      )) as is_resolved,
      (graded.risk_rank >= 3) as is_high_risk,
      site.name as site_name
    from graded
    join caller on true
    left join public.sites site
      on site.id = graded.site_id
     and site.organization_id = graded.organization_id
    where p_severity is null
      or (case graded.risk_rank when 4 then 'Critical' when 3 then 'High' when 2 then 'Medium' when 1 then 'Low' end) = public.normalize_incident_severity_value(p_severity)
  ),
  metrics as (
    select
      count(*) as total,
      count(*) filter (where is_open) as open,
      count(*) filter (where is_resolved) as resolved,
      count(*) filter (where is_closed) as closed,
      count(*) filter (where is_high_risk) as high_risk,
      count(*) filter (where is_open and is_high_risk) as open_high_risk,
      count(*) filter (where is_resolved and is_high_risk) as resolved_high_risk,
      count(*) filter (where is_closed and is_high_risk) as closed_high_risk,
      count(*) filter (where report_type = 'near_miss') as near_misses
    from filtered
  )
  select jsonb_build_object(
    'counts', (select jsonb_build_object(
      'total', total, 'open', open, 'resolved', resolved, 'closed', closed,
      'highRisk', high_risk, 'openHighRisk', open_high_risk,
      'resolvedHighRisk', resolved_high_risk, 'closedHighRisk', closed_high_risk,
      'nearMisses', near_misses
    ) from metrics),
    'recent', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', id, 'reference_number', reference_number,
        'title', case when is_anonymous then 'Anonymous incident' else title end,
        'report_type', report_type, 'status', status, 'occurred_at', occurred_at,
        'location', location, 'severity', effective_severity
      ) order by created_at desc, id desc)
      from (select * from filtered order by created_at desc, id desc limit 5) recent
    ), '[]'::jsonb),
    'trend', coalesce((
      select jsonb_agg(jsonb_build_object(
        'year', extract(year from trend_date)::int,
        'month', extract(month from trend_date)::int,
        'incidents', incidents, 'nearMisses', near_misses
      ) order by extract(year from trend_date), extract(month from trend_date))
      from (
        select date_trunc('month', case when p_date_basis = 'reported' then reported_at else occurred_at end) trend_date,
          count(*) filter (where report_type <> 'near_miss') incidents,
          count(*) filter (where report_type = 'near_miss') near_misses
        from filtered
        where (case when p_date_basis = 'reported' then reported_at else occurred_at end) is not null
        group by 1
      ) trend
    ), '[]'::jsonb),
    'severities', coalesce((
      select jsonb_agg(jsonb_build_object('name', effective_severity, 'value', value))
      from (select effective_severity, count(*) value from filtered where effective_severity is not null group by effective_severity) severity
    ), '[]'::jsonb),
    'types', coalesce((
      select jsonb_agg(jsonb_build_object('name', incident_category, 'value', value))
      from (select incident_category, count(*) value from filtered where incident_category is not null group by incident_category) category
    ), '[]'::jsonb),
    'departments', coalesce((
      select jsonb_agg(jsonb_build_object('name', department, 'value', value))
      from (select department, count(*) value from filtered where department is not null group by department) department
    ), '[]'::jsonb),
    'sites', coalesce((
      select jsonb_agg(jsonb_build_object('name', site_name, 'value', value))
      from (select site_name, count(*) value from filtered where site_name is not null group by site_name) site
    ), '[]'::jsonb)
  );
$function$;

