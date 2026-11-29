# Konvuela: paginated personal cloud pull — implementation checkpoint

Date: 2026-11-28
Status: **client implemented on draft PR #4; SQL proposal NOT applied**.
Production Supabase data and schema unchanged.

## What was added

- Proposed, not deployed authenticated RPC:
  `supabase/proposed_migrations/20261128170000_konvuela_paged_personal_read.sql`,
  `public.kv_sync_list_personal_page(p_entity text, p_after_id uuid, p_limit integer)`.
- Personal-workspace auth check uses `auth.uid()`, never trusts client-supplied user IDs; no direct client access to private `kovunela` tables.
- Keyset paging by immutable record UUID, with `p_limit` restricted to 1–200. Each page returns `rows`, `next_cursor`, `has_more`, `schema_version` and `entity`.
- Each private item row includes `id, title, description, created_at, updated_at, deleted_at, category_id, template_version_id, source_language, attributes` and a SHA-256 content fingerprint called `revision_token`. Collections return their available fields and `deleted_at`, plus the content fingerprint.
- The function includes **soft-deleted** records, allowing explicit deletion markers. Missing rows are NEVER treated as deletion.
- `PagedPersonalReplica` stores the remote snapshots separately from local editable records and the pending upload outbox. A received page plus its continuation cursor are committed atomically. Invalid, unordered, oversized or stale pages are rejected.
- `PagedPersonalPullEngine` can resume from the last committed cursor following network interruption. After a completed scan, another pull starts a fresh full scan while preserving existing cached records.
- The client transport checks account identity before and after the remote request. The UI is gated behind `KONVUELA_PAGED_PULL_ENABLED` (default **false**) because the endpoint has not been deployed.
- Local synced-record differences and remote tombstones are reported for review. Pending/offline records are never modified and no automated conflict resolution is performed.
- Automated client tests cover 205 records, cursor-based resumption, tombstones, outbox isolation, account-switch rejection, invalid continuation tokens, and conflict reporting.

## Important semantic limits

**This is a paginated full-scan snapshot, not yet a transactional incremental change feed.** Each HTTP request is a separate transaction. If a row is created or modified while scanning, a single pass may not observe the newest state. A later complete rescan can detect changes. The content fingerprint is a deterministic comparison marker, **not** a globally monotonic server revision number or an optimistic-update CAS contract.

- Full-scan UUID paging does not guarantee a single consistent read snapshot across requests.
- Records physically deleted outside the soft-delete protocol cannot be detected from absence; old cached entries remain stale. Only explicit `deleted_at` communicates soft deletion.
- A new or changed cloud row is stored in a **read-only replica**, not merged into the editable local record. No remote edits or automatic delete propagation.
- The earlier summary preview service using LIMIT 100 remains available and independent; once the new endpoint is approved, it can be replaced.
- The global curated Konvuela catalog is never downloaded. Personal item attributes may legitimately contain private data and thus require encryption at rest before public release.
- Browser storage can be evicted; session recovery, large data-set performance, multi-user isolation, and cross-device conflict behavior need real integration tests.

## Required verification before activation

1. Independently restore an encrypted **production backup** into isolated staging; reconcile historical November migration SQL before applying further changes.
2. Review the proposed RPC against the real schema, security advisor, and existing `SECURITY DEFINER` hardening. Confirm `anon` and cross-user access is denied, including concurrent account switches and hostile cursor/page-size inputs.
3. Verify 205+ items/collections, immutable UUID ordering, tombstones, unknown/changed template fields, and concurrent writes while scans are running.
4. Confirm response size limits, throttling, retry behavior and Web/mobile offline persistence.
5. Only then deploy the reviewed RPC to production and enable `KONVUELA_PAGED_PULL_ENABLED` for a controlled test cohort.
6. Design a server change journal / monotonic sequence with retention rules before claiming true incremental synchronization or automatic conflict-free two-way merging.
7. Keep idempotent **upload** RPC separately disabled until its proposal has also passed staging and backup gates.

## Test results

The GitHub Flutter analyzer and unit tests are required CI gates; consult the latest PR checks for the final outcome. These tests are local-client tests and do **not** prove the proposed SQL functions or two-user database isolation.

The Draft PR is not ready to merge or release.
