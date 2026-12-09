-- Ensure validation distinguishes a license assigned to another device.
-- Also keep the RPC callable only by the Edge Function service role.
create or replace function public.check_license(
  p_key_hash text,
  p_license_id uuid,
  p_device_hash text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  item public.licenses%rowtype;
  checked_at timestamptz;
begin
  if (p_key_hash is null) = (p_license_id is null)
     or p_device_hash is null
     or p_device_hash !~ '^[a-f0-9]{64}$' then
    return jsonb_build_object('status', 'invalid');
  end if;

  if p_key_hash is not null then
    select * into item
      from public.licenses
     where key_hash = p_key_hash
     for update;
  else
    select * into item
      from public.licenses
     where id = p_license_id
     for update;
  end if;

  if not found then
    return jsonb_build_object('status', 'invalid');
  end if;

  if item.device_id is not null and item.device_id <> p_device_hash then
    return jsonb_build_object('status', 'device_mismatch');
  end if;

  if item.status = 'blocked' then
    return jsonb_build_object('status', 'blocked');
  end if;

  checked_at := clock_timestamp();
  if item.status = 'expired' or item.expires_at <= checked_at then
    return jsonb_build_object('status', 'expired');
  end if;

  if p_key_hash is not null and item.device_id is null then
    update public.licenses
       set device_id = p_device_hash,
           status = 'active',
           activated_at = coalesce(item.activated_at, checked_at),
           expires_at = coalesce(item.expires_at, checked_at + make_interval(hours => item.duration_days * 24))
     where id = item.id
     returning * into item;

    insert into public.license_events(license_id, action, device_id)
    values (item.id, 'activated', p_device_hash);
  end if;

  if item.status <> 'active' or item.expires_at is null then
    return jsonb_build_object('status', 'invalid');
  end if;

  return jsonb_build_object(
    'status', 'active',
    'license_id', item.id,
    'expires_at', item.expires_at
  );
end;
$function$;

revoke all on function public.check_license(text, uuid, text) from public, anon, authenticated;
grant execute on function public.check_license(text, uuid, text) to service_role;
