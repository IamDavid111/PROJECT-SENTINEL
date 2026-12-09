create or replace function public.custom_role_permissions_allowed()
returns text[]
language sql
stable
security definer
set search_path = public
as $$
  select array[
    'view_dashboard', 'view_kpis', 'view_analytics', 'report_incident',
    'view_own_reports', 'view_all_assigned_actions', 'view_all_incidents',
    'manage_incidents', 'review_incidents', 'close_incidents', 'view_users',
    'invite_users', 'edit_users', 'suspend_users', 'deactivate_users',
    'manage_user_roles', 'view_roles_permissions', 'manage_roles_permissions',
    'view_all_reports', 'manage_reports', 'export_reports', 'manage_qhse',
    'manage_corrective_actions', 'manage_facility_risks', 'access_administration',
    'use_ai_assistant', 'view_executive_analytics', 'view_marketplace',
    'create_inspection', 'create_corrective_action', 'start_audit', 'view_reports',
    'manage_users', 'view_profile', 'view_activity', 'manage_settings',
    'view_knowledge_documents', 'manage_knowledge_documents',
    'approve_knowledge_documents', 'view_confidential_knowledge',
    'view_restricted_knowledge', 'view_policy_objectives_register',
    'manage_policy_objectives', 'view_legal_compliance_register',
    'manage_legal_compliance_obligations', 'update_compliance'
  ];
$$;

drop policy if exists legal_compliance_obligations_select on public.legal_compliance_obligations;
create policy legal_compliance_obligations_select on public.legal_compliance_obligations
for select to authenticated using (
  deleted_at is null
  and (
    public.has_org_permission(organization_id, 'view_legal_compliance_register')
    or public.has_org_permission(organization_id, 'manage_legal_compliance_obligations')
    or public.has_org_permission(organization_id, 'update_compliance')
  )
);

drop policy if exists legal_compliance_obligations_update on public.legal_compliance_obligations;
create policy legal_compliance_obligations_update on public.legal_compliance_obligations
for update to authenticated
using (
  public.has_org_permission(organization_id, 'manage_legal_compliance_obligations')
  or public.has_org_permission(organization_id, 'update_compliance')
)
with check (
  public.has_org_permission(organization_id, 'manage_legal_compliance_obligations')
  or public.has_org_permission(organization_id, 'update_compliance')
);

drop policy if exists legal_compliance_versions_select on public.legal_compliance_obligation_versions;
create policy legal_compliance_versions_select on public.legal_compliance_obligation_versions
for select to authenticated using (
  exists (
    select 1 from public.legal_compliance_obligations obligation
    where obligation.id = legal_compliance_obligation_versions.obligation_id
      and obligation.organization_id = legal_compliance_obligation_versions.organization_id
      and obligation.deleted_at is null
      and (
        public.has_org_permission(obligation.organization_id, 'view_legal_compliance_register')
        or public.has_org_permission(obligation.organization_id, 'manage_legal_compliance_obligations')
        or public.has_org_permission(obligation.organization_id, 'update_compliance')
      )
  )
);

drop policy if exists legal_compliance_versions_update on public.legal_compliance_obligation_versions;
create policy legal_compliance_versions_update on public.legal_compliance_obligation_versions
for update to authenticated
using (
  exists (
    select 1 from public.legal_compliance_obligations obligation
    where obligation.id = legal_compliance_obligation_versions.obligation_id
      and obligation.organization_id = legal_compliance_obligation_versions.organization_id
      and obligation.deleted_at is null
      and (
        public.has_org_permission(obligation.organization_id, 'manage_legal_compliance_obligations')
        or public.has_org_permission(obligation.organization_id, 'update_compliance')
      )
  )
)
with check (
  exists (
    select 1 from public.legal_compliance_obligations obligation
    where obligation.id = legal_compliance_obligation_versions.obligation_id
      and obligation.organization_id = legal_compliance_obligation_versions.organization_id
      and obligation.deleted_at is null
      and (
        public.has_org_permission(obligation.organization_id, 'manage_legal_compliance_obligations')
        or public.has_org_permission(obligation.organization_id, 'update_compliance')
      )
  )
);

drop policy if exists compliance_responsible_persons_select on public.compliance_responsible_persons;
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
        or public.has_org_permission(obligation.organization_id, 'update_compliance')
      )
  )
);
drop policy if exists compliance_responsible_persons_manage on public.compliance_responsible_persons;
create policy compliance_responsible_persons_manage on public.compliance_responsible_persons
for all to authenticated
using (
  exists (
    select 1
    from public.legal_compliance_obligations obligation
    where obligation.id = compliance_responsible_persons.compliance_id
      and (
        public.has_org_permission(obligation.organization_id, 'manage_legal_compliance_obligations')
        or public.has_org_permission(obligation.organization_id, 'update_compliance')
      )
  )
)
with check (
  exists (
    select 1
    from public.legal_compliance_obligations obligation
    where obligation.id = compliance_responsible_persons.compliance_id
      and (
        public.has_org_permission(obligation.organization_id, 'manage_legal_compliance_obligations')
        or public.has_org_permission(obligation.organization_id, 'update_compliance')
      )
  )
);

drop policy if exists compliance_renewals_select on public.compliance_renewals;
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
        or public.has_org_permission(obligation.organization_id, 'update_compliance')
      )
  )
);
drop policy if exists compliance_renewals_manage on public.compliance_renewals;
create policy compliance_renewals_manage on public.compliance_renewals
for all to authenticated
using (
  exists (
    select 1
    from public.legal_compliance_obligations obligation
    where obligation.id = compliance_renewals.compliance_id
      and (
        public.has_org_permission(obligation.organization_id, 'manage_legal_compliance_obligations')
        or public.has_org_permission(obligation.organization_id, 'update_compliance')
      )
  )
)
with check (
  exists (
    select 1
    from public.legal_compliance_obligations obligation
    where obligation.id = compliance_renewals.compliance_id
      and (
        public.has_org_permission(obligation.organization_id, 'manage_legal_compliance_obligations')
        or public.has_org_permission(obligation.organization_id, 'update_compliance')
      )
  )
);

drop policy if exists compliance_email_log_select on public.compliance_email_log;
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
        or public.has_org_permission(obligation.organization_id, 'update_compliance')
      )
  )
);

drop policy if exists legal_compliance_documents_select on storage.objects;
create policy legal_compliance_documents_select on storage.objects
for select to authenticated using (
  bucket_id = 'legal-compliance-documents'
  and exists (
    select 1
    from public.legal_compliance_obligation_versions version
    join public.legal_compliance_obligations obligation
      on obligation.id = version.obligation_id and obligation.organization_id = version.organization_id
    where version.document_path = storage.objects.name
      and obligation.deleted_at is null
      and (
        public.has_org_permission(obligation.organization_id, 'view_legal_compliance_register')
        or public.has_org_permission(obligation.organization_id, 'manage_legal_compliance_obligations')
        or public.has_org_permission(obligation.organization_id, 'update_compliance')
      )
  )
);

drop policy if exists legal_compliance_documents_insert on storage.objects;
create policy legal_compliance_documents_insert on storage.objects
for insert to authenticated with check (
  bucket_id = 'legal-compliance-documents'
  and exists (
    select 1
    from public.legal_compliance_obligation_versions version
    join public.legal_compliance_obligations obligation
      on obligation.id = version.obligation_id and obligation.organization_id = version.organization_id
    where version.id::text = (storage.foldername(name))[3]
      and version.obligation_id::text = (storage.foldername(name))[2]
      and version.organization_id::text = (storage.foldername(name))[1]
      and obligation.deleted_at is null
      and version.lifecycle_status in ('draft', 'active')
      and (
        public.has_org_permission(version.organization_id, 'manage_legal_compliance_obligations')
        or public.has_org_permission(version.organization_id, 'update_compliance')
      )
  )
);

drop policy if exists legal_compliance_documents_delete on storage.objects;
create policy legal_compliance_documents_delete on storage.objects
for delete to authenticated using (
  bucket_id = 'legal-compliance-documents'
  and exists (
    select 1
    from public.legal_compliance_obligation_versions version
    join public.legal_compliance_obligations obligation
      on obligation.id = version.obligation_id and obligation.organization_id = version.organization_id
    where version.document_path = storage.objects.name
      and version.lifecycle_status in ('draft', 'active')
      and obligation.deleted_at is null
      and (
        public.has_org_permission(version.organization_id, 'manage_legal_compliance_obligations')
        or public.has_org_permission(version.organization_id, 'update_compliance')
      )
  )
);

create or replace function public.begin_legal_compliance_renewal(
  p_organization_id uuid,
  p_obligation_id uuid,
  p_issue_date date,
  p_expiry_date date,
  p_responsible_person_id uuid,
  p_compliance_status text
)
returns public.legal_compliance_obligation_versions
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  actor_id uuid := auth.uid();
  obligation public.legal_compliance_obligations;
  next_version integer;
  created_version public.legal_compliance_obligation_versions;
begin
  if actor_id is null or not (
    public.has_org_permission(p_organization_id, 'manage_legal_compliance_obligations')
    or public.has_org_permission(p_organization_id, 'update_compliance')
  ) then
    raise exception 'Update Compliance permission is required' using errcode = '42501';
  end if;
  if p_issue_date is null or p_expiry_date is null or p_responsible_person_id is null
    or p_compliance_status not in ('not_assessed', 'compliant', 'non_compliant', 'under_review')
    or p_expiry_date < p_issue_date
    or p_expiry_date <= current_date then
    raise exception 'Renewal fields are invalid' using errcode = '22023';
  end if;

  select * into obligation
  from public.legal_compliance_obligations
  where id = p_obligation_id and organization_id = p_organization_id and deleted_at is null
  for update;
  if not found then raise exception 'Compliance obligation not found' using errcode = 'P0002'; end if;
  if not exists (
    select 1 from public.memberships membership
    join public.profiles profile on profile.id = membership.user_id and profile.organization_id = membership.organization_id
    where membership.user_id = p_responsible_person_id
      and membership.organization_id = p_organization_id
      and profile.account_status = 'active'
  ) then
    raise exception 'Responsible person must be an active organization member' using errcode = '22023';
  end if;

  select coalesce(max(version_number), 0) + 1 into next_version
  from public.legal_compliance_obligation_versions
  where organization_id = p_organization_id and obligation_id = p_obligation_id;

  insert into public.legal_compliance_obligation_versions (
    organization_id, obligation_id, version_number, is_active, lifecycle_status,
    issue_date, expiry_date, responsible_person_id, compliance_status, uploaded_by
  ) values (
    p_organization_id, p_obligation_id, next_version, false, 'draft',
    p_issue_date, p_expiry_date, p_responsible_person_id, p_compliance_status, actor_id
  ) returning * into created_version;

  return created_version;
end;
$$;

create or replace function public.activate_legal_compliance_renewal(
  p_organization_id uuid,
  p_obligation_id uuid,
  p_version_id uuid
)
returns public.legal_compliance_obligation_versions
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  actor_id uuid := auth.uid();
  previous_version public.legal_compliance_obligation_versions;
  next_version public.legal_compliance_obligation_versions;
begin
  if actor_id is null or not (
    public.has_org_permission(p_organization_id, 'manage_legal_compliance_obligations')
    or public.has_org_permission(p_organization_id, 'update_compliance')
  ) then
    raise exception 'Update Compliance permission is required' using errcode = '42501';
  end if;
  perform 1 from public.legal_compliance_obligations
  where id = p_obligation_id and organization_id = p_organization_id and deleted_at is null
  for update;
  if not found then raise exception 'Compliance obligation not found' using errcode = 'P0002'; end if;

  select * into next_version
  from public.legal_compliance_obligation_versions
  where id = p_version_id and organization_id = p_organization_id
    and obligation_id = p_obligation_id and lifecycle_status = 'draft' and not is_active
  for update;
  if not found then raise exception 'Renewal draft not found' using errcode = 'P0002'; end if;

  select * into previous_version
  from public.legal_compliance_obligation_versions
  where organization_id = p_organization_id and obligation_id = p_obligation_id and is_active
  for update;
  if not found then raise exception 'Active compliance version not found' using errcode = 'P0002'; end if;

  perform set_config('app.legal_compliance_renewal', 'on', true);
  update public.legal_compliance_obligation_versions
  set is_active = false, lifecycle_status = 'superseded'
  where id = previous_version.id and organization_id = p_organization_id;
  update public.legal_compliance_obligation_versions
  set is_active = true, lifecycle_status = 'active'
  where id = next_version.id and organization_id = p_organization_id
  returning * into next_version;

  update public.activity_logs
  set metadata = metadata || jsonb_build_object(
    'email_delivery_status', 'cancelled',
    'email_delivery_cancelled_at', now(),
    'email_delivery_cancel_reason', 'obligation_renewed'
  )
  where organization_id = p_organization_id
    and metadata ->> 'event_code' = 'legal_compliance_expiry_alert'
    and metadata ->> 'version_id' = previous_version.id::text
    and metadata ->> 'email_delivery_status' is null;

  insert into public.activity_logs (organization_id, user_id, activity, metadata)
  values (
    p_organization_id,
    actor_id,
    'Legal compliance obligation renewed',
    jsonb_build_object(
      'event_code', 'legal_compliance_obligation_renewed',
      'entity_type', 'legal_compliance_obligation',
      'entity_id', p_obligation_id,
      'previous_version_id', previous_version.id,
      'new_version_id', next_version.id,
      'version_number', next_version.version_number
    )
  );

  return next_version;
end;
$$;

create or replace function public.abandon_legal_compliance_renewal(
  p_organization_id uuid,
  p_obligation_id uuid,
  p_version_id uuid
)
returns void
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
  if auth.uid() is null or not (
    public.has_org_permission(p_organization_id, 'manage_legal_compliance_obligations')
    or public.has_org_permission(p_organization_id, 'update_compliance')
  ) then
    raise exception 'Update Compliance permission is required' using errcode = '42501';
  end if;
  perform set_config('app.legal_compliance_renewal', 'on', true);
  update public.legal_compliance_obligation_versions
  set lifecycle_status = 'abandoned'
  where id = p_version_id and organization_id = p_organization_id
    and obligation_id = p_obligation_id and lifecycle_status = 'draft' and not is_active;
end;
$$;

create or replace function public.list_compliance_platform_users(
  p_organization_id uuid
)
returns table(id uuid, full_name text, email text)
language sql
stable
security definer
set search_path = public, pg_temp
as $$
  select profile.id, profile.full_name, auth_user.email
  from public.profiles profile
  join auth.users auth_user on auth_user.id = profile.id
  where profile.organization_id = p_organization_id
    and profile.account_status = 'active'
    and auth_user.email is not null
    and (
      public.has_org_permission(p_organization_id, 'view_legal_compliance_register')
      or public.has_org_permission(p_organization_id, 'manage_legal_compliance_obligations')
      or public.has_org_permission(p_organization_id, 'update_compliance')
    )
  order by profile.full_name;
$$;

create or replace function public.replace_compliance_responsible_persons(
  p_compliance_id uuid,
  p_people jsonb
)
returns void
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  target_organization_id uuid;
  person jsonb;
  normalized_email text;
  normalized_emails text[];
begin
  select organization_id into target_organization_id
  from public.legal_compliance_obligations
  where id = p_compliance_id and deleted_at is null;
  if target_organization_id is null then
    raise exception 'Compliance item not found' using errcode = 'P0002';
  end if;
  if auth.uid() is null or not (
    public.has_org_permission(target_organization_id, 'manage_legal_compliance_obligations')
    or public.has_org_permission(target_organization_id, 'update_compliance')
  ) then
    raise exception 'Update Compliance permission is required' using errcode = '42501';
  end if;
  if jsonb_typeof(p_people) is distinct from 'array' or jsonb_array_length(p_people) = 0 then
    raise exception 'At least one responsible person is required' using errcode = '22023';
  end if;

  normalized_emails := array(
    select lower(btrim(value ->> 'email'))
    from jsonb_array_elements(p_people) value
  );
  if cardinality(normalized_emails) <> cardinality(array(select distinct unnest(normalized_emails))) then
    raise exception 'Responsible person emails must be unique for this compliance item'
      using errcode = '23505';
  end if;

  delete from public.compliance_responsible_persons
  where compliance_id = p_compliance_id;

  for person in select value from jsonb_array_elements(p_people) value
  loop
    normalized_email := lower(btrim(person ->> 'email'));
    if length(btrim(coalesce(person ->> 'name', ''))) not between 1 and 200
      or normalized_email !~* '^[a-z0-9._%+-]+@[a-z0-9.-]+\.[a-z]{2,}$' then
      raise exception 'Responsible person name and email are invalid' using errcode = '22023';
    end if;

    insert into public.compliance_responsible_persons (
      compliance_id, user_id, name, email
    ) values (
      p_compliance_id,
      nullif(person ->> 'user_id', '')::uuid,
      btrim(person ->> 'name'),
      normalized_email
    );
  end loop;
end;
$$;

create or replace function public.set_compliance_escalation_contact(
  p_compliance_id uuid,
  p_contact jsonb
)
returns void
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  target_organization_id uuid;
  normalized_email text;
begin
  select organization_id into target_organization_id
  from public.legal_compliance_obligations
  where id = p_compliance_id and deleted_at is null;
  if target_organization_id is null then
    raise exception 'Compliance item not found' using errcode = 'P0002';
  end if;
  if auth.uid() is null
    or not public.has_org_permission(
      target_organization_id,
      'manage_legal_compliance_obligations'
    ) then
    raise exception 'Configure Compliance permission is required' using errcode = '42501';
  end if;

  if p_contact is null then
    delete from public.compliance_escalation_contact where compliance_id = p_compliance_id;
    return;
  end if;

  normalized_email := lower(btrim(p_contact ->> 'email'));
  if length(btrim(coalesce(p_contact ->> 'name', ''))) not between 1 and 200
    or normalized_email !~* '^[a-z0-9._%+-]+@[a-z0-9.-]+\.[a-z]{2,}$' then
    raise exception 'Escalation contact name and email are invalid' using errcode = '22023';
  end if;

  insert into public.compliance_escalation_contact (compliance_id, user_id, name, email)
  values (
    p_compliance_id,
    nullif(p_contact ->> 'user_id', '')::uuid,
    btrim(p_contact ->> 'name'),
    normalized_email
  )
  on conflict (compliance_id) do update
  set user_id = excluded.user_id,
    name = excluded.name,
    email = excluded.email;
end;
$$;

create or replace function public.save_compliance_reminder_intervals(
  p_organization_id uuid,
  p_intervals_days integer[]
)
returns integer[]
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  normalized_intervals integer[];
begin
  if auth.uid() is null
    or not public.has_org_permission(
      p_organization_id,
      'manage_legal_compliance_obligations'
    ) then
    raise exception 'Configure Compliance permission is required' using errcode = '42501';
  end if;
  if p_intervals_days is null
    or cardinality(p_intervals_days) between 0 and 0
    or cardinality(p_intervals_days) > 20
    or exists (
      select 1 from unnest(p_intervals_days) interval_day
      where interval_day is null or interval_day < 1 or interval_day > 365
    ) then
    raise exception 'Reminder intervals must be whole numbers from 1 to 365'
      using errcode = '22023';
  end if;

  normalized_intervals := array(
    select distinct interval_day
    from unnest(p_intervals_days) interval_day
    order by interval_day desc
  );
  if cardinality(normalized_intervals) <> cardinality(p_intervals_days) then
    raise exception 'Reminder intervals cannot contain duplicates' using errcode = '22023';
  end if;

  insert into public.compliance_reminder_settings (organization_id, intervals_days)
  values (p_organization_id, normalized_intervals)
  on conflict (organization_id) do update
  set intervals_days = excluded.intervals_days;

  return normalized_intervals;
end;
$$;

create or replace function public.record_legal_compliance_renewal(
  p_organization_id uuid,
  p_compliance_id uuid,
  p_evidence_file_reference text,
  p_previous_expiry_date date,
  p_new_expiry_date date
)
returns public.compliance_renewals
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  active_expiry_date date;
  active_evidence_reference text;
  expected_previous_expiry_date date;
  renewal public.compliance_renewals;
begin
  if auth.uid() is null or not (
    public.has_org_permission(p_organization_id, 'manage_legal_compliance_obligations')
    or public.has_org_permission(p_organization_id, 'update_compliance')
  ) then
    raise exception 'Update Compliance permission is required' using errcode = '42501';
  end if;
  if p_new_expiry_date is null or p_new_expiry_date <= current_date
    or length(btrim(coalesce(p_evidence_file_reference, ''))) = 0 then
    raise exception 'Renewal evidence and future expiry date are required' using errcode = '22023';
  end if;

  select version.expiry_date, version.document_path into active_expiry_date, active_evidence_reference
  from public.legal_compliance_obligation_versions version
  where version.organization_id = p_organization_id
    and version.obligation_id = p_compliance_id
    and version.is_active
    and version.lifecycle_status = 'active';
  if active_expiry_date is distinct from p_new_expiry_date
    or active_evidence_reference is distinct from btrim(p_evidence_file_reference) then
    raise exception 'Activate the renewed compliance version before recording its history'
      using errcode = '22023';
  end if;

  select version.expiry_date into expected_previous_expiry_date
  from public.legal_compliance_obligation_versions version
  where version.organization_id = p_organization_id
    and version.obligation_id = p_compliance_id
    and version.lifecycle_status = 'superseded'
  order by version.version_number desc
  limit 1;
  if expected_previous_expiry_date is distinct from p_previous_expiry_date then
    raise exception 'The previous expiry date does not match the renewed compliance history'
      using errcode = '22023';
  end if;

  insert into public.compliance_renewals (
    compliance_id,
    evidence_file_reference,
    previous_expiry_date,
    new_expiry_date,
    renewed_by
  ) values (
    p_compliance_id,
    btrim(p_evidence_file_reference),
    p_previous_expiry_date,
    p_new_expiry_date,
    auth.uid()
  ) returning * into renewal;

  return renewal;
end;
$$;

revoke all on function public.list_compliance_platform_users(uuid) from public, anon;
revoke all on function public.replace_compliance_responsible_persons(uuid, jsonb) from public, anon;
revoke all on function public.set_compliance_escalation_contact(uuid, jsonb) from public, anon;
revoke all on function public.save_compliance_reminder_intervals(uuid, integer[]) from public, anon;
revoke all on function public.record_legal_compliance_renewal(uuid, uuid, text, date, date) from public, anon;
grant execute on function public.list_compliance_platform_users(uuid) to authenticated;
grant execute on function public.replace_compliance_responsible_persons(uuid, jsonb) to authenticated;
grant execute on function public.set_compliance_escalation_contact(uuid, jsonb) to authenticated;
grant execute on function public.save_compliance_reminder_intervals(uuid, integer[]) to authenticated;
grant execute on function public.record_legal_compliance_renewal(uuid, uuid, text, date, date) to authenticated;

notify pgrst, 'reload schema';
