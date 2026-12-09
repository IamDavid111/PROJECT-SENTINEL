create table sentinel_private.lessons_learned_creation_queue (
  investigation_id uuid primary key
    references public.investigations(id) on delete cascade,
  organization_id uuid not null
    references public.organizations(id) on delete cascade,
  attempts integer not null default 0,
  last_error text,
  created_at timestamptz not null default now(),
  next_attempt_at timestamptz not null default now()
);

create table sentinel_private.lessons_learned_creation_errors (
  id bigint generated always as identity primary key,
  investigation_id uuid,
  organization_id uuid,
  stage text not null,
  error_message text not null,
  created_at timestamptz not null default now()
);

alter table sentinel_private.lessons_learned_creation_queue enable row level security;
alter table sentinel_private.lessons_learned_creation_queue force row level security;
alter table sentinel_private.lessons_learned_creation_errors enable row level security;
alter table sentinel_private.lessons_learned_creation_errors force row level security;

revoke all on sentinel_private.lessons_learned_creation_queue
  from public, anon, authenticated, service_role;
revoke all on sentinel_private.lessons_learned_creation_errors
  from public, anon, authenticated, service_role;

create index lessons_learned_creation_queue_dispatch_idx
  on sentinel_private.lessons_learned_creation_queue(next_attempt_at, investigation_id);

create function sentinel_private.enqueue_lessons_learned_creation()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog, public, sentinel_private
as $$
begin
  if old.status is distinct from new.status and new.status = 'completed' then
    begin
      insert into sentinel_private.lessons_learned_creation_queue(
        investigation_id, organization_id
      ) values (new.id, new.organization_id)
      on conflict (investigation_id) do nothing;
    exception when others then
      begin
        insert into sentinel_private.lessons_learned_creation_errors(
          investigation_id, organization_id, stage, error_message
        ) values (
          new.id,
          new.organization_id,
          'enqueue',
          left(sqlerrm, 1000)
        );
      exception when others then
        raise warning 'Unable to log lessons learned enqueue failure for investigation %', new.id;
      end;
    end;
  end if;
  return new;
end;
$$;

create trigger lessons_learned_enqueue_creation
after update of status on public.investigations
for each row execute function sentinel_private.enqueue_lessons_learned_creation();

create function sentinel_private.process_lessons_learned_creation_queue()
returns integer
language plpgsql
security definer
set search_path = pg_catalog, public, sentinel_private
as $$
declare
  queued record;
  created_lesson_id uuid;
  processed integer := 0;
begin
  for queued in
    select queue.*
    from sentinel_private.lessons_learned_creation_queue queue
    where queue.next_attempt_at <= now()
      and queue.attempts < 5
    order by queue.created_at, queue.investigation_id
    for update skip locked
    limit 50
  loop
    begin
      select lesson.id
        into created_lesson_id
      from public.lessons_learned lesson
      where lesson.investigation_id = queued.investigation_id;

      if created_lesson_id is null then
        with department_items as (
          select
            incident.id as incident_id,
            case
              when jsonb_typeof(settings.departments) = 'array' then settings.departments
              when jsonb_typeof(settings.departments->'items') = 'array' then settings.departments->'items'
              when jsonb_typeof(settings.departments->'departments') = 'array' then settings.departments->'departments'
              else '[]'::jsonb
            end as items
          from public.incidents incident
          left join public.company_settings settings
            on settings.organization_id = incident.organization_id
          where incident.organization_id = queued.organization_id
        )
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
          coalesce(
            nullif(btrim(incident.title), ''),
            'Lessons Learned - ' || incident.reference_number
          ),
          'pending_approval',
          nullif(btrim(incident.incident_category), ''),
          nullif(btrim(coalesce(incident.severity, investigation.level)), ''),
          incident.site_id,
          department_match.department_id,
          facility.name,
          incident.occurred_at,
          nullif(btrim(investigation.investigation_summary), ''),
          nullif(btrim(investigation.conclusions), ''),
          nullif(btrim(investigation.immediate_causes), ''),
          nullif(btrim(concat_ws(
            E'\n\n',
            investigation.recommendations_summary,
            investigation.practical_actions
          )), ''),
          nullif(btrim(investigation.learning_from_incident), ''),
          nullif(btrim(incident.description), ''),
          nullif(btrim(concat_ws(
            E'\n\n',
            investigation.findings_summary,
            investigation.incident_analysis,
            investigation.contributing_factors
          )), '')
        from public.investigations investigation
        join public.incidents incident
          on incident.id = investigation.incident_id
         and incident.organization_id = investigation.organization_id
        left join public.facilities facility
          on facility.id = incident.facility_id
         and facility.organization_id = incident.organization_id
        left join department_items department_source
          on department_source.incident_id = incident.id
        left join lateral (
          select coalesce(
              nullif(item->>'id', ''),
              'legacy:department:' || lower(btrim(item->>'name'))
            ) as department_id
          from jsonb_array_elements(department_source.items) item
          where lower(btrim(item->>'name')) = lower(btrim(incident.department))
          limit 1
        ) department_match on true
        where investigation.id = queued.investigation_id
          and investigation.organization_id = queued.organization_id
          and investigation.status = 'completed'
        on conflict (investigation_id) do nothing
        returning id into created_lesson_id;
      end if;

      if created_lesson_id is not null then
        insert into public.lessons_learned_attachments (
          lesson_id,
          incident_evidence_id,
          file_name,
          file_type
        )
        select
          created_lesson_id,
          evidence.id,
          evidence.original_filename,
          evidence.mime_type
        from public.investigation_attachments linked
        join public.incident_evidence evidence
          on evidence.id = linked.incident_evidence_id
         and evidence.organization_id = linked.organization_id
        where linked.investigation_id = queued.investigation_id
          and linked.organization_id = queued.organization_id
        on conflict (lesson_id, incident_evidence_id) do update
        set file_name = excluded.file_name,
            file_type = excluded.file_type;
      end if;

      delete from sentinel_private.lessons_learned_creation_queue
      where investigation_id = queued.investigation_id;
      processed := processed + 1;
    exception when others then
      update sentinel_private.lessons_learned_creation_queue
      set attempts = attempts + 1,
          last_error = left(sqlerrm, 1000),
          next_attempt_at = now() + interval '1 minute'
      where investigation_id = queued.investigation_id;

      insert into sentinel_private.lessons_learned_creation_errors(
        investigation_id, organization_id, stage, error_message
      ) values (
        queued.investigation_id,
        queued.organization_id,
        'process',
        left(sqlerrm, 1000)
      );
    end;
  end loop;

  return processed;
end;
$$;

revoke all on function sentinel_private.enqueue_lessons_learned_creation()
  from public, anon, authenticated, service_role;
revoke all on function sentinel_private.process_lessons_learned_creation_queue()
  from public, anon, authenticated, service_role;

create extension if not exists pg_cron with schema pg_catalog;
do $$
declare existing_job record;
begin
  for existing_job in
    select jobid
    from cron.job
    where jobname = 'lessons-learned-creation'
  loop
    perform cron.unschedule(existing_job.jobid);
  end loop;
  perform cron.schedule(
    'lessons-learned-creation',
    '* * * * *',
    'select sentinel_private.process_lessons_learned_creation_queue()'
  );
end;
$$;

notify pgrst, 'reload schema';
