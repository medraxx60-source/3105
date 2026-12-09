create table if not exists public.licensed_patch_sync_failures (
  id uuid primary key default gen_random_uuid(),
  license_id uuid not null references public.licenses(id) on delete cascade,
  package_id uuid not null,
  filename text not null,
  error_message text not null,
  occurrence_count integer not null default 1 check (occurrence_count > 0),
  first_seen_at timestamptz not null default now(),
  last_seen_at timestamptz not null default now(),
  unique (license_id, package_id)
);

alter table public.licensed_patch_sync_failures enable row level security;
revoke all on public.licensed_patch_sync_failures from public, anon, authenticated;
grant select, insert, update, delete on public.licensed_patch_sync_failures to service_role;

create index if not exists licensed_patch_sync_failures_last_seen_idx
  on public.licensed_patch_sync_failures(last_seen_at desc);
