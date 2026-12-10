-- Return package IDs disabled by an administrator so licensed clients can
-- remove revoked local copies during their next authenticated catalog sync.
create or replace function public.revoked_patch_ids_for_sync()
returns setof uuid
language sql
security invoker
set search_path = ''
stable
as $function$
  select package_id
    from public.licensed_patch_packages
   where is_active = false;
$function$;

revoke all on function public.revoked_patch_ids_for_sync() from public, anon, authenticated;
grant execute on function public.revoked_patch_ids_for_sync() to service_role;
