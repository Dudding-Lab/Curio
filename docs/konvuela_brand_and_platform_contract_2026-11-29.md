# Konvuela – Phase 24: existing design assets and platform scaffolds

Status: draft PR #4. No production deployment or signing.

## Verified baseline

All three platform builds, Flutter validation and isolated SQL contract CI
passed at commit 676db393. Platform run:
https://github.com/Dudding-Lab/Curio/actions/runs/46245117343

## Visual identity source of truth

The user requested the existing Konvuela brand kit as binding source.
Its original files are not available in the accessible project file
search, repository or Drive search. Do not infer the official colors,
fonts, logo, icons or light/dark treatments from the current Flutter seed
color or stock runner images. The current app theme remains unchanged.

Once supplied, review original files and usage/font licences, keep
approved source assets under flutter_app/assets/brand (fonts under
flutter_app/fonts if appropriate), register them in pubspec.yaml,
map exact design tokens to light and dark Flutter themes and produce
platform launcher/adaptive icons, iOS icon set and Web favicon/manifest
icons from the approved assets. Review contrast and device scaling;
test the login, household, collection and capture screens. This is a
proposed integration layout, not the contents of the missing brand kit.

## Non-destructive scaffold contract

The generator now hashes all existing files under lib, test,
integration_test, assets, fonts and tool, plus existing pubspec,
lockfile, analyzer and localization config. It verifies the hashes
after Flutter generation and after branding the generated runner.
Missing or altered protected files cause failure. Python bytecode
caches are excluded. New files are permitted; this is a detection
mechanism and does not undo unexpected SDK writes. Run from a clean
disposable checkout as before.

Unit tests cover theme modifications, missing logo assets and
permitted creation of a native runner. They use only synthetic assets,
not a fabricated brand kit. CI executes the contract before Android
compilation; all platform bootstrap invocations enforce the snapshot.

## Remaining gates

- Original brand kit and final bundle/application IDs must be reviewed.
  The generated runner IDs and stock icons remain provisional.
- Permanent runner adoption requires native device and plugin tests.
- Separate authorized Supabase staging environment, account/household
  checks, encryption and recovery tests are still mandatory.
- No merge of main, production migration, feature flag enablement,
  or deletion of legacy private data.
