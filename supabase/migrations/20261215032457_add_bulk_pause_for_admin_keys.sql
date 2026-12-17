alter table public.licenses
  add column if not exists paused_at timestamptz,
  add column if not exists paused_previous_status text;

create or replace function public.block_all_admin_licenses(p_admin uuid)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare affected integer := 0;
begin
  if coalesce(auth.role(),'') <> 'service_role' then
    raise exception 'service_role_required' using errcode='42501';
  end if;
  if p_admin is null then raise exception 'invalid_admin' using errcode='22023'; end if;
  with candidates as (
    select id,status,device_id from public.licenses
    where deleted_at is null and expires_at>clock_timestamp()
      and status in ('available','active') and paused_at is null
    for update
  ), changed as (
    update public.licenses l
      set status='blocked',paused_at=clock_timestamp(),paused_previous_status=c.status
    from candidates c where l.id=c.id
    returning l.id,c.status,c.device_id
  ), events as (
    insert into public.license_events(license_id,action,device_id,details)
    select id,'pause',device_id,
      jsonb_build_object('actor_id',p_admin,'previous_status',status,'status','blocked','bulk',true)
    from changed returning 1
  )
  select count(*) into affected from changed;
  return jsonb_build_object('paused_count',affected);
end;
$function$;
revoke all on function public.block_all_admin_licenses(uuid) from public, anon, authenticated;
grant execute on function public.block_all_admin_licenses(uuid) to service_role;

create or replace function public.resume_all_admin_licenses(p_admin uuid)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare affected integer := 0;
begin
  if coalesce(auth.role(),'') <> 'service_role' then
    raise exception 'service_role_required' using errcode='42501';
  end if;
  if p_admin is null then raise exception 'invalid_admin' using errcode='22023'; end if;
  with candidates as (
    select id,status,device_id,paused_at,paused_previous_status,expires_at
    from public.licenses where deleted_at is null and paused_at is not null
    for update
  ), changed as (
    update public.licenses l
      set expires_at=l.expires_at+(clock_timestamp()-c.paused_at),
          status=case
            when c.paused_previous_status='active' and c.device_id is not null then 'active'
            when c.paused_previous_status='available' and c.device_id is null then 'available'
            when c.device_id is null then 'available'
            else 'active' end,
          paused_at=null,paused_previous_status=null
    from candidates c where l.id=c.id
    returning l.id,c.status,c.device_id
  ), events as (
    insert into public.license_events(license_id,action,device_id,details)
    select id,'resume',device_id,
      jsonb_build_object('actor_id',p_admin,'previous_status','blocked','status',status,'bulk',true)
    from changed returning 1
  )
  select count(*) into affected from changed;
  return jsonb_build_object('resumed_count',affected);
end;
$function$;
revoke all on function public.resume_all_admin_licenses(uuid) from public, anon, authenticated;
grant execute on function public.resume_all_admin_licenses(uuid) to service_role;
