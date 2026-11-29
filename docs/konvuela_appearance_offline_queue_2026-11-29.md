# Phase 28 – durable appearance queue (draft PR #4)

The approved v1.1 preferences are synchronized only in explicitly
configured staging builds with KONVUELA_APPEARANCE_SYNC_ENABLED=true.
Default false; production RPCs have NOT been deployed.

The existing account-scoped secure-storage key now stores a versioned
single envelope (authoritative snapshot + immutable UUID field events).
A valid prior v1 record is migrated to a single two-field event before
network access; this intentionally gives an existing explicit local
choice precedence on first accepted synchronization. Missing records
start with defaults and no pending event. Invalid envelopes fail closed.
Queue changes and acknowledgements use one logical storage replacement;
actual platform crash atomicity and cross-tab ordering are not proven.

The client overlays pending events on the authoritative snapshot,
sends only one event per pass, checks event ID and active account,
preserves the event on any uncertain response or storage error and
retries unchanged. A clean queue pulls the current remote preferences.
When enabled, a foreground controller tries after load/save and every
20 seconds, with an 8-second network timeout; no background OS service.
The settings screen exposes pending count, failures and manual retry.
Same-account UI editing pauses during the bounded sync pass. Local
editing remains functional without a network or enabled sync flag.

Tests cover restart, independent field patches, lost reply, invalid
acknowledgement, failed local persistence, account isolation and legacy
migration. No successful current-commit CI or staging/device evidence
yet. Receipts retention, multi-tab conflict handling, storage crash
tests, authentic Supabase API and actual device tests remain gates.
Native splash screens are a separate next step; no brand assets changed.
No production migrations, no merge, no active synchronization.
