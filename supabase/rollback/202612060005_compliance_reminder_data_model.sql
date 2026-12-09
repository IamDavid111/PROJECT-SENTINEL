begin;
set local lock_timeout = '2s';

drop trigger if exists compliance_renewals_validate_user on public.compliance_renewals;
drop trigger if exists compliance_escalation_contact_validate_user on public.compliance_escalation_contact;
drop trigger if exists compliance_responsible_persons_validate_user on public.compliance_responsible_persons;
drop function if exists public.validate_compliance_platform_user();
drop trigger if exists compliance_email_log_set_send_key on public.compliance_email_log;
drop function if exists public.set_compliance_email_send_key();

drop table if exists public.compliance_email_log;
drop table if exists public.compliance_renewals;
drop table if exists public.compliance_reminder_settings;
drop table if exists public.compliance_escalation_contact;
drop table if exists public.compliance_responsible_persons;
drop index if exists public.legal_compliance_expiry_date_idx;

delete from supabase_migrations.schema_migrations
where version = '202612060005';
notify pgrst, 'reload schema';
commit;
