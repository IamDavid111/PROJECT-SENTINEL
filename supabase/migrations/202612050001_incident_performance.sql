create index if not exists incidents_organization_created_at_idx
  on public.incidents (organization_id, created_at desc);
create index if not exists incidents_organization_status_created_at_idx
  on public.incidents (organization_id, status, created_at desc);
create index if not exists incidents_organization_severity_idx
  on public.incidents (organization_id, severity);
create index if not exists incidents_organization_potential_severity_idx
  on public.incidents (organization_id, potential_severity);
create index if not exists incidents_organization_reported_by_idx
  on public.incidents (organization_id, reported_by);
create index if not exists incidents_organization_created_by_idx
  on public.incidents (organization_id, created_by);
create index if not exists investigations_organization_assignee_status_idx
  on public.investigations (organization_id, assigned_investigator_id, status)
  where assigned_investigator_id is not null;
create index if not exists actions_organization_assignee_status_due_idx
  on public.actions (organization_id, assignee_id, status, due_at);

create or replace function public.get_dashboard_incident_analytics(
  p_organization_id uuid,
  p_since timestamptz default null,
  p_site_id uuid default null,
  p_department text default null,
  p_severity text default null,
  p_incident_categories text[] default null,
  p_shift text default null,
  p_date_basis text default 'occurred'
)
returns jsonb
language sql
stable
set search_path = public
as $$
  with filtered as (
    select incident.*,
      site.name as site_name,
      case lower(regexp_replace(btrim(coalesce(incident.severity, '')), '[^a-z0-9]', '', 'g'))
        when 'low' then 1 when 'lowrisk' then 1 when 'lowseverity' then 1
        when 'medium' then 2 when 'mediumrisk' then 2 when 'mediumseverity' then 2
        when 'high' then 3 when 'highrisk' then 3 when 'highseverity' then 3
        when 'critical' then 4 when 'criticalrisk' then 4 when 'criticalseverity' then 4
      end as severity_rank,
      case lower(regexp_replace(btrim(coalesce(incident.potential_severity, '')), '[^a-z0-9]', '', 'g'))
        when 'low' then 1 when 'lowrisk' then 1 when 'lowseverity' then 1
        when 'medium' then 2 when 'mediumrisk' then 2 when 'mediumseverity' then 2
        when 'high' then 3 when 'highrisk' then 3 when 'highseverity' then 3
        when 'critical' then 4 when 'criticalrisk' then 4 when 'criticalseverity' then 4
      end as potential_severity_rank
    from public.incidents incident
    left join public.sites site
      on site.id = incident.site_id
      and site.organization_id = incident.organization_id
    where incident.organization_id = p_organization_id
      and incident.status <> 'draft'
      and (
        p_since is null
        or (case when p_date_basis = 'reported' then incident.reported_at else incident.occurred_at end) >= p_since
      )
      and (p_site_id is null or incident.site_id = p_site_id)
      and (p_department is null or incident.department = p_department)
      and (p_incident_categories is null or incident.incident_category = any(p_incident_categories))
      and (p_shift is null or incident.shift = p_shift)
  ),
  ranked as (
    select *,
      case
        when (nullif(btrim(coalesce(severity, '')), '') is not null and severity_rank is null)
          or (nullif(btrim(coalesce(potential_severity, '')), '') is not null and potential_severity_rank is null) then null
        when greatest(coalesce(severity_rank, 0), coalesce(potential_severity_rank, 0)) = 4 then 'Critical'
        when greatest(coalesce(severity_rank, 0), coalesce(potential_severity_rank, 0)) = 3 then 'High'
        when greatest(coalesce(severity_rank, 0), coalesce(potential_severity_rank, 0)) = 2 then 'Medium'
        when greatest(coalesce(severity_rank, 0), coalesce(potential_severity_rank, 0)) = 1 then 'Low'
      end as effective_severity
    from filtered
  ),
  scoped as (
    select *
    from ranked
    where p_severity is null or lower(effective_severity) = lower(p_severity)
  ),
  metrics as (
    select
      count(*) as total,
      count(*) filter (where status <> 'closed') as open,
      count(*) filter (where status = 'closed') as closed,
      count(*) filter (where effective_severity in ('High', 'Critical')) as high_risk,
      count(*) filter (where status <> 'closed' and effective_severity in ('High', 'Critical')) as open_high_risk,
      count(*) filter (where status = 'closed' and effective_severity in ('High', 'Critical')) as closed_high_risk,
      count(*) filter (where report_type = 'near_miss') as near_misses
    from scoped
  )
  select jsonb_build_object(
    'counts', (select jsonb_build_object(
      'total', total,
      'open', open,
      'closed', closed,
      'highRisk', high_risk,
      'openHighRisk', open_high_risk,
      'closedHighRisk', closed_high_risk,
      'nearMisses', near_misses
    ) from metrics),
    'recent', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', id,
        'reference_number', reference_number,
        'title', title,
        'report_type', report_type,
        'status', status,
        'occurred_at', occurred_at,
        'location', location,
        'severity', severity
      ) order by created_at desc, id desc)
      from (select * from scoped order by created_at desc, id desc limit 5) recent
    ), '[]'::jsonb),
    'trend', coalesce((
      select jsonb_agg(jsonb_build_object(
        'year', extract(year from trend_date)::int,
        'month', extract(month from trend_date)::int,
        'incidents', incidents,
        'nearMisses', near_misses
      ) order by extract(year from trend_date), extract(month from trend_date))
      from (
        select date_trunc('month', case when p_date_basis = 'reported' then reported_at else occurred_at end) trend_date,
          count(*) filter (where report_type <> 'near_miss') incidents,
          count(*) filter (where report_type = 'near_miss') near_misses
        from scoped
        where (case when p_date_basis = 'reported' then reported_at else occurred_at end) is not null
        group by 1
      ) trend
    ), '[]'::jsonb),
    'severities', coalesce((
      select jsonb_agg(jsonb_build_object('name', effective_severity, 'value', value))
      from (select effective_severity, count(*) value from scoped where effective_severity is not null group by effective_severity) severity
    ), '[]'::jsonb),
    'types', coalesce((
      select jsonb_agg(jsonb_build_object('name', incident_category, 'value', value))
      from (select incident_category, count(*) value from scoped where incident_category is not null group by incident_category) category
    ), '[]'::jsonb),
    'departments', coalesce((
      select jsonb_agg(jsonb_build_object('name', department, 'value', value))
      from (select department, count(*) value from scoped where department is not null group by department) department
    ), '[]'::jsonb),
    'sites', coalesce((
      select jsonb_agg(jsonb_build_object('name', site_name, 'value', value))
      from (select site_name, count(*) value from scoped where site_name is not null group by site_name) site
    ), '[]'::jsonb)
  );
$$;

revoke all on function public.get_dashboard_incident_analytics(uuid, timestamptz, uuid, text, text, text[], text, text) from public, anon;
grant execute on function public.get_dashboard_incident_analytics(uuid, timestamptz, uuid, text, text, text[], text, text) to authenticated;

notify pgrst, 'reload schema';
