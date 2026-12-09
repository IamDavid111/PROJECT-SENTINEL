create table public.lessons_learned_notification_settings (
  organization_id uuid primary key references public.organizations(id) on delete cascade,
  publish_notifications_enabled boolean not null default true,
  updated_by uuid references auth.users(id) on delete set null,
  updated_at timestamptz not null default now()
);

alter table public.lessons_learned_notification_settings enable row level security;
alter table public.lessons_learned_notification_settings force row level security;
revoke all on public.lessons_learned_notification_settings
  from public, anon, authenticated, service_role;
grant select on public.lessons_learned_notification_settings to authenticated;

create policy lessons_notification_settings_select_member
  on public.lessons_learned_notification_settings for select to authenticated
  using (public.is_org_member(organization_id));

create unique index if not exists lessons_learned_notifications_user_event_idx
  on public.lessons_learned_notifications (lesson_id, user_id, notification_type);

alter table sentinel_private.lessons_learned_notification_outbox
  add column status text not null default 'pending'
    check (status in ('pending', 'processing', 'sent', 'failed')),
  add column attempts integer not null default 0,
  add column locked_at timestamptz,
  add column next_attempt_at timestamptz not null default now(),
  add column last_error text;

create table sentinel_private.lessons_learned_email_outbox (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id) on delete cascade,
  lesson_id uuid not null references public.lessons_learned(id) on delete cascade,
  recipient_id uuid not null,
  event_type text not null default 'published',
  status text not null default 'pending'
    check (status in ('pending', 'sending', 'sent', 'failed')),
  attempts integer not null default 0,
  locked_at timestamptz,
  next_attempt_at timestamptz not null default now(),
  last_error text,
  created_at timestamptz not null default now(),
  completed_at timestamptz,
  unique (lesson_id, recipient_id, event_type),
  foreign key (recipient_id, organization_id)
    references public.profiles(id, organization_id)
    on delete cascade
);

alter table sentinel_private.lessons_learned_email_outbox enable row level security;
alter table sentinel_private.lessons_learned_email_outbox force row level security;
revoke all on sentinel_private.lessons_learned_email_outbox
  from public, anon, authenticated, service_role;

create index lessons_notification_email_dispatch_idx
  on sentinel_private.lessons_learned_email_outbox (
    organization_id, status, next_attempt_at, created_at
  );
create index lessons_notification_publish_dispatch_idx
  on sentinel_private.lessons_learned_notification_outbox (
    status, next_attempt_at, created_at
  );

create function public.get_lessons_learned_notification_settings(p_organization_id uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select coalesce((
    select settings.publish_notifications_enabled
    from public.lessons_learned_notification_settings settings
    where settings.organization_id = p_organization_id
      and public.is_org_member(p_organization_id)
  ), true);
$$;

create function public.set_lessons_learned_publish_notifications(
  p_organization_id uuid,
  p_enabled boolean
)
returns boolean
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
  if auth.uid() is null or not exists (
    select 1
    from public.memberships membership
    join public.profiles profile
      on profile.id = membership.user_id
     and profile.organization_id = membership.organization_id
    where membership.organization_id = p_organization_id
      and membership.user_id = auth.uid()
      and membership.role = 'Super Administrator'
      and profile.account_status = 'active'
  ) then
    raise exception 'Only a Super Administrator can change publish notifications'
      using errcode = '42501';
  end if;
  insert into public.lessons_learned_notification_settings(
    organization_id, publish_notifications_enabled, updated_by, updated_at
  ) values (
    p_organization_id, p_enabled, auth.uid(), now()
  )
  on conflict (organization_id) do update
  set publish_notifications_enabled = excluded.publish_notifications_enabled,
      updated_by = excluded.updated_by,
      updated_at = excluded.updated_at;
  insert into public.activity_logs(organization_id, user_id, activity, metadata)
  values (
    p_organization_id,
    auth.uid(),
    'Lessons Learned publish notifications changed',
    jsonb_build_object('enabled', p_enabled)
  );
  return p_enabled;
end;
$$;

create function public.is_lesson_notification_dispatcher()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select current_setting('request.jwt.claim.role', true) = 'service_role';
$$;

create function sentinel_private.process_lessons_learned_publication_outbox()
returns integer
language plpgsql
security definer
set search_path = pg_catalog, public, sentinel_private
as $$
declare
  job record;
  site_name text;
  department_name text;
  processed integer := 0;
begin
  for job in
    select outbox.*
    from sentinel_private.lessons_learned_notification_outbox outbox
    where (
        outbox.status = 'pending'
        or (
          outbox.status = 'failed'
          and outbox.attempts < 3
          and outbox.next_attempt_at <= now()
        )
        or (
          outbox.status = 'processing'
          and outbox.locked_at < now() - interval '5 minutes'
          and outbox.attempts < 3
        )
      )
    order by outbox.created_at
    for update skip locked
    limit 50
  loop
    update sentinel_private.lessons_learned_notification_outbox
    set status = 'processing',
        attempts = attempts + 1,
        locked_at = now()
    where id = job.id;

    begin
      if job.event_type = 'published' and exists (
        select 1
        from public.lessons_learned lesson
        where lesson.id = job.lesson_id
          and lesson.organization_id = job.organization_id
          and lesson.status = 'published'
      ) and coalesce((
        select settings.publish_notifications_enabled
        from public.lessons_learned_notification_settings settings
        where settings.organization_id = job.organization_id
      ), true) then
        select site.name into site_name
        from public.lessons_learned lesson
        left join public.sites site
          on site.id = lesson.site_id
         and site.organization_id = lesson.organization_id
        where lesson.id = job.lesson_id;

        select department_item->>'name' into department_name
        from public.lessons_learned lesson
        join public.company_settings settings
          on settings.organization_id = lesson.organization_id
        cross join lateral jsonb_array_elements(
          case
            when jsonb_typeof(settings.departments) = 'array' then settings.departments
            when jsonb_typeof(settings.departments->'items') = 'array'
              then settings.departments->'items'
            when jsonb_typeof(settings.departments->'departments') = 'array'
              then settings.departments->'departments'
            else '[]'::jsonb
          end
        ) department_item
        where lesson.id = job.lesson_id
          and coalesce(
            nullif(department_item->>'id', ''),
            'legacy:department:' || lower(btrim(department_item->>'name'))
          ) = lesson.department_id
        limit 1;

        insert into public.lessons_learned_notifications(
          organization_id, lesson_id, user_id, notification_type, message
        )
        select distinct
          job.organization_id,
          job.lesson_id,
          recipient.user_id,
          'published',
          case
            when recipient.is_investigator then
              'Your lesson learned: ' || lesson.title || ' was approved. Please read and acknowledge.'
            else
              'New lesson learned: ' || lesson.title || '. Please read and acknowledge.'
          end
        from public.lessons_learned lesson
        cross join lateral (
          select distinct
            profile.id as user_id,
            profile.id in (
              investigation.assigned_investigator_id,
              investigation.investigation_lead_id,
              investigation.claimed_by,
              investigation.created_by
            ) as is_investigator
          from public.profiles profile
          join public.memberships membership
            on membership.user_id = profile.id
           and membership.organization_id = profile.organization_id
          join public.investigations investigation
            on investigation.id = lesson.investigation_id
           and investigation.organization_id = lesson.organization_id
          where profile.organization_id = lesson.organization_id
            and profile.account_status = 'active'
            and (
              lesson.site_id is not null
                and site_name is not null
                and lower(btrim(profile.site_location)) = lower(btrim(site_name))
              or lesson.department_id is not null
                and department_name is not null
                and lower(btrim(profile.department)) = lower(btrim(department_name))
              or lesson.site_id is null and lesson.department_id is null
              or profile.id in (
                investigation.assigned_investigator_id,
                investigation.investigation_lead_id,
                investigation.claimed_by,
                investigation.created_by
              )
            )
        ) recipient
        where lesson.id = job.lesson_id
        on conflict (lesson_id, user_id, notification_type) do nothing;

        insert into sentinel_private.lessons_learned_email_outbox(
          organization_id, lesson_id, recipient_id, event_type
        )
        select distinct
          job.organization_id,
          job.lesson_id,
          profile.id,
          'published'
        from public.lessons_learned lesson
        join public.investigations investigation
          on investigation.id = lesson.investigation_id
         and investigation.organization_id = lesson.organization_id
        join public.profiles profile
          on profile.organization_id = lesson.organization_id
         and profile.account_status = 'active'
        join public.memberships membership
          on membership.user_id = profile.id
         and membership.organization_id = profile.organization_id
        left join public.notification_preferences preference
          on preference.user_id = profile.id
        where lesson.id = job.lesson_id
          and coalesce(preference.email, true)
          and (
            lesson.site_id is not null
              and site_name is not null
              and lower(btrim(profile.site_location)) = lower(btrim(site_name))
            or lesson.department_id is not null
              and department_name is not null
              and lower(btrim(profile.department)) = lower(btrim(department_name))
            or lesson.site_id is null and lesson.department_id is null
            or profile.id in (
              investigation.assigned_investigator_id,
              investigation.investigation_lead_id,
              investigation.claimed_by,
              investigation.created_by
            )
          )
        on conflict (lesson_id, recipient_id, event_type) do nothing;
      end if;

      delete from sentinel_private.lessons_learned_notification_outbox
      where id = job.id;
      processed := processed + 1;
    exception when others then
      update sentinel_private.lessons_learned_notification_outbox
      set status = 'failed',
          locked_at = null,
          next_attempt_at = now() + interval '5 minutes',
          last_error = left(sqlerrm, 1000)
      where id = job.id;
    end;
  end loop;

  return processed;
end;
$$;

create function public.claim_lesson_notification_email()
returns table (
  job_id uuid,
  lesson_id uuid,
  recipient_id uuid,
  lesson_title text,
  organization_name text
)
language plpgsql
volatile
security definer
set search_path = public, pg_temp
as $$
begin
  if not public.is_lesson_notification_dispatcher() then
    raise exception 'Lesson notification dispatcher access is required' using errcode = '42501';
  end if;
  return query
  update sentinel_private.lessons_learned_email_outbox job
  set status = 'sending',
      attempts = job.attempts + 1,
      locked_at = now()
  where job.id = (
    select pending.id
    from sentinel_private.lessons_learned_email_outbox pending
    join public.lessons_learned lesson
      on lesson.id = pending.lesson_id
     and lesson.organization_id = pending.organization_id
     and lesson.status = 'published'
    where pending.status = 'pending'
       or (
         pending.status = 'failed'
         and pending.attempts < 3
         and pending.next_attempt_at <= now()
       )
       or (
         pending.status = 'sending'
         and pending.locked_at < now() - interval '5 minutes'
         and pending.attempts < 3
       )
    order by pending.created_at
    for update skip locked
    limit 1
  )
  returning
    job.id,
    job.lesson_id,
    job.recipient_id,
    (
      select lesson.title
      from public.lessons_learned lesson
      where lesson.id = job.lesson_id
    ),
    (
      select organization.company_name
      from public.organizations organization
      where organization.id = job.organization_id
    );
end;
$$;

create function public.complete_lesson_notification_email(
  p_job_id uuid,
  p_succeeded boolean,
  p_error text default null
)
returns void
language plpgsql
volatile
security definer
set search_path = public, pg_temp
as $$
begin
  if not public.is_lesson_notification_dispatcher() then
    raise exception 'Lesson notification dispatcher access is required' using errcode = '42501';
  end if;
  update sentinel_private.lessons_learned_email_outbox
  set status = case when p_succeeded then 'sent' else 'failed' end,
      locked_at = null,
      next_attempt_at = case when p_succeeded then next_attempt_at else now() + interval '5 minutes' end,
      last_error = case when p_succeeded then null else left(coalesce(p_error, 'delivery_failed'), 1000) end,
      completed_at = case when p_succeeded then now() else null end
  where id = p_job_id
    and status = 'sending';
end;
$$;

create extension if not exists pg_net;

revoke all on function public.get_lessons_learned_notification_settings(uuid)
  from public, anon;
revoke all on function public.set_lessons_learned_publish_notifications(uuid, boolean)
  from public, anon;
revoke all on function sentinel_private.process_lessons_learned_publication_outbox()
  from public, anon, authenticated, service_role;
revoke all on function public.claim_lesson_notification_email()
  from public, anon, authenticated;
revoke all on function public.complete_lesson_notification_email(uuid, boolean, text)
  from public, anon, authenticated;
revoke all on function public.is_lesson_notification_dispatcher()
  from public, anon, authenticated, service_role;

grant execute on function public.get_lessons_learned_notification_settings(uuid)
  to authenticated;
grant execute on function public.set_lessons_learned_publish_notifications(uuid, boolean)
  to authenticated;
grant execute on function public.claim_lesson_notification_email() to service_role;
grant execute on function public.complete_lesson_notification_email(uuid, boolean, text)
  to service_role;
grant execute on function public.is_lesson_notification_dispatcher() to service_role;

do $$
begin
  if not exists (
    select 1
    from vault.decrypted_secrets
    where name = 'lessons_notification_dispatch_secret'
  ) then
    perform vault.create_secret(
      encode(extensions.gen_random_bytes(32), 'hex'),
      'lessons_notification_dispatch_secret'
    );
  end if;
end;
$$;

create function public.validate_lessons_notification_dispatch_secret(p_secret text)
returns boolean
language sql
stable
security definer
set search_path = public, pg_temp
as $$
  select current_setting('request.jwt.claim.role', true) = 'service_role'
    and exists (
      select 1
      from vault.decrypted_secrets secret
      where secret.name = 'lessons_notification_dispatch_secret'
        and secret.decrypted_secret = p_secret
    );
$$;
revoke all on function public.validate_lessons_notification_dispatch_secret(text)
  from public, anon, authenticated;
grant execute on function public.validate_lessons_notification_dispatch_secret(text)
  to service_role;

create function sentinel_private.invoke_lessons_notification_email_dispatch()
returns bigint
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  dispatch_secret text;
begin
  select decrypted_secret into dispatch_secret
  from vault.decrypted_secrets
  where name = 'lessons_notification_dispatch_secret';
  if dispatch_secret is null then
    raise exception 'Lessons notification dispatcher secret is unavailable';
  end if;
  return net.http_post(
    url := 'https://gjonjomqbpdqrtwwptud.supabase.co/functions/v1/lessons-notifications',
    headers := jsonb_build_object(
      'Content-Type', 'application/json',
      'x-lessons-notification-secret', dispatch_secret
    ),
    body := '{}'::jsonb,
    timeout_milliseconds := 10000
  );
end;
$$;
revoke all on function sentinel_private.invoke_lessons_notification_email_dispatch()
  from public, anon, authenticated, service_role;

do $$
declare existing_job record;
begin
  for existing_job in
    select jobid
    from cron.job
    where jobname = 'lessons-learned-publication-outbox'
  loop
    perform cron.unschedule(existing_job.jobid);
  end loop;
  perform cron.schedule(
    'lessons-learned-publication-outbox',
    '* * * * *',
    'select sentinel_private.process_lessons_learned_publication_outbox()'
  );
  for existing_job in
    select jobid from cron.job
    where jobname = 'lessons-learned-email-dispatch'
  loop
    perform cron.unschedule(existing_job.jobid);
  end loop;
  perform cron.schedule(
    'lessons-learned-email-dispatch',
    '* * * * *',
    'select sentinel_private.invoke_lessons_notification_email_dispatch()'
  );
end;
$$;

notify pgrst, 'reload schema';
