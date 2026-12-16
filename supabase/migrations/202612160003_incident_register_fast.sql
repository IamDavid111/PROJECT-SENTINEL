-- Incident register reads previously went through the incidents table with row-level
-- security, so every count and page evaluated can_view_incident() per row (~2.5 s for
-- ~1,000 incidents). These SECURITY DEFINER functions resolve the caller's incident
-- visibility once and apply the same filters set-based for both the organization and
-- the "my reports" (own) scopes.

create or replace function public.get_incident_register(
  p_organization_id uuid,
  p_scope text default 'organization',
  p_page integer default 1,
  p_page_size integer default 20,
  p_count_only boolean default false,
  p_incident_filter text default 'all',
  p_statuses text[] default null,
  p_report_type text default null,
  p_incident_category text default null,
  p_severity_patterns text[] default null,
  p_site_id uuid default null,
  p_department text default null,
  p_search text default null,
  p_date_from timestamptz default null,
  p_date_to timestamptz default null,
  p_incident_ids uuid[] default null
) returns jsonb
language sql
stable
security definer
set search_path = 'public', 'pg_temp'
as $function$
  with caller_base as materialized (
    select
      profile.id as user_id,
      profile.organization_id,
      (public.has_org_permission(profile.organization_id, 'view_all_incidents')
        or public.can_close_incidents(profile.organization_id)) as view_all,
      public.has_org_permission(profile.organization_id, 'view_own_reports') as view_own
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
      case when caller_base.view_own and (coalesce(p_scope, 'organization') = 'own' or not caller_base.view_all) then coalesce((
        select array_agg(anonymous.incident_id)
        from sentinel_private.my_anonymous_incident_ids() as anonymous(incident_id)
      ), array[]::uuid[]) else array[]::uuid[] end as anonymous_ids
    from caller_base
  ),
  pattern as (
    select case when p_search is null or btrim(p_search) = '' then null
      else '%' || replace(replace(replace(p_search, '\', '\\'), '%', '\%'), '_', '\_') || '%' end as search_pattern
  ),
  scoped as materialized (
    select
      incident.id, incident.organization_id, incident.reference_number, incident.report_type,
      incident.status, incident.title, incident.occurred_at, incident.reported_at,
      incident.site_id, incident.facility_id, incident.location, incident.department,
      incident.shift, incident.severity, incident.potential_severity, incident.incident_category,
      incident.is_anonymous, incident.created_by, incident.reported_by, incident.created_at, incident.updated_at
    from public.incidents incident
    join caller on true
    where incident.organization_id = p_organization_id
      and case when coalesce(p_scope, 'organization') = 'own' then (
        caller.view_own and (
          (not incident.is_anonymous and (
            incident.created_by = caller.user_id
            or (incident.status <> 'draft' and incident.reported_by = caller.user_id)
          ))
          or (incident.is_anonymous and incident.id = any(caller.anonymous_ids))
        )
      ) else (
        (incident.status <> 'draft' and (caller.view_all or (caller.view_own and (
          incident.created_by = caller.user_id
          or incident.reported_by = caller.user_id
          or incident.id = any(caller.anonymous_ids)
        ))))
        or (incident.status = 'draft' and incident.created_by = caller.user_id)
      ) end
  ),
  filtered as materialized (
    select scoped.*
    from scoped
    join caller on true
    cross join pattern
    where (
        (p_incident_filter = 'draft' and scoped.status = 'draft'
          and (coalesce(p_scope, 'organization') = 'own' or scoped.created_by = caller.user_id))
        or (p_incident_filter in ('submitted', 'closed') and scoped.status::text = p_incident_filter)
        or (coalesce(p_incident_filter, 'all') in ('all', 'investigation', 'corrective_action', 'preventive_action')
          and (coalesce(p_scope, 'organization') = 'own' or scoped.status <> 'draft'))
      )
      and (p_statuses is null or scoped.status::text = any(p_statuses))
      and (p_report_type is null or scoped.report_type::text = p_report_type)
      and (p_incident_category is null or scoped.incident_category = p_incident_category)
      and (p_severity_patterns is null or cardinality(p_severity_patterns) = 0 or exists (
        select 1 from unnest(p_severity_patterns) as severity_pattern(pattern)
        where scoped.severity ilike severity_pattern.pattern
          or scoped.potential_severity ilike severity_pattern.pattern
      ))
      and (p_site_id is null or scoped.site_id = p_site_id)
      and (p_department is null or scoped.department = p_department)
      and (p_search is null or btrim(p_search) = '' or pattern.search_pattern is null
        or scoped.reference_number ilike pattern.search_pattern escape E'\\'
        or scoped.title ilike pattern.search_pattern escape E'\\'
        or scoped.location ilike pattern.search_pattern escape E'\\')
      and (p_date_from is null or scoped.occurred_at >= p_date_from)
      and (p_date_to is null or scoped.occurred_at <= p_date_to)
      and (p_incident_ids is null or scoped.id = any(p_incident_ids))
  ),
  total as (
    select count(*)::bigint as total_count from filtered
  )
  select jsonb_build_object(
    'total', (select total_count from total),
    'items', case when p_count_only then '[]'::jsonb else coalesce((
      select jsonb_agg(to_jsonb(page) order by page.created_at desc, page.id desc)
      from (
        select
          filtered.id, filtered.organization_id, filtered.reference_number, filtered.report_type,
          filtered.status, filtered.title, filtered.occurred_at, filtered.reported_at,
          filtered.site_id, filtered.facility_id, filtered.location, filtered.department,
          filtered.shift, filtered.severity, filtered.potential_severity, filtered.incident_category,
          filtered.is_anonymous, filtered.created_by, filtered.created_at, filtered.updated_at
        from filtered
        order by filtered.created_at desc, filtered.id desc
        limit greatest(p_page_size, 0)
        offset greatest((greatest(p_page, 1) - 1) * greatest(p_page_size, 0), 0)
      ) page
    ), '[]'::jsonb) end
  );
$function$;

create or replace function public.get_incident_type_counts(
  p_organization_id uuid,
  p_scope text default 'organization',
  p_incident_filter text default 'all',
  p_status text default 'all',
  p_open_statuses text[] default null,
  p_report_type text default null,
  p_incident_category text default null,
  p_severity_patterns text[] default null,
  p_site_id uuid default null,
  p_department text default null,
  p_search text default null,
  p_date_from timestamptz default null,
  p_date_to timestamptz default null,
  p_incident_ids uuid[] default null
) returns jsonb
language sql
stable
security definer
set search_path = 'public', 'pg_temp'
as $function$
  with caller_base as materialized (
    select
      profile.id as user_id,
      profile.organization_id,
      (public.has_org_permission(profile.organization_id, 'view_all_incidents')
        or public.can_close_incidents(profile.organization_id)) as view_all,
      public.has_org_permission(profile.organization_id, 'view_own_reports') as view_own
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
      case when caller_base.view_own and (coalesce(p_scope, 'organization') = 'own' or not caller_base.view_all) then coalesce((
        select array_agg(anonymous.incident_id)
        from sentinel_private.my_anonymous_incident_ids() as anonymous(incident_id)
      ), array[]::uuid[]) else array[]::uuid[] end as anonymous_ids
    from caller_base
  ),
  pattern as (
    select case when p_search is null or btrim(p_search) = '' then null
      else '%' || replace(replace(replace(p_search, '\', '\\'), '%', '\%'), '_', '\_') || '%' end as search_pattern
  ),
  filtered_base as materialized (
    select
      incident.id, incident.report_type, incident.status, incident.created_by
    from public.incidents incident
    join caller on true
    cross join pattern
    where incident.organization_id = p_organization_id
      and case when coalesce(p_scope, 'organization') = 'own' then (
        caller.view_own and (
          (not incident.is_anonymous and (
            incident.created_by = caller.user_id
            or (incident.status <> 'draft' and incident.reported_by = caller.user_id)
          ))
          or (incident.is_anonymous and incident.id = any(caller.anonymous_ids))
        )
      ) else (
        (incident.status <> 'draft' and (caller.view_all or (caller.view_own and (
          incident.created_by = caller.user_id
          or incident.reported_by = caller.user_id
          or incident.id = any(caller.anonymous_ids)
        ))))
        or (incident.status = 'draft' and incident.created_by = caller.user_id)
      ) end
      and (
        (p_incident_filter = 'draft' and incident.status = 'draft'
          and (coalesce(p_scope, 'organization') = 'own' or incident.created_by = caller.user_id))
        or (p_incident_filter in ('submitted', 'closed') and incident.status::text = p_incident_filter)
        or (coalesce(p_incident_filter, 'all') in ('all', 'investigation', 'corrective_action', 'preventive_action')
          and (coalesce(p_scope, 'organization') = 'own' or incident.status <> 'draft'))
      )
      and (p_incident_category is null or incident.incident_category = p_incident_category)
      and (p_severity_patterns is null or cardinality(p_severity_patterns) = 0 or exists (
        select 1 from unnest(p_severity_patterns) as severity_pattern(pattern)
        where incident.severity ilike severity_pattern.pattern
          or incident.potential_severity ilike severity_pattern.pattern
      ))
      and (p_site_id is null or incident.site_id = p_site_id)
      and (p_department is null or incident.department = p_department)
      and (p_search is null or btrim(p_search) = '' or pattern.search_pattern is null
        or incident.reference_number ilike pattern.search_pattern escape E'\\'
        or incident.title ilike pattern.search_pattern escape E'\\'
        or incident.location ilike pattern.search_pattern escape E'\\')
      and (p_date_from is null or incident.occurred_at >= p_date_from)
      and (p_date_to is null or incident.occurred_at <= p_date_to)
      and (p_incident_ids is null or incident.id = any(p_incident_ids))
  ),
  by_type as (
    select report_type::text as report_type, count(*)::bigint as type_count
    from filtered_base
    where case
      when p_status = 'open' then coalesce(status::text = any(p_open_statuses), false)
      when p_status is not null and p_status <> 'all' then status::text = p_status
      else true
    end
    group by report_type
  ),
  open_count as (
    select count(*)::bigint as count_value
    from filtered_base
    where (p_report_type is null or report_type::text = p_report_type)
      and coalesce(status::text = any(p_open_statuses), false)
  ),
  closed_count as (
    select count(*)::bigint as count_value
    from filtered_base
    where (p_report_type is null or report_type::text = p_report_type)
      and status::text = 'closed'
  )
  select jsonb_build_object(
    'byType', coalesce((select jsonb_object_agg(report_type, type_count) from by_type), '{}'::jsonb),
    'open', (select count_value from open_count),
    'closed', (select count_value from closed_count)
  );
$function$;

create or replace function public.get_action_incident_options(
  p_organization_id uuid,
  p_page integer default 1,
  p_page_size integer default 20
) returns jsonb
language sql
stable
security definer
set search_path = 'public', 'pg_temp'
as $function$
  with caller_base as materialized (
    select
      profile.id as user_id,
      profile.organization_id,
      (public.has_org_permission(profile.organization_id, 'view_all_incidents')
        or public.can_close_incidents(profile.organization_id)) as view_all,
      public.has_org_permission(profile.organization_id, 'view_own_reports') as view_own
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
  filtered as materialized (
    select
      incident.id, incident.reference_number, incident.title, incident.status,
      incident.is_anonymous, incident.created_at
    from public.incidents incident
    join caller on true
    where incident.organization_id = p_organization_id
      and incident.status::text in ('submitted', 'under_review', 'investigation', 'corrective_action', 'pending_verification')
      and (caller.view_all or (caller.view_own and (
        incident.created_by = caller.user_id
        or incident.reported_by = caller.user_id
        or incident.id = any(caller.anonymous_ids)
      )))
  ),
  total as (
    select count(*)::bigint as total_count from filtered
  ),
  page as (
    select filtered.*
    from filtered
    order by filtered.created_at desc, filtered.id desc
    limit greatest(p_page_size, 0)
    offset greatest((greatest(p_page, 1) - 1) * greatest(p_page_size, 0), 0)
  )
  select jsonb_build_object(
    'total', (select total_count from total),
    'items', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', page.id,
        'reference_number', page.reference_number,
        'title', page.title,
        'status', page.status,
        'is_anonymous', page.is_anonymous
      ) order by page.created_at desc, page.id desc)
      from page
    ), '[]'::jsonb)
  );
$function$;

revoke all on function public.get_incident_register(uuid, text, integer, integer, boolean, text, text[], text, text, text[], uuid, text, text, timestamptz, timestamptz, uuid[]) from public, anon, service_role;
grant execute on function public.get_incident_register(uuid, text, integer, integer, boolean, text, text[], text, text, text[], uuid, text, text, timestamptz, timestamptz, uuid[]) to authenticated;
revoke all on function public.get_incident_type_counts(uuid, text, text, text, text[], text, text, text[], uuid, text, text, timestamptz, timestamptz, uuid[]) from public, anon, service_role;
grant execute on function public.get_incident_type_counts(uuid, text, text, text, text[], text, text, text[], uuid, text, text, timestamptz, timestamptz, uuid[]) to authenticated;
revoke all on function public.get_action_incident_options(uuid, integer, integer) from public, anon, service_role;
grant execute on function public.get_action_incident_options(uuid, integer, integer) to authenticated;
notify pgrst, 'reload schema';
