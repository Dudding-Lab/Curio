# Konvuela – Phase 27: account appearance synchronization proposal

Source of truth: branding/guidelines/theme-integration.md (v1.1.0).

## Read-only schema review

The active Curio Supabase project was inspected on 2026-11-29 using
information_schema. No application table named like a profile, account,
user, setting or preference was found. Existing public, kovunela and
kovunela_catalog schema data was not modified. The proposed preference
schema is intentionally independent of households, workspaces and catalog.

## Proposed SQL (NOT DEPLOYED)

`supabase/proposed_migrations/20261129120000_konvuela_appearance_preferences.sql`

- Separate non-exposed schema kovunela_preferences. One row per auth.users
  UUID, cascade on user deletion; two non-null CHECK-constrained fields.
- Read defaults without creating a row. No anonymous grants.
- RLS owner-only SELECT, INSERT and UPDATE; explicit grants; no client
  DELETE and no user_id UPDATE. RPCs are SECURITY INVOKER with empty
  search_path. The expected user UUID is compared with auth.uid() inside
  both RPCs, including after a client's account changes.
- Field patch: null means unchanged, not a persisted null. Both fields
  can be changed together for reset. Per-account row lock serializes
  accepted operations. Independent fields never overwrite each other.
- Stable UUID event receipts are immutable through the intended RPC.
  Replayed event/payload returns the CURRENT accepted values without
  applying the change again; a mutated payload under the same event ID
  is rejected. Receipt and update are in the same transaction.
- Authenticated role needs access to the underlying private tables for
  SECURITY INVOKER. Do not expose this schema through the Data API.
  Account owner RLS applies even if the role has another SQL access path.
  Verify schema exposure and default privileges on real staging.
- Receipt retention/rate limiting is not implemented; do not enable the
  API in production until a bounded retention/retry policy is reviewed.

## Intended client contract (not yet wired)

1. Store pending per-field events durably and atomically with optimistic
   local preferences, by authenticated account; assign immutable UUIDs
   before any possible network call.
2. Read RPC: kv_read_appearance(p_expected_user_id).
   Keep local pending fields over any returned server values.
3. Patch RPC: kv_apply_appearance(p_expected_user_id,p_event_id,
   p_color_theme,p_appearance_mode). Omit or null the unchanged field.
   Retry lost replies with the identical ID and payload.
4. Validate event_id and account/session before acknowledging; commit
   the received authoritative snapshot and queue removal atomically.
   Overlay later pending events; never apply stale results after logout.
5. Only enable the client transport after isolated Supabase staging,
   authentication, RLS, concurrency, offline/restart and device tests.
   Phase 26 local preferences remain operational independently.
   No new sync flag enabled.

## Verification

SQL CI has a new test file for default values, separate field changes,
lost-response retry after a newer change, mutated IDs, invalid values,
cross-account direct and RPC access, and anonymous rejection. All use
synthetic identities in an ephemeral PostgreSQL service. These tests
were authored but not yet verified passing at creation time; actual
Supabase Auth/API exposure and simultaneous cross-device execution
remain staging gates. No local PostgreSQL or Flutter SDK was available
in the execution environment.

No main merge, production migration, live synchronization, or new
paid Supabase resource. Brand assets remain unchanged.
