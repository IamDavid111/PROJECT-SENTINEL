begin;
create extension if not exists pgtap with schema extensions;
select extensions.plan(20);

insert into auth.users(id, aud, role, email, encrypted_password, raw_app_meta_data, raw_user_meta_data, created_at, updated_at)
values
  ('f1000000-0000-4000-8000-000000000001', 'authenticated', 'authenticated', 'team-dashboard-1@example.com', '', '{}'::jsonb, '{}'::jsonb, now(), now()),
  ('f1000000-0000-4000-8000-000000000002', 'authenticated', 'authenticated', 'team-dashboard-2@example.com', '', '{}'::jsonb, '{}'::jsonb, now(), now()),
  ('f1000000-0000-4000-8000-000000000003', 'authenticated', 'authenticated', 'team-dashboard-3@example.com', '', '{}'::jsonb, '{}'::jsonb, now(), now());

select set_config('app.super_admin_initialization', 'on', true);
insert into public.organizations(id, company_code, company_name, industry, company_size, country, state, contact_email, contact_phone, original_super_admin_id)
values (
  'f2000000-0000-4000-8000-000000000001', 'TEAM_DASH_TEST', 'Team Dashboard Test',
  'Testing', '1-10', 'Nigeria', 'Lagos', 'team-dashboard@example.com', '12345678',
  'f1000000-0000-4000-8000-000000000001'
);
insert into public.profiles(id, organization_id, full_name, account_status)
values
  ('f1000000-0000-4000-8000-000000000001', 'f2000000-0000-4000-8000-000000000001', 'Team Member One', 'active'),
  ('f1000000-0000-4000-8000-000000000002', 'f2000000-0000-4000-8000-000000000001', 'Team Member Two', 'active'),
  ('f1000000-0000-4000-8000-000000000003', 'f2000000-0000-4000-8000-000000000001', 'Organization Nonmember', 'active');
insert into public.company_settings(organization_id, departments, severity_levels)
values (
  'f2000000-0000-4000-8000-000000000001',
  '["Operations"]'::jsonb,
  '["High","Medium"]'::jsonb
);
select set_config('request.jwt.claim.sub', 'f1000000-0000-4000-8000-000000000001', true);
insert into public.memberships(user_id, organization_id, role)
values
  ('f1000000-0000-4000-8000-000000000001', 'f2000000-0000-4000-8000-000000000001', 'Super Administrator'),
  ('f1000000-0000-4000-8000-000000000002', 'f2000000-0000-4000-8000-000000000001', 'Field Worker'),
  ('f1000000-0000-4000-8000-000000000003', 'f2000000-0000-4000-8000-000000000001', 'Organization Administrator');
insert into public.investigation_team_members(organization_id, severity_level, user_id, added_by)
values (
  'f2000000-0000-4000-8000-000000000001', 'High',
  'f1000000-0000-4000-8000-000000000001', 'f1000000-0000-4000-8000-000000000001'
);
insert into public.investigation_team_members(organization_id, severity_level, user_id, added_by)
values (
  'f2000000-0000-4000-8000-000000000001', 'Medium',
  'f1000000-0000-4000-8000-000000000002', 'f1000000-0000-4000-8000-000000000001'
);
insert into public.investigation_deadlines(
  organization_id, critical_hours, high_hours, medium_hours, low_hours
) values (
  'f2000000-0000-4000-8000-000000000001', 24, 48, 168, 336
);
alter table public.incidents disable trigger incidents_validate_company_configuration;
insert into public.incidents(
  id, organization_id, reference_number, report_type, status, title,
  occurred_at, reported_at, reported_by, created_by, severity,
  incident_category, department, created_at
) values (
  'f3000000-0000-4000-8000-000000000001',
  'f2000000-0000-4000-8000-000000000001',
  'TEAM-DASH-001', 'incident', 'submitted', 'Card incident',
  now() - interval '4 days', now() - interval '4 days',
  'f1000000-0000-4000-8000-000000000001',
  'f1000000-0000-4000-8000-000000000001',
  'High', 'Testing', 'Operations', now() - interval '3 days'
);
alter table public.incidents enable trigger incidents_validate_company_configuration;
alter table public.incidents disable trigger incidents_validate_company_configuration;
alter table public.incidents disable trigger incidents_reject_closed_insert;
insert into public.incidents(
  id, organization_id, reference_number, report_type, status, title,
  occurred_at, reported_at, reported_by, created_by, severity,
  incident_category, created_at
) values (
  'f3000000-0000-4000-8000-000000000002',
  'f2000000-0000-4000-8000-000000000001',
  'TEAM-DASH-002', 'incident', 'closed', 'Reopen incident',
  now() - interval '10 days', now() - interval '10 days',
  'f1000000-0000-4000-8000-000000000001',
  'f1000000-0000-4000-8000-000000000001',
  'High', 'Testing', now() - interval '10 days'
);
alter table public.incidents enable trigger incidents_validate_company_configuration;
alter table public.incidents enable trigger incidents_reject_closed_insert;
insert into public.investigations(
  id, organization_id, incident_id, status, level, no_team_assigned,
  created_by, claimed_by, claimed_at, completed_at, due_at
) values (
  'f4000000-0000-4000-8000-000000000002',
  'f2000000-0000-4000-8000-000000000001',
  'f3000000-0000-4000-8000-000000000002',
  'completed', 'High', false,
  'f1000000-0000-4000-8000-000000000001',
  'f1000000-0000-4000-8000-000000000001', now() - interval '5 days',
  now() - interval '1 day', now() - interval '7 days'
);

set local role authenticated;
create temp table claimed_email as
select * from public.claim_next_investigation_email();
select extensions.is(
  (select event_type from claimed_email),
  'team_member_added',
  'adding a team member queues its email outside the settings request'
);
select public.complete_investigation_email(
  (select job_id from claimed_email), true, null
);
truncate claimed_email;
insert into claimed_email
select * from public.claim_next_investigation_email();
select extensions.is(
  (select event_type from claimed_email),
  'team_member_added',
  'each additional team membership is independently queued'
);
select public.complete_investigation_email(
  (select job_id from claimed_email), true, null
);
truncate claimed_email;
insert into claimed_email
select * from public.claim_next_investigation_email();
select extensions.is(
  (select event_type from claimed_email),
  'incident_team_assigned',
  'new incidents queue matching-team email delivery'
);
select public.complete_investigation_email(
  (select job_id from claimed_email), true, null
);
truncate claimed_email;
insert into claimed_email
select * from public.claim_next_investigation_email();
select extensions.is(
  (select event_type from claimed_email),
  'incident_reporter_assigned',
  'reporter assignment queues a privacy-safe status email'
);
select public.complete_investigation_email(
  (select job_id from claimed_email), true, null
);
select extensions.is(
  (select array_agg(severity_level) from public.list_my_investigation_teams()),
  array['High']::text[],
  'team members see only their assigned dashboards'
);
select extensions.is(
  jsonb_array_length(public.get_investigation_team_dashboard('High', 1)->'members'),
  1,
  'dashboard returns the assigned team roster'
);
select extensions.ok(
  exists (
    select 1
    from public.list_investigation_team_candidates('High', 'Member')
    where user_id = 'f1000000-0000-4000-8000-000000000002'::uuid
  ),
  'team members can search organization candidates'
);
select extensions.is(
  jsonb_array_length(public.get_investigation_team_dashboard('High', 1, 'new')->'incidents'),
  1,
  'new investigations appear automatically on the team dashboard'
);
select extensions.ok(
  (
    (public.get_investigation_team_dashboard('High', 1, 'new')#>>'{incidents,0,dueAt}')::timestamptz
      = (now()::timestamptz - interval '1 day')
  )
  and (public.get_investigation_team_dashboard('High', 1, 'new')#>>'{incidents,0,isOverdue}') = 'true',
  'dashboard calculates configured deadlines and overdue state'
);
select public.add_investigation_team_member(
  'High', 'f1000000-0000-4000-8000-000000000002'
);
select extensions.is(
  jsonb_array_length(public.get_investigation_team_dashboard('High', 1)->'members'),
  2,
  'team members can add another person to their team'
);
select public.claim_investigation_team_incident(
  (select id from public.investigations where incident_id = 'f3000000-0000-4000-8000-000000000001')
);
select extensions.is(
  (public.get_investigation_team_dashboard('High', 1, 'in_progress')->'viewCounts'->>'inProgress')::integer,
  1,
  'claiming moves an open incident to the in-progress view'
);
select public.get_investigation_audit(
  (select id from public.investigations where incident_id = 'f3000000-0000-4000-8000-000000000001')
);
update public.investigations
set investigation_summary = 'Edited audit test'
where incident_id = 'f3000000-0000-4000-8000-000000000001';
reset role;
select sentinel_private.process_investigation_audit_queue();
set local role authenticated;
select extensions.ok(
  (public.get_investigation_audit(
    (select id from public.investigations where incident_id = 'f3000000-0000-4000-8000-000000000001')
  )->'entries') @> '[{"action":"viewed"}]'::jsonb
  and (public.get_investigation_audit(
    (select id from public.investigations where incident_id = 'f3000000-0000-4000-8000-000000000001')
  )->'entries') @> '[{"action":"claimed"}]'::jsonb
  and (public.get_investigation_audit(
    (select id from public.investigations where incident_id = 'f3000000-0000-4000-8000-000000000001')
  )->'entries') @> '[{"action":"edited"}]'::jsonb,
  'asynchronous audit records view, claim, and edit actors'
);
select set_config('request.jwt.claim.sub', 'f1000000-0000-4000-8000-000000000002', true);
select extensions.throws_ok(
  $$
    select public.claim_investigation_team_incident(
      (select id from public.investigations where incident_id = 'f3000000-0000-4000-8000-000000000001')
    )
  $$,
  '42501',
  'This incident has already been claimed or is unavailable to your team',
  'a second team member cannot claim the same incident'
);
select set_config('request.jwt.claim.sub', 'f1000000-0000-4000-8000-000000000001', true);
update public.incidents
set severity = 'Medium'
where id = 'f3000000-0000-4000-8000-000000000001';
select extensions.is(
  (select level from public.investigations
   where incident_id = 'f3000000-0000-4000-8000-000000000001'),
  'Medium',
  'severity changes reroute the investigation to the matching team'
);
select extensions.ok(
  exists (
    select 1 from public.investigation_timeline_events event
    join public.investigations investigation on investigation.id = event.investigation_id
    where investigation.incident_id = 'f3000000-0000-4000-8000-000000000001'
      and event.event_type = 'severity_changed'
      and event.details->>'old_severity' = 'High'
      and event.details->>'new_severity' = 'Medium'
      and event.actor_id = auth.uid()
  ),
  'severity changes record old value, new value, actor, and time'
);
select set_config('request.jwt.claim.sub', 'f1000000-0000-4000-8000-000000000002', true);
select extensions.is(
  jsonb_array_length(public.get_investigation_team_dashboard('Medium', 1, 'new')->'incidents'),
  1,
  'rerouted unclaimed incidents appear in the destination team New view'
);
select set_config('request.jwt.claim.sub', 'f1000000-0000-4000-8000-000000000001', true);
select public.reopen_incident(
  'f3000000-0000-4000-8000-000000000002',
  'f1000000-0000-4000-8000-000000000001',
  'Recheck closure'
);
select extensions.is(
  jsonb_array_length(public.get_investigation_team_dashboard('High', 1, 'new')->'incidents'),
  1,
  'reopening a closed incident returns it to the team New view'
);
reset role;
select sentinel_private.process_investigation_audit_queue();
set local role authenticated;
select extensions.ok(
  (public.get_investigation_audit(
    (select id from public.investigations where incident_id = 'f3000000-0000-4000-8000-000000000002')
  )->'entries') @> '[{"action":"reopened"}]'::jsonb,
  'reopen events are written to the asynchronous audit trail'
);
select set_config('request.jwt.claim.sub', 'f1000000-0000-4000-8000-000000000003', true);
select extensions.is(
  (select count(*)::integer from public.list_my_investigation_teams()),
  0,
  'an administrator without team membership receives no investigation dashboards'
);
select extensions.throws_ok(
  $$select public.get_investigation_team_dashboard('High', 1)$$,
  '42501',
  'Not authorized to view this investigation team',
  'non-team members cannot query a team dashboard'
);

select * from extensions.finish();
rollback;
