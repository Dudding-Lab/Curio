# Phase 29 – Konvuela startup screens (draft PR #4)

Source: branding/guidelines/brand-guidelines.md v1.1.0.
Original transparent symbol PNGs are copied unchanged from branding/splash.
No full-size layout-preview bitmap, recoloring, animation, or artificial delay.
The native appearance follows the OS before the account is loaded; individual
palette and mode are applied by Flutter afterwards. Petrol brand assets remain
independent of the chosen UI palette.

- Android through API 30: centered original 320px PNG in xhdpi resource,
  with night variant and brand background; base/v21 drawable override.
- Android API 31+: native system splash uses the approved adaptive launcher
  icon on the light/dark brand background, rather than an additional splash
  activity. System masking/placement is controlled by Android.
- iOS: generated LaunchScreen storyboard uses named light/dark color and
  original image catalog variants, 160pt at 2x, keeping native constraints.
- Web: responsive picture and CSS prefers-color-scheme; removes loading layer
  after flutter-first-frame and two animation-frame callbacks. First-frame
  delivery and startup failure behavior still need browser runtime testing.
  No dependence on external image or font requests.

Bootstrap only modifies freshly generated disposable runners; existing
native projects are still refused. Source-preservation and Android backup
contracts remain intact. The new synthetic Python contracts verify exact
copied bytes, launch themes, iOS asset catalog, Web listener registration,
and missing source rejection. CI includes branding changes and all Python
contract tests. Actual CI results unavailable at commit time. Native
builds, cold starts, warm starts, rotations, system light/dark, startup
errors and OS masking must be checked on real target devices and browsers.

Official platform references:
- https://developer.android.com/develop/ui/views/launch/splash-screen
- https://developer.apple.com/documentation/xcode/specifying-your-apps-launch-screen
- https://developer.apple.com/documentation/UIKit/providing-images-for-different-appearances

No Supabase production changes, release signing, main merge, or feature
flag activation. Inter typography and staging still outstanding.
