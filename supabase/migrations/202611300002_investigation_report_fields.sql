alter table public.investigations
  add column recommendations_summary text
    check (recommendations_summary is null or char_length(btrim(recommendations_summary)) <= 10000),
  add column practical_actions text
    check (practical_actions is null or char_length(btrim(practical_actions)) <= 10000),
  add column learning_from_incident text
    check (learning_from_incident is null or char_length(btrim(learning_from_incident)) <= 10000);

create or replace function public.get_investigation_record(target_investigation_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  result jsonb;
begin
  if not public.can_view_investigation(
    (select i.organization_id from public.investigations i where i.id = target_investigation_id),
    target_investigation_id
  ) then
    raise exception 'Not authorized to view this investigation' using errcode = '42501';
  end if;

  select jsonb_build_object(
    'investigation', jsonb_build_object(
      'id', investigation.id,
      'organization_id', investigation.organization_id,
      'incident_id', investigation.incident_id,
      'level', investigation.level,
      'status', investigation.status,
      'due_at', investigation.due_at,
      'investigation_summary', investigation.investigation_summary,
      'findings_summary', investigation.findings_summary,
      'conclusions', investigation.conclusions,
      'recommendations_summary', investigation.recommendations_summary,
      'practical_actions', investigation.practical_actions,
      'learning_from_incident', investigation.learning_from_incident,
      'witness_statement', investigation.witness_statement,
      'immediate_causes', investigation.immediate_causes,
      'root_cause_method', investigation.root_cause_method,
      'root_cause_breakdown', investigation.root_cause_breakdown,
      'root_causes_summary', investigation.root_causes_summary,
      'contributing_factors', investigation.contributing_factors,
      'closed_at', investigation.closed_at
    ),
    'incident', jsonb_build_object(
      'reference_number', incident.reference_number,
      'incident_category', incident.incident_category,
      'severity', coalesce(incident.severity, investigation.level),
      'site_name', site.name,
      'department', incident.department,
      'facility_name', facility.name,
      'location', incident.location,
      'occurred_at', incident.occurred_at,
      'shift', incident.shift
    ),
    'assigned_team', coalesce((
      select jsonb_agg(jsonb_build_object('user_id', profile.id, 'full_name', profile.full_name) order by profile.full_name)
      from public.investigation_team_members team
      join public.profiles profile on profile.id = team.user_id
        and profile.organization_id = team.organization_id
      where team.organization_id = investigation.organization_id
        and team.severity_level = investigation.level
    ), '[]'::jsonb),
    'timeline', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', event.id, 'event_type', event.event_type,
        'details', event.details, 'created_at', event.created_at
      ) order by event.created_at)
      from public.investigation_timeline_events event
      where event.investigation_id = investigation.id
        and event.organization_id = investigation.organization_id
    ), '[]'::jsonb),
    'attachments', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', evidence.id, 'original_filename', evidence.original_filename,
        'mime_type', evidence.mime_type, 'file_size', evidence.file_size,
        'attachment_type', linked.attachment_type
      ) order by linked.created_at)
      from public.investigation_attachments linked
      join public.incident_evidence evidence on evidence.id = linked.incident_evidence_id
        and evidence.organization_id = linked.organization_id
      where linked.investigation_id = investigation.id
        and linked.organization_id = investigation.organization_id
    ), '[]'::jsonb),
    'linked_actions', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', action.id, 'type', action.type,
        'description', case when incident.is_anonymous then 'Linked action' else action.description end,
        'status', action.status, 'due_at', action.due_at
      ) order by action.due_at)
      from public.actions action
      where action.incident_id = incident.id
        and action.organization_id = incident.organization_id
    ), '[]'::jsonb),
    'can_edit', public.is_investigation_administrator(investigation.organization_id)
      or exists (
        select 1 from public.investigation_team_members team
        where team.organization_id = investigation.organization_id
          and team.severity_level = investigation.level
          and team.user_id = auth.uid()
      )
  )
  into result
  from public.investigations investigation
  join public.incidents incident on incident.id = investigation.incident_id
    and incident.organization_id = investigation.organization_id
  left join public.sites site on site.id = incident.site_id
    and site.organization_id = incident.organization_id
  left join public.facilities facility on facility.id = incident.facility_id
    and facility.organization_id = incident.organization_id
  where investigation.id = target_investigation_id;

  return result;
end;
$$;

revoke all on function public.get_investigation_record(uuid) from public, anon;
grant execute on function public.get_investigation_record(uuid) to authenticated;

create function public.save_investigation_record_with_report(
  target_investigation_id uuid,
  p_record jsonb,
  p_report jsonb,
  close_investigation boolean default false
)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, public, sentinel_private
as $$
declare
  current_record public.investigations;
  actor uuid := auth.uid();
  report_field text;
begin
  if actor is null
    or jsonb_typeof(p_record) is distinct from 'object'
    or jsonb_typeof(p_report) is distinct from 'object'
    or not (p_report ?& array[
      'investigation_summary',
      'findings_summary',
      'conclusions',
      'recommendations_summary',
      'practical_actions',
      'learning_from_incident'
    ]) then
    raise exception 'A valid investigation report is required' using errcode = '42501';
  end if;

  select investigation.* into current_record
  from public.investigations investigation
  where investigation.id = target_investigation_id
  for update;
  if not found or not public.can_view_investigation(current_record.organization_id, current_record.id)
    or not (
      public.is_investigation_administrator(current_record.organization_id)
      or exists (
        select 1 from public.investigation_team_members team
        where team.organization_id = current_record.organization_id
          and team.severity_level = current_record.level
          and team.user_id = actor
      )
    ) then
    raise exception 'Not authorized to update this investigation' using errcode = '42501';
  end if;
  if current_record.status = 'completed' then
    raise exception 'This investigation is already closed';
  end if;

  foreach report_field in array array[
    'investigation_summary',
    'findings_summary',
    'conclusions',
    'recommendations_summary',
    'practical_actions',
    'learning_from_incident'
  ] loop
    if coalesce(jsonb_typeof(p_report -> report_field), 'null') not in ('string', 'null') then
      raise exception 'Investigation report fields must be text';
    end if;
    if char_length(coalesce(p_report ->> report_field, '')) > 10000 then
      raise exception 'Investigation report fields must be 10,000 characters or fewer';
    end if;
  end loop;

  update public.investigations
  set investigation_summary = nullif(btrim(p_report->>'investigation_summary'), ''),
      findings_summary = nullif(btrim(p_report->>'findings_summary'), ''),
      conclusions = nullif(btrim(p_report->>'conclusions'), ''),
      recommendations_summary = nullif(btrim(p_report->>'recommendations_summary'), ''),
      practical_actions = nullif(btrim(p_report->>'practical_actions'), ''),
      learning_from_incident = nullif(btrim(p_report->>'learning_from_incident'), '')
  where id = target_investigation_id;

  return public.save_investigation_record(
    target_investigation_id,
    p_record,
    close_investigation
  );
end;
$$;

revoke all on function public.save_investigation_record_with_report(uuid, jsonb, jsonb, boolean)
  from public, anon;
grant execute on function public.save_investigation_record_with_report(uuid, jsonb, jsonb, boolean)
  to authenticated;

drop policy investigations_update_authorized on public.investigations;
create policy investigations_update_authorized on public.investigations
for update to authenticated
using (
  public.can_manage_investigation(organization_id, id)
  and status <> 'completed'
)
with check (
  public.is_org_member(organization_id)
  and (
    public.can_manage_investigation(organization_id, id)
    or public.can_assign_investigation(organization_id)
  )
);

notify pgrst, 'reload schema';
