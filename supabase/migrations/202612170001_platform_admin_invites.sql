-- Platform administrator invitations: add an admin by email through a one-time invite
-- link (24 hours) instead of requiring the account to exist beforehand. Invitees are
-- never company users and are rejected if an app account already exists for the email.

create table if not exists public.platform_admin_invitations (
  id uuid primary key default gen_random_uuid(),
  email text not null unique,
  full_name text,
  invited_by uuid references auth.users(id) on delete set null,
  expires_at timestamptz not null,
  last_sent_at timestamptz not null default now(),
  created_at timestamptz not null default now()
);
alter table public.platform_admin_invitations enable row level security;
revoke all on table public.platform_admin_invitations from public, anon, authenticated, service_role;
grant select, insert, update, delete on table public.platform_admin_invitations to service_role;
grant select, delete on table public.platform_admins to service_role;

-- Used by the invite setup page to show the invited email/name and expiry state.
create or replace function public.get_platform_admin_invitation()
returns jsonb
language plpgsql
stable
security definer
set search_path = pg_catalog, pg_temp
as $$
declare
  user_email text;
  result jsonb;
begin
  if auth.uid() is null then
    raise exception 'Authentication is required.' using errcode = '42501';
  end if;
  select lower(auth_user.email) into user_email from auth.users auth_user where auth_user.id = auth.uid();
  if user_email is null then
    return null;
  end if;
  select jsonb_build_object(
    'id', invitation.id,
    'email', invitation.email,
    'full_name', invitation.full_name,
    'expires_at', invitation.expires_at,
    'expired', invitation.expires_at <= now()
  ) into result
  from public.platform_admin_invitations invitation
  where lower(invitation.email) = user_email
  limit 1;
  return result;
end;
$$;
revoke all on function public.get_platform_admin_invitation() from public, anon, service_role;
grant execute on function public.get_platform_admin_invitation() to authenticated;

create or replace function public.accept_platform_admin_invitation(p_full_name text default null)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, pg_temp
as $$
declare
  caller uuid := auth.uid();
  user_email text;
  invitation public.platform_admin_invitations;
  chosen_name text;
begin
  if caller is null then
    raise exception 'Authentication is required.' using errcode = '42501';
  end if;
  select lower(auth_user.email) into user_email from auth.users auth_user where auth_user.id = caller;
  if user_email is null then
    raise exception 'Your account has no email address.' using errcode = '42501';
  end if;
  select * into invitation
  from public.platform_admin_invitations invitation_row
  where lower(invitation_row.email) = user_email
  for update;
  if not found then
    raise exception 'No platform administrator invitation was found for this account.' using errcode = 'P0002';
  end if;
  if invitation.expires_at <= now() then
    raise exception 'This invitation has expired. Ask a platform administrator to resend it.' using errcode = '22023';
  end if;
  if exists (select 1 from public.profiles profile where profile.id = caller)
    or exists (select 1 from public.memberships membership where membership.user_id = caller) then
    raise exception 'Company accounts cannot be platform administrators.' using errcode = '42501';
  end if;
  chosen_name := coalesce(
    nullif(btrim(coalesce(p_full_name, '')), ''),
    nullif(btrim(coalesce(invitation.full_name, '')), ''),
    split_part(user_email, '@', 1)
  );
  if not exists (select 1 from public.platform_admins platform_admin where platform_admin.user_id = caller) then
    insert into public.platform_admins (user_id, email, full_name, must_change_password, created_by)
    values (caller, user_email, chosen_name, false, invitation.invited_by);
  end if;
  delete from public.platform_admin_invitations where id = invitation.id;
  insert into public.platform_access_logs (platform_admin_id, organization_id, event, metadata)
  values (invitation.invited_by, null, 'platform_admin_joined',
    jsonb_build_object('platform_admin_id', caller, 'email', user_email));
  return public.platform_admin_me();
end;
$$;
revoke all on function public.accept_platform_admin_invitation(text) from public, anon, service_role;
grant execute on function public.accept_platform_admin_invitation(text) to authenticated;

-- Unified directory for the Platform admins table: active admins plus pending/expired invitations.
create or replace function public.list_platform_admin_directory()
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
  select coalesce(jsonb_agg(row_data order by sort_group, sort_key), '[]'::jsonb) into result
  from (
    select jsonb_build_object(
      'kind', 'admin',
      'user_id', platform_admin.user_id,
      'email', platform_admin.email,
      'full_name', platform_admin.full_name,
      'status', 'active',
      'created_at', platform_admin.created_at,
      'last_sent_at', null,
      'expires_at', null,
      'invited_by', null
    ) as row_data, 0 as sort_group, lower(platform_admin.email) as sort_key
    from public.platform_admins platform_admin
    union all
    select jsonb_build_object(
      'kind', 'invitation',
      'user_id', null,
      'email', invitation.email,
      'full_name', invitation.full_name,
      'status', case when invitation.expires_at > now() then 'pending' else 'expired' end,
      'created_at', invitation.created_at,
      'last_sent_at', invitation.last_sent_at,
      'expires_at', invitation.expires_at,
      'invited_by', invitation.invited_by
    ), 1, lower(invitation.email)
    from public.platform_admin_invitations invitation
  ) listed;
  return result;
end;
$$;
revoke all on function public.list_platform_admin_directory() from public, anon, service_role;
grant execute on function public.list_platform_admin_directory() to authenticated;

notify pgrst, 'reload schema';
