alter table public.licensed_patch_packages
  add column if not exists revision bigint not null default 1,
  add column if not exists content_sha256 text,
  add column if not exists file_size bigint not null default 0,
  add column if not exists updated_at timestamptz not null default now();

create or replace function public.set_licensed_patch_revision()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if tg_op = 'INSERT' then
    new.revision := greatest(coalesce(new.revision, 1), 1);
    new.updated_at := now();
  else
    if new.package_data_base64 is distinct from old.package_data_base64
       or new.content_sha256 is distinct from old.content_sha256
       or new.is_active is distinct from old.is_active then
      new.revision := old.revision + 1;
      new.updated_at := now();
    else
      new.revision := old.revision;
      new.updated_at := old.updated_at;
    end if;
  end if;
  return new;
end;
$$;

drop trigger if exists set_licensed_patch_revision on public.licensed_patch_packages;
create trigger set_licensed_patch_revision
before insert or update on public.licensed_patch_packages
for each row execute function public.set_licensed_patch_revision();

create or replace function public.track_removed_patch_id()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if tg_op = 'DELETE' then
    insert into public.removed_patch_ids(package_id)
    values (old.package_id)
    on conflict do nothing;
    return old;
  end if;

  if tg_op = 'UPDATE' and new.is_active = false then
    insert into public.removed_patch_ids(package_id)
    values (new.package_id)
    on conflict do nothing;
  else
    delete from public.removed_patch_ids
    where package_id = new.package_id;
  end if;
  return new;
end;
$$;

drop trigger if exists track_removed_patch_id on public.licensed_patch_packages;
create trigger track_removed_patch_id
after insert or update of is_active or delete on public.licensed_patch_packages
for each row execute function public.track_removed_patch_id();
