-- Remote categories for licensed FireSiX .3105 packages.
-- Additive only: existing encrypted package bytes and revision metadata are untouched.
create table if not exists public.firesix_patch_categories (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  icon text not null default 'folder',
  display_order integer not null default 0,
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  updated_by uuid references auth.users(id) on delete set null,
  constraint firesix_patch_categories_name_length check (char_length(btrim(name)) between 1 and 48),
  constraint firesix_patch_categories_icon_length check (char_length(icon) between 1 and 48)
);
alter table public.firesix_patch_categories enable row level security;
revoke all on public.firesix_patch_categories from anon, authenticated;
grant all on public.firesix_patch_categories to service_role;
insert into public.firesix_patch_categories (name, icon, display_order)
select 'Patches', 'folder', 0
where not exists (select 1 from public.firesix_patch_categories);
alter table public.licensed_patch_packages
  add column if not exists category_id uuid
  references public.firesix_patch_categories(id) on delete set null;
create index if not exists licensed_patch_packages_category_idx
  on public.licensed_patch_packages(category_id);
create or replace function public.notify_firesix_catalog_changed()
returns trigger language plpgsql set search_path = '' as $$
begin
  perform realtime.send(
    jsonb_build_object('event', 'catalog_changed'),
    'catalog_changed',
    'firesix:licensed-catalog',
    false
  );
  return null;
end;
$$;
drop trigger if exists firesix_catalog_changed on public.licensed_patch_packages;
create trigger firesix_catalog_changed after insert or update or delete
on public.licensed_patch_packages for each statement
execute function public.notify_firesix_catalog_changed();
drop trigger if exists firesix_patch_categories_changed on public.firesix_patch_categories;
create trigger firesix_patch_categories_changed after insert or update or delete
on public.firesix_patch_categories for each statement
execute function public.notify_firesix_catalog_changed();
