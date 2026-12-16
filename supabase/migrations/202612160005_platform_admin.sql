-- Platform administrator ("man behind the application") foundation.
-- Platform admins are auth accounts with no company profile or membership. They use a
-- separate console, see only company-level statistics by default, and need a company
-- issued, time-boxed token before any anonymous report data is readable.

create table if not exists public.platform_admins (
  user_id uuid primary key references auth.users(id) on delete cascade,
  email text not null unique,
  full_name text,
  must_change_password boolean not null default true,
  created_at timestamptz not null default now(),
  created_by uuid references auth.users(id) on delete set null
);
alter table public.platform_admins enable row level security;
revoke all on table public.platform_admins from public, anon, authenticated, service_role;

create table if not exists public.platform_access_requests (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id) on delete cascade,
  requested_by uuid not null references auth.users(id) on delete cascade,
  token_hash text not null,
  status text not null default 'pending' check (status in ('pending', 'redeemed', 'cancelled', 'expired')),
  expires_at timestamptz not null,
  redeemed_at timestamptz,
  created_at timestamptz not null default now()
);
create index if not exists platform_access_requests_org_status_idx
  on public.platform_access_requests (organization_id, status, expires_at desc);
alter table public.platform_access_requests enable row level security;
revoke all on table public.platform_access_requests from public, anon, authenticated, service_role;
grant select, insert, update on public.platform_access_requests to service_role;

create table if not exists public.platform_access_grants (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id) on delete cascade,
  platform_admin_id uuid not null references auth.users(id) on delete cascade,
  request_id uuid references public.platform_access_requests(id) on delete set null,
  granted_at timestamptz not null default now(),
  expires_at timestamptz not null,
  revoked_at timestamptz
);
create index if not exists platform_access_grants_lookup_idx
  on public.platform_access_grants (organization_id, platform_admin_id, expires_at desc);
alter table public.platform_access_grants enable row level security;
revoke all on table public.platform_access_grants from public, anon, authenticated, service_role;

create table if not exists public.platform_access_logs (
  id bigint generated always as identity primary key,
  platform_admin_id uuid references auth.users(id) on delete set null,
  organization_id uuid references public.organizations(id) on delete cascade,
  event text not null,
  incident_id uuid,
  metadata jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now()
);
create index if not exists platform_access_logs_org_created_idx
  on public.platform_access_logs (organization_id, created_at desc);
alter table public.platform_access_logs enable row level security;
revoke all on table public.platform_access_logs from public, anon, authenticated, service_role;
grant select, insert on public.platform_access_logs to service_role;
grant usage, select on sequence public.platform_access_logs_id_seq to service_role;

-- Keep the two account types mutually exclusive.
create or replace function sentinel_private.guard_platform_admin_membership()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog, pg_temp
as $$
begin
  if exists (select 1 from public.platform_admins platform_admin where platform_admin.user_id = new.user_id) then
    raise exception 'Platform administrators cannot belong to a company.' using errcode = '42501';
  end if;
  return new;
end;
$$;
revoke all on function sentinel_private.guard_platform_admin_membership() from public, anon, authenticated, service_role;
drop trigger if exists memberships_block_platform_admin on public.memberships;
create trigger memberships_block_platform_admin
  before insert or update of user_id on public.memberships
  for each row execute function sentinel_private.guard_platform_admin_membership();

create or replace function sentinel_private.guard_platform_admin_profile()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog, pg_temp
as $$
begin
  if exists (select 1 from public.platform_admins platform_admin where platform_admin.user_id = new.id) then
    raise exception 'Platform administrators cannot have a company profile.' using errcode = '42501';
  end if;
  return new;
end;
$$;
revoke all on function sentinel_private.guard_platform_admin_profile() from public, anon, authenticated, service_role;
drop trigger if exists profiles_block_platform_admin on public.profiles;
create trigger profiles_block_platform_admin
  before insert or update of id on public.profiles
  for each row execute function sentinel_private.guard_platform_admin_profile();

create or replace function public.is_platform_admin()
returns boolean
language sql
stable
security definer
set search_path = pg_catalog, pg_temp
as $$
  select exists (
    select 1 from public.platform_admins platform_admin
    where platform_admin.user_id = auth.uid()
  ) and not exists (
    select 1 from public.memberships membership where membership.user_id = auth.uid()
  );
$$;
revoke all on function public.is_platform_admin() from public, anon, service_role;
grant execute on function public.is_platform_admin() to authenticated;

create or replace function public.platform_admin_me()
returns jsonb
language sql
stable
security definer
set search_path = pg_catalog, pg_temp
as $$
  select jsonb_build_object(
    'user_id', platform_admin.user_id,
    'email', platform_admin.email,
    'full_name', platform_admin.full_name,
    'must_change_password', platform_admin.must_change_password
  )
  from public.platform_admins platform_admin
  where platform_admin.user_id = auth.uid()
    and not exists (select 1 from public.memberships membership where membership.user_id = platform_admin.user_id);
$$;
revoke all on function public.platform_admin_me() from public, anon, service_role;
grant execute on function public.platform_admin_me() to authenticated;

create or replace function public.platform_admin_password_changed()
returns boolean
language plpgsql
security definer
set search_path = pg_catalog, pg_temp
as $$
begin
  if not public.is_platform_admin() then
    raise exception 'Not authorized as platform administrator.' using errcode = '42501';
  end if;
  update public.platform_admins set must_change_password = false where user_id = auth.uid();
  return true;
end;
$$;
revoke all on function public.platform_admin_password_changed() from public, anon, service_role;
grant execute on function public.platform_admin_password_changed() to authenticated;

create or replace function public.platform_admin_companies()
returns jsonb
language plpgsql
stable
security definer
set search_path = pg_catalog, pg_temp
as $$
declare result jsonb;
begin
  if not public.is_platform_admin() then
    raise exception 'Not authorized as platform administrator.' using errcode = '42501';
  end if;
  select coalesce(jsonb_agg(jsonb_build_object(
    'id', organization.id,
    'name', organization.company_name,
    'code', organization.company_code,
    'industry', organization.industry,
    'country', organization.country,
    'created_at', organization.created_at,
    'users', (select count(distinct membership.user_id) from public.memberships membership where membership.organization_id = organization.id),
    'sites', (select count(*) from public.sites site where site.organization_id = organization.id),
    'incidents', (select count(*) from public.incidents incident where incident.organization_id = organization.id and incident.status <> 'draft'),
    'open_actions', (select count(*) from public.actions action where action.organization_id = organization.id and action.status = 'open'),
    'inspections', (select count(*) from public.inspections inspection where inspection.organization_id = organization.id),
    'last_activity', (select max(log.created_at) from public.activity_logs log where log.organization_id = organization.id)
  ) order by organization.company_name), '[]'::jsonb) into result
  from public.organizations organization;
  return result;
end;
$$;
revoke all on function public.platform_admin_companies() from public, anon, service_role;
grant execute on function public.platform_admin_companies() to authenticated;

create or replace function public.platform_admin_company(p_organization_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = pg_catalog, pg_temp
as $$
declare organization_row public.organizations;
declare result jsonb;
begin
  if not public.is_platform_admin() then
    raise exception 'Not authorized as platform administrator.' using errcode = '42501';
  end if;
  select * into organization_row from public.organizations organization where organization.id = p_organization_id;
  if not found then
    raise exception 'Company not found.' using errcode = 'P0002';
  end if;
  select jsonb_build_object(
    'id', organization_row.id,
    'name', organization_row.company_name,
    'code', organization_row.company_code,
    'industry', organization_row.industry,
    'country', organization_row.country,
    'state', organization_row.state,
    'address', organization_row.address,
    'contact_email', organization_row.contact_email,
    'contact_phone', organization_row.contact_phone,
    'created_at', organization_row.created_at,
    'users', (select count(distinct membership.user_id) from public.memberships membership where membership.organization_id = organization_row.id),
    'sites', (select count(*) from public.sites site where site.organization_id = organization_row.id),
    'incidents', (select count(*) from public.incidents incident where incident.organization_id = organization_row.id and incident.status <> 'draft'),
    'open_actions', (select count(*) from public.actions action where action.organization_id = organization_row.id and action.status = 'open'),
    'inspections', (select count(*) from public.inspections inspection where inspection.organization_id = organization_row.id),
    'last_activity', (select max(log.created_at) from public.activity_logs log where log.organization_id = organization_row.id),
    'administrators', coalesce((
      select jsonb_agg(jsonb_build_object(
        'user_id', membership.user_id,
        'full_name', profile.full_name,
        'email', auth_user.email,
        'account_status', profile.account_status::text
      ) order by profile.full_name)
      from public.memberships membership
      join public.profiles profile on profile.id = membership.user_id and profile.organization_id = membership.organization_id
      join auth.users auth_user on auth_user.id = membership.user_id
      where membership.organization_id = organization_row.id
        and membership.role::text = 'Super Administrator'
    ), '[]'::jsonb),
    'site_list', coalesce((
      select jsonb_agg(jsonb_build_object('id', site.id, 'name', site.name) order by site.name)
      from public.sites site
      where site.organization_id = organization_row.id
    ), '[]'::jsonb)
  ) into result;
  return result;
end;
$$;
revoke all on function public.platform_admin_company(uuid) from public, anon, service_role;
grant execute on function public.platform_admin_company(uuid) to authenticated;

create or replace function public.platform_admin_has_access(p_organization_id uuid)
returns boolean
language sql
stable
security definer
set search_path = pg_catalog, pg_temp
as $$
  select public.is_platform_admin() and exists (
    select 1 from public.platform_access_grants grant_row
    where grant_row.organization_id = p_organization_id
      and grant_row.platform_admin_id = auth.uid()
      and grant_row.revoked_at is null
      and grant_row.expires_at > now()
  );
$$;
revoke all on function public.platform_admin_has_access(uuid) from public, anon, service_role;
grant execute on function public.platform_admin_has_access(uuid) to authenticated;

create or replace function public.platform_access_status(p_organization_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = pg_catalog, pg_temp
as $$
declare result jsonb;
begin
  if not public.is_platform_admin() then
    raise exception 'Not authorized as platform administrator.' using errcode = '42501';
  end if;
  select jsonb_build_object(
    'active', exists (
      select 1 from public.platform_access_grants grant_row
      where grant_row.organization_id = p_organization_id
        and grant_row.platform_admin_id = auth.uid()
        and grant_row.revoked_at is null
        and grant_row.expires_at > now()
    ),
    'expires_at', (
      select max(grant_row.expires_at) from public.platform_access_grants grant_row
      where grant_row.organization_id = p_organization_id
        and grant_row.platform_admin_id = auth.uid()
        and grant_row.revoked_at is null
        and grant_row.expires_at > now()
    ),
    'pending', exists (
      select 1 from public.platform_access_requests request_row
      where request_row.organization_id = p_organization_id
        and request_row.status = 'pending'
        and request_row.expires_at > now()
    )
  ) into result;
  return result;
end;
$$;
revoke all on function public.platform_access_status(uuid) from public, anon, service_role;
grant execute on function public.platform_access_status(uuid) to authenticated;

create or replace function public.redeem_platform_access_token(p_organization_id uuid, p_token text)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, pg_temp
as $$
declare
  caller uuid := auth.uid();
  normalized text;
  hashed text;
  request_row public.platform_access_requests;
  grant_expires timestamptz;
begin
  if not public.is_platform_admin() then
    raise exception 'Not authorized as platform administrator.' using errcode = '42501';
  end if;
  normalized := upper(regexp_replace(coalesce(p_token, ''), '[^A-Za-z0-9]', '', 'g'));
  if length(normalized) < 16 then
    raise exception 'Enter the access token from the company administrator.' using errcode = '22023';
  end if;
  hashed := encode(extensions.digest(normalized, 'sha256'), 'hex');
  select * into request_row
  from public.platform_access_requests request
  where request.organization_id = p_organization_id
    and request.status = 'pending'
    and request.expires_at > now()
    and request.token_hash = hashed
  order by request.created_at desc
  limit 1
  for update;
  if not found then
    raise exception 'Invalid or expired access token.' using errcode = '22023';
  end if;
  update public.platform_access_requests
  set status = 'redeemed', redeemed_at = now()
  where id = request_row.id;
  grant_expires := now() + interval '2 hours';
  insert into public.platform_access_grants (organization_id, platform_admin_id, request_id, expires_at)
  values (p_organization_id, caller, request_row.id, grant_expires);
  insert into public.platform_access_logs (platform_admin_id, organization_id, event, metadata)
  values (caller, p_organization_id, 'access_redeemed', jsonb_build_object('request_id', request_row.id, 'expires_at', grant_expires));
  return jsonb_build_object('expires_at', grant_expires);
end;
$$;
revoke all on function public.redeem_platform_access_token(uuid, text) from public, anon, service_role;
grant execute on function public.redeem_platform_access_token(uuid, text) to authenticated;

create or replace function public.platform_anonymous_reports(p_organization_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, pg_temp
as $$
declare result jsonb;
begin
  if not public.platform_admin_has_access(p_organization_id) then
    raise exception 'Active company access is required.' using errcode = '42501';
  end if;
  insert into public.platform_access_logs (platform_admin_id, organization_id, event)
  values (auth.uid(), p_organization_id, 'viewed_anonymous_reports');
  select coalesce(jsonb_agg(jsonb_build_object(
    'id', report.id,
    'reference_number', report.reference_number,
    'title', report.title,
    'report_type', report.report_type::text,
    'status', report.status::text,
    'occurred_at', report.occurred_at,
    'reported_at', report.reported_at,
    'created_at', report.created_at,
    'severity', coalesce(
      public.normalize_incident_severity_value(nullif(btrim(coalesce(report.severity, '')), '')),
      public.normalize_incident_severity_value(nullif(btrim(coalesce(report.potential_severity, '')), ''))
    ),
    'incident_category', report.incident_category,
    'department', report.department,
    'shift', report.shift,
    'site_name', site.name
  ) order by report.created_at desc), '[]'::jsonb) into result
  from public.incidents report
  left join public.sites site on site.id = report.site_id and site.organization_id = report.organization_id
  where report.organization_id = p_organization_id
    and report.is_anonymous
    and report.status <> 'draft';
  return result;
end;
$$;
revoke all on function public.platform_anonymous_reports(uuid) from public, anon, service_role;
grant execute on function public.platform_anonymous_reports(uuid) to authenticated;

create or replace function public.platform_anonymous_report_detail(p_organization_id uuid, p_incident_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, pg_temp
as $$
declare
  incident_json jsonb;
  evidence_json jsonb;
begin
  if not public.platform_admin_has_access(p_organization_id) then
    raise exception 'Active company access is required.' using errcode = '42501';
  end if;
  select jsonb_build_object(
    'id', report.id,
    'reference_number', report.reference_number,
    'title', report.title,
    'description', report.description,
    'report_type', report.report_type::text,
    'status', report.status::text,
    'occurred_at', report.occurred_at,
    'reported_at', report.reported_at,
    'created_at', report.created_at,
    'updated_at', report.updated_at,
    'site_id', report.site_id,
    'site_name', site.name,
    'facility_id', report.facility_id,
    'location', report.location,
    'department', report.department,
    'shift', report.shift,
    'incident_category', report.incident_category,
    'severity', report.severity,
    'potential_severity', report.potential_severity,
    'effective_severity', coalesce(
      public.normalize_incident_severity_value(nullif(btrim(coalesce(report.severity, '')), '')),
      public.normalize_incident_severity_value(nullif(btrim(coalesce(report.potential_severity, '')), ''))
    ),
    'work_activity_context', report.work_activity_context,
    'immediate_correction', report.immediate_correction,
    'people_involved', report.people_involved,
    'witnesses', report.witnesses,
    'potential_root_cause', report.potential_root_cause,
    'equipment_involved', report.equipment_involved,
    'weather_conditions', report.weather_conditions,
    'contractor_involved', report.contractor_involved,
    'contractor_organization', report.contractor_organization,
    'environmental_impact', report.environmental_impact,
    'injury_or_illness', report.injury_or_illness,
    'property_damage', report.property_damage,
    'work_related', report.work_related,
    'accuracy_confirmed', report.accuracy_confirmed
  ) into incident_json
  from public.incidents report
  left join public.sites site on site.id = report.site_id and site.organization_id = report.organization_id
  where report.organization_id = p_organization_id
    and report.id = p_incident_id
    and report.is_anonymous
    and report.status <> 'draft';
  if incident_json is null then
    raise exception 'Anonymous report not found.' using errcode = 'P0002';
  end if;
  select coalesce(jsonb_agg(jsonb_build_object(
    'id', evidence.id,
    'file_name', evidence.original_filename,
    'mime_type', evidence.mime_type,
    'file_size', evidence.file_size,
    'created_at', evidence.created_at,
    'storage_path', evidence.storage_path
  ) order by evidence.created_at), '[]'::jsonb) into evidence_json
  from public.incident_evidence evidence
  where evidence.organization_id = p_organization_id
    and evidence.incident_id = p_incident_id;
  insert into public.platform_access_logs (platform_admin_id, organization_id, event, incident_id)
  values (auth.uid(), p_organization_id, 'viewed_anonymous_report', p_incident_id);
  return jsonb_build_object('incident', incident_json, 'evidence', evidence_json);
end;
$$;
revoke all on function public.platform_anonymous_report_detail(uuid, uuid) from public, anon, service_role;
grant execute on function public.platform_anonymous_report_detail(uuid, uuid) to authenticated;

create or replace function public.platform_reveal_anonymous_reporter(p_organization_id uuid, p_incident_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, pg_temp
as $$
declare
  ciphertext bytea;
  encryption_key text;
  reporter_id uuid;
  result jsonb;
begin
  if not public.platform_admin_has_access(p_organization_id) then
    raise exception 'Active company access is required.' using errcode = '42501';
  end if;
  if not exists (
    select 1 from public.incidents report
    where report.organization_id = p_organization_id
      and report.id = p_incident_id
      and report.is_anonymous
      and report.status <> 'draft'
  ) then
    raise exception 'Anonymous report not found.' using errcode = 'P0002';
  end if;
  select link.encrypted_reporter into ciphertext
  from sentinel_private.anonymous_reporter_links link
  where link.incident_id = p_incident_id;
  if ciphertext is null then
    raise exception 'Reporter identity is unavailable for this report.' using errcode = 'P0002';
  end if;
  select decrypted_secret into encryption_key
  from vault.decrypted_secrets where name = 'anonymous_reporter_encryption_key';
  if encryption_key is null or length(encryption_key) < 32 then
    raise exception 'Anonymous reporter encryption key is invalid';
  end if;
  reporter_id := extensions.pgp_sym_decrypt(ciphertext, encryption_key)::uuid;
  select jsonb_build_object(
    'user_id', profile.id,
    'full_name', profile.full_name,
    'email', auth_user.email,
    'employee_id', profile.employee_id,
    'job_title', profile.job_title,
    'department', profile.department,
    'account_status', profile.account_status::text
  ) into result
  from public.profiles profile
  join auth.users auth_user on auth_user.id = profile.id
  where profile.id = reporter_id;
  insert into public.platform_access_logs (platform_admin_id, organization_id, event, incident_id)
  values (auth.uid(), p_organization_id, 'revealed_reporter_identity', p_incident_id);
  return coalesce(result, jsonb_build_object(
    'user_id', reporter_id,
    'full_name', 'Unknown reporter',
    'email', null,
    'employee_id', null,
    'job_title', null,
    'department', null,
    'account_status', null
  ));
end;
$$;
revoke all on function public.platform_reveal_anonymous_reporter(uuid, uuid) from public, anon, service_role;
grant execute on function public.platform_reveal_anonymous_reporter(uuid, uuid) to authenticated;

create or replace function public.list_platform_admins()
returns jsonb
language plpgsql
stable
security definer
set search_path = pg_catalog, pg_temp
as $$
declare result jsonb;
begin
  if not public.is_platform_admin() then
    raise exception 'Not authorized as platform administrator.' using errcode = '42501';
  end if;
  select coalesce(jsonb_agg(jsonb_build_object(
    'user_id', platform_admin.user_id,
    'email', platform_admin.email,
    'full_name', platform_admin.full_name,
    'created_at', platform_admin.created_at,
    'must_change_password', platform_admin.must_change_password
  ) order by platform_admin.created_at), '[]'::jsonb) into result
  from public.platform_admins platform_admin;
  return result;
end;
$$;
revoke all on function public.list_platform_admins() from public, anon, service_role;
grant execute on function public.list_platform_admins() to authenticated;

create or replace function public.add_platform_admin(p_email text, p_full_name text default null)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, pg_temp
as $$
declare
  normalized_email text := lower(btrim(coalesce(p_email, '')));
  target_user auth.users;
  profile_exists boolean;
  membership_exists boolean;
  result jsonb;
begin
  if not public.is_platform_admin() then
    raise exception 'Not authorized as platform administrator.' using errcode = '42501';
  end if;
  if normalized_email = '' then
    raise exception 'Enter the email address of the account to promote.' using errcode = '22023';
  end if;
  select * into target_user from auth.users auth_user where lower(auth_user.email) = normalized_email limit 1;
  if not found then
    raise exception 'No account exists for that email. Create the account first, outside any company.' using errcode = 'P0002';
  end if;
  select exists (select 1 from public.profiles profile where profile.id = target_user.id) into profile_exists;
  select exists (select 1 from public.memberships membership where membership.user_id = target_user.id) into membership_exists;
  if profile_exists or membership_exists then
    raise exception 'That account belongs to a company and cannot be a platform administrator.' using errcode = '42501';
  end if;
  insert into public.platform_admins (user_id, email, full_name, must_change_password, created_by)
  values (target_user.id, normalized_email, nullif(btrim(coalesce(p_full_name, '')), ''), true, auth.uid())
  on conflict (user_id) do update
    set email = excluded.email,
        full_name = coalesce(excluded.full_name, public.platform_admins.full_name);
  select jsonb_build_object(
    'user_id', platform_admin.user_id,
    'email', platform_admin.email,
    'full_name', platform_admin.full_name,
    'created_at', platform_admin.created_at,
    'must_change_password', platform_admin.must_change_password
  ) into result
  from public.platform_admins platform_admin
  where platform_admin.user_id = target_user.id;
  return result;
end;
$$;
revoke all on function public.add_platform_admin(text, text) from public, anon, service_role;
grant execute on function public.add_platform_admin(text, text) to authenticated;

create or replace function public.remove_platform_admin(p_user_id uuid)
returns boolean
language plpgsql
security definer
set search_path = pg_catalog, pg_temp
as $$
begin
  if not public.is_platform_admin() then
    raise exception 'Not authorized as platform administrator.' using errcode = '42501';
  end if;
  if p_user_id = auth.uid() then
    raise exception 'You cannot remove your own platform administrator access.' using errcode = '42501';
  end if;
  if not exists (select 1 from public.platform_admins platform_admin where platform_admin.user_id = p_user_id) then
    raise exception 'Platform administrator not found.' using errcode = 'P0002';
  end if;
  delete from public.platform_admins where user_id = p_user_id;
  return true;
end;
$$;
revoke all on function public.remove_platform_admin(uuid) from public, anon, service_role;
grant execute on function public.remove_platform_admin(uuid) to authenticated;

notify pgrst, 'reload schema';
