# Deployed Edge Function snapshots — 2026-12-10

These files preserve the exact source returned by the active Supabase Edge Functions during the FireSiX / 3105 audit on 2026-12-10.

They are **reference snapshots only**. Do not deploy them directly or overwrite the canonical sources under `supabase/functions/` without reviewing the differences first.

## Captured differences

- `licensed-patches`: deployed version differs from the canonical repository source. The deployed implementation uses the `revoked_patch_ids_for_sync` RPC; the repository version queries inactive package rows directly.
- `check-license`: deployed implementation differs from the repository version. Compare before reconciling.
- `admin-upload-patch`: deployed entrypoint and its `_shared/patch-envelope.ts` dependency are preserved here because the active source differs from the canonical repository source.

## Reconciliation rule

Compare each snapshot with its canonical source, preserve intended behavior, then update the canonical source in a separate reviewed change. Keep production deployments unchanged until that review and testing are complete.
