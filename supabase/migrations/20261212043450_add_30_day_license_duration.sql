-- Add the 30-day FireSiX license duration while retaining 15-day and legacy durations.
alter table public.licenses
  drop constraint if exists licenses_duration_days_check;

alter table public.licenses
  add constraint licenses_duration_days_check
  check (duration_days = any (array[1, 3, 7, 15, 30]));

create or replace function public.issue_licenses_with_keys(
  p_hashes text[],
  p_keys text[],
  p_days integer,
  p_admin uuid
)
returns table(license_id uuid, key_hash text)
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_secret text;
  v_id uuid;
  v_hash text;
  v_expected_hash text;
  v_count integer;
  i integer;
begin
  if auth.role() <> 'service_role' then
    raise exception 'service_role_required' using errcode = '42501';
  end if;
  if p_days not in (1, 3, 7, 15, 30) or p_admin is null then
    raise exception 'invalid_issuance' using errcode = '22023';
  end if;
  v_count := coalesce(array_length(p_keys, 1), 0);
  if v_count < 1 or v_count > 100 or coalesce(array_length(p_hashes, 1), 0) <> v_count then
    raise exception 'invalid_key_batch' using errcode = '22023';
  end if;
  select decrypted_secret into v_secret
  from vault.decrypted_secrets
  where name = 'license_key_recovery_v1'
  limit 1;
  if v_secret is null then
    raise exception 'recovery_encryption_unavailable' using errcode = '55000';
  end if;
  for i in 1..v_count loop
    if p_keys[i] is null or p_hashes[i] is null then
      raise exception 'invalid_key_batch' using errcode = '22023';
    end if;
    v_expected_hash := encode(extensions.digest(p_keys[i], 'sha256'), 'hex');
    if v_expected_hash <> lower(p_hashes[i]) then
      raise exception 'key_hash_mismatch' using errcode = '22000';
    end if;
    insert into public.licenses(key_hash, duration_days, created_by)
    values (lower(p_hashes[i]), p_days, p_admin)
    returning id, licenses.key_hash into v_id, v_hash;
    insert into private.license_key_secrets(license_id, encrypted_key)
    values (v_id, extensions.pgp_sym_encrypt(p_keys[i], v_secret, 'cipher-algo=aes256, compress-algo=0'));
    insert into public.license_events(license_id, action, details)
    values (v_id, 'created', jsonb_build_object('actor_id', p_admin, 'duration_days', p_days));
    license_id := v_id;
    key_hash := v_hash;
    return next;
  end loop;
end;
$function$;
