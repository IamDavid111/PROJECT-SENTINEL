create or replace function public.list_my_investigation_teams()
returns table (severity_level text)
language sql
stable
security definer
set search_path = public, pg_temp
as $$
  select distinct team.severity_level
  from public.investigation_team_members team
  join public.profiles member
    on member.id = team.user_id
    and member.organization_id = team.organization_id
    and member.account_status = 'active'
  where team.user_id = (select auth.uid())
    and exists (
      select 1
      from public.memberships membership
      where membership.user_id = (select auth.uid())
        and membership.organization_id = team.organization_id
    )
  order by team.severity_level;
$$;

create or replace function public.get_investigation_team_dashboard(
  p_severity_level text,
  p_page integer default 1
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
begin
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

  return jsonb_build_object(
    'severityLevel', p_severity_level,
    'page', page_number,
    'pageSize', page_size,
    'total', (
      select count(*)
      from public.incidents incident
      where incident.organization_id = current_organization_id
        and incident.status <> 'draft'
        and (
          lower(regexp_replace(btrim(coalesce(incident.severity, '')), '[^a-z0-9]', '', 'g'))
            = lower(regexp_replace(btrim(p_severity_level), '[^a-z0-9]', '', 'g'))
          or lower(regexp_replace(btrim(coalesce(incident.potential_severity, '')), '[^a-z0-9]', '', 'g'))
            = lower(regexp_replace(btrim(p_severity_level), '[^a-z0-9]', '', 'g'))
        )
    ),
    'incidents', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', incident.id,
        'referenceNumber', incident.reference_number,
        'title', case when incident.is_anonymous then 'Anonymous incident' else incident.title end,
        'status', incident.status,
        'severity', incident.severity,
        'potentialSeverity', incident.potential_severity,
        'occurredAt', incident.occurred_at,
        'reportedAt', incident.reported_at,
        'createdAt', incident.created_at
      ) order by incident.created_at desc, incident.id desc)
      from (
        select incident.*
        from public.incidents incident
        where incident.organization_id = current_organization_id
          and incident.status <> 'draft'
          and (
            lower(regexp_replace(btrim(coalesce(incident.severity, '')), '[^a-z0-9]', '', 'g'))
              = lower(regexp_replace(btrim(p_severity_level), '[^a-z0-9]', '', 'g'))
            or lower(regexp_replace(btrim(coalesce(incident.potential_severity, '')), '[^a-z0-9]', '', 'g'))
              = lower(regexp_replace(btrim(p_severity_level), '[^a-z0-9]', '', 'g'))
          )
        order by incident.created_at desc, incident.id desc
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
  );
end;
$$;

create or replace function public.list_investigation_team_candidates(
  p_severity_level text,
  p_search text
)
returns table (
  user_id uuid,
  full_name text,
  account_status text,
  already_assigned boolean
)
language plpgsql
stable
security definer
set search_path = public, pg_temp
as $$
declare
  current_organization_id uuid;
  actor uuid := auth.uid();
begin
  select team.organization_id
  into current_organization_id
  from public.investigation_team_members team
  join public.memberships membership
    on membership.user_id = team.user_id
    and membership.organization_id = team.organization_id
  where team.user_id = actor
    and lower(team.severity_level) = lower(btrim(coalesce(p_severity_level, '')))
  limit 1;

  if current_organization_id is null then
    raise exception 'Not authorized to manage this investigation team' using errcode = '42501';
  end if;

  return query
  select profile.id,
    profile.full_name,
    profile.account_status::text,
    exists (
      select 1
      from public.investigation_team_members existing
      where existing.organization_id = profile.organization_id
        and lower(existing.severity_level) = lower(p_severity_level)
        and existing.user_id = profile.id
    )
  from public.profiles profile
  join public.memberships membership
    on membership.user_id = profile.id
    and membership.organization_id = profile.organization_id
  where profile.organization_id = current_organization_id
    and profile.full_name ilike '%' || replace(btrim(coalesce(p_search, '')), '%', '\%') || '%'
  order by profile.full_name
  limit 100;
end;
$$;

create or replace function public.add_investigation_team_member(
  p_severity_level text,
  p_user_id uuid
)
returns void
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  actor uuid := auth.uid();
  current_organization_id uuid;
begin
  select team.organization_id
  into current_organization_id
  from public.investigation_team_members team
  join public.memberships membership
    on membership.user_id = team.user_id
    and membership.organization_id = team.organization_id
  where team.user_id = actor
    and lower(team.severity_level) = lower(btrim(coalesce(p_severity_level, '')))
  limit 1;

  if current_organization_id is null then
    raise exception 'Not authorized to manage this investigation team' using errcode = '42501';
  end if;

  if not exists (
    select 1
    from public.profiles profile
    join public.memberships membership
      on membership.user_id = profile.id
      and membership.organization_id = profile.organization_id
    where profile.id = p_user_id
      and profile.organization_id = current_organization_id
      and profile.account_status = 'active'
  ) then
    raise exception 'The selected user is not an active organization member' using errcode = '42501';
  end if;

  insert into public.investigation_team_members (
    organization_id, severity_level, user_id, added_by
  )
  values (
    current_organization_id, p_severity_level, p_user_id, actor
  )
  on conflict (organization_id, severity_level, user_id) do nothing;
end;
$$;

revoke all on function public.list_my_investigation_teams() from public, anon;
revoke all on function public.get_investigation_team_dashboard(text, integer) from public, anon;
revoke all on function public.list_investigation_team_candidates(text, text) from public, anon;
revoke all on function public.add_investigation_team_member(text, uuid) from public, anon;
grant execute on function public.list_my_investigation_teams() to authenticated;
grant execute on function public.get_investigation_team_dashboard(text, integer) to authenticated;
grant execute on function public.list_investigation_team_candidates(text, text) to authenticated;
grant execute on function public.add_investigation_team_member(text, uuid) to authenticated;

notify pgrst, 'reload schema';
