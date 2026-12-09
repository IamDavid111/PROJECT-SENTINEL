create table public.compliance_responsible_persons (
  id uuid primary key default gen_random_uuid(),
  compliance_id uuid not null references public.legal_compliance_obligations(id) on delete cascade,
  user_id uuid references auth.users(id) on delete set null,
  name text not null check (length(btrim(name)) between 1 and 200),
  email text not null check (length(btrim(email)) between 3 and 320),
  created_at timestamptz not null default now()
);

create unique index compliance_responsible_person_email_uidx
  on public.compliance_responsible_persons (compliance_id, lower(email));
create index compliance_responsible_person_compliance_idx
  on public.compliance_responsible_persons (compliance_id);

create table public.compliance_escalation_contact (
  compliance_id uuid primary key references public.legal_compliance_obligations(id) on delete cascade,
  user_id uuid references auth.users(id) on delete set null,
  name text,
  email text,
  check (
    (name is null and email is null)
    or (
      length(btrim(coalesce(name, ''))) between 1 and 200
      and length(btrim(coalesce(email, ''))) between 3 and 320
    )
  )
);

create table public.compliance_reminder_settings (
  organization_id uuid primary key references public.organizations(id) on delete cascade,
  intervals_days integer[] not null default array[60, 45, 30, 15, 7],
  created_at timestamptz not null default now(),
  check (
    cardinality(intervals_days) between 1 and 20
    and array_position(intervals_days, null) is null
    and 0 < all(intervals_days)
  )
);

create table public.compliance_renewals (
  id uuid primary key default gen_random_uuid(),
  compliance_id uuid not null references public.legal_compliance_obligations(id) on delete cascade,
  evidence_file_reference text not null check (length(btrim(evidence_file_reference)) > 0),
  previous_expiry_date date,
  new_expiry_date date not null,
  renewed_by uuid not null references auth.users(id) on delete restrict,
  created_at timestamptz not null default now()
);

create index compliance_renewals_compliance_created_idx
  on public.compliance_renewals (compliance_id, created_at desc);

create table public.compliance_email_log (
  id uuid primary key default gen_random_uuid(),
  compliance_id uuid not null references public.legal_compliance_obligations(id) on delete cascade,
  recipient_name text not null check (length(btrim(recipient_name)) between 1 and 200),
  recipient_email text not null check (length(btrim(recipient_email)) between 3 and 320),
  milestone text not null check (length(btrim(milestone)) between 1 and 100),
  type text not null check (type in ('reminder', 'escalation')),
  sent_at timestamptz not null default now(),
  status text not null check (status in ('sent', 'failed', 'bounced')),
  error_message text,
  expiry_date_snapshot date not null,
  send_key text not null default '' unique,
  check (status = 'sent' or error_message is not null)
);

create index compliance_email_log_compliance_sent_idx
  on public.compliance_email_log (compliance_id, sent_at desc);
create index legal_compliance_expiry_date_idx
  on public.legal_compliance_obligation_versions (expiry_date);

create or replace function public.set_compliance_email_send_key()
returns trigger
language plpgsql
set search_path = public, pg_temp
as $$
begin
  new.send_key :=
    new.compliance_id::text || ':' ||
    lower(new.recipient_email) || ':' ||
    new.milestone || ':' ||
    new.expiry_date_snapshot::text;
  return new;
end;
$$;
revoke all on function public.set_compliance_email_send_key() from public, anon, authenticated, service_role;

create trigger compliance_email_log_set_send_key
before insert or update of compliance_id, recipient_email, milestone, expiry_date_snapshot
on public.compliance_email_log
for each row execute function public.set_compliance_email_send_key();

create or replace function public.validate_compliance_platform_user()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  target_user_id uuid;
  target_organization_id uuid;
begin
  if tg_table_name = 'compliance_renewals' then
    target_user_id := new.renewed_by;
  else
    target_user_id := new.user_id;
  end if;

  if target_user_id is null then
    return new;
  end if;

  select obligation.organization_id into target_organization_id
  from public.legal_compliance_obligations obligation
  where obligation.id = new.compliance_id
    and obligation.deleted_at is null;
  if target_organization_id is null then
    raise exception 'Compliance item not found' using errcode = 'P0002';
  end if;

  if not exists (
    select 1
    from public.profiles profile
    join public.memberships membership
      on membership.user_id = profile.id
     and membership.organization_id = profile.organization_id
    where profile.id = target_user_id
      and profile.organization_id = target_organization_id
      and profile.account_status = 'active'
  ) then
    raise exception 'Platform user must be an active member of the compliance organization'
      using errcode = '22023';
  end if;

  return new;
end;
$$;
revoke all on function public.validate_compliance_platform_user() from public, anon, authenticated, service_role;

create trigger compliance_responsible_persons_validate_user
before insert or update of compliance_id, user_id
on public.compliance_responsible_persons
for each row execute function public.validate_compliance_platform_user();

create trigger compliance_escalation_contact_validate_user
before insert or update of compliance_id, user_id
on public.compliance_escalation_contact
for each row execute function public.validate_compliance_platform_user();

create trigger compliance_renewals_validate_user
before insert or update of compliance_id, renewed_by
on public.compliance_renewals
for each row execute function public.validate_compliance_platform_user();

alter table public.compliance_responsible_persons enable row level security;
alter table public.compliance_escalation_contact enable row level security;
alter table public.compliance_reminder_settings enable row level security;
alter table public.compliance_renewals enable row level security;
alter table public.compliance_email_log enable row level security;

revoke all on public.compliance_responsible_persons from public, anon, authenticated;
revoke all on public.compliance_escalation_contact from public, anon, authenticated;
revoke all on public.compliance_reminder_settings from public, anon, authenticated;
revoke all on public.compliance_renewals from public, anon, authenticated;
revoke all on public.compliance_email_log from public, anon, authenticated;

grant select, insert, update, delete on public.compliance_responsible_persons to authenticated;
grant select, insert, update, delete on public.compliance_escalation_contact to authenticated;
grant select, insert, update, delete on public.compliance_reminder_settings to authenticated;
grant select, insert, update, delete on public.compliance_renewals to authenticated;
grant select on public.compliance_email_log to authenticated;
grant all on public.compliance_responsible_persons to service_role;
grant all on public.compliance_escalation_contact to service_role;
grant all on public.compliance_reminder_settings to service_role;
grant all on public.compliance_renewals to service_role;
grant all on public.compliance_email_log to service_role;

create policy compliance_responsible_persons_select on public.compliance_responsible_persons
for select to authenticated
using (
  exists (
    select 1
    from public.legal_compliance_obligations obligation
    where obligation.id = compliance_responsible_persons.compliance_id
      and (
        public.has_org_permission(obligation.organization_id, 'view_legal_compliance_register')
        or public.has_org_permission(obligation.organization_id, 'manage_legal_compliance_obligations')
      )
  )
);
create policy compliance_responsible_persons_manage on public.compliance_responsible_persons
for all to authenticated
using (
  exists (
    select 1
    from public.legal_compliance_obligations obligation
    where obligation.id = compliance_responsible_persons.compliance_id
      and public.has_org_permission(obligation.organization_id, 'manage_legal_compliance_obligations')
  )
)
with check (
  exists (
    select 1
    from public.legal_compliance_obligations obligation
    where obligation.id = compliance_responsible_persons.compliance_id
      and public.has_org_permission(obligation.organization_id, 'manage_legal_compliance_obligations')
  )
);

create policy compliance_escalation_contact_select on public.compliance_escalation_contact
for select to authenticated
using (
  exists (
    select 1
    from public.legal_compliance_obligations obligation
    where obligation.id = compliance_escalation_contact.compliance_id
      and (
        public.has_org_permission(obligation.organization_id, 'view_legal_compliance_register')
        or public.has_org_permission(obligation.organization_id, 'manage_legal_compliance_obligations')
      )
  )
);
create policy compliance_escalation_contact_manage on public.compliance_escalation_contact
for all to authenticated
using (
  exists (
    select 1
    from public.legal_compliance_obligations obligation
    where obligation.id = compliance_escalation_contact.compliance_id
      and public.has_org_permission(obligation.organization_id, 'manage_legal_compliance_obligations')
  )
)
with check (
  exists (
    select 1
    from public.legal_compliance_obligations obligation
    where obligation.id = compliance_escalation_contact.compliance_id
      and public.has_org_permission(obligation.organization_id, 'manage_legal_compliance_obligations')
  )
);

create policy compliance_reminder_settings_select on public.compliance_reminder_settings
for select to authenticated
using (
  public.has_org_permission(organization_id, 'view_legal_compliance_register')
  or public.has_org_permission(organization_id, 'manage_legal_compliance_obligations')
);
create policy compliance_reminder_settings_manage on public.compliance_reminder_settings
for all to authenticated
using (public.has_org_permission(organization_id, 'manage_legal_compliance_obligations'))
with check (public.has_org_permission(organization_id, 'manage_legal_compliance_obligations'));

create policy compliance_renewals_select on public.compliance_renewals
for select to authenticated
using (
  exists (
    select 1
    from public.legal_compliance_obligations obligation
    where obligation.id = compliance_renewals.compliance_id
      and (
        public.has_org_permission(obligation.organization_id, 'view_legal_compliance_register')
        or public.has_org_permission(obligation.organization_id, 'manage_legal_compliance_obligations')
      )
  )
);
create policy compliance_renewals_manage on public.compliance_renewals
for all to authenticated
using (
  exists (
    select 1
    from public.legal_compliance_obligations obligation
    where obligation.id = compliance_renewals.compliance_id
      and public.has_org_permission(obligation.organization_id, 'manage_legal_compliance_obligations')
  )
)
with check (
  exists (
    select 1
    from public.legal_compliance_obligations obligation
    where obligation.id = compliance_renewals.compliance_id
      and public.has_org_permission(obligation.organization_id, 'manage_legal_compliance_obligations')
  )
);

create policy compliance_email_log_select on public.compliance_email_log
for select to authenticated
using (
  exists (
    select 1
    from public.legal_compliance_obligations obligation
    where obligation.id = compliance_email_log.compliance_id
      and (
        public.has_org_permission(obligation.organization_id, 'view_legal_compliance_register')
        or public.has_org_permission(obligation.organization_id, 'manage_legal_compliance_obligations')
      )
  )
);

notify pgrst, 'reload schema';
