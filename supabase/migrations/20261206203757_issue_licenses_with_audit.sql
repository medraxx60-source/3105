-- Reconstructed from the production schema and RPC definitions.
create table if not exists public.licenses (
  id uuid primary key default gen_random_uuid(),
  key_hash text not null unique,
  duration_days integer not null,
  status text not null default 'available',
  device_id text,
  activated_at timestamptz,
  expires_at timestamptz,
  created_by uuid references auth.users(id) on delete set null,
  notes text,
  created_at timestamptz not null default now(),
  constraint licenses_duration_days_check check (duration_days = any (array[1,3,7])),
  constraint licenses_status_check check (status = any (array['available','active','blocked','expired']))
);
create table if not exists public.license_events (
  id uuid primary key default gen_random_uuid(),
  license_id uuid not null references public.licenses(id) on delete cascade,
  action text not null,
  device_id text,
  details jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now()
);
create index if not exists idx_license_events_license on public.license_events(license_id);
create index if not exists idx_licenses_created_by on public.licenses(created_by);
create index if not exists idx_licenses_status on public.licenses(status);
alter table public.licenses enable row level security;
alter table public.license_events enable row level security;
revoke all on public.licenses from public, anon, authenticated;
revoke all on public.license_events from public, anon, authenticated;
grant all on public.licenses to service_role;
grant all on public.license_events to service_role;

create or replace function public.issue_licenses(p_hashes text[], p_days integer, p_admin uuid)
returns table(license_id uuid, key_hash text)
language sql
set search_path to ''
as $function$
  with issued as (
    insert into public.licenses(key_hash, duration_days, created_by)
    select hash, p_days, p_admin
    from unnest(p_hashes) as h(hash)
    returning id, licenses.key_hash
  ), events as (
    insert into public.license_events(license_id, action, details)
    select id, 'created', jsonb_build_object('actor_id', p_admin, 'duration_days', p_days)
    from issued returning license_id
  )
  select issued.id, issued.key_hash
  from issued join events on events.license_id = issued.id;
$function$;
revoke all on function public.issue_licenses(text[], integer, uuid) from public, anon, authenticated;
grant execute on function public.issue_licenses(text[], integer, uuid) to service_role;
