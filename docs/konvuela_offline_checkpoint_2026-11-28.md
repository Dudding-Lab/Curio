# Offline-first delivery checkpoint — 2026-11-28

## Implemented in Draft PR #4

- Per-signed-in-user local Sembast store: native file-based database and browser IndexedDB.
- Local item and collection saves commit data and a pending sync-outbox event in one transaction.
- Standard template snapshots are cached locally. Without a cached template, a local generic-object type remains available.
- Capture screen saves the accepted metadata locally without a required network request. The user Save action timestamps verified fields; catalog submission is **not** performed until secure synchronization is available.
- Home screen presents pending local items/collections separately from legacy cloud data.
- Automated unit tests cover local item/collection writes, queue, input-validation, and cached templates.

## Not yet delivered — critical

- **No automatic sync**: existing `kv_create_standard_personal_item` creates a server-generated UUID and does not accept a client-originated idempotency key. Blind retry after a timeout can create duplicates and accidentally stage duplicate catalog contributions. The outbox must remain pending until a reviewed idempotent server API (and auth checks) exists.
- No cloud pull, revision cursors, conflict handling, remote deletes, nor reconnect scheduling.
- No encrypted at-rest local record codec is configured. Device security and optional field encryption require implementation and security review before public release. Web browser storage is also subject to user/browser data clearing.
- Offline launch/auth needs dedicated tests; a missing cached Auth session may still redirect to login. Do not market this prototype as fully functional offline.
- Offline app shell and platform assets not tested, especially on Web.
- Local templates are available offline only after the first successful server fetch; otherwise the generic object capture is used.
- Global online Konvuela catalog is NOT replicated locally, only template schemas. The online catalog-first/external-search/AI proposal flow remains opt-in and network-dependent.
- Saving locally verifies accepted facts for future submission, but it does not immediately publish or upload them.
- A complete restorable Supabase backup and remote migration reconciliation remain outstanding.

## Security and data handling

- Local files are partitioned by the authenticated user UUID; this is not a substitute for strong encryption or device-user isolation.
- No background data upload is enabled.
- Sync outbox payload may contain personal metadata, so never log it or send to a shared catalog. Future uploader must use authenticated private workspace RPC, exactly-once/idempotent acknowledgement, and separately allowlisted non-personal catalog fact staging.
- Keep Draft PR #4 unmerged until device restart/offline/reconnect tests, auth isolation, encryption/privacy tests, and safe sync reconciliation pass.
