alter table public.licensed_patch_packages
  add column if not exists display_name text;

alter table public.licensed_patch_packages
  add constraint licensed_patch_packages_display_name_length
  check (display_name is null or char_length(display_name) between 1 and 64) not valid;

alter table public.licensed_patch_packages
  validate constraint licensed_patch_packages_display_name_length;
