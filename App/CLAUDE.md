# App

The Mac Catalyst app target (`App/Sereno`), the plain-AppKit plug-in bundle it loads (`App/macOSBridge`), the one
protocol both compile (`App/Shared/MacBridgeProtocol.swift`), and the XcodeGen spec and xcconfigs that build them.
The App is the composition root and stays thin: it wires `HomeKitAdapter` into `AppRuntime`, hosts `AppShellView`
and implements `HostServices`. The macOSBridge is the only AppKit in the repo. No product logic belongs here.
Repo-wide rules: see the root `CLAUDE.md`.

## Layering

- `Sereno` links `FlowUI` and `HomeKitAdapter` (`DeviceKit` package); it is the only place that imports
  `HomeKitAdapter` (ADR 0016, `scripts/check-imports.sh` rule iv). `FlowServices` arrives transitively.
- `macOSBridge` has no package dependencies, is built as a macOS (non-Catalyst) bundle with
  `SUPPORTS_MACCATALYST: false`, and is embedded in `Contents/PlugIns`. The app never links it: it `dlopen`s it
  at launch and talks through `@objc` protocols (ADR 0001, ADR 0028).
- No process creation here either (ADR 0018 as amended by ADR 0042 §3, `scripts/check-imports.sh` rule v): no
  `Process`, `NSTask`, `posix_spawn`, `fork`, `exec*`, `system(`, `popen(`, AppleScript or Automator tasks. The one
  exception is `NSUserUnixTask`, only in `macOSBridge/ScriptsFolder.swift`, which is also the only file that looks
  up the Application Scripts folder and uses no write API (rule vii).

## Map

| Path | Responsibility | Key types |
|---|---|---|
| `Sereno/SerenoApp.swift` | Entry point, bridge loading | `SerenoApp`, `AppDelegate`, `LaunchDiagnostics` |
| `Sereno/RuntimeHost.swift` | Builds and starts `AppRuntime`; launch flags | `RuntimeHost`, `RuntimeLaunch` |
| `Sereno/HostServices.swift` | Login item, menu-bar mode, Dock, Touch ID setting (`ui.confirmSensitiveActions`), bridge delegate | `SerenoHostServices` |
| `Sereno/SensitiveActionConfirmer.swift` | The Touch ID / password dialog (ADR 0038 §4): a fresh `LAContext` per prompt, every error `false`, refusals logged as a count. Also behind `authenticateOwner(reason:)` (ADR 0042 §7), which always prompts, whatever the setting | `SensitiveActionConfirmer` |
| `Sereno/BridgeCommandHost.swift` | Run Command's `CommandHost` (ADR 0042 §3, §6) over the bridge v6 members: owns the two pipes per run, reads them while the script runs with the stdout / stderr caps, the timeout and the abandoned-run set | `BridgeCommandHost`, `ScriptsBridgeClient`, `PipeReader`, `OutputCollector`, `OneShot` |
| `Sereno/MenuBar.swift` | `UIMenuBuilder` from FlowUI's `MenuModel` | `MenuBar` |
| `Sereno/ContentView.swift` | Picks shell, probe, diagnostics or perf harness | `ContentView` |
| `Sereno/HomeKitProbeView.swift`, `Sereno/RuntimeFactsView.swift` | `--homekit-probe` console; the Runtime block under the diagnostics strip | `HomeKitProbeView`, `RuntimeFactsView` |
| `Shared/MacBridgeProtocol.swift` | Contract between the two targets | `MacBridgeProtocol`, `MacBridgeDelegate` |
| `macOSBridge/` | AppKit work for the host | `MacBridge`, `StatusItemController`, `PowerObserver`, `SleepSettingsReader`, `CursorController` (resize cursors, D-28), `MouseButtonObserver` (D-101 back / forward buttons), `WindowFrameController` (D-126 window frame and full screen), `ScriptsFolder` (ADR 0042 user scripts folder, v6) |
| `project.yml`, `Config/*.xcconfig` | Targets, settings, per-contributor values | `Local.xcconfig.example` |

## Invariants

- Only the bridge touches AppKit and IOKit (`NSStatusItem`, activation policy, `IOPMAssertion`, `NSCursor`, the
  sleep-timer read). `SMAppService`
  works from Catalyst and stays in `SerenoHostServices`; so does `LocalAuthentication` (ADR 0038), whose only
  import is `Sereno/SensitiveActionConfirmer.swift` (`scripts/check-imports.sh` rule vi). No bridge member.
- The Touch ID gate is a UI gate: the runtime and the Keychain items never see it (ADR 0038 §1, §5). The prompt's
  reason names a Flow, a device or a credential, so it is never logged; a refusal logs only the launch's count.
- The status item's "Run Flow" calls `runtime.runEnabledFlow(flowID:)`, so a Flow turned off since the menu was
  built is refused (logged as a count, never an id); `runFlow(flowID:)` is for the in-app Run button only.
- Everything crossing the bridge is Foundation types (`String`, `Bool`, `[String: Any]`, `[[String: String]]`),
  main-actor only.
- `@objc(MacBridgeProtocol)` and `@objc(MacBridgeDelegate)` carry explicit names. Both targets compile the file,
  and without a pinned name each would register a differently mangled protocol; the conformance check in
  `AppDelegate.loadBridge` would then fail and the bridge would silently not load.
- Versioning is by optionality: `init`, `install`, `bridgeVersion` are required; every later member is
  `@objc optional` and called as `bridge.member?(...)`, so an older bundle loads and a missing bundle degrades to
  no menu-bar mode (ADR 0028 §3). Never make an existing member required.
- Signing: `DEVELOPMENT_TEAM` and `APP_BUNDLE_ID_PREFIX` live in the gitignored `App/Local.xcconfig`, written by
  `scripts/bootstrap.sh` (`Local.xcconfig.example` documents the keys). Never commit a Team ID or edit
  `Config/*.xcconfig` for personal values. The bridge gets no identity of its own; it is re-signed with the app's when
  embedded.
- HomeKit needs the `com.apple.developer.homekit` entitlement (`Sereno.entitlements`) and the HomeKit capability
  ticked on the App ID in the developer portal; a paid team is required. `Sereno.NoHomeKit.entitlements` serves
  `build-app.sh --without-homekit` only. The app is not sandboxed yet (ADR 0018).
- A signed Release build still gets `get-task-allow` from Xcode (the provisioning profile; turning off base-entitlement
  injection does not help). `build-app.sh` re-signs it with the built entitlements minus `get-task-allow`; do not
  move that into the xcconfig. `--debuggable` keeps it.
- TCC rule: launch the signed app only through LaunchServices, never by exec'ing the binary, or macOS attributes the
  HomeKit request to the terminal: `open -n App/DerivedData/Build/Products/Debug-maccatalyst/Sereno.app
  --stderr /tmp/<task>.log --args --runtime-console`. Quit only the PID you started.
- `App/Sereno.xcodeproj` is generated and gitignored. After adding or removing any file under `App/`, run
  `xcodegen generate --spec App/project.yml`; `build-app.sh` regenerates only when `project.yml` is newer.
- Run Command (ADR 0042). Bridge v6 = `applicationScriptsDirectory()`, `scriptsListing()`, `readUserScript(_:)`,
  `runUserScript(_:expectedSHA256:arguments:standardOutput:standardError:completion:)`, `revealScript(_:)`,
  `openScriptsFolder()`, all in `macOSBridge/ScriptsFolder.swift` (an extension of `MacBridge` forwarding to the
  `ScriptsFolder` class). The folder comes from `FileManager.url(for: .applicationScriptsDirectory, …, create:
  false)` and is never created. Listing is `lstat` per entry, then for a regular file `open(O_RDONLY | O_NOFOLLOW |
  O_NONBLOCK)` + `fstat` + read (≤ 256 KiB) + SHA-256 of that descriptor. A run is refused synchronously with a
  `RunCommandErrorCode` raw value (`command_invalid` bad slug, `command_unknown` missing / not regular / a link,
  `command_not_executable`, `command_changed` hash mismatch) after re-reading and hashing the file; otherwise the
  bridge keeps the pre-run identity (device, inode, size, mtime, ctime, hash), starts `NSUserUnixTask` with stdin
  `nil` (/dev/null) and the host's write ends, and calls `completion` once on the main actor with `errorDomain`,
  `errorCode`, `errorReason`, `exitCode` (parsed from "exited with status N") and `identityChanged` (re-read after
  exit). The bridge never logs arguments, output, file contents or error text; slugs are `.private`.
- `BridgeCommandHost` (an actor) reaches the bridge through the main-actor `ScriptsBridgeClient`; a bundle missing
  any v6 member is `command_unavailable`. Per run: two `Pipe`s, write ends passed to the bridge and closed here once
  it returns, read ends duplicated into `PipeReader`s (a `DispatchSourceRead` per pipe; its cancel handler is the
  only `close`) that read while the script runs: stdout into `CappedOutputBuffer` (closed at 1 MiB + 1), stderr
  into `OutputTailBuffer`. On timeout both read ends close, the result is `.timedOut`, and the run stays in the
  abandoned set until the bridge's completion fires (`exited(runID:)` waits for it). After a normal exit the readers
  get at most 2 s to drain. The script cannot be killed.
- `RuntimeHost` passes `commandApprovals: { $0 }` (FlowStore's `AppDatabase: CommandApprovalStore`) beside
  `commandHost:`; without it the runtime's fail-closed default approves and runs nothing.
- `scriptsFolderExists()` is checked on the App side with `FileManager.fileExists` on the bridge's URL (the protocol
  doc mentions a `folderExists` key that does not exist).

## How to extend

**Add a bridge member.** In `Shared/MacBridgeProtocol.swift` add an `@objc optional` member with a doc comment and a
`// MARK:` for the new version; implement it in `macOSBridge/MacBridge.swift` (or a controller beside it); call it
from `SerenoHostServices` as `bridge?.member?(...)`. Events back to the host go through `MacBridgeDelegate` (weak in
the bundle, implemented by `SerenoHostServices`). Add a dated version note to ADR 0028 §3, as 7c.1 did for
`setCursor`. `bridgeVersion` is only a build string (`MARKETING_VERSION (CURRENT_PROJECT_VERSION)`), not an API
level: feature-test with `bridge?.member?(...)` or `supports(#selector(...))` in `SerenoHostServices`.

**Add a host service.** Add the member to `HostServices` and `HostStatus` in FlowUI (`NoHostServices` gets a no-op),
implement it in `Sereno/HostServices.swift`, persist preferences in `UserDefaults` under `ui.*` and apply them at
launch before any window. Surface it in a Settings pane in FlowUI, not here.

**Add a launch flag.** Parse it in `RuntimeLaunch.parse` (runtime modes) or `ContentView` (which view to show), and
document it in the file header and here.

## Testing / running

```sh
scripts/bootstrap.sh                     # one-time: toolchain, App/Local.xcconfig, project
scripts/build-app.sh --no-sign           # CI build: compiles and links, cannot launch
scripts/build-app.sh --without-homekit   # free Personal Team: runs, HomeKit calls fail typed
scripts/build-app.sh --open              # paid team: build and launch through LaunchServices
scripts/check-imports.sh && swiftlint --strict && swiftformat . --config .swiftformat
```

The app has no test target; logic is tested in the packages. Logs are `os.Logger` under `sereno.app` (App) and
`sereno.macosbridge` (bundle); read them with Console.app or the `--stderr` file. Launch flags: `--runtime-console`,
`--run-fixture <path>`, `--map-device <ref>=<id>`, `--enable-fixture`, `--diagnostics`, `--token-gallery`,
`--homekit-probe` (`scripts/homekit-probe.sh`), `--perf-canvas` (`scripts/perf-canvas.sh`). The probe and perf modes
keep the runtime off. The three fixture flags exist in Debug builds only (`#if DEBUG` in `RuntimeLaunch.parse`):
any process running as the user can launch the app with arguments, and a fixture runs under the app's HomeKit
grant. Even in Debug the fixture is saved disabled unless `--enable-fixture` is also passed (security review
2026-11-15).

## Gotchas

- Catalyst pins `NSApp.appearance` to the window style, so the status item sets its own appearance in
  `StatusItemController`; a template image would otherwise follow the app theme, not the menu bar.
- Quit uses `exit(0)` after `await runtimeHost.stop()`: UIKit has no public terminate and
  `applicationWillTerminate` cannot await.
- `.accessory` policy can hide the UIKit window; `setShowInDock(false)` re-activates the scene. Show in Dock needs
  menu-bar mode on (D-40), or there is no way back.
- The login item points at the current `App/DerivedData` build and moves on rebuild; `requiresApproval` links to
  System Settings.
- UIKit resets `NSCursor` on pointer move, so the resize handle re-sends `setCursor` on every hover move.
- `sleepSettings()` (7d.7, D-61) resolves `IOPMCopyActivePMPreferences` with `dlsym`: it is exported by IOKit but
  not declared in the public SDK headers. Any failure is `nil`, and the banner falls back to the 7c wording. The
  bridge re-reads on power-source change, wake and app activation and calls `bridgeSleepSettingsChanged()`.
- The window frame (D-126) is AppKit's frame autosave (`NSWindow Frame ui.window.main` in the app's defaults),
  applied by the bridge's `restoreWindowFrame` once the shell's `NSWindow` is on screen, so the window can show at
  the default size for a moment before it moves. Full screen is the host's `ui.window.fullScreen`, written when the
  bridge reports a change. Only one window holds the name; others open at the default size. To test a first launch,
  `defaults delete <bundle id> "NSWindow Frame ui.window.main"` on a build you launched yourself, never on the
  owner's.
- Notification Center caches app icons: after the icon changes, `killall NotificationCenter` (PLAN 7c.3).
- Edit › Paste stays disabled on the Flows list: `AppDelegate` (`Sereno/SerenoApp.swift`) does not yet forward the
  responder `paste:` action to `AppModel.pasteFlow()`; ⌘V works through FlowUI's hidden key command (D-122). Open
  follow-up in PLAN slice 8 wave 2.
- Free Personal Teams are refused the HomeKit entitlement; if the App ID was first made `--without-homekit`, tick
  HomeKit on it in the portal (README troubleshooting).

## Read next

ADR 0001 (Catalyst, bridge), 0016, 0018, 0021 (XcodeGen, floors), 0028 (host services); README "Build & run" and
"Why you must build from source"; CONTRIBUTING; PLAN slice 7 and 7c.
