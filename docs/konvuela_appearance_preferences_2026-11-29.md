# Konvuela – Phase 26: account-scoped appearance preferences

Source: branding/guidelines/theme-integration.md, brand kit v1.1.0.

Implemented in draft PR #4:
- Independent Petrol/Blue/Violet palette and System/Light/Dark modes.
- Global MaterialApp theme updates immediately, without recreating the router
  due to theme changes. System mode uses Flutter platform brightness.
- Appearance screen with palette swatches, explicit check marks, reset,
  loading and save errors. Accessible from household and personal workspace.
- Account-ID-scoped local storage using existing FlutterSecureStorage.
  Preferences contain only presentation choices, not object data or vault keys.
- Signed-out default; separate account-family providers, no previous-account
  state reused. Per-account serialized storage operations prevent an in-flight
  old write from racing a read after re-login in the same app process.
- Invalid preference values normalize independently. Failed writes are visible
  and retryable; failed reads do not allow overwriting unknown stored values.
- Regression tests for decoding, account isolation, queued write/read,
  optimistic updates, failed save, retry and reset.

Limitations:
- Local only; remote profile, durable pending-field updates, remote conflict
  resolution and multi-device tests are NOT implemented. No Supabase changes.
- Browser secure-storage requires a supported secure origin; no cross-tab
  ordering guarantee. Actual native/browser persistence needs device tests.
- German labels match existing app; no existing localization integration
  was identified for these screens. Full i18n and web DOM data attributes
  remain open. Original assets remain unchanged; system font fallback.
- Phase 25 and 26 require successful current-commit CI and actual UI review.
  Phase 24 Android failure was Gradle network dependency resolution, not a
  proven app defect (run 46245947532).

Do not merge or enable sync flags before release gates pass.
