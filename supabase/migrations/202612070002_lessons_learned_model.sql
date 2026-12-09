create table public.lessons_learned (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id) on delete cascade,
  investigation_id uuid not null,
  title text not null check (length(btrim(title)) between 1 and 300),
  status text not null default 'pending_approval'
    check (status in ('pending_approval', 'published', 'rejected', 'unpublished')),
  category text,
  severity text,
  site_id uuid,
  department_id text,
  facility text,
  incident_date timestamptz,
  scope_summary text,
  conclusions text,
  immediate_causes text,
  recommendations text,
  lessons_learned_text text,
  what_happened text,
  what_went_wrong text,
  created_at timestamptz not null default now(),
  published_at timestamptz,
  approved_by uuid,
  rejected_reason text,
  unpublished_reason text,
  unpublished_by uuid,
  constraint lessons_learned_investigation_org_fk
    foreign key (investigation_id, organization_id)
    references public.investigations(id, organization_id)
    on delete cascade,
  constraint lessons_learned_investigation_unique unique (investigation_id),
  constraint lessons_learned_site_org_fk
    foreign key (site_id, organization_id)
    references public.sites(id, organization_id)
    on delete restrict,
  constraint lessons_learned_approved_by_org_fk
    foreign key (approved_by, organization_id)
    references public.profiles(id, organization_id)
    on delete set null,
  constraint lessons_learned_unpublished_by_org_fk
    foreign key (unpublished_by, organization_id)
    references public.profiles(id, organization_id)
    on delete set null,
  constraint lessons_learned_publish_fields_check
    check (
      (status <> 'published' and published_at is null)
      or (status = 'published' and published_at is not null and approved_by is not null)
    )
);

create table public.lessons_learned_attachments (
  id uuid primary key default gen_random_uuid(),
  lesson_id uuid not null references public.lessons_learned(id) on delete cascade,
  incident_evidence_id uuid not null references public.incident_evidence(id) on delete cascade,
  file_name text not null,
  file_type text,
  created_at timestamptz not null default now(),
  unique (lesson_id, incident_evidence_id)
);

create table public.lessons_learned_reads (
  id uuid primary key default gen_random_uuid(),
  lesson_id uuid not null references public.lessons_learned(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  read_at timestamptz not null default now(),
  unique (lesson_id, user_id)
);

create table public.lessons_learned_user_state (
  user_id uuid primary key references auth.users(id) on delete cascade,
  last_visited_at timestamptz
);

create index lessons_learned_org_status_published_idx
  on public.lessons_learned (organization_id, status, published_at desc);
create index lessons_learned_org_site_idx
  on public.lessons_learned (organization_id, site_id);
create index lessons_learned_org_department_idx
  on public.lessons_learned (organization_id, department_id);
create index lessons_learned_category_idx
  on public.lessons_learned (category);
create index lessons_learned_severity_idx
  on public.lessons_learned (severity);
create index lessons_learned_attachments_lesson_idx
  on public.lessons_learned_attachments (lesson_id);
create index lessons_learned_reads_lesson_user_idx
  on public.lessons_learned_reads (lesson_id, user_id);

alter table public.lessons_learned enable row level security;
alter table public.lessons_learned force row level security;
alter table public.lessons_learned_attachments enable row level security;
alter table public.lessons_learned_attachments force row level security;
alter table public.lessons_learned_reads enable row level security;
alter table public.lessons_learned_reads force row level security;
alter table public.lessons_learned_user_state enable row level security;
alter table public.lessons_learned_user_state force row level security;

revoke all on public.lessons_learned from public, anon, authenticated, service_role;
revoke all on public.lessons_learned_attachments from public, anon, authenticated, service_role;
revoke all on public.lessons_learned_reads from public, anon, authenticated, service_role;
revoke all on public.lessons_learned_user_state from public, anon, authenticated, service_role;

grant select, update on public.lessons_learned to authenticated;
grant select on public.lessons_learned_attachments to authenticated;
grant select, insert on public.lessons_learned_reads to authenticated;
grant select, insert, update on public.lessons_learned_user_state to authenticated;

notify pgrst, 'reload schema';
