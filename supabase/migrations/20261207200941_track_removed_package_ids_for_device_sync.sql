create table if not exists public.removed_patch_ids (
  package_id uuid primary key
);
alter table public.removed_patch_ids enable row level security;
revoke all on public.removed_patch_ids from public, anon, authenticated;
grant all on public.removed_patch_ids to service_role;
