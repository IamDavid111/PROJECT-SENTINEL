create or replace function public.normalize_incident_severity_value(value text)
returns text
language sql
immutable
parallel safe
set search_path = public, pg_temp
as $$
  with normalized as (
    select regexp_replace(
      lower(btrim(coalesce(value, ''))), '[^a-z0-9]', '', 'g'
    ) as label
  )
  select case
    when label like '%critical%' then 'Critical'
    when label like '%high%' then 'High'
    when label like '%medium%' then 'Medium'
    when label in ('low', 'lowrisk', 'lowseverity') then 'Low'
  end
  from normalized;
$$;

create or replace function public.effective_incident_severity_value(
  actual_severity text,
  potential_severity text
)
returns text
language sql
immutable
parallel safe
set search_path = public, pg_temp
as $$
  with normalized as (
    select public.normalize_incident_severity_value(actual_severity) as actual,
      public.normalize_incident_severity_value(potential_severity) as potential
  )
  select case greatest(
    case actual when 'Critical' then 4 when 'High' then 3 when 'Medium' then 2 when 'Low' then 1 else 0 end,
    case potential when 'Critical' then 4 when 'High' then 3 when 'Medium' then 2 when 'Low' then 1 else 0 end
  )
    when 4 then 'Critical'
    when 3 then 'High'
    when 2 then 'Medium'
    when 1 then 'Low'
  end
  from normalized;
$$;

create or replace function public.incident_is_open(status_value public.incident_status)
returns boolean
language sql
immutable
parallel safe
as $$
  select status_value not in ('draft', 'closed');
$$;

create or replace function public.incident_is_closed(status_value public.incident_status)
returns boolean
language sql
immutable
parallel safe
as $$
  select status_value = 'closed';
$$;

create or replace function public.incident_is_high_risk(
  actual_severity text,
  potential_severity text
)
returns boolean
language sql
immutable
parallel safe
set search_path = public, pg_temp
as $$
  select public.effective_incident_severity_value(
    actual_severity, potential_severity
  ) in ('High', 'Critical');
$$;

create or replace view public.incident_metric_records
with (security_invoker = true)
as
select
  incident.id,
  incident.organization_id,
  incident.created_by,
  incident.reported_by,
  incident.report_type,
  incident.status,
  incident.occurred_at,
  incident.reported_at,
  incident.created_at,
  incident.updated_at,
  incident.site_id,
  incident.department,
  incident.shift,
  incident.incident_category,
  incident.severity,
  incident.potential_severity,
  incident.is_anonymous,
  public.effective_incident_severity_value(
    incident.severity, incident.potential_severity
  ) as effective_severity,
  public.incident_is_open(incident.status) as is_open,
  public.incident_is_closed(incident.status) as is_closed,
  investigation.status = 'completed'
    and not public.incident_is_closed(incident.status) as is_resolved,
  public.incident_is_high_risk(
    incident.severity, incident.potential_severity
  ) as is_high_risk,
  not (
    incident.organization_id <> '25ad3a5c-514b-4097-96a6-a712c715d92b'::uuid
    and incident.client_submission_id
      ~ '^(MOCK-.+-INCIDENTS-[0-9]{8})-[0-9]{4}$'
    and incident.digital_signature
      = 'MOCK:' || regexp_replace(
        incident.client_submission_id,
        '-[0-9]{4}$',
        ''
      )
  ) as is_operational
from public.incidents incident
left join public.investigations investigation
  on investigation.organization_id = incident.organization_id
  and investigation.incident_id = incident.id
where incident.status <> 'draft';

revoke all on public.incident_metric_records from public, anon;
grant select on public.incident_metric_records to authenticated;

create or replace function public.get_incident_status_counts(
  p_organization_id uuid,
  p_since timestamptz default null,
  p_until timestamptz default now(),
  p_site_id uuid default null,
  p_department text default null,
  p_severity text default null,
  p_incident_categories text[] default null,
  p_shift text default null,
  p_report_type text default null,
  p_status text default null,
  p_date_basis text default 'occurred',
  p_own_only boolean default false
)
returns jsonb
language sql
stable
set search_path = public, pg_temp
as $$
  with filtered as (
    select metric.*
    from public.incident_metric_records metric
    where metric.organization_id = p_organization_id
      and metric.is_operational
      and (p_since is null or (
        case when p_date_basis = 'reported'
          then metric.reported_at else metric.occurred_at end
      ) >= p_since)
      and (p_until is null or (
        case when p_date_basis = 'reported'
          then metric.reported_at else metric.occurred_at end
      ) < p_until)
      and (p_site_id is null or metric.site_id = p_site_id)
      and (p_department is null or metric.department = p_department)
      and (p_severity is null
        or metric.effective_severity = public.normalize_incident_severity_value(p_severity))
      and (p_incident_categories is null
        or metric.incident_category = any(p_incident_categories))
      and (p_shift is null or metric.shift = p_shift)
      and (p_report_type is null or metric.report_type::text = p_report_type)
      and (not p_own_only or metric.created_by = auth.uid()
        or metric.reported_by = auth.uid())
      and (
        p_status is null
        or p_status in ('all', '')
        or (p_status = 'open' and metric.is_open)
        or (p_status = 'resolved' and metric.is_resolved)
        or (p_status = 'closed' and metric.is_closed)
        or (p_status not in ('all', 'open', 'resolved', 'closed')
          and metric.status::text = p_status)
      )
  )
  select jsonb_build_object(
    'total', count(*),
    'open', count(*) filter (where is_open),
    'resolved', count(*) filter (where is_resolved),
    'closed', count(*) filter (where is_closed),
    'highRisk', count(*) filter (where is_high_risk),
    'openHighRisk', count(*) filter (where is_open and is_high_risk),
    'resolvedHighRisk', count(*) filter (where is_resolved and is_high_risk),
    'closedHighRisk', count(*) filter (where is_closed and is_high_risk),
    'nearMisses', count(*) filter (where report_type = 'near_miss')
  )
  from filtered;
$$;

revoke all on function public.get_incident_status_counts(
  uuid, timestamptz, timestamptz, uuid, text, text, text[], text, text, text, text, boolean
) from public, anon;
grant execute on function public.get_incident_status_counts(
  uuid, timestamptz, timestamptz, uuid, text, text, text[], text, text, text, text, boolean
) to authenticated;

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
set search_path = public, pg_temp
as $$
  with filtered as (
    select metric.*,
      site.name as site_name
    from public.incident_metric_records metric
    left join public.sites site
      on site.id = metric.site_id
      and site.organization_id = metric.organization_id
    where metric.organization_id = p_organization_id
      and metric.is_operational
      and (
        p_since is null
        or (case when p_date_basis = 'reported'
          then metric.reported_at else metric.occurred_at end) >= p_since
      )
      and (p_site_id is null or metric.site_id = p_site_id)
      and (p_department is null or metric.department = p_department)
      and (p_severity is null
        or metric.effective_severity =
          public.normalize_incident_severity_value(p_severity))
      and (p_incident_categories is null
        or metric.incident_category = any(p_incident_categories))
      and (p_shift is null or metric.shift = p_shift)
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
      'total', total,
      'open', open,
      'resolved', resolved,
      'closed', closed,
      'highRisk', high_risk,
      'openHighRisk', open_high_risk,
      'resolvedHighRisk', resolved_high_risk,
      'closedHighRisk', closed_high_risk,
      'nearMisses', near_misses
    ) from metrics),
    'recent', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', id,
        'reference_number', reference_number,
        'title', case when is_anonymous then 'Anonymous incident' else title end,
        'report_type', report_type,
        'status', status,
        'occurred_at', occurred_at,
        'location', location,
        'severity', effective_severity
      ) order by created_at desc, id desc)
      from (
        select filtered.*, incident.reference_number, incident.title, incident.location
        from filtered
        join public.incidents incident on incident.id = filtered.id
        order by filtered.created_at desc, filtered.id desc
        limit 5
      ) recent
    ), '[]'::jsonb),
    'trend', coalesce((
      select jsonb_agg(jsonb_build_object(
        'year', extract(year from trend_date)::int,
        'month', extract(month from trend_date)::int,
        'incidents', incidents,
        'nearMisses', near_misses
      ) order by extract(year from trend_date), extract(month from trend_date))
      from (
        select date_trunc('month', case when p_date_basis = 'reported'
          then reported_at else occurred_at end) trend_date,
          count(*) filter (where report_type <> 'near_miss') incidents,
          count(*) filter (where report_type = 'near_miss') near_misses
        from filtered
        where (case when p_date_basis = 'reported'
          then reported_at else occurred_at end) is not null
        group by 1
      ) trend
    ), '[]'::jsonb),
    'severities', coalesce((
      select jsonb_agg(jsonb_build_object('name', effective_severity, 'value', value))
      from (
        select effective_severity, count(*) value
        from filtered
        where effective_severity is not null
        group by effective_severity
      ) severity
    ), '[]'::jsonb),
    'types', coalesce((
      select jsonb_agg(jsonb_build_object('name', incident_category, 'value', value))
      from (
        select incident_category, count(*) value
        from filtered
        where incident_category is not null
        group by incident_category
      ) category
    ), '[]'::jsonb),
    'departments', coalesce((
      select jsonb_agg(jsonb_build_object('name', department, 'value', value))
      from (
        select department, count(*) value
        from filtered
        where department is not null
        group by department
      ) department
    ), '[]'::jsonb),
    'sites', coalesce((
      select jsonb_agg(jsonb_build_object('name', site_name, 'value', value))
      from (
        select site_name, count(*) value
        from filtered
        where site_name is not null
        group by site_name
      ) site
    ), '[]'::jsonb)
  );
$$;

revoke all on function public.get_dashboard_incident_analytics(
  uuid, timestamptz, uuid, text, text, text[], text, text
) from public, anon;
grant execute on function public.get_dashboard_incident_analytics(
  uuid, timestamptz, uuid, text, text, text[], text, text
) to authenticated;

notify pgrst, 'reload schema';
