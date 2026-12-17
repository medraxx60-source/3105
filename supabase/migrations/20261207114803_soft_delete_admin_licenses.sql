alter table public.licenses add column if not exists deleted_at timestamptz;

create or replace function public.delete_admin_license(p_license_id uuid, p_admin uuid)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare item public.licenses%rowtype;
begin
  if coalesce(auth.role(),'') <> 'service_role' then
    raise exception 'service_role_required' using errcode='42501';
  end if;
  if p_admin is null then raise exception 'invalid_admin' using errcode='22023'; end if;
  select * into item from public.licenses where id=p_license_id for update;
  if not found then return jsonb_build_object('error','not_found'); end if;
  if item.deleted_at is not null then return jsonb_build_object('error','already_deleted'); end if;
  update public.licenses set status='blocked', deleted_at=clock_timestamp() where id=p_license_id;
  delete from private.license_key_secrets where license_id=p_license_id;
  insert into public.license_events(license_id,action,device_id,details)
    values(p_license_id,'deleted',item.device_id,
      jsonb_build_object('actor_id',p_admin,'previous_status',item.status,'status','blocked'));
  return jsonb_build_object('id',p_license_id,'status','deleted','history_preserved',true);
end;
$function$;
revoke all on function public.delete_admin_license(uuid, uuid) from public, anon, authenticated;
grant execute on function public.delete_admin_license(uuid, uuid) to service_role;
