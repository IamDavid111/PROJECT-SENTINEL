drop policy if exists compliance_email_log_select on public.compliance_email_log;
create policy compliance_email_log_select on public.compliance_email_log
for select to authenticated
using (
  exists (
    select 1
    from public.legal_compliance_obligations obligation
    where obligation.id = compliance_email_log.compliance_id
      and public.has_org_permission(
        obligation.organization_id,
        'manage_legal_compliance_obligations'
      )
  )
);

create or replace function public.list_compliance_email_log(
  p_organization_id uuid,
  p_compliance_id uuid default null,
  p_person_query text default null,
  p_date_from date default null,
  p_date_to date default null,
  p_page integer default 1,
  p_page_size integer default 25
)
returns table (
  id uuid,
  compliance_id uuid,
  obligation_name text,
  recipient_name text,
  recipient_email text,
  milestone text,
  type text,
  sent_at timestamptz,
  status text,
  error_message text,
  total_count bigint
)
language sql
stable
security definer
set search_path = public, pg_temp
as $$
  with filtered as (
    select
      log.id,
      log.compliance_id,
      obligation.obligation_name,
      log.recipient_name,
      log.recipient_email,
      log.milestone,
      log.type,
      log.sent_at,
      log.status,
      log.error_message
    from public.compliance_email_log log
    join public.legal_compliance_obligations obligation
      on obligation.id = log.compliance_id
     and obligation.organization_id = p_organization_id
    where auth.uid() is not null
      and public.has_org_permission(
        p_organization_id,
        'manage_legal_compliance_obligations'
      )
      and log.status in ('sent', 'failed', 'bounced')
      and (p_compliance_id is null or log.compliance_id = p_compliance_id)
      and (
        p_person_query is null
        or btrim(p_person_query) = ''
        or log.recipient_name ilike '%' || btrim(p_person_query) || '%'
        or log.recipient_email ilike '%' || btrim(p_person_query) || '%'
      )
      and (
        p_date_from is null
        or log.sent_at >= (p_date_from::timestamp at time zone 'Africa/Lagos')
      )
      and (
        p_date_to is null
        or log.sent_at < ((p_date_to + 1)::timestamp at time zone 'Africa/Lagos')
      )
  ), counted as (
    select filtered.*, count(*) over() as total_count
    from filtered
  )
  select counted.*
  from counted
  order by counted.sent_at desc, counted.id desc
  limit least(greatest(coalesce(p_page_size, 25), 1), 100)
  offset (greatest(coalesce(p_page, 1), 1) - 1)
    * least(greatest(coalesce(p_page_size, 25), 1), 100);
$$;

revoke all on function public.list_compliance_email_log(uuid, uuid, text, date, date, integer, integer)
  from public, anon;
grant execute on function public.list_compliance_email_log(uuid, uuid, text, date, date, integer, integer)
  to authenticated;

notify pgrst, 'reload schema';
