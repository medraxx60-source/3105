alter table public.licensed_patch_sync_failures
  add column if not exists app_version text;
