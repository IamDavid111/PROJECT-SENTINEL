create extension if not exists pg_net;

alter table public.compliance_email_log
  drop constraint if exists compliance_email_log_status_check,
  drop constraint if exists compliance_email_log_check,
  drop constraint if exists compliance_email_log_delivery_check,
  drop constraint if exists compliance_email_log_attempts_check;

alter table public.compliance_email_log
  add column if not exists attempts integer not null default 0,
  add column if not exists locked_at timestamptz,
  add column if not exists days_left_snapshot integer;

alter table public.compliance_email_log
  alter column status set default 'queued',
  add constraint compliance_email_log_status_check
    check (status in ('queued', 'sent', 'failed', 'bounced', 'skipped')),
  add constraint compliance_email_log_delivery_check
    check (
      status in ('queued', 'sent', 'skipped', 'bounced')
      or error_message is not null
    ),
  add constraint compliance_email_log_attempts_check
    check (attempts between 0 and 3);

create index if not exists compliance_email_log_dispatch_idx
  on public.compliance_email_log (status, sent_at, id)
  where status = 'queued';

create or replace function public.determine_compliance_reminder_milestone(
  p_days_left integer,
  p_intervals_days integer[],
  p_processed_intervals integer[] default array[]::integer[],
  p_sent_intervals integer[] default array[]::integer[]
)
returns table (
  selected_interval integer,
  selected_milestone text,
  skipped_intervals integer[]
)
language sql
immutable
strict
set search_path = public, pg_temp
as $$
  with available as (
    select distinct interval_day
    from unnest(coalesce(p_intervals_days, array[60, 45, 30, 15, 7])) interval_day
    where interval_day > 0
      and interval_day >= greatest(p_days_left, 0)
      and interval_day <> all(coalesce(p_processed_intervals, array[]::integer[]))
  ), sent_floor as (
    select min(interval_day) as interval_day
    from unnest(coalesce(p_sent_intervals, array[]::integer[])) interval_day
  ), eligible as (
    select available.interval_day
    from available
    cross join sent_floor
    where sent_floor.interval_day is null
       or available.interval_day <= sent_floor.interval_day
  ), choice as (
    select min(interval_day) as interval_day from eligible
  )
  select
    case
      when p_days_left = 0 then 0
      when p_days_left < 0 then null
      else choice.interval_day
    end,
    case
      when p_days_left = 0 then 'expiry_day'
      when p_days_left < 0 then null
      when choice.interval_day is not null then choice.interval_day::text || '_days_before'
    end,
    case
      when p_days_left < 0 then array[]::integer[]
      when p_days_left = 0 then coalesce(array(select interval_day from available order by interval_day desc), array[]::integer[])
      else coalesce(array(select available.interval_day from available
        where choice.interval_day is null or available.interval_day > choice.interval_day
        order by available.interval_day desc), array[]::integer[])
    end
  from choice
  cross join sent_floor;
$$;

revoke all on function public.determine_compliance_reminder_milestone(integer, integer[], integer[], integer[]) from public, anon;
grant execute on function public.determine_compliance_reminder_milestone(integer, integer[], integer[], integer[]) to authenticated, service_role;

create or replace function public.evaluate_compliance_reminders(
  p_compliance_id uuid default null,
  p_organization_id uuid default null,
  p_batch_size integer default 100
)
returns integer
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  inserted_count integer;
  batch_limit integer := least(greatest(coalesce(p_batch_size, 100), 1), 200);
  lagos_today date := (now() at time zone 'Africa/Lagos')::date;
begin
  with active_items as materialized (
    select
      obligation.id as compliance_id,
      obligation.organization_id,
      obligation.obligation_name,
      version.expiry_date,
      version.expiry_date - lagos_today as days_left,
      coalesce(settings.intervals_days, array[60, 45, 30, 15, 7]) as intervals_days
    from public.legal_compliance_obligations obligation
    join public.legal_compliance_obligation_versions version
      on version.obligation_id = obligation.id
     and version.organization_id = obligation.organization_id
     and version.is_active
     and version.lifecycle_status = 'active'
    left join public.compliance_reminder_settings settings
      on settings.organization_id = obligation.organization_id
    where obligation.deleted_at is null
      and version.expiry_date is not null
      and (p_compliance_id is null or obligation.id = p_compliance_id)
      and (p_organization_id is null or obligation.organization_id = p_organization_id)
  ), responsible_recipients as (
    select
      active.compliance_id,
      active.organization_id,
      active.expiry_date,
      active.days_left,
      active.intervals_days,
      person.name as recipient_name,
      lower(btrim(person.email)) as recipient_email
    from active_items active
    join public.compliance_responsible_persons person
      on person.compliance_id = active.compliance_id
    where active.days_left >= 0

    union all

    select
      active.compliance_id,
      active.organization_id,
      active.expiry_date,
      active.days_left,
      active.intervals_days,
      profile.full_name as recipient_name,
      lower(btrim(auth_user.email)) as recipient_email
    from active_items active
    join public.legal_compliance_obligation_versions version
      on version.obligation_id = active.compliance_id
     and version.organization_id = active.organization_id
     and version.is_active
     and version.lifecycle_status = 'active'
    join public.profiles profile
      on profile.id = version.responsible_person_id
     and profile.organization_id = active.organization_id
     and profile.account_status = 'active'
    join auth.users auth_user on auth_user.id = profile.id
    where active.days_left >= 0
      and auth_user.email is not null
      and not exists (
        select 1
        from public.compliance_responsible_persons person
        where person.compliance_id = active.compliance_id
      )
  ), reminder_history as (
    select
      recipient.compliance_id,
      recipient.recipient_email,
      recipient.expiry_date,
      coalesce(array_agg(
        (regexp_match(log.milestone, '^([0-9]+)_days_before$'))[1]::integer
        order by log.sent_at
      ) filter (
        where log.milestone ~ '^[0-9]+_days_before$'
          and log.status <> 'bounced'
      ), array[]::integer[]) as processed_intervals,
      coalesce(array_agg(
        (regexp_match(log.milestone, '^([0-9]+)_days_before$'))[1]::integer
        order by log.sent_at
      ) filter (
        where log.milestone ~ '^[0-9]+_days_before$'
          and log.status = 'sent'
      ), array[]::integer[]) as sent_intervals
    from responsible_recipients recipient
    left join public.compliance_email_log log
      on log.compliance_id = recipient.compliance_id
     and lower(log.recipient_email) = recipient.recipient_email
     and log.expiry_date_snapshot = recipient.expiry_date
     and log.type = 'reminder'
    group by recipient.compliance_id, recipient.recipient_email, recipient.expiry_date
  ), reminder_decisions as (
    select
      recipient.*,
      decision.selected_interval,
      decision.selected_milestone,
      decision.skipped_intervals
    from responsible_recipients recipient
    left join reminder_history history
      on history.compliance_id = recipient.compliance_id
     and history.recipient_email = recipient.recipient_email
     and history.expiry_date = recipient.expiry_date
    cross join lateral public.determine_compliance_reminder_milestone(
      recipient.days_left,
      recipient.intervals_days,
      coalesce(history.processed_intervals, array[]::integer[]),
      coalesce(history.sent_intervals, array[]::integer[])
    ) decision
    where recipient.days_left >= 0
      and (
        decision.selected_milestone is not null
        or cardinality(decision.skipped_intervals) > 0
      )
  ), escalation_decisions as (
    select
      active.compliance_id,
      active.organization_id,
      active.expiry_date,
      active.days_left,
      contact.name as recipient_name,
      lower(btrim(contact.email)) as recipient_email,
      'escalation'::text as selected_milestone
    from active_items active
    join public.compliance_escalation_contact contact
      on contact.compliance_id = active.compliance_id
    where active.days_left < 0
      and contact.email is not null
  ), reminder_evaluations as (
    select
      decision.compliance_id,
      decision.organization_id,
      decision.expiry_date,
      decision.days_left,
      decision.recipient_name,
      decision.recipient_email,
      decision.selected_milestone,
      decision.skipped_intervals,
      'reminder'::text as type
    from reminder_decisions decision
  ), escalation_evaluations as (
    select
      escalation.compliance_id,
      escalation.organization_id,
      escalation.expiry_date,
      escalation.days_left,
      escalation.recipient_name,
      escalation.recipient_email,
      escalation.selected_milestone,
      array[]::integer[] as skipped_intervals,
      'escalation'::text as type
    from escalation_decisions escalation
  ), limited_evaluations as (
    select evaluation.*
    from (
      select * from reminder_evaluations
      union all
      select * from escalation_evaluations
    ) evaluation
    where (
      evaluation.selected_milestone is not null
      or cardinality(evaluation.skipped_intervals) > 0
    )
      and (
        (
          evaluation.selected_milestone is not null
          and not exists (
            select 1
            from public.compliance_email_log log
            where log.compliance_id = evaluation.compliance_id
              and lower(log.recipient_email) = evaluation.recipient_email
              and log.milestone = evaluation.selected_milestone
              and log.expiry_date_snapshot = evaluation.expiry_date
          )
        )
        or exists (
          select 1
          from unnest(evaluation.skipped_intervals) skipped_interval
          where not exists (
            select 1
            from public.compliance_email_log log
            where log.compliance_id = evaluation.compliance_id
              and lower(log.recipient_email) = evaluation.recipient_email
              and log.milestone = skipped_interval::text || '_days_before'
              and log.expiry_date_snapshot = evaluation.expiry_date
          )
        )
      )
    order by evaluation.expiry_date, evaluation.compliance_id, evaluation.recipient_email
    limit batch_limit
  ), all_events as (
    select
      evaluation.compliance_id,
      evaluation.organization_id,
      evaluation.expiry_date,
      evaluation.days_left,
      evaluation.recipient_name,
      evaluation.recipient_email,
      evaluation.selected_milestone as milestone,
      evaluation.type,
      1 as priority,
      'queued'::text as status
    from limited_evaluations evaluation
    where evaluation.selected_milestone is not null

    union all

    select
      evaluation.compliance_id,
      evaluation.organization_id,
      evaluation.expiry_date,
      evaluation.days_left,
      evaluation.recipient_name,
      evaluation.recipient_email,
      interval_day::text || '_days_before' as milestone,
      evaluation.type,
      2 as priority,
      'skipped'::text as status
    from limited_evaluations evaluation
    cross join lateral unnest(evaluation.skipped_intervals) interval_day
  ), new_events as (
    select *
    from all_events event
    where not exists (
      select 1
      from public.compliance_email_log log
      where log.compliance_id = event.compliance_id
        and lower(log.recipient_email) = event.recipient_email
        and log.milestone = event.milestone
        and log.expiry_date_snapshot = event.expiry_date
    )
  )
  insert into public.compliance_email_log (
    compliance_id,
    recipient_name,
    recipient_email,
    milestone,
    type,
    status,
    error_message,
    expiry_date_snapshot,
    days_left_snapshot
  )
  select
    event.compliance_id,
    event.recipient_name,
    event.recipient_email,
    event.milestone,
    event.type,
    event.status,
    case when event.status = 'failed' then 'delivery_pending' else null end,
    event.expiry_date,
    event.days_left
  from new_events event
  order by event.priority, event.expiry_date, event.compliance_id, event.recipient_email, event.milestone
  on conflict (send_key) do nothing;

  get diagnostics inserted_count = row_count;
  return inserted_count;
end;
$$;

revoke all on function public.evaluate_compliance_reminders(uuid, uuid, integer) from public, anon, authenticated;
grant execute on function public.evaluate_compliance_reminders(uuid, uuid, integer) to service_role;

drop function if exists public.claim_compliance_reminder_emails(integer);
create or replace function public.claim_compliance_reminder_emails(
  p_compliance_id uuid default null,
  p_organization_id uuid default null,
  p_batch_size integer default 25
)
returns table (
  email_log_id uuid,
  compliance_id uuid,
  organization_name text,
  obligation_name text,
  recipient_name text,
  recipient_email text,
  milestone text,
  type text,
  expiry_date date,
  days_left integer,
  responsible_names text
)
language plpgsql
volatile
security definer
set search_path = public, pg_temp
as $$
declare
  batch_limit integer := least(greatest(coalesce(p_batch_size, 25), 1), 50);
begin
  update public.compliance_email_log log
  set status = 'skipped',
    locked_at = null
  where log.status = 'queued'
    and (p_compliance_id is null or log.compliance_id = p_compliance_id)
    and (
      p_organization_id is null
      or exists (
        select 1
        from public.legal_compliance_obligations scoped_obligation
        where scoped_obligation.id = log.compliance_id
          and scoped_obligation.organization_id = p_organization_id
      )
    )
    and not exists (
      select 1
      from public.legal_compliance_obligations obligation
      join public.legal_compliance_obligation_versions version
        on version.obligation_id = obligation.id
       and version.organization_id = obligation.organization_id
       and version.is_active
       and version.lifecycle_status = 'active'
      where obligation.id = log.compliance_id
        and obligation.deleted_at is null
        and version.expiry_date = log.expiry_date_snapshot
        and (
          (
            log.type = 'reminder'
            and exists (
              select 1
              from public.compliance_responsible_persons person
              where person.compliance_id = log.compliance_id
                and lower(person.email) = lower(log.recipient_email)
            )
          )
          or (
            log.type = 'escalation'
            and exists (
              select 1
              from public.compliance_escalation_contact contact
              where contact.compliance_id = log.compliance_id
                and contact.email is not null
                and lower(contact.email) = lower(log.recipient_email)
            )
          )
          or (
            log.type = 'reminder'
            and not exists (
              select 1
              from public.compliance_responsible_persons person
              where person.compliance_id = log.compliance_id
            )
            and exists (
              select 1
              from public.profiles profile
              join auth.users auth_user on auth_user.id = profile.id
              where profile.id = version.responsible_person_id
                and profile.organization_id = version.organization_id
                and lower(auth_user.email) = lower(log.recipient_email)
            )
          )
        )
    );

  return query
  update public.compliance_email_log log
  set locked_at = now()
  where log.id in (
    select pending.id
    from public.compliance_email_log pending
    where pending.status = 'queued'
      and (p_compliance_id is null or pending.compliance_id = p_compliance_id)
      and (
        p_organization_id is null
        or exists (
          select 1
          from public.legal_compliance_obligations scoped_obligation
          where scoped_obligation.id = pending.compliance_id
            and scoped_obligation.organization_id = p_organization_id
        )
      )
      and (pending.locked_at is null or pending.locked_at < now() - interval '5 minutes')
    order by pending.sent_at, pending.id
    limit batch_limit
    for update skip locked
  )
  returning
    log.id,
    log.compliance_id,
    (
      select organization.company_name
      from public.legal_compliance_obligations obligation
      join public.organizations organization
        on organization.id = obligation.organization_id
      where obligation.id = log.compliance_id
    ),
    (
      select obligation.obligation_name
      from public.legal_compliance_obligations obligation
      where obligation.id = log.compliance_id
    ),
    log.recipient_name,
    log.recipient_email,
    log.milestone,
    log.type,
    log.expiry_date_snapshot,
    log.days_left_snapshot,
    coalesce((
      select string_agg(person.name, ', ' order by person.name)
      from public.compliance_responsible_persons person
      where person.compliance_id = log.compliance_id
    ), (
      select profile.full_name
      from public.legal_compliance_obligation_versions version
      join public.profiles profile on profile.id = version.responsible_person_id
      where version.obligation_id = log.compliance_id
        and version.is_active
        and version.lifecycle_status = 'active'
    ));
end;
$$;

create or replace function public.complete_compliance_reminder_email(
  p_email_log_id uuid,
  p_succeeded boolean,
  p_attempts integer,
  p_error text default null
)
returns void
language plpgsql
volatile
security definer
set search_path = public, pg_temp
as $$
begin
  update public.compliance_email_log
  set status = case when p_succeeded then 'sent' else 'failed' end,
    attempts = greatest(0, least(coalesce(p_attempts, 1), 3)),
    error_message = case when p_succeeded then null else left(coalesce(p_error, 'delivery_failed'), 2000) end,
    sent_at = now(),
    locked_at = null
  where id = p_email_log_id
    and status = 'queued'
    and locked_at is not null;
  if not found then
    raise exception 'Compliance email claim was not found' using errcode = 'P0002';
  end if;
end;
$$;

revoke all on function public.claim_compliance_reminder_emails(uuid, uuid, integer) from public, anon, authenticated;
revoke all on function public.complete_compliance_reminder_email(uuid, boolean, integer, text) from public, anon, authenticated;
grant execute on function public.claim_compliance_reminder_emails(uuid, uuid, integer) to service_role;
grant execute on function public.complete_compliance_reminder_email(uuid, boolean, integer, text) to service_role;

create or replace function sentinel_private.invoke_compliance_reminder_dispatch(
  p_body jsonb default '{}'::jsonb
)
returns bigint
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  dispatcher_url text;
  dispatch_secret text;
begin
  select decrypted_secret into dispatcher_url
  from vault.decrypted_secrets
  where name = 'compliance_reminder_dispatch_function_url';
  select decrypted_secret into dispatch_secret
  from vault.decrypted_secrets
  where name = 'compliance_reminder_dispatch_secret';
  if dispatcher_url is null or dispatch_secret is null then
    raise exception 'Compliance reminder dispatcher Vault secrets are not configured';
  end if;

  return net.http_post(
    url := dispatcher_url,
    headers := jsonb_build_object(
      'Content-Type', 'application/json',
      'x-compliance-reminder-secret', dispatch_secret
    ),
    body := coalesce(p_body, '{}'::jsonb),
    timeout_milliseconds := 10000
  );
end;
$$;
revoke all on function sentinel_private.invoke_compliance_reminder_dispatch(jsonb)
  from public, anon, authenticated, service_role;

create or replace function public.request_compliance_reminder_evaluation(
  p_compliance_id uuid default null,
  p_organization_id uuid default null
)
returns void
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  target_organization_id uuid;
begin
  if p_compliance_id is null and p_organization_id is null then
    raise exception 'A compliance item or organization is required' using errcode = '22023';
  end if;
  if p_compliance_id is not null then
    select organization_id into target_organization_id
    from public.legal_compliance_obligations
    where id = p_compliance_id and deleted_at is null;
    if target_organization_id is null then
      raise exception 'Compliance item not found' using errcode = 'P0002';
    end if;
  else
    target_organization_id := p_organization_id;
  end if;

  if auth.uid() is null or not (
    public.has_org_permission(target_organization_id, 'manage_legal_compliance_obligations')
    or (
      p_compliance_id is not null
      and public.has_org_permission(target_organization_id, 'update_compliance')
    )
  ) then
    raise exception 'Compliance reminder evaluation permission is required' using errcode = '42501';
  end if;

  perform sentinel_private.invoke_compliance_reminder_dispatch(
    jsonb_build_object(
      'complianceId', p_compliance_id,
      'organizationId', p_organization_id
    )
  );
end;
$$;
revoke all on function public.request_compliance_reminder_evaluation(uuid, uuid) from public, anon;
grant execute on function public.request_compliance_reminder_evaluation(uuid, uuid) to authenticated;

do $$
declare
  existing_job record;
begin
  for existing_job in
    select jobid
    from cron.job
    where jobname in ('legal-compliance-expiry-alerts', 'compliance-reminder-daily')
  loop
    perform cron.unschedule(existing_job.jobid);
  end loop;

  perform cron.schedule(
    'compliance-reminder-daily',
    '0 5 * * *',
    'select sentinel_private.invoke_compliance_reminder_dispatch()'
  );
end;
$$;

notify pgrst, 'reload schema';
