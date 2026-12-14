-- FireSiX banner catalog: isolated from licensed patch package delivery.
create table if not exists public.firesix_banners (
  id uuid primary key default gen_random_uuid(),
  title text not null default '',
  alt_text text not null default '',
  image_path text not null unique,
  display_order integer not null default 0,
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  updated_by uuid references auth.users(id) on delete set null,
  constraint firesix_banners_title_length check (char_length(title) <= 120),
  constraint firesix_banners_alt_text_length check (char_length(alt_text) <= 240),
  constraint firesix_banners_image_path_check check (
    image_path ~ '^banners/[0-9a-f-]{36}/[A-Za-z0-9._-]+$'
  )
);

create index if not exists firesix_banners_active_order_idx
  on public.firesix_banners (display_order, created_at, id)
  where is_active = true;

alter table public.firesix_banners enable row level security;
revoke all on public.firesix_banners from anon, authenticated;
grant all on public.firesix_banners to service_role;

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values (
  'firesix-banners',
  'firesix-banners',
  true,
  5242880,
  array['image/jpeg', 'image/png', 'image/webp']
)
on conflict (id) do update set
  public = excluded.public,
  file_size_limit = excluded.file_size_limit,
  allowed_mime_types = excluded.allowed_mime_types;

create or replace function public.notify_firesix_banners_changed()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  perform realtime.send(
    jsonb_build_object('event', 'banner_catalog_changed'),
    'banner_catalog_changed',
    'firesix:banners',
    false
  );
  return null;
end;
$$;

drop trigger if exists firesix_banners_changed on public.firesix_banners;
create trigger firesix_banners_changed
after insert or update or delete on public.firesix_banners
for each statement
execute function public.notify_firesix_banners_changed();
