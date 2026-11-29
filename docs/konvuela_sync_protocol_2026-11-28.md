# Konvuela Offline-to-Cloud Sync v1 — release-gated contract

Status: **implemented locally, server migration proposed only; NOT live**  
Date: 2026-11-28  
Scope: create-only personal items and personal collections

## Current client behavior

1. An intentional user **Save** writes one personal record and one pending sync event atomically into the per-authenticated-user local database.
2. A local event has a stable UUID, equal to the initial local record ID. The outbox stores `event_id`, `kind` (`verified_item_create` or `personal_collection_create`), `payload`, `created_at`, `attempts`, and `state=pending`.
3. The proposed sync engine uploads in creation order, stops on failure, increments the attempt counter, and **does not discard** the event.
4. A successful server receipt returns `server_id` and `replayed`. The client atomically marks its local record `sync_state=synced` and deletes the outbox event. If interrupted before this step, the next attempt replays the **unchanged event ID and payload**.
5. Sync is **disabled by default**. The `KONVUELA_SYNC_ENABLED` build-time flag only permits a manual action when explicitly enabled after server deployment and tests. There is no background upload.

## Proposed server contract

**Not deployed:** `supabase/proposed_migrations/20261128160000_konvuela_idempotent_offline_create.sql`. It intentionally lives outside `supabase/migrations` so a future `db push` cannot accidentally execute it.

RPC: `public.kv_sync_apply_create(p_event_id uuid, p_kind text, p_payload jsonb) -> jsonb`.

- `auth.uid()` is mandatory; no user ID supplied by the client is trusted for authorization.
- The private `kovunela.sync_receipts` ledger has `primary key(user_id,event_id)`, `kind`, a SHA-256 digest of the canonical JSONB event, `server_id`, and `committed_at`.
- A transaction-scoped advisory lock serializes races for the same owner/event. A retry with identical content returns the original `server_id` and `replayed=true`, **without calling an object-creation RPC again**. Reuse with different content is rejected.
- The actual private item or collection is created exclusively through existing ownership-checked `kovunela` functions in the same transaction. Their existing catalog enqueue trigger continues to run only for **newly created verified objects**, not idempotent replay.
- The `local_generic` offline template maps to a generic personal item only if attributes are empty. Normal standard-template items use the existing typed atomic save RPC.
- No item description, private photo, location or other personal payload field is stored in sync receipts. The existing catalog pipeline must continue to allowlist non-personal metadata and enforce source/reuse approval.
- `anon` and `PUBLIC` receive no execute privilege on the RPC, and the private receipt table has RLS enabled and no direct client grants.
- **Do not purge old receipt rows** until an approved retention/synchronization lifecycle guarantees no client can replay those events.

## Required release tests on an isolated restored/staging project

- Same user, exact same event twice: one new server item, same server ID, second reply says `replayed=true`.
- Same user and event with altered payload: error; no second write or catalogue contribution.
- Two concurrent identical events: exactly one item, one receipt.
- Two different users, same event ID: isolated results and no read access to the other's data.
- Anonymous client: RPC permission denied; authenticated direct access to `kovunela.sync_receipts` denied.
- User cannot inject a foreign workspace/owner: those fields are ignored and existing authenticated personal-workspace functions choose the owner.
- Generic offline item with typed attributes: rejected; valid standard template with typed attributes: validated.
- Lost reply after committed request followed by retry: one remote object, local queue subsequently cleared.
- Verify catalog staging and deduplication do not include personal notes, identifiers for ownership, user-specific location or private photographs.
- Verify local pending records survive app force-quit/reopen and Web tab close/reopen; check cross-account isolation and sign-out transitions.
- Test stale template versions, invalid fields, network outages, rate limits and long-lived pending events.

## Mandatory rollout sequence

1. Verify and actually restore a **private encrypted database backup** in a test environment.
2. Reconcile the missing November deployed SQL migration history and export a reviewed schema-only baseline; do not blindly `db push`.
3. Apply proposed migration to a staging clone via a reviewed migration, run full two-user replay/security/catalog tests, and inspect Supabase security advisors.
4. Apply the reviewed migration to production only when the backup gate is met and a rollback is documented.
5. Enable the client sync feature flag on a controlled release only after the RPC is live, then validate cloud pull and user-visible reconciliation.
6. Extend protocol with explicit revisions, updates, tombstones/deletes and conflict resolution before a general production release.

## Existing limitations

- Account-specific files are not yet encrypted at rest. IndexedDB may be cleared by browser storage policies.
- No cloud change-feed/pull or cross-device conflict resolution.
- Offline authentication/session and first-time Web offline shell need real device tests.
- Server idempotency is staged and **not live**; never represent local pending items as synchronized.
