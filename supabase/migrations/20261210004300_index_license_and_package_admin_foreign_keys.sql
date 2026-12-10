-- Add covering indexes for foreign keys used by administrative ownership references.
-- This improves joins and avoids full scans when referenced admin rows are updated/deleted.
CREATE INDEX IF NOT EXISTS idx_licensed_patch_packages_uploaded_by
  ON public.licensed_patch_packages (uploaded_by);

CREATE INDEX IF NOT EXISTS idx_licenses_created_by
  ON public.licenses (created_by);
