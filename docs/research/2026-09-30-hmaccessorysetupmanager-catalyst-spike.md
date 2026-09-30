# HMAccessorySetupManager on Mac Catalyst 27 — spike (PRD §3 C3)

Date: 2026-09-30. Status: code shipped, result pending (needs Jorge at the Mac with an accessory to pair).

## What the API is

`HMAccessorySetupManager` is HomeKit's modern pairing API. `performAccessorySetup(using:)` takes an
`HMAccessorySetupRequest` and launches system UI in which the user adds one or more accessories to a home, assigns
a room and finishes per-service setup. It does not need the app to hold home-data authorization. It replaces
`HMHome.addAndSetupAccessories`, which is `API_UNAVAILABLE(macCatalyst)` (PRD §3 C3). Apple's documentation lists
Mac Catalyst 27.0 for it (see `2026-09-19-homekit-catalyst-verification.md`); that was untested.

## SDK availability observed

The only installed SDK is MacOSX 26.4 (`xcodebuild -showsdks`). Its Catalyst headers
(`MacOSX.sdk/System/iOSSupport/System/Library/Frameworks/HomeKit.framework/Versions/A/Headers/`) say:

| Symbol | Header availability |
|---|---|
| `HMAccessorySetupManager` | `API_AVAILABLE(ios(15.0))`, `API_UNAVAILABLE(macos, macCatalyst)` |
| `-performAccessorySetupUsingRequest:completionHandler:` | `API_AVAILABLE(ios(15.4))`, `API_UNAVAILABLE(watchos, tvos)` |
| `HMAccessorySetupRequest` | `API_AVAILABLE(ios(15.4))`, `API_UNAVAILABLE(macos, macCatalyst)` |
| `HMAccessorySetupResult.h` | present |

So against SDK 26.4 a direct Swift call does not compile for Catalyst ("unavailable in Mac Catalyst"). The macOS 27
SDK is not installed, so the 27.0 claim is unverified from headers. The spike therefore resolves the classes by name
at runtime and calls the method through the Objective-C runtime; it compiles on the 26 deployment floor and works
if macOS 27 ships the classes.

## Code called

`Packages/DeviceKit/Sources/HomeKitAdapter/HomeKitSetupSpike.swift`. Equivalent to:

```swift
let result = try await HMAccessorySetupManager().performAccessorySetup(using: HMAccessorySetupRequest())
```

Implemented as `NSClassFromString("HMAccessorySetupManager")` / `("HMAccessorySetupRequest")`, `init()` on each, then
the `performAccessorySetupUsingRequest:completionHandler:` IMP cast to a C function taking a block. Guarded by
`#available(macCatalyst 27.0, iOS 15.4, *)` and a runtime `instancesRespond(to:)` check. `run()` returns one line:
`result <description>`, `error domain=… code=… <description>`, or `unavailable: …`.

## How to run

1. `scripts/homekit-probe.sh` (read-only; signed build; launched through `open`).
2. In the console click "Try accessory setup (C3 spike)". It presents system UI, so have an accessory (or at
   least its setup code) ready; cancelling is itself a useful data point.
3. The outcome line is appended to the console log and `/tmp/sereno-homekit-probe.log`
   (`homekit-probe: setup spike: …`).

Do not press it in automated runs.

## Result

Pending — to be filled in by Jorge.

Possible outcomes and what they mean for PRD §2.4 ("no device pairing"):

1. **Setup UI appears and an accessory pairs** (result returned). The API works on Catalyst 27. Revisit §2.4:
   in-app pairing becomes possible, at least as an "Add accessory" entry in the Devices view (DESIGN.md §10). Record
   the `HMAccessorySetupResult` contents and whether the new device appears through the adapter.
2. **Setup UI appears but fails or is cancelled** (error with a domain/code, e.g. HMErrorDomain user-cancel or a
   setup error). The API is present and reachable; the failure reason decides. A user cancel proves availability
   and leaves pairing feasible (treat as 1 pending a real pairing); a configuration or entitlement error means the
   entitlements or request need work; keep §2.4 until resolved.
3. **`unavailable`, or an immediate error such as unrecognized selector / not supported on Mac Catalyst.** The API
   is not usable on this OS. §2.4 stands: users pair in Apple Home, Sereno reads and controls only.
