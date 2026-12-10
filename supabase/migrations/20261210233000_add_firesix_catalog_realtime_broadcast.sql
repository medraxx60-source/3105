-- FireSiX receives only a generic invalidation event. The client re-fetches
-- the catalog through licensed-patches, which validates its license and device token.
create or replace function public.notify_firesix_catalog_changed()
returns trigger
language plpgsql
set search_path = ''
as $$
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
create trigger firesix_catalog_changed
after insert or update or delete on public.licensed_patch_packages
for each statement
execute function public.notify_firesix_catalog_changed();
