create table if not exists public.licensed_patch_packages (
  package_id uuid primary key,
  filename text not null,
  schema_version integer not null check (schema_version between 1 and 3),
  key_fingerprint text not null check (key_fingerprint ~ '^[0-9a-f]{64}$'),
  package_data_base64 text not null,
  content_key_base64 text not null,
  is_active boolean not null default true,
  uploaded_by uuid references auth.users(id) on delete set null,
  created_at timestamptz not null default now()
);

alter table public.licensed_patch_packages enable row level security;
revoke all on table public.licensed_patch_packages from public, anon, authenticated;
grant select, insert, update, delete on table public.licensed_patch_packages to service_role;

comment on table public.licensed_patch_packages is
  'Encrypted 3105 patch packages and content keys, accessible only through license-checked Edge Functions.';
