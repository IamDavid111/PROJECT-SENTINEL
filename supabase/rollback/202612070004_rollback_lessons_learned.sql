do $$
declare existing_job record;
begin
  for existing_job in
    select jobid from cron.job where jobname = 'lessons-learned-creation'
  loop
    perform cron.unschedule(existing_job.jobid);
  end loop;
end;
$$;

drop trigger if exists lessons_learned_enqueue_creation on public.investigations;
drop function if exists sentinel_private.process_lessons_learned_creation_queue();
drop function if exists sentinel_private.enqueue_lessons_learned_creation();
drop table if exists sentinel_private.lessons_learned_creation_queue;
drop table if exists sentinel_private.lessons_learned_creation_errors;

drop function if exists public.get_lesson_attachment_url_context(uuid);
drop function if exists public.can_manage_lesson_reads(uuid);
drop function if exists public.can_view_lesson_learned(uuid);
drop function if exists public.is_lesson_investigator(uuid, uuid);
drop function if exists public.can_approve_lessons_learned(uuid);

drop table if exists public.lessons_learned_user_state;
drop table if exists public.lessons_learned_reads;
drop table if exists public.lessons_learned_attachments;
drop table if exists public.lessons_learned;

delete from public.organization_policy_objective_permission_overrides
where permission_key = 'approve_lessons_learned';
update public.organization_builtin_role_settings
set permissions = permissions - 'approve_lessons_learned'
where permissions ? 'approve_lessons_learned';
update public.custom_roles
set permissions = permissions - 'approve_lessons_learned'
where permissions ? 'approve_lessons_learned';
alter table public.organization_policy_objective_permission_overrides
  drop constraint if exists organization_policy_objective_permission_overrides_permission_key_check;
alter table public.organization_policy_objective_permission_overrides
  add constraint organization_policy_objective_permission_overrides_permission_key_check
  check (permission_key in (
    'view_policy_objectives_register',
    'manage_policy_objectives',
    'view_legal_compliance_register',
    'manage_legal_compliance_obligations'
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
    'manage_legal_compliance_obligations', 'update_compliance'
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
          'manage_legal_compliance_obligations'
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
    'manage_legal_compliance_obligations'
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
    'manage_legal_compliance_obligations'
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

revoke all on function public.has_org_permission(uuid, text) from public, anon;
revoke all on function public.get_policy_objective_user_permission_overrides(uuid, uuid) from public, anon;
revoke all on function public.set_policy_objective_user_permission_override(uuid, uuid, text, boolean) from public, anon;
grant execute on function public.has_org_permission(uuid, text) to authenticated;
grant execute on function public.get_policy_objective_user_permission_overrides(uuid, uuid) to authenticated;
grant execute on function public.set_policy_objective_user_permission_override(uuid, uuid, text, boolean) to authenticated;

notify pgrst, 'reload schema';
