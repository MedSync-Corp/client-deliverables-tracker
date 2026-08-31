begin;

create extension if not exists pgcrypto with schema extensions;
create schema if not exists private;
revoke all on schema private from public, anon, authenticated;

create type public.app_role as enum ('viewer', 'editor', 'admin');

create table public.clients (
  id uuid primary key default gen_random_uuid(),
  client_id text unique,
  name text not null,
  acronym text,
  total_lives bigint check (total_lives is null or total_lives >= 0),
  reported_lives bigint check (reported_lives is null or reported_lives >= 0),
  first_roster_date date,
  ehr_access boolean not null default false,
  contact_name text,
  contact_email text,
  instructions text,
  sales_partner text,
  addresses text,
  products text,
  start_date date,
  contract_executed boolean not null default false,
  contract_date date,
  next_roster_pull date,
  completed boolean not null default false,
  paused boolean not null default false,
  pause_reason text check (pause_reason is null or pause_reason in ('client', 'medsync')),
  status text not null default 'active' check (status in (
    'active', 'paused_client', 'paused_medsync', 'awaiting_patients', 'term', 'contract_complete'
  )),
  is_test boolean not null default false,
  deleted_at timestamptz,
  inserted_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create unique index clients_name_unique_when_no_id
  on public.clients (lower(name)) where client_id is null;
create index clients_deleted_at_idx on public.clients (deleted_at);
create index clients_status_deleted_idx on public.clients (status, deleted_at);

create table public.client_addresses (
  id bigint generated always as identity primary key,
  client_fk uuid not null references public.clients(id) on delete cascade,
  line1 text,
  line2 text,
  city text,
  state text,
  zip text
);
create index client_addresses_client_fk_idx on public.client_addresses (client_fk);

create table public.client_emrs (
  id bigint generated always as identity primary key,
  client_fk uuid not null references public.clients(id) on delete cascade,
  vendor text,
  details text
);
create index client_emrs_client_fk_idx on public.client_emrs (client_fk);

create table public.weekly_commitments (
  id uuid primary key default gen_random_uuid(),
  client_fk uuid not null references public.clients(id) on delete cascade,
  weekly_qty bigint not null check (weekly_qty >= 0),
  start_week date not null,
  active boolean not null default true,
  inserted_by text,
  inserted_at timestamptz not null default now()
);
create index weekly_commitments_client_start_idx
  on public.weekly_commitments (client_fk, start_week desc);
create unique index weekly_commitments_one_active_per_client
  on public.weekly_commitments (client_fk) where active;

create table public.weekly_overrides (
  id bigint generated always as identity primary key,
  client_fk uuid not null references public.clients(id) on delete cascade,
  week_start date not null,
  weekly_qty bigint not null check (weekly_qty >= 0),
  note text,
  inserted_by text,
  inserted_at timestamptz not null default now(),
  unique (client_fk, week_start)
);
create index weekly_overrides_client_week_idx
  on public.weekly_overrides (client_fk, week_start);

create table public.completions (
  id uuid primary key default gen_random_uuid(),
  client_fk uuid not null references public.clients(id) on delete cascade,
  deliverable_fk uuid,
  occurred_on date not null,
  qty_completed bigint not null default 0,
  qty_utc bigint not null default 0,
  note text,
  inserted_by text,
  inserted_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index completions_client_occurred_idx
  on public.completions (client_fk, occurred_on);

create table public.rollout_plans (
  id uuid primary key default gen_random_uuid(),
  client_fk uuid not null references public.clients(id) on delete cascade,
  total_population bigint not null check (total_population > 0),
  test_files_qty bigint not null default 5 check (test_files_qty >= 0),
  weeks_planned integer not null default 3 check (weeks_planned > 0),
  weekly_qty bigint not null check (weekly_qty >= 0),
  status text not null default 'active' check (status in ('active', 'completed', 'canceled')),
  note text,
  created_at timestamptz not null default now()
);
create index rollout_plans_client_fk_idx on public.rollout_plans (client_fk);
create unique index rollout_plans_one_active_per_client
  on public.rollout_plans (client_fk) where status = 'active';

create table public.rollout_weeks (
  id uuid primary key default gen_random_uuid(),
  plan_fk uuid not null references public.rollout_plans(id) on delete cascade,
  week_index integer not null check (week_index >= 1),
  qty bigint not null check (qty >= 0),
  confirmed boolean not null default false,
  confirmed_at timestamptz,
  confirmed_by text,
  unique (plan_fk, week_index)
);
create index rollout_weeks_plan_fk_idx on public.rollout_weeks (plan_fk);

create table public.staffing_snapshots (
  id bigint generated always as identity primary key,
  effective_date date not null,
  staff_count integer not null check (staff_count >= 0),
  note text,
  inserted_at timestamptz not null default now()
);

create table public.user_roles (
  id bigint generated always as identity primary key,
  user_id uuid not null references auth.users(id) on delete cascade,
  role public.app_role not null,
  unique (user_id)
);
create index user_roles_user_id_idx on public.user_roles (user_id);

create table private.operation_receipts (
  id bigint generated always as identity primary key,
  idempotency_key uuid not null unique,
  operation text not null,
  actor_id uuid not null,
  request_hash text not null check (request_hash ~ '^[0-9a-f]{64}$'),
  result jsonb,
  created_at timestamptz not null default now(),
  completed_at timestamptz
);
create index operation_receipts_actor_created_idx
  on private.operation_receipts (actor_id, created_at desc);

create table private.environment_guard (
  singleton boolean primary key default true check (singleton),
  environment text not null check (environment = 'staging'),
  project_ref text not null check (project_ref ~ '^[a-z]{20}$'),
  synthetic_only boolean not null check (synthetic_only),
  fixture_epoch bigint not null default 0 check (fixture_epoch >= 0),
  last_reset_at timestamptz
);
insert into private.environment_guard (environment, project_ref, synthetic_only)
values ('staging', 'aaaaaaaaaaaaaaaaaaaa', true);

do $$ begin
  create role dd_staging_reset nologin noinherit nobypassrls;
exception when duplicate_object then null;
end $$;

alter table public.clients enable row level security;
alter table public.client_addresses enable row level security;
alter table public.client_emrs enable row level security;
alter table public.weekly_commitments enable row level security;
alter table public.weekly_overrides enable row level security;
alter table public.completions enable row level security;
alter table public.rollout_plans enable row level security;
alter table public.rollout_weeks enable row level security;
alter table public.staffing_snapshots enable row level security;
alter table public.user_roles enable row level security;

commit;
