-- Safety Intelligence / AI Assistant dataset retrieval previously paged every operational
-- table as the signed-in user, so row-level security ran per-row permission checks over
-- thousands of rows. This single set-based SECURITY DEFINER function resolves the caller's
-- permissions once and returns the same rows with the same visibility rules, capped per
-- source at p_max_rows with a completeness flag.

create or replace function public.get_safety_intelligence_dataset(
  p_organization_id uuid,
  p_max_rows integer default 10000
) returns jsonb
language plpgsql
stable
security definer
set search_path = pg_catalog, pg_temp
as $$
declare
  caller uuid := auth.uid();
  v_user_id uuid;
  v_view_all_incidents boolean;
  v_view_own_reports boolean;
  v_view_all_assigned_actions boolean;
  v_manage_actions boolean;
  v_investigation_admin boolean;
  v_can_close boolean;
  v_team_levels text[];
  v_anonymous_ids uuid[] := array[]::uuid[];
  empty_result jsonb;
begin
  empty_result := jsonb_build_object(
    'incidents', jsonb_build_object('rows', '[]'::jsonb, 'complete', true),
    'corrective_actions', jsonb_build_object('rows', '[]'::jsonb, 'complete', true),
    'actions', jsonb_build_object('rows', '[]'::jsonb, 'complete', true),
    'investigations', jsonb_build_object('rows', '[]'::jsonb, 'complete', true),
    'causes', jsonb_build_object('rows', '[]'::jsonb, 'complete', true),
    'findings', jsonb_build_object('rows', '[]'::jsonb, 'complete', true),
    'closures', jsonb_build_object('rows', '[]'::jsonb, 'complete', true),
    'sites', jsonb_build_object('rows', '[]'::jsonb, 'complete', true),
    'facilities', jsonb_build_object('rows', '[]'::jsonb, 'complete', true),
    'company_settings', null
  );

  if caller is null or p_max_rows is null or p_max_rows < 1 then
    return empty_result;
  end if;

  select
    profile.id,
    public.has_org_permission(profile.organization_id, 'view_all_incidents'),
    public.has_org_permission(profile.organization_id, 'view_own_reports'),
    public.has_org_permission(profile.organization_id, 'view_all_assigned_actions'),
    public.has_inspection_action_permission(profile.organization_id, 'manage_actions'),
    public.is_investigation_administrator(profile.organization_id),
    public.can_close_incidents(profile.organization_id),
    coalesce((
      select array_agg(team.severity_level::text)
      from public.investigation_team_members team
      where team.organization_id = profile.organization_id
        and team.user_id = profile.id
    ), array[]::text[])
  into
    v_user_id,
    v_view_all_incidents,
    v_view_own_reports,
    v_view_all_assigned_actions,
    v_manage_actions,
    v_investigation_admin,
    v_can_close,
    v_team_levels
  from public.profiles profile
  join public.memberships membership
    on membership.user_id = profile.id
   and membership.organization_id = profile.organization_id
  where profile.id = caller
    and profile.account_status = 'active'
    and profile.organization_id = p_organization_id
    and public.safety_policy_access_allowed(p_organization_id);

  if v_user_id is null then
    return empty_result;
  end if;

  if v_view_own_reports and not (v_view_all_incidents or v_can_close) then
    select coalesce(array_agg(anonymous.incident_id), array[]::uuid[]) into v_anonymous_ids
    from sentinel_private.my_anonymous_incident_ids() as anonymous(incident_id);
  end if;

  with incident_filtered as materialized (
    select
      incident.id, incident.organization_id, incident.reference_number, incident.title,
      incident.report_type::text as report_type, incident.status::text as status,
      incident.occurred_at, incident.reported_at, incident.updated_at,
      incident.site_id, incident.facility_id, incident.department, incident.shift,
      incident.severity, incident.potential_severity, incident.incident_category,
      incident.client_submission_id, incident.digital_signature, incident.is_anonymous
    from public.incidents incident
    where incident.organization_id = p_organization_id
      and incident.status <> 'draft'
      and (
        v_view_all_incidents
        or v_can_close
        or (v_view_own_reports and (
          incident.created_by = v_user_id
          or incident.reported_by = v_user_id
          or incident.id = any(v_anonymous_ids)
        ))
      )
  ),
  corrective_action_filtered as materialized (
    select
      action.id, action.organization_id, action.incident_id, action.title,
      action.status, action.due_date::text as due_date
    from public.corrective_actions action
    where action.organization_id = p_organization_id
      and (
        v_view_all_incidents
        or v_view_all_assigned_actions
        or action.assigned_owner_id = v_user_id
        or action.created_by = v_user_id
      )
  ),
  action_filtered as materialized (
    select
      action.id, action.organization_id, action.incident_id, action.description,
      action.type::text as type, action.status, action.due_at
    from public.actions action
    where action.organization_id = p_organization_id
      and (v_manage_actions or action.assignee_id = v_user_id)
  ),
  investigation_filtered as materialized (
    select
      investigation.id, investigation.organization_id, investigation.incident_id,
      investigation.status::text as status, investigation.completed_at, investigation.findings_summary
    from public.investigations investigation
    where investigation.organization_id = p_organization_id
      and (
        v_investigation_admin
        or v_can_close
        or investigation.assigned_investigator_id = v_user_id
        or investigation.level::text = any(v_team_levels)
      )
  ),
  cause_filtered as materialized (
    select cause.id, cause.organization_id, cause.investigation_id,
      cause.root_cause_statement, cause.cause_category
    from public.investigation_root_causes cause
    where cause.organization_id = p_organization_id
      and exists (select 1 from investigation_filtered investigation where investigation.id = cause.investigation_id)
  ),
  finding_filtered as materialized (
    select finding.id, finding.organization_id, finding.investigation_id,
      finding.description, finding.finding_type
    from public.investigation_findings finding
    where finding.organization_id = p_organization_id
      and exists (select 1 from investigation_filtered investigation where investigation.id = finding.investigation_id)
  ),
  closure_filtered as materialized (
    select closure.incident_id, closure.organization_id, closure.closed_at,
      closure.root_cause, closure.corrective_action
    from public.incident_closures closure
    join public.incidents incident
      on incident.id = closure.incident_id
     and incident.organization_id = closure.organization_id
    where closure.organization_id = p_organization_id
      and (
        (incident.status = 'draft' and incident.created_by = v_user_id)
        or (incident.status <> 'draft' and (
          v_view_all_incidents
          or v_can_close
          or (v_view_own_reports and (incident.created_by = v_user_id or incident.reported_by = v_user_id))
        ))
      )
  ),
  site_filtered as materialized (
    select site.id, site.organization_id, site.name
    from public.sites site
    where site.organization_id = p_organization_id
  ),
  facility_filtered as materialized (
    select facility.id, facility.organization_id, facility.site_id, facility.name
    from public.facilities facility
    where facility.organization_id = p_organization_id
  )
  select jsonb_build_object(
    'incidents', jsonb_build_object(
      'rows', coalesce((
        select jsonb_agg(to_jsonb(page) order by page.id)
        from (select * from incident_filtered order by id limit p_max_rows) page
      ), '[]'::jsonb),
      'complete', (select count(*) from incident_filtered) <= p_max_rows
    ),
    'corrective_actions', jsonb_build_object(
      'rows', coalesce((
        select jsonb_agg(to_jsonb(page) order by page.id)
        from (select * from corrective_action_filtered order by id limit p_max_rows) page
      ), '[]'::jsonb),
      'complete', (select count(*) from corrective_action_filtered) <= p_max_rows
    ),
    'actions', jsonb_build_object(
      'rows', coalesce((
        select jsonb_agg(to_jsonb(page) order by page.id)
        from (select * from action_filtered order by id limit p_max_rows) page
      ), '[]'::jsonb),
      'complete', (select count(*) from action_filtered) <= p_max_rows
    ),
    'investigations', jsonb_build_object(
      'rows', coalesce((
        select jsonb_agg(to_jsonb(page) order by page.id)
        from (select * from investigation_filtered order by id limit p_max_rows) page
      ), '[]'::jsonb),
      'complete', (select count(*) from investigation_filtered) <= p_max_rows
    ),
    'causes', jsonb_build_object(
      'rows', coalesce((
        select jsonb_agg(to_jsonb(page) order by page.id)
        from (select * from cause_filtered order by id limit p_max_rows) page
      ), '[]'::jsonb),
      'complete', (select count(*) from cause_filtered) <= p_max_rows
    ),
    'findings', jsonb_build_object(
      'rows', coalesce((
        select jsonb_agg(to_jsonb(page) order by page.id)
        from (select * from finding_filtered order by id limit p_max_rows) page
      ), '[]'::jsonb),
      'complete', (select count(*) from finding_filtered) <= p_max_rows
    ),
    'closures', jsonb_build_object(
      'rows', coalesce((
        select jsonb_agg(to_jsonb(page) order by page.incident_id)
        from (select * from closure_filtered order by incident_id limit p_max_rows) page
      ), '[]'::jsonb),
      'complete', (select count(*) from closure_filtered) <= p_max_rows
    ),
    'sites', jsonb_build_object(
      'rows', coalesce((
        select jsonb_agg(to_jsonb(page) order by page.id)
        from (select * from site_filtered order by id limit p_max_rows) page
      ), '[]'::jsonb),
      'complete', (select count(*) from site_filtered) <= p_max_rows
    ),
    'facilities', jsonb_build_object(
      'rows', coalesce((
        select jsonb_agg(to_jsonb(page) order by page.id)
        from (select * from facility_filtered order by id limit p_max_rows) page
      ), '[]'::jsonb),
      'complete', (select count(*) from facility_filtered) <= p_max_rows
    ),
    'company_settings', (
      select jsonb_build_object(
        'organization_id', settings.organization_id,
        'operational_sites', settings.operational_sites,
        'departments', settings.departments,
        'severity_levels', settings.severity_levels,
        'incident_categories', settings.incident_categories
      )
      from public.company_settings settings
      where settings.organization_id = p_organization_id
      limit 1
    )
  ) into empty_result;

  return empty_result;
end;
$$;
revoke all on function public.get_safety_intelligence_dataset(uuid, integer) from public, anon, service_role;
grant execute on function public.get_safety_intelligence_dataset(uuid, integer) to authenticated;
notify pgrst, 'reload schema';
