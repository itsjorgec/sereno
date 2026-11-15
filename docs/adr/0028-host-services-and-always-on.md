# 0028. Host services: launch at login, menu-bar mode, wake and sleep through one seam

- Status: Accepted
- Date: 2026-10-01
- Deciders: Jorge (author); orchestrator (Claude Fable 5.1)
- PRD: §3 C1, C4, §5.2, §5.4; DESIGN §10 (Settings › General), §10 first launch; ADR 0001, 0018, 0026, 0027

## Context

PRD C4 makes the app always-on: Flows run only while the process is alive, so the app must launch at login,
live in the menu bar with the window closed, and warn about sleep. ADR 0001 reserved the AppKit bundle
(`macOSBridge`) for what Catalyst cannot do; today it only proves the load path. `RuntimeHost` fakes a wake with
`didBecomeActive` (slice 5 note). FlowUI never imports AppKit or the bridge (ADR 0016), yet Settings › General
owns the three rows (DESIGN §10) and the first-launch banner says the Mac may sleep. Verified against the
macOS 26.4 SDK (2026-10-01): `SMAppService` is available on Mac Catalyst 16+; `NSStatusItem`,
`setActivationPolicy`, `NSWorkspace` sleep/wake notifications and `IOPMAssertion` are AppKit/macOS only; there
is no public API that reads the configured sleep timer.

## Decision

1. **One seam.** FlowUI declares `@MainActor protocol HostServices` (`App/HostServices.swift`) with a value
   `HostStatus` (bridge loaded, login-item state, menu-bar mode, show in Dock, keep-awake, last sleep/wake) and
   the setters; `AppShellView(runtime:observer:services:)` injects it, `AppModel.hostStatus` mirrors it, and
   `NoHostServices` (everything unsupported) serves previews and `swift test`.
2. **The App implements it.** `SerenoHostServices` uses `SMAppService.mainApp` for the login item directly from
   Catalyst, persists `ui.menuBarMode`, `ui.showInDock`, `ui.keepAwake` in `UserDefaults` (applied at launch,
   before any window), and forwards the rest to the bridge.
3. **The bridge grows additively.** `MacBridgeProtocol` gains `@objc optional` members (status item, Dock icon
   via activation policy, keep-awake power assertion, status summary text, runnable Flows, `activate()`) and a
   `MacBridgeDelegate` the bridge calls on wake, sleep, "Open Sereno", "Settings…", "Run <Flow>" and "Quit". An
   older bundle still loads; a missing bundle degrades to no menu-bar mode.
   *2026-10-29 (slice 7c, v3):* `setCursor(_ name: String)` (`"arrow"`, `"resizeLeftRight"`, `"resizeUpDown"` →
   `NSCursor.arrow / .columnResize / .rowResize`) gives the D-28 resize handles their cursor on Catalyst;
   `HostServices.setCursor(_: ResizeCursor?)` forwards it, and the handle re-sends it on every hover move because
   UIKit's pointer system resets `NSCursor` when the pointer moves.
   *2026-11-05 (D-101, v4):* `setNavigationButtonsObserved(_ on: Bool)` installs (or removes) an
   `NSEvent.addLocalMonitorForEvents(matching: .otherMouseDown)` in `MouseButtonObserver`; it reacts only to a
   mouse's side buttons (AppKit button numbers 3 and 4: back, forward), which UIKit on Catalyst never delivers, and
   returns every other event untouched. Each press reaches the host through the optional delegate member
   `bridgeNavigationButton(_ direction: String)` (`"back"` / `"forward"`); `HostServices.onNavigationButton` hands
   it to the window's `AppModel`, which runs the same Back / Forward as the toolbar, ⌘[ / ⌘] and the View menu.
   *2026-11-15 (D-126, v5):* `restoreWindowFrame(_ autosaveName: String, fullScreen: Bool) -> Bool`
   (`WindowFrameController`) puts AppKit's frame autosave on the `NSWindow` behind the scene (the visible, titled,
   top-level window: key, else main, else the only one): `setFrameUsingName` restores the frame saved at the last
   move or resize, `setFrameAutosaveName` keeps saving it, and `fullScreen` enters full screen afterwards. It returns
   `false` while no window can be told apart; `SerenoHostServices.restoreWindowFrame()`, called when the shell
   appears, retries every 100 ms for 2 s. The autosave records no full screen, so the optional delegate member
   `bridgeWindowFullScreenChanged(_ fullScreen: Bool)` reports entering and leaving it and the host keeps
   `ui.window.fullScreen`. Chosen over saving the `UIWindowScene` frame by hand: AppKit already clamps a saved frame
   to the screens present and saves on every move without a host hook.
4. **Real wake.** `NSWorkspace.didWakeNotification` → delegate → `AppRuntime.wake()`; `didBecomeActive` stays
   only as the fallback when the bridge did not load.
5. **Sleep.** No sleep-timer read: the banner stays until dismissed, gains evidence ("slept 02:14 → 07:03")
   from the bridge's sleep/wake pair, and General offers "Keep this Mac awake while Sereno runs"
   (`kIOPMAssertionTypePreventUserIdleSystemSleep`, default off). Window-closed survival relies on Catalyst's
   default (the process stays resident without scenes); "Open Sereno" re-activates a scene through
   `requestSceneSessionActivation`.
   *2026-10-30 (7d.7, D-61):* the banner now states what the Mac will actually do. The bridge's
   `sleepSettings()` (v3, `@objc optional`) returns the active power source's `"System Sleep Timer"` (minutes,
   `0` = never) and `SleepDisabled`; `HostStatus.sleepPolicy` carries it, the banner hides while idle sleep is
   prevented on the active source and returns when the source flips to one that sleeps (a laptop unplugged), and
   its title reads "Your Mac sleeps after N min on battery". The bridge re-reads on power-source change
   (`IOPSNotificationCreateRunLoopSource`), on wake and on app activation, and tells the host through the
   optional delegate member `bridgeSleepSettingsChanged()`. Without a policy (no bridge, older bundle, IOKit gave
   no answer) the 7c banner and its dismissal are unchanged. Evidence, the assertion and "Don't show again" stay.

## Consequences

### Positive
- FlowUI stays AppKit-free and testable; every macOS-only call lives in two files the App owns.
- The bridge contract is versioned by optionality, not by a second protocol.

### Negative / risks
- A development-signed app in `DerivedData` registers a login item pointing at a path that moves on rebuild;
  the row says so and `requiresApproval` links to System Settings.
- Activation-policy flips inside a UIKit process are the least-trodden path; hands-on verification by Jorge is
  the acceptance test.

## Alternatives considered

- **Login item through the bridge too** — rejected: `SMAppService` is Catalyst-native; fewer hops.
- **Read the sleep timer** (`IOPMCopyActivePMPreferences`, `/Library/Preferences/com.apple.PowerManagement*`)
  — rejected: private or file-layout dependent; evidence plus an assertion is honest and actionable.
  *2026-10-30 (7d.7, D-61): partially adopted* — read-only, best-effort, additive. The 2026-10-02 reason was
  half wrong: `IOPMCopyActivePMPreferences` is not file-layout dependent (it asks powerd for the preferences in
  force and returns a dictionary keyed `"AC Power"` / `"Battery Power"` / `"UPS Power"`), and it is exported by
  IOKit.framework (`IOKit.tbd`). It is, however, declared only in Apple's open-source `IOPMLibPrivate.h`, not in
  the public SDK headers, so the bridge resolves it with `dlsym` and treats a missing symbol or a `nil` reply as
  "unknown" (the 7c banner). The reason it mattered: a Mac set to never idle-sleep on AC was told "Your Mac is
  allowed to sleep" (Jorge, 2026-10-30), which is not honest. The plist read stays rejected. Active source and
  `SleepDisabled` come from public API (`IOPSGetProvidingPowerSourceType`, the IOPMrootDomain registry entry).
- **A separate `AlwaysOn` package** — rejected: nothing in it is testable without AppKit.

## Related

- 0001 (the bridge), 0016 (layering), 0018 (sandbox posture — the assertion and login item are sandbox-safe),
  0026 §6 (`wake()`), 0027 §1 (`AppShellView` entry point), 0029 (slice-7 documents)
