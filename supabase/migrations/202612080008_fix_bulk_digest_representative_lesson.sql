create or replace function sentinel_private.process_lessons_learned_bulk_notification_queue()
returns integer
language plpgsql
security definer
set search_path = pg_catalog, public, sentinel_private
as $$
declare
  job record;
  representative_lesson_id uuid;
  processed integer := 0;
begin
  perform set_config('lessons_learned.processing_notification', 'on', true);
  for job in
    select queue.*
    from sentinel_private.lessons_learned_bulk_notification_queue queue
    where queue.status = 'pending'
       or (
         queue.status = 'failed'
         and queue.attempts < 3
         and queue.next_attempt_at <= now()
       )
       or (
         queue.status = 'processing'
         and queue.locked_at < now() - interval '5 minutes'
         and queue.attempts < 3
       )
    order by queue.created_at
    for update skip locked
    limit 20
  loop
    update sentinel_private.lessons_learned_bulk_notification_queue
    set status = 'processing', attempts = attempts + 1, locked_at = now()
    where id = job.id;
    begin
      select lesson.id into representative_lesson_id
      from public.lessons_learned lesson
      where lesson.id = any(job.lesson_ids)
      order by lesson.id
      limit 1;

      if job.event_type = 'approved' then
        insert into public.lessons_learned_notifications(
          organization_id, lesson_id, user_id, notification_type, message
        )
        select
          job.organization_id,
          representative_lesson_id,
          recipient.user_id,
          'bulk_published',
          count(*)::text || ' new lessons learned were published for your site or department. Please read and acknowledge.'
        from (
          select profile.id as user_id, lesson.id as lesson_id
          from public.lessons_learned lesson
          join public.profiles profile
            on profile.organization_id = lesson.organization_id
           and profile.account_status = 'active'
          left join public.sites site
            on site.id = lesson.site_id
           and site.organization_id = lesson.organization_id
          left join public.company_settings settings
            on settings.organization_id = lesson.organization_id
          left join lateral (
            select item->>'name' as name
            from jsonb_array_elements(
              case
                when jsonb_typeof(settings.departments) = 'array' then settings.departments
                when jsonb_typeof(settings.departments->'items') = 'array' then settings.departments->'items'
                when jsonb_typeof(settings.departments->'departments') = 'array'
                  then settings.departments->'departments'
                else '[]'::jsonb
              end
            ) item
            where coalesce(
              nullif(item->>'id', ''),
              'legacy:department:' || lower(btrim(item->>'name'))
            ) = lesson.department_id
            limit 1
          ) department_match on true
          where lesson.id = any(job.lesson_ids)
            and lesson.status = 'published'
            and (
              lesson.site_id is not null
                and lower(btrim(profile.site_location)) = lower(btrim(site.name))
              or lesson.department_id is not null
                and lower(btrim(profile.department)) = lower(btrim(department_match.name))
              or lesson.site_id is null and lesson.department_id is null
            )
            and not exists (
              select 1
              from public.lessons_learned investigator_lesson
              join public.investigations investigation
                on investigation.id = investigator_lesson.investigation_id
               and investigation.organization_id = investigator_lesson.organization_id
              where investigator_lesson.id = any(job.lesson_ids)
                and profile.id in (
                  investigation.assigned_investigator_id,
                  investigation.investigation_lead_id,
                  investigation.claimed_by,
                  investigation.created_by
                )
            )
        ) recipient
        group by recipient.user_id
        on conflict (lesson_id, user_id, notification_type) do nothing;

        insert into public.lessons_learned_notifications(
          organization_id, lesson_id, user_id, notification_type, message
        )
        select
          job.organization_id,
          representative_lesson_id,
          investigator.user_id,
          'bulk_approved',
          count(*)::text || ' of your lessons were approved.'
        from (
          select distinct profile.id as user_id, lesson.id as lesson_id
          from public.lessons_learned lesson
          join public.investigations investigation
            on investigation.id = lesson.investigation_id
           and investigation.organization_id = lesson.organization_id
          join public.profiles profile
            on profile.id in (
              investigation.assigned_investigator_id,
              investigation.investigation_lead_id,
              investigation.claimed_by,
              investigation.created_by
            )
           and profile.organization_id = lesson.organization_id
          where lesson.id = any(job.lesson_ids)
            and lesson.status = 'published'
        ) investigator
        group by investigator.user_id
        on conflict (lesson_id, user_id, notification_type) do nothing;

        insert into sentinel_private.lessons_learned_email_outbox(
          organization_id, lesson_id, recipient_id, event_type, subject, message
        )
        select
          job.organization_id,
          representative_lesson_id,
          notification.user_id,
          'bulk_' || case
            when notification.notification_type = 'bulk_published' then 'published'
            else 'approved'
          end,
          case
            when notification.notification_type = 'bulk_published'
              then 'New Lessons Learned published'
            else 'Your Lessons Learned were approved'
          end,
          notification.message
        from public.lessons_learned_notifications notification
        left join public.notification_preferences preference
          on preference.user_id = notification.user_id
        where notification.lesson_id = representative_lesson_id
          and notification.organization_id = job.organization_id
          and notification.notification_type in ('bulk_published', 'bulk_approved')
          and coalesce(preference.email, true)
        on conflict (lesson_id, recipient_id, event_type) do nothing;
      else
        insert into public.lessons_learned_notifications(
          organization_id, lesson_id, user_id, notification_type, message
        )
        select
          job.organization_id,
          representative_lesson_id,
          investigator.user_id,
          'bulk_rejected',
          count(*)::text || ' of your lessons were rejected: ' || job.reason
        from (
          select distinct profile.id as user_id, lesson.id as lesson_id
          from public.lessons_learned lesson
          join public.investigations investigation
            on investigation.id = lesson.investigation_id
           and investigation.organization_id = lesson.organization_id
          join public.profiles profile
            on profile.id in (
              investigation.assigned_investigator_id,
              investigation.investigation_lead_id,
              investigation.claimed_by,
              investigation.created_by
            )
           and profile.organization_id = lesson.organization_id
          where lesson.id = any(job.lesson_ids)
            and lesson.status = 'rejected'
        ) investigator
        group by investigator.user_id
        on conflict (lesson_id, user_id, notification_type) do nothing;
      end if;

      delete from sentinel_private.lessons_learned_bulk_notification_queue
      where id = job.id;
      processed := processed + 1;
    exception when others then
      update sentinel_private.lessons_learned_bulk_notification_queue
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

revoke all on function sentinel_private.process_lessons_learned_bulk_notification_queue()
  from public, anon, authenticated, service_role;

notify pgrst, 'reload schema';
