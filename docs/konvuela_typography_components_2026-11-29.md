# Phase 30 – Konvuela typography and component foundation

Brand kit v1.1.0 defines Inter, 400/500/600/700, font sizes 12/14/16/20/28/36,
body line height 1.5 and heading 1.2; spacing, radii and motion tokens.
The source wordmark is unchanged.

Inter Google Fonts revision e1d6480102fed30739fead0faee463101f892c8f,
upstream 66647c0bbbe41a850d79d9c76fb13add3378940f (4.001), OFL 1.1.
The connector cannot import binary files. Therefore a deterministic
pre-build script downloads upright and italic variable TTF plus exact
license, validates length and Git blob hash against the pinned source,
and reuses verified files offline. No runtime font download. Unverified
files fail closed. CI and README invoke the script before Flutter build.
License is bundled and registered in Flutter LicenseRegistry. The
binary font import is not yet verified in CI; no font binaries are
claimed committed. Flutter 3.41+ handles variable font weights through
FontWeight; CI is pinned to 3.50.1.

ThemeData applies Inter globally and consistent token-based typography,
button minimum size, dialog, navigation bar, card and FAB treatments.
BrandSpacing/BrandRadius/BrandMotion centralize approved values. Theme
transition respects the initial platform reduced-motion setting; runtime
accessibility changes still need UI tests. Individual legacy screens
may override global styles and still require visual review and cleanup.

Python fixtures test integrity verification and offline reuse. Flutter
tests check theme typography and packaged fonts/license. Neither current
CI nor actual device UI acceptance has been confirmed. No production
database, feature flags, native IDs or main merge changed.
