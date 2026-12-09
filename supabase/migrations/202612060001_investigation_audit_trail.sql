create table sentinel_private.investigation_audit_queue (
  id bigint generated always as identity primary key,
  organization_id uuid not null,
  incident_id uuid not null,
  investigation_id uuid not null,
  actor_id uuid,
  action text not null check (action in ('viewed', 'edited', 'claimed', 'closed', 'reopened')),
  occurred_at timestamptz not null default now(),
  foreign key (incident_id, organization_id)
    references public.incidents(id, organization_id) on delete cascade,
  foreign key (investigation_id, organization_id)
    references public.investigations(id, organization_id) on delete cascade,
  foreign key (actor_id, organization_id)
    references public.profiles(id, organization_id) on delete set null
);

create table sentinel_private.investigation_audit_logs (
  id bigint generated always as identity primary key,
  organization_id uuid not null,
  incident_id uuid not null,
  investigation_id uuid not null,
  actor_id uuid,
  action text not null check (action in ('viewed', 'edited', 'claimed', 'closed', 'reopened')),
  occurred_at timestamptz not null,
  created_at timestamptz not null default now(),
  foreign key (incident_id, organization_id)
    references public.incidents(id, organization_id) on delete cascade,
  foreign key (investigation_id, organization_id)
    references public.investigations(id, organization_id) on delete cascade,
  foreign key (actor_id, organization_id)
    references public.profiles(id, organization_id) on delete set null
);

alter table sentinel_private.investigation_audit_queue enable row level security;
alter table sentinel_private.investigation_audit_queue force row level security;
alter table sentinel_private.investigation_audit_logs enable row level security;
alter table sentinel_private.investigation_audit_logs force row level security;
revoke all on sentinel_private.investigation_audit_queue from public, anon, authenticated, service_role;
revoke all on sentinel_private.investigation_audit_logs from public, anon, authenticated, service_role;

create index investigation_audit_logs_incident_created_idx
  on sentinel_private.investigation_audit_logs(incident_id, occurred_at desc);
create index investigation_audit_queue_created_idx
  on sentinel_private.investigation_audit_queue(occurred_at, id);

create function sentinel_private.process_investigation_audit_queue()
returns integer
language plpgsql
security definer
set search_path = pg_catalog, sentinel_private
as $$
declare processed integer;
begin
  with batch as (
    delete from sentinel_private.investigation_audit_queue queued
    where queued.id in (
      select next.id
      from sentinel_private.investigation_audit_queue next
      order by next.id
      for update skip locked
      limit 500
    )
    returning queued.organization_id, queued.incident_id, queued.investigation_id,
      queued.actor_id, queued.action, queued.occurred_at
  ),
  inserted as (
    insert into sentinel_private.investigation_audit_logs(
      organization_id, incident_id, investigation_id, actor_id, action, occurred_at
    )
    select organization_id, incident_id, investigation_id, actor_id, action, occurred_at
    from batch
    returning 1
  )
  select count(*)::integer into processed from inserted;
  return processed;
end;
$$;
revoke all on function sentinel_private.process_investigation_audit_queue()
  from public, anon, authenticated, service_role;

create function sentinel_private.enqueue_investigation_audit_change()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog, sentinel_private, public
as $$
declare actor uuid := auth.uid();
begin
  if old.claimed_by is distinct from new.claimed_by
    and new.claimed_by is not null then
    insert into sentinel_private.investigation_audit_queue(
      organization_id, incident_id, investigation_id, actor_id, action
    ) values (new.organization_id, new.incident_id, new.id, actor, 'claimed');
  end if;
  if old.status is distinct from new.status and new.status = 'completed' then
    insert into sentinel_private.investigation_audit_queue(
      organization_id, incident_id, investigation_id, actor_id, action
    ) values (new.organization_id, new.incident_id, new.id, actor, 'closed');
  elsif old.status is distinct from new.status
    and old.status = 'completed' and new.status = 'assigned' then
    insert into sentinel_private.investigation_audit_queue(
      organization_id, incident_id, investigation_id, actor_id, action
    ) values (new.organization_id, new.incident_id, new.id, actor, 'reopened');
  end if;
  if old.investigation_summary is distinct from new.investigation_summary
    or old.findings_summary is distinct from new.findings_summary
    or old.conclusions is distinct from new.conclusions
    or old.incident_analysis is distinct from new.incident_analysis
    or old.recommendations_summary is distinct from new.recommendations_summary
    or old.practical_actions is distinct from new.practical_actions
    or old.learning_from_incident is distinct from new.learning_from_incident
    or old.witness_statement is distinct from new.witness_statement
    or old.immediate_causes is distinct from new.immediate_causes
    or old.root_cause_method is distinct from new.root_cause_method
    or old.root_cause_breakdown is distinct from new.root_cause_breakdown
    or old.root_causes_summary is distinct from new.root_causes_summary
    or old.contributing_factors is distinct from new.contributing_factors then
    insert into sentinel_private.investigation_audit_queue(
      organization_id, incident_id, investigation_id, actor_id, action
    ) values (new.organization_id, new.incident_id, new.id, actor, 'edited');
  end if;
  return new;
end;
$$;
revoke all on function sentinel_private.enqueue_investigation_audit_change()
  from public, anon, authenticated, service_role;
create trigger investigations_audit_changes
  after update on public.investigations
  for each row execute function sentinel_private.enqueue_investigation_audit_change();

create function public.get_investigation_audit(target_investigation_id uuid)
returns jsonb
language plpgsql
volatile
security definer
set search_path = pg_catalog, public, sentinel_private
as $$
declare
  investigation_row public.investigations;
  actor uuid := auth.uid();
  can_administer boolean;
begin
  select investigation.* into investigation_row
  from public.investigations investigation
  where investigation.id = target_investigation_id;
  if not found or not public.can_view_investigation(
    investigation_row.organization_id, investigation_row.id
  ) then
    raise exception 'Not authorized to view this investigation' using errcode = '42501';
  end if;

  insert into sentinel_private.investigation_audit_queue(
    organization_id, incident_id, investigation_id, actor_id, action
  ) values (
    investigation_row.organization_id, investigation_row.incident_id,
    investigation_row.id, actor, 'viewed'
  );

  can_administer := public.is_investigation_administrator(investigation_row.organization_id);
  return jsonb_build_object(
    'allowed', can_administer,
    'entries', case when can_administer then coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', log.id,
        'userId', log.actor_id,
        'fullName', profile.full_name,
        'action', log.action,
        'incidentId', log.incident_id,
        'occurredAt', log.occurred_at
      ) order by log.occurred_at desc, log.id desc)
      from sentinel_private.investigation_audit_logs log
      left join public.profiles profile
        on profile.id = log.actor_id
        and profile.organization_id = log.organization_id
      where log.investigation_id = investigation_row.id
        and log.organization_id = investigation_row.organization_id
    ), '[]'::jsonb) else '[]'::jsonb end
  );
end;
$$;
revoke all on function public.get_investigation_audit(uuid) from public, anon, service_role;
grant execute on function public.get_investigation_audit(uuid) to authenticated;

create extension if not exists pg_cron with schema pg_catalog;
do $$
declare existing_job record;
begin
  for existing_job in
    select jobid from cron.job where jobname = 'sentinel-investigation-audit'
  loop
    perform cron.unschedule(existing_job.jobid);
  end loop;
  perform cron.schedule(
    'sentinel-investigation-audit',
    '* * * * *',
    'select sentinel_private.process_investigation_audit_queue()'
  );
end;
$$;

notify pgrst, 'reload schema';
