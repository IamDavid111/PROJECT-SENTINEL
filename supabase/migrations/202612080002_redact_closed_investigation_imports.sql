create function sentinel_private.redact_lesson_identity_text(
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

alter function public.import_closed_investigation_lessons(integer)
  rename to import_closed_investigation_lessons_raw;

revoke all on function public.import_closed_investigation_lessons_raw(integer)
  from public, anon, authenticated, service_role;
grant execute on function public.import_closed_investigation_lessons_raw(integer)
  to service_role;

create function public.import_closed_investigation_lessons(p_batch_size integer default 200)
returns table (
  organization_id uuid,
  lessons_created bigint,
  attachments_linked bigint
)
language plpgsql
volatile
security definer
set search_path = pg_catalog, public, sentinel_private
as $$
declare
  candidate_investigations uuid[];
  created record;
begin
  select array_agg(investigation.id)
    into candidate_investigations
  from (
    select investigation.id
    from public.investigations investigation
    where investigation.status = 'completed'
      and not exists (
        select 1
        from public.lessons_learned lesson
        where lesson.investigation_id = investigation.id
      )
    order by investigation.organization_id, investigation.id
    limit least(greatest(coalesce(p_batch_size, 200), 1), 500)
  ) investigation;

  for created in
    select *
    from public.import_closed_investigation_lessons_raw(p_batch_size)
  loop
    update public.lessons_learned lesson
    set
      title = sentinel_private.redact_lesson_identity_text(
        investigation.organization_id, investigation.incident_id, lesson.title
      ),
      scope_summary = sentinel_private.redact_lesson_identity_text(
        investigation.organization_id, investigation.incident_id, lesson.scope_summary
      ),
      conclusions = sentinel_private.redact_lesson_identity_text(
        investigation.organization_id, investigation.incident_id, lesson.conclusions
      ),
      immediate_causes = sentinel_private.redact_lesson_identity_text(
        investigation.organization_id, investigation.incident_id, lesson.immediate_causes
      ),
      recommendations = sentinel_private.redact_lesson_identity_text(
        investigation.organization_id, investigation.incident_id, lesson.recommendations
      ),
      lessons_learned_text = sentinel_private.redact_lesson_identity_text(
        investigation.organization_id, investigation.incident_id, lesson.lessons_learned_text
      ),
      what_happened = sentinel_private.redact_lesson_identity_text(
        investigation.organization_id, investigation.incident_id, lesson.what_happened
      ),
      what_went_wrong = sentinel_private.redact_lesson_identity_text(
        investigation.organization_id, investigation.incident_id, lesson.what_went_wrong
      )
    from public.investigations investigation
    where lesson.investigation_id = investigation.id
      and lesson.organization_id = investigation.organization_id
      and investigation.id = any(coalesce(candidate_investigations, array[]::uuid[]));

    organization_id := created.organization_id;
    lessons_created := created.lessons_created;
    attachments_linked := created.attachments_linked;
    return next;
  end loop;
end;
$$;

revoke all on function public.import_closed_investigation_lessons(integer)
  from public, anon, authenticated;
grant execute on function public.import_closed_investigation_lessons(integer)
  to service_role;

create function public.redact_closed_investigation_lesson_batch(p_batch_size integer default 200)
returns table (
  organization_id uuid,
  lessons_redacted bigint
)
language plpgsql
volatile
security definer
set search_path = pg_catalog, public, sentinel_private
as $$
begin
  return query
  with candidate_ids as (
    select lesson.id
    from public.lessons_learned lesson
    join public.investigations investigation
      on investigation.id = lesson.investigation_id
     and investigation.organization_id = lesson.organization_id
    where lesson.status = 'pending_approval'
      and investigation.status = 'completed'
      and (
        lesson.title is distinct from sentinel_private.redact_lesson_identity_text(
          lesson.organization_id, investigation.incident_id, lesson.title
        )
        or lesson.scope_summary is distinct from sentinel_private.redact_lesson_identity_text(
          lesson.organization_id, investigation.incident_id, lesson.scope_summary
        )
        or lesson.conclusions is distinct from sentinel_private.redact_lesson_identity_text(
          lesson.organization_id, investigation.incident_id, lesson.conclusions
        )
        or lesson.immediate_causes is distinct from sentinel_private.redact_lesson_identity_text(
          lesson.organization_id, investigation.incident_id, lesson.immediate_causes
        )
        or lesson.recommendations is distinct from sentinel_private.redact_lesson_identity_text(
          lesson.organization_id, investigation.incident_id, lesson.recommendations
        )
        or lesson.lessons_learned_text is distinct from sentinel_private.redact_lesson_identity_text(
          lesson.organization_id, investigation.incident_id, lesson.lessons_learned_text
        )
        or lesson.what_happened is distinct from sentinel_private.redact_lesson_identity_text(
          lesson.organization_id, investigation.incident_id, lesson.what_happened
        )
        or lesson.what_went_wrong is distinct from sentinel_private.redact_lesson_identity_text(
          lesson.organization_id, investigation.incident_id, lesson.what_went_wrong
        )
      )
    order by lesson.created_at, lesson.id
    limit least(greatest(coalesce(p_batch_size, 200), 1), 500)
  ),
  updated as (
    update public.lessons_learned lesson
    set
      title = sentinel_private.redact_lesson_identity_text(
        investigation.organization_id, investigation.incident_id, lesson.title
      ),
      scope_summary = sentinel_private.redact_lesson_identity_text(
        investigation.organization_id, investigation.incident_id, lesson.scope_summary
      ),
      conclusions = sentinel_private.redact_lesson_identity_text(
        investigation.organization_id, investigation.incident_id, lesson.conclusions
      ),
      immediate_causes = sentinel_private.redact_lesson_identity_text(
        investigation.organization_id, investigation.incident_id, lesson.immediate_causes
      ),
      recommendations = sentinel_private.redact_lesson_identity_text(
        investigation.organization_id, investigation.incident_id, lesson.recommendations
      ),
      lessons_learned_text = sentinel_private.redact_lesson_identity_text(
        investigation.organization_id, investigation.incident_id, lesson.lessons_learned_text
      ),
      what_happened = sentinel_private.redact_lesson_identity_text(
        investigation.organization_id, investigation.incident_id, lesson.what_happened
      ),
      what_went_wrong = sentinel_private.redact_lesson_identity_text(
        investigation.organization_id, investigation.incident_id, lesson.what_went_wrong
      )
    from public.investigations investigation
    where lesson.id in (select id from candidate_ids)
      and investigation.id = lesson.investigation_id
      and investigation.organization_id = lesson.organization_id
    returning lesson.organization_id
  )
  select updated.organization_id, count(*)::bigint
  from updated
  group by updated.organization_id;
end;
$$;

revoke all on function public.redact_closed_investigation_lesson_batch(integer)
  from public, anon, authenticated;
grant execute on function public.redact_closed_investigation_lesson_batch(integer)
  to service_role;

notify pgrst, 'reload schema';
