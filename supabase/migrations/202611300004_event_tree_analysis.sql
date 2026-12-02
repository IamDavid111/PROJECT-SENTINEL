-- Event Tree uses the existing JSONB root-cause record, scoped by the
-- investigation's existing organization checks and row-level security.

create or replace function sentinel_private.investigation_root_cause(
  root_method text,
  breakdown jsonb
)
returns text
language plpgsql
immutable
set search_path = pg_catalog
as $$
declare
  answer text;
  answers jsonb;
  root_causes text[] := array[]::text[];
  entry jsonb;
  node jsonb;
  pending jsonb[] := array[]::jsonb[];
  event_pending jsonb[] := array[]::jsonb[];
  task jsonb;
  children jsonb;
  branch jsonb;
  next_node jsonb;
  root_flag boolean;
  node_count integer := 0;
  heading text;
  branch_name text;
  node_id text;
  node_ids text[] := array[]::text[];
  summary text;
begin
  if jsonb_typeof(breakdown) is distinct from 'object' then
    return null;
  end if;
  if breakdown->>'method' is distinct from root_method then
    return null;
  end if;

  if root_method = '5_whys' then
    answers := breakdown->'answers';
    if jsonb_typeof(answers) is distinct from 'array' then return null; end if;
    if jsonb_array_length(answers) > 5 then
      raise exception 'The 5 Whys method allows at most five answers';
    end if;
    if jsonb_array_length(answers) = 0 then return null; end if;
    for entry in select value from jsonb_array_elements(answers) loop
      if jsonb_typeof(entry) is distinct from 'string' or nullif(btrim(entry #>> '{}'), '') is null then
        return null;
      end if;
      answer := btrim(entry #>> '{}');
    end loop;
    return answer;
  elsif root_method = 'fishbone' then
    if jsonb_typeof(breakdown->'categories') is distinct from 'object' then return null; end if;
    foreach heading in array array['People', 'Process', 'Equipment', 'Environment', 'Management'] loop
      if jsonb_typeof(breakdown->'categories'->heading) is distinct from 'array' then return null; end if;
      for entry in select value from jsonb_array_elements(breakdown->'categories'->heading) loop
        if jsonb_typeof(entry) is distinct from 'object'
          or jsonb_typeof(entry->'cause') is distinct from 'string'
          or jsonb_typeof(entry->'is_root_cause') is distinct from 'boolean' then
          return null;
        end if;
        if (entry->>'is_root_cause')::boolean then
          answer := nullif(btrim(entry->>'cause'), '');
          if answer is null then return null; end if;
          root_causes := array_append(root_causes, answer);
        end if;
      end loop;
    end loop;
    return nullif(array_to_string(root_causes, '; '), '');
  elsif root_method = 'fault_tree' then
    if nullif(btrim(breakdown->>'top_event'), '') is null
      or coalesce(breakdown->>'gate', '') not in ('AND', 'OR')
      or jsonb_typeof(breakdown->'causes') is distinct from 'array' then
      return null;
    end if;
    for entry in select value from jsonb_array_elements(breakdown->'causes') loop
      pending := array_append(pending, entry);
    end loop;
    while coalesce(array_length(pending, 1), 0) > 0 loop
      node := pending[array_length(pending, 1)];
      pending := pending[1:array_length(pending, 1) - 1];
      node_count := node_count + 1;
      if node_count > 200 or jsonb_typeof(node) is distinct from 'object'
        or nullif(btrim(node->>'cause'), '') is null
        or jsonb_typeof(node->'is_root_cause') is distinct from 'boolean' then
        return null;
      end if;
      children := node->'children';
      if children is null then children := '[]'::jsonb; end if;
      if jsonb_typeof(children) is distinct from 'array' then return null; end if;
      root_flag := (node->>'is_root_cause')::boolean;
      if jsonb_array_length(children) > 0 then
        if root_flag or coalesce(node->>'gate', '') not in ('AND', 'OR') then return null; end if;
        for entry in select value from jsonb_array_elements(children) loop
          pending := array_append(pending, entry);
        end loop;
      elsif root_flag then
        root_causes := array_append(root_causes, btrim(node->>'cause'));
      end if;
    end loop;
    return nullif(array_to_string(root_causes, '; '), '');
  elsif root_method = 'event_tree' then
    if nullif(btrim(breakdown->>'initiating_event'), '') is null
      or char_length(breakdown->>'initiating_event') > 2000
      or jsonb_typeof(breakdown->'root') is distinct from 'object'
      or jsonb_typeof(breakdown->'narrative') is distinct from 'string'
      or char_length(breakdown->>'narrative') > 10000 then
      return null;
    end if;

    event_pending := array_append(event_pending,
      jsonb_build_object('node', breakdown->'root', 'branch', 'failure'));
    event_pending := array_append(event_pending,
      jsonb_build_object('node', breakdown->'root', 'branch', 'success'));

    while coalesce(array_length(event_pending, 1), 0) > 0 loop
      task := event_pending[array_length(event_pending, 1)];
      event_pending := event_pending[1:array_length(event_pending, 1) - 1];
      node := task->'node';
      branch_name := task->>'branch';
      branch := node->branch_name;

      if jsonb_typeof(node) is distinct from 'object'
        or branch_name not in ('success', 'failure')
        or jsonb_typeof(branch) is distinct from 'object' then
        return null;
      end if;

      if branch_name = 'success' then
        node_count := node_count + 1;
        node_id := node->>'id';
        if node_count > 200
          or jsonb_typeof(node->'id') is distinct from 'string'
          or nullif(btrim(node_id), '') is null
          or char_length(node_id) > 200
          or node_id = any(node_ids)
          or jsonb_typeof(node->'barrier_name') is distinct from 'string'
          or nullif(btrim(node->>'barrier_name'), '') is null
          or char_length(node->>'barrier_name') > 200
          or jsonb_typeof(node->'barrier_description') is distinct from 'string'
          or nullif(btrim(node->>'barrier_description'), '') is null
          or char_length(node->>'barrier_description') > 10000 then
          return null;
        end if;
        node_ids := array_append(node_ids, node_id);
      end if;

      if jsonb_typeof(branch->'response') is distinct from 'string'
        or nullif(btrim(branch->>'response'), '') is null
        or char_length(branch->>'response') > 10000 then
        return null;
      end if;

      if jsonb_typeof(branch->'outcome') is distinct from 'string'
        or not (branch ? 'next') then
        return null;
      end if;

      next_node := branch->'next';
      if next_node is null or jsonb_typeof(next_node) = 'null' then
        if nullif(btrim(branch->>'outcome'), '') is null
          or char_length(branch->>'outcome') > 10000 then
          return null;
        end if;
        root_causes := array_append(root_causes, btrim(branch->>'outcome'));
      elsif jsonb_typeof(next_node) = 'object' then
        if nullif(btrim(branch->>'outcome'), '') is not null then
          return null;
        end if;
        event_pending := array_append(event_pending,
          jsonb_build_object('node', next_node, 'branch', 'failure'));
        event_pending := array_append(event_pending,
          jsonb_build_object('node', next_node, 'branch', 'success'));
      else
        return null;
      end if;
    end loop;

    summary := nullif(array_to_string(root_causes, '; '), '');
    if summary is null or char_length(summary) > 10000 then return null; end if;
    return summary;
  end if;
  return null;
end;
$$;

revoke all on function sentinel_private.investigation_root_cause(text, jsonb)
  from public, anon, authenticated, service_role;

create or replace function public.save_investigation_record(
  target_investigation_id uuid,
  p_record jsonb,
  close_investigation boolean default false
)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, public, sentinel_private
as $$
declare
  current_record public.investigations;
  method text := nullif(btrim(p_record->>'root_cause_method'), '');
  breakdown jsonb := p_record->'root_cause_breakdown';
  root_cause text;
  report_id uuid;
  evidence_row public.incident_evidence;
  attachment_id uuid;
  attachment_ids jsonb := coalesce(p_record->'attachment_ids', '[]'::jsonb);
  actor uuid := auth.uid();
begin
  if actor is null or jsonb_typeof(p_record) is distinct from 'object' then
    raise exception 'A valid authenticated investigation record is required' using errcode = '42501';
  end if;

  select investigation.* into current_record
  from public.investigations investigation
  where investigation.id = target_investigation_id
  for update;
  if not found or not public.can_view_investigation(current_record.organization_id, current_record.id)
    or not (
      public.is_investigation_administrator(current_record.organization_id)
      or exists (
        select 1 from public.investigation_team_members team
        where team.organization_id = current_record.organization_id
          and team.severity_level = current_record.level
          and team.user_id = actor
      )
    ) then
    raise exception 'Not authorized to update this investigation' using errcode = '42501';
  end if;
  if current_record.status = 'completed' then
    raise exception 'This investigation is already closed';
  end if;

  if jsonb_typeof(attachment_ids) is distinct from 'array' then
    raise exception 'Investigation attachments must be a list';
  end if;
  if jsonb_array_length(attachment_ids) > 50 then
    raise exception 'An investigation can have at most 50 additional attachments';
  end if;
  if method is not null and method not in ('5_whys', 'fishbone', 'fault_tree', 'event_tree') then
    raise exception 'Choose a supported root cause method';
  end if;
  if breakdown is not null and jsonb_typeof(breakdown) is distinct from 'object' then
    raise exception 'Root cause breakdown must be structured JSON';
  end if;

  if close_investigation then
    if nullif(btrim(p_record->>'immediate_causes'), '') is null then
      raise exception 'Immediate causes are required';
    end if;
    if method is null or breakdown is null then
      raise exception 'A root cause method and breakdown are required';
    end if;
    root_cause := sentinel_private.investigation_root_cause(method, breakdown);
    if root_cause is null then
      raise exception 'Complete the root cause analysis and mark at least one root cause';
    end if;
  elsif method is not null and breakdown is not null then
    root_cause := sentinel_private.investigation_root_cause(method, breakdown);
  end if;

  if nullif(p_record->>'report_evidence_id', '') is not null then
    begin
      report_id := (p_record->>'report_evidence_id')::uuid;
    exception when invalid_text_representation then
      raise exception 'Investigation report reference is invalid';
    end;
    select evidence.* into evidence_row
    from public.incident_evidence evidence
    where evidence.id = report_id
      and evidence.organization_id = current_record.organization_id
      and evidence.incident_id = current_record.incident_id;
    if not found or evidence_row.file_size > 10485760
      or evidence_row.mime_type not in (
        'application/pdf',
        'application/msword',
        'application/vnd.openxmlformats-officedocument.wordprocessingml.document'
      )
      or not (
        (lower(evidence_row.original_filename) ~ '\.pdf$' and evidence_row.mime_type = 'application/pdf')
        or (lower(evidence_row.original_filename) ~ '\.doc$' and evidence_row.mime_type = 'application/msword')
        or (lower(evidence_row.original_filename) ~ '\.docx$'
          and evidence_row.mime_type = 'application/vnd.openxmlformats-officedocument.wordprocessingml.document')
        or (lower(evidence_row.original_filename) = 'evidence'
          and evidence_row.mime_type in (
            'application/pdf',
            'application/msword',
            'application/vnd.openxmlformats-officedocument.wordprocessingml.document'
          ))
      ) then
      raise exception 'The investigation report must be a PDF or Word document';
    end if;
  elsif close_investigation then
    raise exception 'An investigation report is required';
  end if;

  for attachment_id in
    select value::text::uuid from jsonb_array_elements_text(attachment_ids)
  loop
    if not exists (
      select 1 from public.incident_evidence evidence
      where evidence.id = attachment_id
        and evidence.organization_id = current_record.organization_id
        and evidence.incident_id = current_record.incident_id
    ) then
      raise exception 'An attachment does not belong to this incident';
    end if;
  end loop;

  if report_id is not null then
    delete from public.investigation_attachments
    where investigation_id = target_investigation_id and attachment_type = 'report'
      and incident_evidence_id <> report_id;
    insert into public.investigation_attachments(
      organization_id, investigation_id, incident_evidence_id, attachment_type
    ) values (
      current_record.organization_id, target_investigation_id, report_id, 'report'
    )
    on conflict (investigation_id, incident_evidence_id)
    do update set attachment_type = 'report';
  else
    delete from public.investigation_attachments
    where investigation_id = target_investigation_id and attachment_type = 'report';
  end if;

  delete from public.investigation_attachments linked
  where linked.investigation_id = target_investigation_id
    and linked.attachment_type = 'attachment'
    and not exists (
      select 1 from jsonb_array_elements_text(attachment_ids) selected(value)
      where selected.value::uuid = linked.incident_evidence_id
    );
  for attachment_id in
    select value::text::uuid from jsonb_array_elements_text(attachment_ids)
  loop
    insert into public.investigation_attachments(
      organization_id, investigation_id, incident_evidence_id, attachment_type
    ) values (
      current_record.organization_id, target_investigation_id, attachment_id, 'attachment'
    )
    on conflict (investigation_id, incident_evidence_id)
    do update set attachment_type = 'attachment';
  end loop;

  update public.investigations
  set witness_statement = nullif(btrim(p_record->>'witness_statement'), ''),
      immediate_causes = nullif(btrim(p_record->>'immediate_causes'), ''),
      root_cause_method = method,
      root_cause_breakdown = case when method is null then null else breakdown end,
      root_causes_summary = root_cause,
      contributing_factors = nullif(btrim(p_record->>'contributing_factors'), ''),
      started_at = coalesce(started_at, now()),
      status = case when close_investigation then 'completed'::public.investigation_status
                    else 'in_progress'::public.investigation_status end,
      closed_at = case when close_investigation then now() else null end,
      completed_at = case when close_investigation then now() else null end
  where id = target_investigation_id;

  if not close_investigation then
    insert into public.investigation_timeline_events(
      organization_id, investigation_id, event_type, actor_id, details
    ) values (
      current_record.organization_id, target_investigation_id, 'finding_added',
      actor, jsonb_build_object('record_saved', true, 'closed', false)
    );
  end if;

  return public.get_investigation_record(target_investigation_id);
end;
$$;

revoke all on function public.save_investigation_record(uuid, jsonb, boolean) from public, anon;
grant execute on function public.save_investigation_record(uuid, jsonb, boolean) to authenticated;

create or replace function public.enforce_investigation_workflow()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if new.organization_id is distinct from old.organization_id
    or new.incident_id is distinct from old.incident_id
    or new.created_by is distinct from old.created_by then
    raise exception 'Investigation ownership cannot be changed';
  end if;

  if new.assigned_investigator_id is distinct from old.assigned_investigator_id
    or new.investigation_lead_id is distinct from old.investigation_lead_id
    or new.assigned_by is distinct from old.assigned_by
    or new.assigned_at is distinct from old.assigned_at then
    if not public.can_assign_investigation(old.organization_id) then
      raise exception 'You are not authorized to assign this investigation';
    end if;
    if new.assigned_by is distinct from (select auth.uid()) then
      raise exception 'Assignment actor must be the authenticated user';
    end if;
  end if;

  if new.status is distinct from old.status then
    if old.status = 'completed' and new.status = 'assigned' then
      if not public.can_reopen_incidents(old.organization_id)
        or not exists (
          select 1 from public.incident_reopen_events reopening
          where reopening.incident_id = old.incident_id
            and reopening.organization_id = old.organization_id
            and reopening.reopened_by = auth.uid()
        ) then
        raise exception 'Only a Super Administrator can reopen an investigation' using errcode = '42501';
      end if;
    elsif new.status = 'completed' and (
        nullif(btrim(new.immediate_causes), '') is null
        or new.root_cause_method is null
        or new.root_cause_method not in ('5_whys', 'fishbone', 'fault_tree', 'event_tree')
        or new.root_cause_breakdown is null
        or nullif(btrim(new.root_causes_summary), '') is null
        or sentinel_private.investigation_root_cause(
          new.root_cause_method, new.root_cause_breakdown
        ) is distinct from new.root_causes_summary
        or not exists (
          select 1
          from public.investigation_attachments linked
          join public.incident_evidence evidence
            on evidence.id = linked.incident_evidence_id
            and evidence.organization_id = linked.organization_id
          where linked.organization_id = old.organization_id
            and linked.investigation_id = old.id
            and linked.attachment_type = 'report'
            and evidence.incident_id = old.incident_id
            and evidence.mime_type in (
              'application/pdf', 'application/msword',
              'application/vnd.openxmlformats-officedocument.wordprocessingml.document'
            )
            and (
              (lower(evidence.original_filename) ~ '\.pdf$' and evidence.mime_type = 'application/pdf')
              or (lower(evidence.original_filename) ~ '\.doc$' and evidence.mime_type = 'application/msword')
              or (lower(evidence.original_filename) ~ '\.docx$'
                and evidence.mime_type = 'application/vnd.openxmlformats-officedocument.wordprocessingml.document')
              or (lower(evidence.original_filename) = 'evidence')
            )
        )
    ) then
      raise exception 'Complete the investigation record and attach a valid report before closing';
    elsif not (
        (old.status in ('not_started', 'assigned') and new.status in ('in_progress', 'completed'))
      or (old.status = 'in_progress' and new.status in ('pending_review', 'completed'))
      or (old.status = 'pending_review' and new.status = 'completed')
    ) then
      raise exception 'Invalid investigation workflow transition from % to %', old.status, new.status;
    end if;
    if not public.can_manage_investigation(old.organization_id, old.id) then
      raise exception 'You are not authorized to change this investigation status';
    end if;
  end if;

  if new.status = 'in_progress' and new.started_at is null then
    new.started_at := now();
  end if;
  if new.status = 'completed' and new.completed_at is null then
    new.completed_at := now();
  end if;
  if new.status = 'completed' and old.status is distinct from new.status then
    new.closed_at := coalesce(new.closed_at, now());
    insert into public.investigation_timeline_events(
      organization_id, investigation_id, event_type, actor_id, details
    ) values (
      old.organization_id, old.id, 'completed', auth.uid(),
      jsonb_build_object('record_saved', true, 'closed', true)
    );
  end if;
  return new;
end;
$$;

notify pgrst, 'reload schema';
