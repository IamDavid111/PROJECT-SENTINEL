create or replace function sentinel_private.redact_lesson_identity_text(
  p_organization_id uuid,
  p_incident_id uuid,
  p_text text
)
returns text
language plpgsql
stable
security definer
set search_path = pg_catalog, public, pg_temp
as $$
declare
  identity_name text;
  redacted text := p_text;
  found_at integer;
begin
  if p_text is null or nullif(btrim(p_text), '') is null then
    return null;
  end if;

  for identity_name in
    select distinct_names.name
    from (
      select distinct nullif(btrim(identities.name), '') as name
      from (
        select profile.full_name as name
        from public.incidents incident
        join public.profiles profile
          on profile.organization_id = incident.organization_id
         and profile.id in (incident.reported_by, incident.created_by)
        where incident.id = p_incident_id
          and incident.organization_id = p_organization_id
        union
        select profile.full_name as name
        from public.investigations investigation
        join public.profiles profile
          on profile.organization_id = investigation.organization_id
         and profile.id in (
           investigation.assigned_investigator_id,
           investigation.investigation_lead_id,
           investigation.claimed_by,
           investigation.created_by
         )
        where investigation.incident_id = p_incident_id
          and investigation.organization_id = p_organization_id
        union
        select person.full_name as name
        from public.incident_people person
        where person.incident_id = p_incident_id
          and person.organization_id = p_organization_id
        union
        select btrim(regexp_replace(person_item, '\s*\([^)]*\)\s*$', '')) as name
        from public.incidents incident
        cross join lateral regexp_split_to_table(
          coalesce(incident.people_involved, '') || ';' || coalesce(incident.witnesses, ''),
          '\s*;\s*'
        ) person_item
        where incident.id = p_incident_id
          and incident.organization_id = p_organization_id
      ) identities
    ) distinct_names
    where distinct_names.name is not null
      and length(distinct_names.name) > 1
    order by length(distinct_names.name) desc
  loop
    loop
      found_at := strpos(lower(redacted), lower(identity_name));
      exit when found_at = 0;
      redacted := overlay(
        redacted
        placing '[name removed]'
        from found_at
        for length(identity_name)
      );
    end loop;
  end loop;
  return redacted;
end;
$$;

revoke all on function sentinel_private.redact_lesson_identity_text(uuid, uuid, text)
  from public, anon, authenticated, service_role;

notify pgrst, 'reload schema';
