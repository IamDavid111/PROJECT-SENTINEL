-- The investigation register computed can_view_investigation() and
-- is_investigation_administrator() once per investigation and evaluated the team roster
-- subquery for every row (~1.7 s for ~1,000 investigations). This version resolves the
-- caller's authority once and applies the same visibility/editing rules set-based.

create or replace function public.list_investigations()
returns table(
  investigation_id uuid,
  incident_id uuid,
  incident_reference text,
  severity text,
  status investigation_status,
  due_at timestamptz,
  is_overdue boolean,
  no_team_assigned boolean,
  assigned_team jsonb,
  can_edit boolean
)
language plpgsql
security definer
set search_path = 'public', 'sentinel_private'
as $function$
declare
  current_organization_id uuid;
  current_user_id uuid := auth.uid();
  is_admin boolean;
  can_close boolean;
  team_levels text[];
begin
  select profile.organization_id into current_organization_id
  from public.profiles profile
  join public.memberships membership
    on membership.user_id = profile.id
    and membership.organization_id = profile.organization_id
  where profile.id = current_user_id
    and profile.account_status = 'active';
  if current_organization_id is null or not public.can_access_investigations() then
    raise exception 'Not authorized to view investigations' using errcode = '42501';
  end if;

  is_admin := public.is_investigation_administrator(current_organization_id);
  can_close := public.can_close_incidents(current_organization_id);
  select coalesce(array_agg(team.severity_level::text), array[]::text[]) into team_levels
  from public.investigation_team_members team
  where team.organization_id = current_organization_id
    and team.user_id = current_user_id;

  perform sentinel_private.enqueue_investigation_due_reminders(current_organization_id);

  return query
  select
    investigation.id,
    incident.id,
    incident.reference_number,
    investigation.level,
    investigation.status,
    investigation.due_at,
    investigation.status <> 'completed'
      and investigation.due_at is not null
      and investigation.due_at < now(),
    is_admin and investigation.no_team_assigned,
    coalesce((
      select jsonb_agg(jsonb_build_object('user_id', roster.id, 'full_name', roster.full_name) order by roster.full_name)
      from (
        select team.user_id as id, member.full_name
        from public.investigation_team_members team
        join public.profiles member
          on member.id = team.user_id and member.organization_id = team.organization_id
        where team.organization_id = investigation.organization_id
          and team.severity_level = investigation.level
        union
        select handler.id, handler.full_name
        from public.profiles handler
        where handler.id = investigation.assigned_investigator_id
          and handler.organization_id = investigation.organization_id
      ) roster
    ), '[]'::jsonb),
    is_admin
      or coalesce(investigation.assigned_investigator_id = current_user_id, false)
      or investigation.level::text = any(team_levels)
  from public.investigations investigation
  join public.incidents incident
    on incident.id = investigation.incident_id
   and incident.organization_id = investigation.organization_id
  where investigation.organization_id = current_organization_id
    and (
      is_admin
      or can_close
      or coalesce(investigation.assigned_investigator_id = current_user_id, false)
      or investigation.level::text = any(team_levels)
    )
  order by investigation.due_at nulls last, incident.reference_number;
end;
$function$;
