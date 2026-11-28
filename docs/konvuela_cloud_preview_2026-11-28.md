# Konvuela: read-only private cloud preview (offline cache)

Date: 2026-11-28  
Status: Implemented on draft PR #4, pending platform verification; no production database changes.

## Purpose

The app currently has durable local personal item/collection records plus a pending create-operation outbox. This feature also stores a **separate read-only snapshot of the authenticated user's existing private Supabase records**, making the last retrieved summary view accessible on the same device during later network outages. It is **not** a local copy of the shared Konvuela catalog.

## Scope and safety properties

- Source: existing `public.kv_list_personal_items()` and `public.kv_list_personal_collections()`, whose implementation checks `auth.uid()` and restricts the result to the current user's personal workspace.
- These RPCs return **at most 100 records each**, with only `id, title, description, created_at`. No template metadata, photos, field attributes, edits, pagination, deletion tombstones, or membership data are included. Never treat the preview as a complete replica.
- The app reads both remote lists and checks the authenticated account before applying them. Network failure or a partial request failure leaves the previous cache untouched.
- The local cache stores whitelisted fields only, in `cloud_item_previews` and `cloud_collection_previews` Sembast stores. **No global curated catalog data is downloaded.**
- Downloaded rows are not written into `personal_items`, `personal_collections`, or `sync_outbox`; a pending offline create can never be overwritten or silently confirmed by the preview.
- Server items absent from a response are **never removed**. They could have fallen outside the server limit of 100, been deleted, or be hidden for another reason. Therefore older preview rows are explicitly shown as potentially outdated.
- Already-synchronized local records are matched by server ID and their **title/description** are compared with cached summaries to report possible divergences. This deliberately does not auto-resolve them, and stale previews may produce stale difference warnings.
- Read-only preview data is keyed by the current authenticated account, like other personal local data. Account changes during fetch are rejected.
- When offline, the last cache is displayed with an explicit source/freshness indication. A user with no cached account session cannot yet launch all application screens offline; this remains a release blocker.

## Mandatory future features for full bidirectional synchronization

1. A staged, reviewed **paginated personal change-feed** RPC providing full item attributes, category/template version, revision token, deletion tombstones, and ordering/cursors; do not build a full sync from the existing `LIMIT 100` summaries.
2. Conflict resolution with per-record server revision; no last-write-wins replacement of pending local changes.
3. Remote delete semantics; show missing permissions/deletions distinctly and never infer deletion from an incomplete list.
4. Tested offline startup, encryption at rest, multi-account isolation, browser IndexedDB persistence, backup/restore, and full Android/iOS/Web device coverage.
5. Server idempotent upload migration staging and two-account acceptance tests before releasing the upload flag.

## Tests

New unit tests cover: pending outbox unaffected by cloud refresh, failure of one fetch leaving both cached lists unchanged, local title divergence flagged without replacement, account-switch rejection, and offline cached read fallback.

No production schema or table was altered while implementing this preview.
