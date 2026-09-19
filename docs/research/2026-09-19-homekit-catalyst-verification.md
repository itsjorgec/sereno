# HomeKit / Catalyst constraint re-verification — 2026-09-19

## TL;DR
- **C1 Confirmed** — HomeKit remains Mac-Catalyst-only; no AppKit-native macOS entry.
- **C2 Confirmed** — HomeKit entitlement still blocked from Developer ID/notarized builds.
- **C3 Confirmed, but flag a possible change** — `addAndSetupAccessories` still absent on Catalyst, **but its replacement `HMAccessorySetupManager` now lists Mac Catalyst support as of version 27.0 (macOS 27 "Golden Gate," GA'd 2026-09-14, 5 days ago) — unverified in practice, no community confirmation yet.**
- **C4 Confirmed** — legacy Home architecture killed Feb 10, 2026, across all platforms. Minor nit: **floor was macOS 13.1 (2022), not specifically "macOS 26"; also macOS 27 "Golden Gate" is now current, not Tahoe.**
- **C5 Confirmed (mechanism)** — privacy-gated home-data access confirmed via Apple's Platform Security Guide; exact "System Settings › Privacy & Security › HomeKit" label not found in a primary source this pass.
- **Fallback Confirmed** — Home Assistant's docs: HomeKit accessories must be removed from Apple Home first.
- **New: no AppKit HomeKit, no entitlement-policy change — but the standalone Matter framework has supported plain, non-Catalyst macOS since macOS 13 (2022), unrelated to WWDC 2026.**

## Findings

### C1 — HomeKit is Mac-Catalyst-only
- Verdict: Confirmed
- Evidence: `developer.apple.com/tutorials/data/documentation/homekit.json` — platforms: `iOS, iPadOS, Mac Catalyst, tvOS, visionOS, watchOS` (no macOS) (accessed 2026-09-19). `developer.apple.com/documentation/xcode/configuring-homekit-access` — "The capability isn't available for macOS." Forum thread 822517 (Apr 2026), Quinn "The Eskimo!" (DTS): "HomeKit is an outlier in that it's supported on the Mac but only for Mac Catalyst apps." Kevin Elliott (DTS) same thread: HMCameraView is built on UIView, "which prevents the framework from being 'directly' exported as a macOS framework."
- Notes: Exact match to PRD's cited DTS quote.

### C2 — Entitlement blocked from Developer ID/notarized builds
- Verdict: Confirmed
- Evidence: Forum thread 651207 — Xcode export error: "HomeKit capabilities are not available for Mac Catalyst Developer ID provisioning profiles. Disable these features and try again." Secondary corroboration: HomeClaw project docs (2026) — "a Developer ID build would pass Gatekeeper but have no HomeKit access." Xcode 27/27.1/27.2 release notes: zero "HomeKit" mentions (checked 2026-09-19).
- Notes: No primary Apple doc states the restriction explicitly; the Xcode build-time error is the closest primary evidence.

### C3 — `addAndSetupAccessories` unavailable on Catalyst
- Verdict: Confirmed as stated, **but a significant nearby change to flag**
- Evidence: Thread 822517, Kevin Elliott (DTS, Jul 2026): "that error is because Mac Catalyst does not include 'addAndSetupAccessories'." **However**, `HMAccessorySetupManager` (the documented replacement) now shows `"Mac Catalyst"` with `introducedAt: "27.0"` in Apple's live doc JSON (accessed 2026-09-19). Version 27 = macOS 27 "Golden Gate," GA'd 2026-09-14 (9to5Mac, TechRadar, MacRumors) — 5 days before this check. Overview: "Use this class to provide... steps for the user to add one or more accessories to a particular home... These APIs don't require that the current app has home data authorization."
- Notes: No WWDC26 session, release note, or forum post mentions this — an unannounced SDK change. **Cannot confirm it works in practice on Catalyst.** Recommend a hands-on spike before locking §2.4's "no device pairing" non-goal.

### C4 — Legacy Home architecture removed
- Verdict: Confirmed
- Evidence: AppleInsider (accessed 2026-09-19): legacy architecture support ended Feb 10, 2026; new-architecture floor is "iOS 16.2, iPadOS 16.2, macOS 13.1, tvOS 16.2, watchOS 9.2" — macOS Ventura (2022), not specifically macOS 26.
- Notes: This is an Apple Home backend cutover, independent of local macOS major version above the floor. Also: **macOS 27 "Golden Gate" GA'd 2026-09-14** — one version past Tahoe; worth a pass if the PRD later names specific OS versions.

### C5 — Home access prompt / recovery path
- Verdict: Confirmed (mechanism)
- Evidence: Apple Platform Security Guide (`support.apple.com/guide/security/sec49613249e/web`, accessed 2026-09-19): "Access to home data by third-party apps is controlled by users in Privacy settings and users are asked to grant access when these apps request home data..."
- Notes: Could not independently locate a primary source spelling out the exact "System Settings › Privacy & Security › HomeKit" label; consistent with the standard Privacy-pane pattern for other frameworks (Bluetooth, Local Network) per secondary sources.

### Fallback — HAP direct requires unpairing
- Verdict: Confirmed
- Evidence: Home Assistant `homekit_controller` docs (accessed 2026-09-19): "Remove the device from the Apple Home app" and "HomeKit devices can only be paired to a single controller at once."

### New — AppKit/entitlement/Matter route
- Verdict: No AppKit-native HomeKit; no entitlement-policy change. **A pre-existing, non-Catalyst Matter route exists but was outside §3's original scope.**
- Evidence: HomeKit platform list unchanged (see C1). `matter.json` (accessed 2026-09-19): the standalone **Matter** framework lists `"macOS", introducedAt: "13.0"` — plain, non-Catalyst macOS, unrelated to the HomeKit entitlement. Companion `MatterSupport` (commissioning UI): "Calls to this framework return errors to Mac apps built with Mac Catalyst" — native-macOS-only, the inverse of HomeKit's constraint.
- Notes: Not new (2022/2023 vintage), not surfaced by WWDC 2026. Only controls the app's own Matter fabric, not existing Apple-Home-paired accessories — same "needs its own pairing" caveat as the Fallback.

## Recommended PRD changes
- None required to lock decisions. Two optional additions:
  1. Under C3, note `HMAccessorySetupManager`'s new (5-day-old, untested) Mac Catalyst support; spike it before finalizing §2.4's "no device pairing" non-goal.
  2. In C4, replace "macOS 26 (Tahoe)" with "macOS 13.1+ (Home architecture floor); macOS 27 'Golden Gate' is current as of this writing."
