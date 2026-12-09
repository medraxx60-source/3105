create or replace function public.bump_licensed_patch_sync_failure_occurrence()
returns trigger
language plpgsql
set search_path = pg_catalog, public
as $$
begin
  new.occurrence_count := old.occurrence_count + 1;
  new.first_seen_at := old.first_seen_at;
  new.last_seen_at := greatest(new.last_seen_at, now());
  return new;
end;
$$;

revoke all on function public.bump_licensed_patch_sync_failure_occurrence() from public, anon, authenticated;

drop trigger if exists licensed_patch_sync_failure_occurrence on public.licensed_patch_sync_failures;
create trigger licensed_patch_sync_failure_occurrence
before update on public.licensed_patch_sync_failures
for each row
execute function public.bump_licensed_patch_sync_failure_occurrence();
