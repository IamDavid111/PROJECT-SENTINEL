-- Dedicated notification pages need a date for every reporter notification.
-- New rows get the exact insertion time; existing rows are backfilled from the
-- incident's last update (the closest timestamp already available).
alter table sentinel_private.reporter_notifications
  add column if not exists created_at timestamptz;

update sentinel_private.reporter_notifications notification
set created_at = coalesce(incident.updated_at, now())
from public.incidents incident
where incident.id = notification.incident_id
  and notification.created_at is null;

alter table sentinel_private.reporter_notifications
  alter column created_at set default now(),
  alter column created_at set not null;

-- Extend the reporter notification feed with the details needed for the table.
-- Access checks and recipient filtering are unchanged.
drop function if exists public.get_my_report_notifications();

create function public.get_my_report_notifications()
returns table(
  id bigint,
  incident_id uuid,
  status text,
  created_at timestamptz,
  reference_number text,
  title text,
  severity text
)
language plpgsql
stable
security definer
set search_path = pg_catalog, pg_temp
as $$
declare
  organization uuid;
begin
  if auth.uid() is null then raise exception 'Authentication required' using errcode = '42501'; end if;
  select p.organization_id into organization from public.profiles p
    join public.memberships m on m.user_id = p.id and m.organization_id = p.organization_id
    where p.id = auth.uid() and p.account_status = 'active';
  if organization is null or not public.safety_policy_access_allowed(organization)
    or not public.has_org_permission(organization, 'view_own_reports') then
    raise exception 'Not authorized to view notifications' using errcode = '42501';
  end if;
  return query select
      n.id,
      n.incident_id,
      n.status,
      n.created_at,
      i.reference_number,
      i.title,
      coalesce(
        public.normalize_incident_severity_value(nullif(btrim(coalesce(i.severity, '')), '')),
        public.normalize_incident_severity_value(nullif(btrim(coalesce(i.potential_severity, '')), ''))
      )
    from sentinel_private.reporter_notifications n
    join public.incidents i on i.id = n.incident_id
    where i.organization_id = organization and i.status <> 'draft'
      and case when i.is_anonymous
        then case when i.id in (select sentinel_private.my_anonymous_incident_ids())
          then sentinel_private.anonymous_notification_recipient(i.id) = auth.uid()
          else false end
        else i.reported_by = auth.uid()
      end
    order by n.id desc;
end;
$$;

revoke all on function public.get_my_report_notifications() from public, anon, service_role;
grant execute on function public.get_my_report_notifications() to authenticated;
notify pgrst, 'reload schema';
