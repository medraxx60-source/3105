create table if not exists public.licensed_patch_removal_acks (
  license_id uuid not null references public.licenses(id) on delete cascade,
  device_hash text not null check (device_hash ~ '^[0-9a-f]{64}$'),
  package_id uuid not null,
  acknowledged_at timestamptz not null default now(),
  primary key (license_id, device_hash, package_id)
);

alter table public.licensed_patch_removal_acks enable row level security;
revoke all on public.licensed_patch_removal_acks from anon, authenticated;
grant all on public.licensed_patch_removal_acks to service_role;
