-- Allow the encrypted FireSiX patch envelope schemas supported by the app.
-- NOT VALID is intentionally avoided: all existing rows must satisfy the
-- supported schema range before this constraint is accepted.
ALTER TABLE public.licensed_patch_packages
  DROP CONSTRAINT IF EXISTS licensed_patch_packages_schema_version_check;

ALTER TABLE public.licensed_patch_packages
  ADD CONSTRAINT licensed_patch_packages_schema_version_check
  CHECK (schema_version BETWEEN 1 AND 9);

COMMENT ON CONSTRAINT licensed_patch_packages_schema_version_check
  ON public.licensed_patch_packages IS
  'Supported encrypted FireSiX patch package schema versions: 1 through 9.';
