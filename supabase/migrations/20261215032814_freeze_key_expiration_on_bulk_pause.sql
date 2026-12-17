create or replace function public.manage_license(p_license_id uuid, p_action text, p_admin uuid)
returns jsonb
language plpgsql
set search_path to ''
as $function$
declare
  item public.licenses%rowtype;
  next_status text;
  next_device text;
begin
  if p_action is null or p_action not in ('block','unblock','release_device') then
    return jsonb_build_object('error','invalid_action');
  end if;
  select * into item from public.licenses where id=p_license_id for update;
  if not found or item.deleted_at is not null then return jsonb_build_object('error','not_found'); end if;
  next_device := item.device_id;
  next_status := item.status;
  if p_action='block' then
    next_status := 'blocked';
  elsif p_action='unblock' and item.status='blocked' then
    if item.paused_at is not null then
      update public.licenses
        set expires_at=expires_at+(clock_timestamp()-item.paused_at),
            status=case when item.paused_previous_status='available' and device_id is null then 'available'
                        when device_id is null then 'available' else 'active' end,
            paused_at=null,paused_previous_status=null
      where id=item.id returning status into next_status;
    else
      next_status := case when item.expires_at<=clock_timestamp() then 'expired'
                          when item.device_id is null then 'available' else 'active' end;
    end if;
  elsif p_action='release_device' then
    next_device := null;
    next_status := case when item.status='blocked' then 'blocked'
                        when item.status='expired' or item.expires_at<=clock_timestamp() then 'expired'
                        else 'available' end;
  end if;
  if item.status is distinct from next_status or item.device_id is distinct from next_device then
    update public.licenses set status=next_status,device_id=next_device where id=item.id;
    insert into public.license_events(license_id,action,device_id,details)
      values(item.id,p_action,item.device_id,
        jsonb_build_object('actor_id',p_admin,'previous_status',item.status,'status',next_status));
  end if;
  return jsonb_build_object('id',item.id,'status',next_status,'device_linked',next_device is not null,
    'expires_at',(select expires_at from public.licenses where id=item.id));
end;
$function$;
revoke all on function public.manage_license(uuid, text, uuid) from public, anon, authenticated;
grant execute on function public.manage_license(uuid, text, uuid) to service_role;
