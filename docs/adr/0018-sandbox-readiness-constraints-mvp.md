# 0018. Sandbox-readiness constraints adopted in MVP

- Status: Accepted
- Date: 2026-09-28
- Deciders: Jorge (author); orchestrator (Claude Fable 5.1)
- PRD: §3 C2, §5.4, §9.4, §15

## Context

§5.4 says MVP doesn't require the sandbox but should be written so a later App Store build is feasible, not a
rewrite; §15 defers the Mac App Store to Phase 3 and says sandbox constraints are "tracked from day one." §3 C2 is
why: the HomeKit entitlement isn't permitted in notarized Developer-ID builds, so MVP ships dev-signed (ADR 0011)
and Phase 3's only path to public non-developer distribution is the sandboxed Mac App Store. §9.4 places the
database inside the app container.

## Decision

MVP does not carry the `com.apple.security.app-sandbox` entitlement, but every subsystem is written as if it did,
so Phase 3 is an entitlement change, not a rewrite: (1) file writes only inside the app container
(`~/Library/Application Support/Sereno/`, resolved through one `AppPaths` helper using
`FileManager.url(for: .applicationSupportDirectory…)`), plus user-chosen locations via the system open/save panels,
persisted as security-scoped bookmarks (exports, "Export everything", diagnostics); (2) no shelling out —
`Process`/`NSTask` are forbidden and CI greps for them; (3) network only through `URLSession` (HTTP Request action)
and `Network.framework` (`NWListener` for the Webhook trigger, ADR 0020) — no raw sockets, no third-party HTTP
stacks; (4) local listeners bind loopback by default on fixed ports (8642 webhook, 8643 reserved for MCP; ADR 0020), LAN binding is an explicit opt-in with a warning; (5)
secrets live in the data-protection keychain (ADR 0019), which survives the move into a sandbox container; (6)
`macOSBridge` ships inside the app bundle, signed with the same team, which is sandbox-compatible; (7)
launch-at-login uses `SMAppService`; (8) HomeKit adds no extra sandbox requirement.

## Consequences

### Positive
- Phase 3's Mac App Store move becomes a signing/entitlement change against code that already behaves as
  sandboxed.

### Negative / risks
- Every file path must go through `AppPaths`; diagnostics and export must use the save panel rather than writing
  directly to a fixed location like `~/Desktop`.

## Note 2026-11-15: Hardened Runtime and entitlements

Hardened Runtime is on for the app and the `macOSBridge` bundle (`ENABLE_HARDENED_RUNTIME` in `App/project.yml`;
`scripts/build-app.sh` fails if either lacks the `runtime` flag or if `codesign --verify --deep --strict` fails).
No `com.apple.security.cs.*` exception is used: the bridge is `dlopen`ed and signed with the app's Team ID, so
library validation passes. Entitlements: `com.apple.developer.homekit` (HomeKit) and
`com.apple.security.personal-information.location` (the one-time "Use my location" for sunrise and sunset schedules;
Hardened Runtime denies CoreLocation without it, sandbox or not). `com.apple.security.network.server` is not needed
outside the sandbox and the webhook binds loopback (ADR 0020); it becomes necessary, with `network.client`, the day
the sandbox is turned on. Notifications need no entitlement. Debug builds also carry `get-task-allow`, added by Xcode.

2026-11-15 note: Xcode's automatic development signing adds `get-task-allow` to Release too (from the provisioning profile; `CODE_SIGN_INJECT_BASE_ENTITLEMENTS = NO` does not stop it), so `scripts/build-app.sh` re-signs a non-`--debuggable` build with the built entitlements minus `get-task-allow` and still fails if it is present.

## Alternatives considered

- **Sandbox from day one** — rejected: complicates the HomeKit/AppKit-bridge debugging loop for no MVP benefit,
  and MVP's only user is the author (ADR 0011).
- **Ignore the sandbox until Phase 3** — explicitly ruled out by §5.4.

## Related

- 0001, 0011 (Catalyst/HomeKit signing constraints that put the sandbox on a Phase 3 timeline)
- 0019 (Keychain secrets, sandbox-compatible by construction)
- 0020 (the `NWListener` webhook this policy constrains)
