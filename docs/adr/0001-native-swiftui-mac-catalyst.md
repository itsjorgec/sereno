# 0001. Native Swift/SwiftUI app on a Mac Catalyst target

- Status: Accepted
- Date: 2026-09-19
- Deciders: Jorge (author)
- PRD: §1 D1, §3, §5

## Context

APP_NAME's first device backend is HomeKit, and goal 4 requires the app to "feel like a top-tier native Mac app: fast, fluid, keyboard-first." §3 C1 states that HomeKit on macOS is a Mac Catalyst-only API — there is no AppKit-native HomeKit framework. Any native path to HomeKit therefore runs through Catalyst.

## Decision

Build APP_NAME as a native Swift/SwiftUI app targeting Mac Catalyst, using the `.mac` idiom ("Optimize interface for Mac") so controls render natively. An AppKit bundle (`macOSBridge`) is loaded at runtime to supply `NSStatusItem` menu bar presence and native window/menu tweaks that Catalyst doesn't provide directly — an established pattern in comparable open-source HomeKit apps.

## Consequences

### Positive
- Only viable path to HomeKit's first-party APIs, per C1.
- Native SwiftUI/Catalyst delivers the fluidity goal 4 requires, unlike a cross-platform wrapper.
- The AppKit bridge recovers native menu-bar/window behavior Catalyst alone doesn't provide (C1).

### Negative / risks
- The HomeKit entitlement is not permitted in Developer ID (notarized) builds — only development signing or Mac App Store distribution (C2). This shapes MVP distribution (see ADR 0011).
- Catalyst HomeKit lacks `addAndSetupAccessories` — users must pair devices in Apple Home first (C3); accepted as not a product problem.
- Flows only run while the app process is alive, requiring an always-on Mac or dedicated hub (C4).
- First launch requires a HomeKit permission prompt with a documented recovery path via System Settings (C5).

## Alternatives considered

- **AppKit-native** — ruled out directly: there is no AppKit-native HomeKit API (C1).
- **Electron/Tauri** — no path to Apple's HomeKit entitlements from a cross-platform web wrapper, and wouldn't meet the native fluidity required by goal 4.
- **Home Assistant add-on** — HA is powerful but heavy, YAML-centric, and explicitly "not Mac-native" (§2.1) — the exact gap APP_NAME exists to fill.

## Related

- 0007 (HomeKit-only backend and the DeviceKit DAL built on this platform choice)
- 0011 (signing/distribution constraints that follow from C2)
