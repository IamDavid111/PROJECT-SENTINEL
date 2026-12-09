create function public.import_closed_investigation_lessons(p_batch_size integer default 200)
returns table (
  organization_id uuid,
  lessons_created bigint,
  attachments_linked bigint
)
language sql
volatile
security definer
set search_path = pg_catalog, public
as $$
  with candidates as (
    select
      investigation.id as investigation_id,
      investigation.organization_id
    from public.investigations investigation
    where investigation.status = 'completed'
      and not exists (
        select 1
        from public.lessons_learned lesson
        where lesson.investigation_id = investigation.id
      )
    order by investigation.organization_id, investigation.id
    limit least(greatest(coalesce(p_batch_size, 200), 1), 500)
    for update skip locked
  ),
  inserted as (
    insert into public.lessons_learned (
      organization_id,
      investigation_id,
      title,
      status,
      category,
      severity,
      site_id,
      department_id,
      facility,
      incident_date,
      scope_summary,
      conclusions,
      immediate_causes,
      recommendations,
      lessons_learned_text,
      what_happened,
      what_went_wrong
    )
    select
      investigation.organization_id,
      investigation.id,
      case
        when nullif(btrim(incident.title), '') is null
          then 'Lessons Learned - ' || incident.reference_number
        else incident.title
      end,
      'pending_approval',
      case when nullif(btrim(incident.incident_category), '') is null
        then null else incident.incident_category end,
      case when nullif(btrim(coalesce(incident.severity, investigation.level)), '') is null
        then null else coalesce(incident.severity, investigation.level) end,
      incident.site_id,
      department_match.department_id,
      facility.name,
      incident.occurred_at,
      case when nullif(btrim(investigation.investigation_summary), '') is null
        then null else investigation.investigation_summary end,
      case when nullif(btrim(investigation.conclusions), '') is null
        then null else investigation.conclusions end,
      case when nullif(btrim(investigation.immediate_causes), '') is null
        then null else investigation.immediate_causes end,
      concat_ws(
        E'\n\n',
        case when nullif(btrim(investigation.recommendations_summary), '') is null
          then null else investigation.recommendations_summary end,
        case when nullif(btrim(investigation.practical_actions), '') is null
          then null else investigation.practical_actions end
      ),
      case when nullif(btrim(investigation.learning_from_incident), '') is null
        then null else investigation.learning_from_incident end,
      case when nullif(btrim(incident.description), '') is null
        then null else incident.description end,
      concat_ws(
        E'\n\n',
        case when nullif(btrim(investigation.findings_summary), '') is null
          then null else investigation.findings_summary end,
        case when nullif(btrim(investigation.incident_analysis), '') is null
          then null else investigation.incident_analysis end,
        case when nullif(btrim(investigation.contributing_factors), '') is null
          then null else investigation.contributing_factors end
      )
    from candidates candidate
    join public.investigations investigation
      on investigation.id = candidate.investigation_id
     and investigation.organization_id = candidate.organization_id
    join public.incidents incident
      on incident.id = investigation.incident_id
     and incident.organization_id = investigation.organization_id
    left join public.facilities facility
      on facility.id = incident.facility_id
     and facility.organization_id = incident.organization_id
    left join public.company_settings settings
      on settings.organization_id = incident.organization_id
    left join lateral (
      select coalesce(
          nullif(department_item->>'id', ''),
          'legacy:department:' || lower(btrim(department_item->>'name'))
        ) as department_id
      from jsonb_array_elements(
        case
          when jsonb_typeof(settings.departments) = 'array' then settings.departments
          when jsonb_typeof(settings.departments->'items') = 'array'
            then settings.departments->'items'
          when jsonb_typeof(settings.departments->'departments') = 'array'
            then settings.departments->'departments'
          else '[]'::jsonb
        end
      ) department_item
      where lower(btrim(department_item->>'name')) = lower(btrim(incident.department))
      limit 1
    ) department_match on true
    on conflict (investigation_id) do nothing
    returning
      public.lessons_learned.id as lesson_id,
      public.lessons_learned.investigation_id,
      public.lessons_learned.organization_id
  ),
  linked as (
    insert into public.lessons_learned_attachments (
      lesson_id,
      incident_evidence_id,
      file_name,
      file_type
    )
    select
      inserted.lesson_id,
      evidence.id,
      evidence.original_filename,
      evidence.mime_type
    from inserted
    join public.investigation_attachments attachment
      on attachment.investigation_id = inserted.investigation_id
     and attachment.organization_id = inserted.organization_id
    join public.incident_evidence evidence
      on evidence.id = attachment.incident_evidence_id
     and evidence.organization_id = attachment.organization_id
    on conflict (lesson_id, incident_evidence_id) do nothing
    returning lesson_id
  ),
  lesson_counts as (
    select inserted.organization_id, count(*)::bigint as lessons_created
    from inserted
    group by inserted.organization_id
  ),
  attachment_counts as (
    select inserted.organization_id, count(*)::bigint as attachments_linked
    from linked
    join inserted on inserted.lesson_id = linked.lesson_id
    group by inserted.organization_id
  )
  select
    lesson_counts.organization_id,
    lesson_counts.lessons_created,
    coalesce(attachment_counts.attachments_linked, 0)::bigint
  from lesson_counts
  left join attachment_counts
    on attachment_counts.organization_id = lesson_counts.organization_id
  order by lesson_counts.organization_id;
$$;

revoke all on function public.import_closed_investigation_lessons(integer)
  from public, anon, authenticated;
grant execute on function public.import_closed_investigation_lessons(integer)
  to service_role;

notify pgrst, 'reload schema';
