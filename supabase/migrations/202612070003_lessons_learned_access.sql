alter table public.organization_policy_objective_permission_overrides
  drop constraint if exists organization_policy_objective_permission_overrides_permission_key_check;
alter table public.organization_policy_objective_permission_overrides
  add constraint organization_policy_objective_permission_overrides_permission_key_check
  check (permission_key in (
    'view_policy_objectives_register',
    'manage_policy_objectives',
    'view_legal_compliance_register',
    'manage_legal_compliance_obligations',
    'approve_lessons_learned'
  ));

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
    'manage_legal_compliance_obligations', 'update_compliance',
    'approve_lessons_learned'
  ];
$$;

create or replace function public.has_org_permission(
  p_organization_id uuid,
  p_permission text
)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1
    from public.memberships membership
    join public.profiles profile
      on profile.id = membership.user_id
     and profile.organization_id = membership.organization_id
    where membership.organization_id = p_organization_id
      and membership.user_id = (select auth.uid())
      and profile.account_status = 'active'
      and case
        when membership.role = 'Super Administrator' then true
        when p_permission in (
          'view_policy_objectives_register',
          'manage_policy_objectives',
          'view_legal_compliance_register',
          'manage_legal_compliance_obligations',
          'approve_lessons_learned'
        ) and exists (
          select 1
          from public.organization_policy_objective_permission_overrides permission_override
          where permission_override.organization_id = membership.organization_id
            and permission_override.user_id = membership.user_id
            and permission_override.permission_key = p_permission
        ) then (
          select permission_override.is_granted
          from public.organization_policy_objective_permission_overrides permission_override
          where permission_override.organization_id = membership.organization_id
            and permission_override.user_id = membership.user_id
            and permission_override.permission_key = p_permission
        )
        when public.is_builtin_role_name(membership.role) then exists (
          select 1
          from public.organization_builtin_role_settings role_setting
          where role_setting.organization_id = membership.organization_id
            and role_setting.role_key = membership.role
            and not role_setting.is_deleted
            and role_setting.permissions ? p_permission
        )
        else exists (
          select 1
          from public.custom_roles custom_role
          where custom_role.organization_id = membership.organization_id
            and custom_role.name = membership.role
            and not custom_role.is_deleted
            and custom_role.permissions ? p_permission
        )
      end
  );
$$;

create or replace function public.get_policy_objective_user_permission_overrides(
  p_organization_id uuid,
  p_target_user_id uuid
)
returns table(permission_key text, is_granted boolean)
language plpgsql
stable
security definer
set search_path = public, pg_temp
as $$
begin
  if auth.uid() is null or not public.is_org_admin_for_role_management(p_organization_id) then
    raise exception 'Only a Super Administrator can manage individual register permissions'
      using errcode = '42501';
  end if;
  if not exists (
    select 1
    from public.memberships membership
    join public.profiles profile
      on profile.id = membership.user_id
     and profile.organization_id = membership.organization_id
    where membership.organization_id = p_organization_id
      and membership.user_id = p_target_user_id
      and profile.account_status = 'active'
  ) then
    raise exception 'The selected user is not an active member of this organization'
      using errcode = '22023';
  end if;

  return query
  select permission.permission_key, permission_override.is_granted
  from unnest(array[
    'view_policy_objectives_register',
    'manage_policy_objectives',
    'view_legal_compliance_register',
    'manage_legal_compliance_obligations',
    'approve_lessons_learned'
  ]::text[]) as permission(permission_key)
  left join public.organization_policy_objective_permission_overrides permission_override
    on permission_override.organization_id = p_organization_id
   and permission_override.user_id = p_target_user_id
   and permission_override.permission_key = permission.permission_key;
end;
$$;

create or replace function public.set_policy_objective_user_permission_override(
  p_organization_id uuid,
  p_target_user_id uuid,
  p_permission_key text,
  p_is_granted boolean default null
)
returns void
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
  if auth.uid() is null or not public.is_org_admin_for_role_management(p_organization_id) then
    raise exception 'Only a Super Administrator can manage individual register permissions'
      using errcode = '42501';
  end if;
  if p_permission_key not in (
    'view_policy_objectives_register',
    'manage_policy_objectives',
    'view_legal_compliance_register',
    'manage_legal_compliance_obligations',
    'approve_lessons_learned'
  ) then
    raise exception 'Unsupported register permission' using errcode = '22023';
  end if;
  if not exists (
    select 1
    from public.memberships membership
    join public.profiles profile
      on profile.id = membership.user_id
     and profile.organization_id = membership.organization_id
    where membership.organization_id = p_organization_id
      and membership.user_id = p_target_user_id
      and profile.account_status = 'active'
      and membership.role <> 'Super Administrator'
  ) then
    raise exception 'The selected user is not an eligible active organization member'
      using errcode = '22023';
  end if;

  if p_is_granted is null then
    delete from public.organization_policy_objective_permission_overrides
    where organization_id = p_organization_id
      and user_id = p_target_user_id
      and permission_key = p_permission_key;
  else
    insert into public.organization_policy_objective_permission_overrides (
      organization_id, user_id, permission_key, is_granted, updated_by, updated_at
    ) values (
      p_organization_id, p_target_user_id, p_permission_key, p_is_granted, auth.uid(), now()
    )
    on conflict (organization_id, user_id, permission_key) do update
    set is_granted = excluded.is_granted,
        updated_by = excluded.updated_by,
        updated_at = excluded.updated_at;
  end if;

  insert into public.activity_logs (organization_id, user_id, activity, metadata)
  values (
    p_organization_id,
    auth.uid(),
    'Organization register permission changed',
    jsonb_build_object(
      'target_user_id', p_target_user_id,
      'permission_key', p_permission_key,
      'is_granted', p_is_granted
    )
  );
end;
$$;

create function public.can_approve_lessons_learned(target_organization_id uuid)
returns boolean
language sql
stable
security definer
set search_path = public, pg_temp
as $$
  select public.is_org_member(target_organization_id)
    and public.has_org_permission(target_organization_id, 'approve_lessons_learned');
$$;

create function public.is_lesson_investigator(
  target_organization_id uuid,
  target_investigation_id uuid
)
returns boolean
language sql
stable
security definer
set search_path = public, pg_temp
as $$
  select exists (
    select 1
    from public.investigations investigation
    where investigation.id = target_investigation_id
      and investigation.organization_id = target_organization_id
      and (select auth.uid()) in (
        investigation.assigned_investigator_id,
        investigation.investigation_lead_id,
        investigation.claimed_by,
        investigation.created_by
      )
  );
$$;

create function public.can_view_lesson_learned(target_lesson_id uuid)
returns boolean
language sql
stable
security definer
set search_path = public, pg_temp
as $$
  select exists (
    select 1
    from public.lessons_learned lesson
    where lesson.id = target_lesson_id
      and (
        (
          lesson.status = 'published'
          and public.is_org_member(lesson.organization_id)
        )
        or public.can_approve_lessons_learned(lesson.organization_id)
        or public.is_lesson_investigator(lesson.organization_id, lesson.investigation_id)
      )
  );
$$;

create function public.can_manage_lesson_reads(target_lesson_id uuid)
returns boolean
language sql
stable
security definer
set search_path = public, pg_temp
as $$
  select exists (
    select 1
    from public.lessons_learned lesson
    where lesson.id = target_lesson_id
      and (
        public.can_approve_lessons_learned(lesson.organization_id)
        or public.has_org_permission(lesson.organization_id, 'manage_incidents')
      )
  );
$$;

create policy lessons_learned_select_authorized
  on public.lessons_learned for select to authenticated
  using (
    (
      status = 'published'
      and public.is_org_member(organization_id)
    )
    or public.can_approve_lessons_learned(organization_id)
    or public.is_lesson_investigator(organization_id, investigation_id)
  );

create policy lessons_learned_update_approver
  on public.lessons_learned for update to authenticated
  using (public.can_approve_lessons_learned(organization_id))
  with check (public.can_approve_lessons_learned(organization_id));

create policy lessons_learned_attachments_select_authorized
  on public.lessons_learned_attachments for select to authenticated
  using (public.can_view_lesson_learned(lesson_id));

create policy lessons_learned_reads_select_authorized
  on public.lessons_learned_reads for select to authenticated
  using (
    user_id = (select auth.uid())
    or public.can_manage_lesson_reads(lesson_id)
  );

create policy lessons_learned_reads_insert_self
  on public.lessons_learned_reads for insert to authenticated
  with check (
    user_id = (select auth.uid())
    and public.can_view_lesson_learned(lesson_id)
  );

create policy lessons_learned_user_state_select_self
  on public.lessons_learned_user_state for select to authenticated
  using (user_id = (select auth.uid()));
create policy lessons_learned_user_state_insert_self
  on public.lessons_learned_user_state for insert to authenticated
  with check (user_id = (select auth.uid()));
create policy lessons_learned_user_state_update_self
  on public.lessons_learned_user_state for update to authenticated
  using (user_id = (select auth.uid()))
  with check (user_id = (select auth.uid()));

create function public.get_lesson_attachment_url_context(p_attachment_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = pg_catalog, public
as $$
declare
  result jsonb;
begin
  if auth.uid() is null or not exists (
    select 1
    from public.lessons_learned_attachments attachment
    where attachment.id = p_attachment_id
      and public.can_view_lesson_learned(attachment.lesson_id)
  ) then
    return null;
  end if;

  select jsonb_build_object(
    'attachment_id', attachment.id,
    'storage_bucket', case
      when incident.is_anonymous and evidence.uploaded_by is null
        then 'anonymous-incident-evidence'
      else 'incident-evidence'
    end,
    'storage_path', evidence.storage_path,
    'file_name', attachment.file_name,
    'file_type', attachment.file_type
  )
  into result
  from public.lessons_learned_attachments attachment
  join public.lessons_learned lesson on lesson.id = attachment.lesson_id
  join public.incident_evidence evidence on evidence.id = attachment.incident_evidence_id
  join public.investigations investigation on investigation.id = lesson.investigation_id
  join public.incidents incident
    on incident.id = investigation.incident_id
   and incident.organization_id = lesson.organization_id
  where attachment.id = p_attachment_id;

  return result;
end;
$$;

revoke all on function public.custom_role_permissions_allowed() from public, anon, authenticated, service_role;
revoke all on function public.has_org_permission(uuid, text) from public, anon;
revoke all on function public.get_policy_objective_user_permission_overrides(uuid, uuid) from public, anon;
revoke all on function public.set_policy_objective_user_permission_override(uuid, uuid, text, boolean) from public, anon;
revoke all on function public.can_approve_lessons_learned(uuid) from public, anon, authenticated, service_role;
revoke all on function public.is_lesson_investigator(uuid, uuid) from public, anon, authenticated, service_role;
revoke all on function public.can_view_lesson_learned(uuid) from public, anon, authenticated, service_role;
revoke all on function public.can_manage_lesson_reads(uuid) from public, anon, authenticated, service_role;
revoke all on function public.get_lesson_attachment_url_context(uuid) from public, anon;

grant execute on function public.has_org_permission(uuid, text) to authenticated;
grant execute on function public.get_policy_objective_user_permission_overrides(uuid, uuid) to authenticated;
grant execute on function public.set_policy_objective_user_permission_override(uuid, uuid, text, boolean) to authenticated;
grant execute on function public.get_lesson_attachment_url_context(uuid) to authenticated;
grant execute on function public.can_approve_lessons_learned(uuid) to authenticated;
grant execute on function public.is_lesson_investigator(uuid, uuid) to authenticated;
grant execute on function public.can_view_lesson_learned(uuid) to authenticated;
grant execute on function public.can_manage_lesson_reads(uuid) to authenticated;

notify pgrst, 'reload schema';
