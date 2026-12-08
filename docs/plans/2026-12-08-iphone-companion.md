# iPhone companion: wave plan (ADR 0045)

- Date: 2026-12-08
- Status: Proposed. No wave starts before Jorge accepts ADR 0045, answers its open questions and approves its PRD
  sentences ("Owner approvals needed").
- ADR: `docs/adr/0045-iphone-companion-and-icloud.md`. The why, the allowlist and the threat model live there; this
  file says what is built, in which order, on which branch.

Status: ☐ todo · ◐ in progress · ☑ done · ⊘ cut · ⏸ waiting on Jorge

Each wave is one or more `p1/<task>` branches with an exclusive file list, merged `--no-ff` after review, CI green
before push (PLAN "Working rules"). Agents do not launch the app; hardware spikes are Jorge's or are run with him.

## Wave 0 — owner gate and spikes (real iPhone, real HomeView)

- [ ] ⏸ Jorge accepts ADR 0045 (or amends it) and answers its open questions 1 to 7.
- [ ] ⏸ Jorge approves the 11 sentences in ADR 0045 "Owner approvals needed"; apply them in one `docs:` commit.
- [ ] S1 HomeView shows a development-signed small widget; measured refresh cadence; minimum iOS.
- [ ] S2 Widgets on HomeView and StandBy with the phone locked, asleep, away; `.privacySensitive()`;
      `disfavoredLocations`.
- [ ] S3 CloudKit silent push delivery over 48 h (background, suspended, force-quit); `BGAppRefreshTask` frequency.
- [ ] S4 `encryptedValues` size limit for one `Data` field; behaviour without iCloud Keychain and after an
      end-to-end data reset.
- [ ] S5 A widget timeline provider fetching zone changes within its time limit.
- [ ] S6 Catalyst app and iPhone app, both development-signed, sharing one container in the Development environment.
- [ ] S7 Deleting Sereno's iCloud data from iOS Settings.
- [ ] Record the results in `docs/research/2026-12-xx-homeview-and-cloudkit.md`; amend ADR 0045 where a spike
      contradicts it.

Exit: spikes S1, S4 and S6 pass, or the ADR is revised.

## Wave 1 — pure dashboard pieces and FlowUICore (refactor, no user-visible change)

Branch `p1/companion-flowuicore`.

- [ ] Move the pure pieces to `Packages/FlowEngine/Sources/FlowEngine/Dashboard/`: time-range parameters,
      `TimeBucket`, the bucket-ladder decision, the panel parameter names, a pure `PanelRows` value; FlowStore's
      `QueryResult` converts to `PanelRows`.
- [ ] New `Packages/FlowUICore` (depends on FlowEngine, FlowFormat, DocsKit): `DesignTokens`, `PanelData`,
      `ChartBucketer`, `HoverIndex`, the stat, line, bar and table panel views, a sparkline view, the Docs page
      renderer. FlowUI depends on it.
- [ ] `scripts/check-imports.sh`: FlowUICore never imports FlowStore, FlowServices, DeviceKit, HomeKitAdapter or GRDB;
      the Charts rule names FlowUICore's panel folder.
- [ ] Every existing dashboard test passes unchanged; `DashboardInvalidationTests` bounds and dash-perf numbers hold.
- [ ] CI script and `.github/workflows/ci.yml` run `swift test` in the new package.
- [ ] Dated notes in ADR 0016 (imports) and ADR 0031 (Charts rule); `docs/CLAUDE.md` agent guide list if the package
      gets a `CLAUDE.md` (it should).

## Wave 2 — the `sereno.companion` document

Branch `p1/companion-document`.

- [ ] `Packages/FlowFormat/Sources/FlowFormat/CompanionDocument.swift`: `format`, `format_version: 1`, kinds
      `manifest`, `panel`, `runs`; the signed envelope `{ document, sequence, signature }`.
- [ ] `CompanionValidator`: the ADR 0045 §3 allowlist (unknown keys rejected), caps (1,000 rows, 512 KB, 50 runs,
      300-character messages).
- [ ] Tests: round trip, every rejected key, caps, a fixture per kind under `Fixtures/`.
- [ ] Redaction tests: every fixture and sample dashboard published through the redactor; credential names masked.

## Wave 3 — the Mac publisher

Branches `p1/companion-cloudsync`, then `p1/companion-publisher`, then `p1/companion-pane`.

- [ ] F1: `D-NN` row and DESIGN section for Settings › iPhone, accepted before the pane is built.
- [ ] `Packages/CloudSync`: products `CloudSyncPublisher` (zone create, save, delete, zone delete; no fetch) and
      `CloudSyncReader` (zone changes, decode, verify, own subscription; no save or delete); shared schema constants.
- [ ] `check-imports.sh`: only CloudSync imports CloudKit; CloudSync never imports GRDB, HomeKit, SwiftUI, UIKit or
      FlowStore.
- [ ] `FlowServices`: `CompanionPublisher` actor, `CompanionSink` and `CompanionSigner` protocols, the tick (default
      15 min), change hashes, `retryAfter` handling, delete retries, account-change pause; in-memory sink tests.
- [ ] Signing key: Ed25519 in the Keychain, non-synchronising; fingerprint for the pane.
- [ ] `FlowStore` settings keys: enabled, install id, cadence, per-dashboard switches, runs switch, record-name map.
- [ ] App composition root wires `CloudSyncPublisher` as the sink; the Mac app gains the iCloud entitlement and the
      container (`App/project.yml`, `App/Sereno/Sereno.entitlements`).
- [ ] Settings › iPhone pane (FlowUI `Settings/`), Touch ID on turn-on (ADR 0038), "Removing from iCloud…" state,
      "Reset iPhone pairing".
- [ ] Diagnostics line (on/off, count, last publish time, last error code).
- [ ] Logging review: no name, home name or error text above `.private`.

## Wave 4 — the iPhone app

Branch `p1/companion-phone-app`.

- [ ] F2: `D-NN` rows for the phone screens, accepted first.
- [ ] `App/project.yml`: target `SerenoPhone` (iOS), bundle id `$(APP_BUNDLE_ID_PREFIX).sereno.companion`, App Group,
      iCloud container, `aps-environment`; links FlowEngine, FlowFormat, DocsKit, FlowUICore, CloudSyncReader only.
- [ ] Sources under `App/SerenoPhone/`: sources list (one per Mac zone), dashboards, Flow health, recent runs, Docs,
      key fingerprint and pin, data age and "Mac last seen", optional Face ID (per the owner's answer).
- [ ] Sync: `CKDatabaseSubscription`, fetch on launch, foreground, push and `BGAppRefreshTask`; App Group cache with
      `completeUntilFirstUserAuthentication`; cache cleared when the zone disappears.
- [ ] `check-imports.sh` rule for `App/SerenoPhone` and a CI check of the built binary for GRDB and HomeKit symbols.
- [ ] `scripts/build-app.sh` (or a sibling script) builds the phone target unsigned in CI.

## Wave 5 — widgets

Branch `p1/companion-widgets`.

- [ ] Target `SerenoWidgets` (widget extension), bundle id `$(APP_BUNDLE_ID_PREFIX).sereno.companion.widgets`, App
      Group, iCloud container.
- [ ] Panel widget (small): configuration lists published stat and line panels; stat value or sparkline; age line.
- [ ] Flow health widget (small): enabled count, failures in 24 h, latest failure's Flow name and age.
- [ ] Timeline: cache first, a 5 s zone fetch, next reload `.after` 15 min; `.privacySensitive()` on values;
      `disfavoredLocations` per the spike S2 answer.

## Wave 6 — close

- [ ] Independent security review of waves 3 to 5 against ADR 0045 §8 (Opus agent, no access to this plan's
      reasoning).
- [ ] F3: `docs/guides/iphone-companion.md` (what crosses, what Apple sees, HomeView shows widgets to the room);
      `swift test` in `Packages/DocsKit`.
- [ ] README (the approved Security sentence), CHANGELOG, PLAN "Start here".
- [ ] ⏸ Jorge's hands-on pass on his iPhone and HomeView: turn on, publish one dashboard, see it on the phone and in a
      widget, turn off and see it disappear.
- [ ] ADR 0045 status to Accepted with the date of the owner's go.
