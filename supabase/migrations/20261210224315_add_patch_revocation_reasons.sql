-- Preserve the reason a licensed package was revoked so FireSiX can distinguish deactivation from deletion.
alter table public.removed_patch_ids add column if not exists reason text not null default 'removed' check (reason in ('disabled', 'removed'));
update public.removed_patch_ids r set reason = case when exists (select 1 from public.licensed_patch_packages p where p.package_id = r.package_id and p.is_active = false) then 'disabled' else 'removed' end;
create or replace function public.track_removed_patch_id() returns trigger language plpgsql set search_path = '' as $$
begin
  if tg_op = 'DELETE' then
    insert into public.removed_patch_ids(package_id, reason) values (old.package_id, 'removed') on conflict (package_id) do update set reason = 'removed';
    return old;
  end if;
  if tg_op = 'UPDATE' and new.is_active = false then
    insert into public.removed_patch_ids(package_id, reason) values (new.package_id, 'disabled') on conflict (package_id) do update set reason = 'disabled';
  else
    delete from public.removed_patch_ids where package_id = new.package_id;
  end if;
  return new;
end; $$;
create or replace function public.revoked_patch_ids_for_sync() returns jsonb language sql stable set search_path = '' as $$
  select coalesce(jsonb_agg(jsonb_build_object('package_id', ids.package_id, 'reason', ids.reason)), '[]'::jsonb)
  from (
    select r.package_id, case when p.package_id is not null and p.is_active = false then 'disabled' else coalesce(r.reason, 'removed') end as reason
    from public.removed_patch_ids r left join public.licensed_patch_packages p on p.package_id = r.package_id
    union
    select p.package_id, 'disabled' from public.licensed_patch_packages p where p.is_active = false
  ) ids;
$$;