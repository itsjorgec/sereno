# FlowServices

The runtime half of Sereno that talks to the system: the HTTP Request, Notify and Webhook executors, the secret
store, diagnostics, and `AppRuntime`, the actor that assembles engine, store and device hub into one running system.
Since ADR 0042 it also runs the Run Command action (thirteen action types: three triggers and ten actions), but never
starts a process: the App's `CommandHost` does, through the AppKit bridge. It owns no UI and never imports HomeKit,
so `swift test` runs all of it on a plain macOS runner. The App injects the HomeKit backend; FlowUI
observes `AppRuntime` through `RuntimeObserver`. See the root `CLAUDE.md` for the repo map.

## Layering

- Depends on `FlowEngine`, `FlowStore`, `DeviceKit` (the protocols, not `HomeKitAdapter`), `FlowFormat` and
  `DocsKit` (only for MCP's `list_docs` / `read_doc`, ADR 0043 §8) (`Package.swift`). May import `Foundation`,
  `Network`, `UserNotifications`, `Security`, `CryptoKit` (SHA-256, `HMAC<SHA256>`, `Curve25519.Signing`; ADR 0035
  §7, ADR 0040 §4(c)), `os`/`OSLog`, `DocsKit`.
- Forbidden: `SwiftUI`/`UIKit`/`AppKit`, `HomeKit`, `HomeKitAdapter`, `GRDB` (go through `FlowStore`), and
  `Process(`/`NSTask`. `scripts/check-imports.sh` fails CI on each. Rationale: ADR 0016 (graph), ADR 0026 §1.
- Every system framework sits behind a protocol with an in-memory twin, so tests need no network, keychain or
  notification center: `SecretStore`, `NotificationChannel`, `HTTPTransport`.

## Map

| Folder (`Sources/FlowServices/`) | Responsibility | Key types |
|---|---|---|
| `Runtime/` | Launch, triggers, UI commands | `AppRuntime`, `RuntimeStatus`, `RuntimeObserver`, `RuntimeEventBus` |
| `HTTP/` | HTTP Request action | `HTTPRequestExecutor`, `HTTPTransport`, `URLSessionTransport` |
| `Webhook/` | HTTP/1.1 listener over `NWListener` | `WebhookServer`, `WebhookServerConfiguration` |
| `Notify/` | Notify action | `NotifyExecutor`, `NotificationChannel`, `MacNotificationChannel` |
| `Secrets/` | Credential values | `SecretStore`, `KeychainSecretStore`, `InMemorySecretStore` |
| `Diagnostics/` | `sereno.diagnostics` v1 | `DiagnosticsReport`, `RuntimeStatusReport`, `LogCollector` |
| `DeviceLog/` | Device event log and `devices_cache` writer (ADR 0030); `DeviceLogLastChange.swift` is what the UI reads back: recording state, exclusions, last change per capability; `DeviceLogCatchUp.swift` writes one log-only `state` row per device and run, compared only against first values read in this run, when it differs from the newest logged one (ADR 0030 notes) | `DeviceEventRecorder`, `DeviceLogSink`, `DeviceLogRecording`, `DeviceLastChanges` |
| `Approvals/` | ADR 0040: the Approval action and its answers. `ApprovalExecutor` (renders, caps, posts, returns `.suspended`; `ApprovalPreviewExecutor` is Test, which sends nothing), `ApprovalCoordinator` (+`Lifecycle`: one actor; asks, accepts each answer once by token hash, arms a timer per pending row on the injected clock, `reconcile(repost:)` at launch / wake, cancel paths, counts), `ApprovalChannel` protocol (`post` → `message_ref`, `update`, `replyEphemerally`) with `RecordingApprovalChannel`, `Channels/MacApprovalChannel` (`sereno.approval` category, `MacApprovalNotification` pure helpers), `ApprovalInboundHandler` (per-kind route of the listener), `ApprovalServer` (`127.0.0.1:8645`, four paths), `SlackSignature` / `DiscordSignature`, `ReachabilityCheck`, `ApprovalWording` (D-148 strings), `ApprovalChannelRegistry` (where Slack / Discord / Teams register) | `ApprovalCoordinator`, `ApprovalServer`, `ApprovalChannel`, `ApprovalInboundHandler` |
| `Commands/` | ADR 0042 Run Command. `CommandHost` (the seam to the App's `BridgeCommandHost`; `UnavailableCommandHost`), `CommandCatalog` (one actor per `AppRuntime`, built in `init` so busy / abandoned state outlives stop/start: scans through the host, joins approvals, MAC check, `invoke(slug:values:stepTimeoutSeconds:)` = status → argv → busy → slot (4 app-wide, a fifth waits within its timeout) → `host.run` → event or `RunCommandFailure`; a timed-out run is abandoned until `host.exited(runID:)`; changed-during-run revokes; one log line per run), `CommandApprovals` (HMAC-SHA256 over `CommandApprovalRecord.macMessage` with a 256-bit key from `CommandApprovalKeyStore`: `KeychainCommandApprovalKeyStore` service `<bundle id>.commands`, account `sereno.commands.approval-key`; `InMemoryCommandApprovalKeyStore`), `UnavailableCommandApprovalStore` (the fail-closed default), `RunCommandExecutor` (credential check, renders params, runs `invoke` detached so the runner's timeout returns at once), `CommandsService` (Settings / inspector surface, implemented in `Runtime/AppRuntime+Commands.swift`) | `CommandCatalog`, `RunCommandExecutor`, `CommandApprovals`, `CommandHost` |
| `MCP/` | The Sereno MCP server (ADR 0039): Streamable HTTP on `127.0.0.1:8643`, `POST /mcp`, JSON in and out, no SSE or session. Nineteen tools: `list_devices`, `list_flows`, `get_flow`, `validate_flow`, `create_or_update_flow`, `list_runs`, `get_run`, `query_table`, `runtime_status`, `list_credentials`, `list_commands` (ADR 0042 §10, `MCPTools+Commands.swift`: read-only names, titles, params and status; never content, hash, path or output), `list_docs` and `read_doc` (ADR 0043 §8, `MCPTools+Docs.swift`: the bundled Docs pages through DocsKit; `MCPDocs` reads `AppRuntimeConfiguration.docs`, by default the bundle's `Resources/guides` and `Resources/examples`, lazily and once per runtime, a missing folder answering `isError`; search caps 20 results and 200-character queries, an anchor cuts the source Markdown at that heading (`DocsSectionCut`), 256 KB cap with `truncated`, an unknown id or anchor names up to five close ones in `suggestions`, hidden pages are readable by id but never listed or suggested; nothing redacted: pages carry no user data), `list_dashboards`, `get_dashboard`, `validate_dashboard` and `create_or_update_dashboard` (ADR 0044 §1 to §4, `MCPTools+Dashboards.swift`: `list` is the home's plus All-homes dashboards with `replaceable`; `get` is the File › Export… document through `SecretRedactor`; `MCPDashboardCheck` is `DashboardValidator` (panel paths `dashboard.panels[i]`), at most 100 panels (`too_many_panels`), then a dry run of each panel's SQL through `UserTables.query(sql:parameters:limit:deadline:)` (1 row, 2 s, last 24 h, the target home; a timeout is a warning); a save creates with a fresh id or replaces only an assistant draft through `AppRuntime.saveDashboardFromAssistant` → `DashboardRepository.saveFromAssistant`, one transaction), `list_capability_aliases` and `create_or_update_capability_alias` (ADR 0044 §5, §6, `MCPTools+CapabilityAliases.swift`: entries in the `sereno.capability_aliases` shape plus stored `writable`, `device_count`, `used_by_enabled_flows`, and `unnamed` customs; one alias per save, checked by `CapabilityAliasesValidator`, stored Writable off through `saveCapabilityAlias(_:)`; a change to an alias an enabled Flow uses (`MCPAliasUsage`: `custom(<UUID>)` anywhere in a config, any case, or the treated slug on a device that has it only through the alias, `"any"` included) or to a Writable alias is `isError`). Protocol and tools are pure functions over `Sendable` values; `AppRuntime+MCP.swift` starts it when `mcp.enabled`. ADR 0041 §8: `list_devices`, `list_flows`, `get_flow`, `validate_flow`, `create_or_update_flow` and `list_runs` take an optional `home` (an id, or a name matching one home; default the app's selected home), resolved by `MCPTools+Homes.swift` (`MCPHomeScope`); results carry `home: { id, name }`; `runtime_status` lists `homes`; `list_runs` filters by `home_id` in the query (`RunViewsRepository.runs(home:)`) | `MCPServer`, `MCPProtocol`, `MCPTools`, `MCPTokenStore`, `KeychainMCPTokenStore` |

Test doubles live in the same folders: `ScriptedTransport`, `RecordingNotificationChannel`; `FakeCommandHost` lives
in `Tests/FlowServicesTests/Commands/` with `CommandHarness` (a catalog over in-memory approvals and key).
`CredentialResolver` and `SymbolicFlowExport` sit in `Secrets/` and `Diagnostics/`. `AppRuntime` is split by extension: `+Triggers`, `+UI`,
`+UIData`, `+Export`, `+Import`, `+Dashboards` (list, load, save, delete, the Home dashboard,
`dashboardRefreshSignals()`; MCP's `saveDashboardFromAssistant(_:replacing:)` and `isAssistantDraft(dashboard:)`,
`DashboardSummary.isAssistantDraft`), `+CapabilityAliases` (ADR 0037 §7: `capabilityAliases()` lists each stored alias with
the hub's devices carrying its characteristic and their last values, `saveCapabilityAlias(_:)`,
`removeCapabilityAlias(characteristic:)`, `importCapabilityAliases(_:keepingMine:)`, `capabilityAliasesDocument(
characteristics:)`; `restoreCapabilityAliases(from:)` is in `+Import`; every change installs the whole table in the
hub and posts `RuntimeEvent.capabilityAliasesChanged`; `start()` loads it before devices are handed out; the record /
DeviceKit / document conversions and the list display order live only in `CapabilityAliasMapping.swift`),
`+Homes` (ADR 0041: the `homes` cache kept from `hub.homes` / `homeChanges()`, removed homes marked, never their
Flows disabled; the §10 assignment pass, a pure `HomeAssignment.plan` in `HomeAssignment.swift`, run after connect,
after `reloadFlows()` and when a Flow without a home is applied while homes are known, never before both
`flowsLoaded` and `devicesConnected` (HomeKit announces its homes before the hub has the devices); its notice
`homeAssignmentNotice()` / `dismissHomeAssignmentNotice()` in the `homes.assignment_notice` setting; `selectedHome()`,
`selectHome(_:)`, `setHomeLocation(_:_:)`, `refreshHomes()`; `RuntimeStatus.homes`; the Mac notification subtitle),
`+TriggerSamples`, `+DeviceReadSample` (the live sample of a Get state step for Test:
values the hub already holds, never a read; a value never reported is `no_value` in the list form and the declared
shape in the single form). The device-log accessors for the UI are in `+UIData`: `deviceLogRecording()`,
`isDeviceLogEnabled()`, `isCapabilityExcluded(_:)`, `setCapabilityExcluded(_:excluded:)` (global: one setting for
every device; throws `notRunning` while stopped), `lastChanges(for:)` for one device or a batch (`nil` while the log
is off or the runtime is stopped; excluded capabilities are not in the result) and `lastKnownDeviceName(_:)` (from
`devices_cache`, `nil` when unknown).

## Invariants

- `AppRuntime`, `WebhookServer`, `ObservedRunStore` and the secret stores are actors (ADR 0017). Values that cross
  them are `Sendable` structs and enums. No `@unchecked Sendable` or `nonisolated(unsafe)` (none exist today).
  `RuntimeEventBus` and `RuntimeObserver` are the deliberate exceptions: a `Mutex` bus and a `@MainActor` poller.
- Secret values exist in memory in exactly three places: `HTTPRequestExecutor` at send time
  (`HTTPRequestResolution.swift`), the Webhook secret check, and Copy / Rotate of a generated webhook secret
  (`Runtime/AppRuntime+WebhookSecretCopy.swift`, ADR 0047: returned as `WebhookSecretValue`, which prints `•••`, for
  the UI's clipboard write only; the UI asks Touch ID first; never over MCP; log lines are fixed words). Never put
  one in an event, run row, log line, error message or export. Logs carry method, path and status only; `touchLastUsed` takes the name, not the value.
- `$credential:` placeholders resolve only in HTTP header values, query values and string bodies; anywhere
  else (including Notify) is `credential_misuse` (ADR 0023 §2, ADR 0026 §2, §4). Only the run's own nonce
  placeholders resolve (`CredentialResolver.resolve(_:trusted:using:)` over `CredentialPlaceholder.trusted(in:)`);
  other `$credential:` text is sent as typed. A literal `$credential:<name>` in an HTTP config value is bound to the
  run's placeholder before rendering (`HTTPRequestExecutor.bindLiteralCredentials`). The deprecated
  `resolve(_:using:)` resolves anything and stays only for `SeamTests`; never call it.
- `URLSessionTransport` follows a redirect only within the original scheme, host and port; any other redirect is
  returned as the 3xx, because CFNetwork forwards custom headers across it (ADR 0026 §2, 2026-11-15 note).
- Webhook binds `127.0.0.1:8642` unless Settings opts into LAN; limits are 1 MB body, 16 KB headers, 100 header
  fields, 10 s read, 30 s wait, and on the LAN 60 requests a minute per remote address (`429`; loopback never
  limited, `WebhookRateLimiter`). The secret is checked before routing reveals anything: unknown path, missing or
  wrong secret and wrong method without the secret are the same `401` bytes after the same secret-store lookup
  (`decoyCredentialName`); `405` only after a good secret. Every error body is an RFC 9457 problem
  (`HTTPResponse.problem`, `application/problem+json`, `{status, title, type: about:blank}` sorted); a `detail`
  only after a good secret (400 JSON, run 500, 504); `429` carries `Retry-After` = seconds until the window admits
  (ADR 0046 §10). Test listener (ADR 0046): `WebhookTestListener` in `RuntimeSystem`, test routes in the server
  (shadowed by a real route of any trigger, removed by `reconcile()` after `apply`/`forget`), a lock-held tap of
  watched paths, captures masked (`WebhookCaptureMasker`) and kept in memory only: never the store, logs,
  diagnostics or MCP (`AppRuntimeWebhookListenTests.nothingPersistsOrLeaks`). Compared in constant time (ADR 0020, ADR 0026 §3 and
  "Hardening (2026-11-15)"). Log lines: method, path, status, `loopback=`. At most 32 connections are served at
  once (`maxConnections`, enforced in `WebhookServer.accept`; one more is closed at once). Never set
  `NWListener.newConnectionLimit`: it is a budget spent per connection and never refilled, so a finite value stops
  the listener for good. Over the LAN rate limit every request is `429`, malformed ones included.
- `runFixture(url:mapping:enable:)` saves a disabled Flow unless `enable` (`--enable-fixture`, Debug builds only).
  The status item runs Flows through `runEnabledFlow(flowID:)`, which refuses a disabled one; the editor's
  `runFlow(flowID:)` runs disabled Flows on purpose (DESIGN §9).
- Redaction happens before a document leaves `AppRuntime`: `diagnosticsReport(app:)` and the backup path both end in
  `SecretRedactor(referenceNames:).redact(...)`. Location is reduced to `"set"`/`"unset"`; run payloads are omitted.
- Files are written by the UI through `.fileExporter`; this package only builds the `Data` (ADR 0029 §4, ADR 0018).
- `DeviceEventRecorder` consumes its own `hub.events()` subscription and writes one `append` per flush (1 s or
  200 rows); it never sits on the trigger path. A failed write is counted in `dropped`, never retried. With
  `device_log.enabled` false it still keeps `devices_cache`. Diagnostics carry `device_log` as numbers only.
  `reloadSettings()` reads through `DeviceLogSettingsSource` (the database in the app, a fake in tests); calls may
  overlap and the newest call's settings win however the reads finish (a failed newest read leaves an older good one).
- Custom capability aliases (ADR 0037): a backup or pasted alias document carries no dates, so a restore stamps every
  row `now` (`replaceCapabilityAliases`); an export that skips unreadable stored rows logs `capability aliases skipped
  on export count=N` (the documents have no field for it). Writable is never read from a document. An alias that enters from a
  pasted `sereno.capability_aliases` file or a backup is stored with Writable off (`CapabilityAliasMapping.alias(from:)` of
  a document entry sets it false); only `saveCapabilityAlias(_:)`, the sheet's save, stores it on. Alias names,
  units and labels never reach a log line or a `RuntimeEvent` (counts and error types only); the diagnostics report
  carries no alias; the v3 backup carries them in `capability_aliases`, and a v1 / v2 backup's restore leaves the
  table alone. `devices_cache` keeps a device's raw capability list: `DeviceCacheRow(_:)` drops the standard
  capabilities a treated alias added (`Device.aliasedCapabilities`), so the cache never depends on the alias table.
- MCP (ADR 0039): loopback only, no LAN option, ever. Request checks run in the ADR's order (Host, any Origin is
  `403`, bearer token in constant time before routing, then method, path, type, version, body). The token is not a
  credential: its own `MCPTokenStore`, never in `KeychainSecretStore`, `credentials` rows, exports, backups,
  diagnostics, logs (not even hashed) or a `RuntimeEvent`. Log lines carry tool name, outcome and milliseconds, never
  an argument or result. Run payloads (`get_run`) and `get_flow` pass through `SecretRedactor` on this surface. The
  server never enables, disables, runs or deletes a Flow, never replaces an enabled one, never writes to a device;
  `create_or_update_flow` saves disabled through `importFlow(_:replacing:)`. `query_table` keeps the Data tab guard.
  `list_docs` / `read_doc` need no running runtime and read only the docs folder; they never write.
  Nothing is deleted over MCP (no Flow, dashboard or alias). A dashboard is replaced only when an assistant created
  it and nobody saved it in the app since (`dashboards.mcp_saved_at`, ADR 0044 §4); every other dashboard save
  clears that column. An alias is never stored Writable from MCP, and an alias an enabled Flow uses, or a Writable
  one, is never changed. No `get_settings` (ADR 0044 §7: location, the tunnel URL and home ids live there).
- Approvals (ADR 0040): the token is 32 random bytes base64url, carried only in the vendor button / Mac
  `userInfo`; the store holds its SHA-256 and the coordinator compares hashes in constant time, checks that the row
  belongs to the verifying channel, then the responder list, then resolves with one `UPDATE … WHERE state =
  'pending'` (two racing answers: one wins). Answers reach `ApprovalCoordinator.answer` only from `ApprovalServer`
  handlers after a vendor signature check and from `AppRuntime.answerApproval(fromNotification:)`; never from a Flow,
  a template, the HTTP Request action, `/hooks/*` or MCP. `stop()` leaves waiting runs waiting; disabling a Flow
  (`apply(flow:)` on an enabled → disabled save) and `deleteFlow(id:)` cancel its waiting runs (`flow_disabled` /
  `flow_deleted`). The listener is loopback only and runs only while an enabled remote channel exists
  (`refreshApprovalListener`). Log lines (`approvals:` category) carry kinds, decisions, paths, statuses and
  milliseconds: never a token, an id, a responder, a nonce or question text. Backups carry `approval_channels`
  (format 4); `pending_approvals` and `approvals.*` settings never leave the Mac.
  At launch and wake a pending Mac question is re-posted, with a fresh token (`ApprovalRepository.replaceTokenHash`),
  only when its notification is no longer delivered (`ApprovalChannel.isShowing`); one still on screen keeps its
  token. Approve / Deny clicked before the runtime started (a click that launched Sereno) is queued in
  `MacAnswerInbox` and applied by `openMacAnswers` before `reconcile(repost:)`, so it is answered with the token it
  carried, once.
- Homes (ADR 0041): every Flow belongs to one home. New, pasted and imported Flows get the selected home (else the
  primary), slugs are unique per home (`flows(in:)` for `uniqued`), Send to Flow resolves through
  `RepositoryFlowProvider.flow(slug:in:)`, Device Event registrations and samples pass the Flow's home (`"any"` is per
  home), solar schedules run on one `Scheduler` per home (`HomeSchedulers`, `HomeLocationProvider`: the home's own
  location, else Settings › General). Webhook paths stay unique across homes: `setEnabled(_:true)` throws
  `webhookPathTaken`, `validationContext(for:)` reports `webhook_path_taken`; a Flow whose slug an older Flow in
  another home owns gets the secret `webhook.<flow>.<action>.<8 hex of SHA-256(home id)>`; the plain name's owning
  home is recorded once in the setting `webhook.secret_owner.<name>` (never exported), so a copy or a later Flow in
  another home never inherits it (`AppRuntime+WebhookSecrets.swift`). Backups are format 5: `homes: [{ ref, name }]`
  and a `home_N` ref per Flow and dashboard, never a HomeKit id; restore maps refs to homes by name (a missing or
  repeated name leaves the Flow for the assignment pass, the dashboard All homes). Home names and ids never
  reach a log line, the diagnostics report (`home_count` only) or a Slack / Discord / Teams message; the Mac
  notification and Mac approval subtitle name the home only when more than one home exists.
- Run Command (ADR 0042): FlowServices never creates a process; only `CommandHost.run` does, in the App. The
  approval store is a factory `AppRuntime(commandApprovals:)` over the opened database (the App passes `{ $0 }`,
  FlowStore's `AppDatabase: CommandApprovalStore`); the default `UnavailableCommandApprovalStore` reads nothing and
  throws on write, so nothing approves or runs without it, and `stop()` detaches it. A record whose MAC fails, or any
  record while the key is unreadable, is "Needs approval"; a read error never mints a new key. `approve` re-reads the
  file and refuses a moved hash (`fileChanged`) or an invalid header; there is no MCP path to approve, revoke, run,
  test or reveal (`AppRuntimeCommandsTests.mcpNeverApproves` scans `MCP/`). The approval key is not a credential:
  never in `SecretStore`, Credentials, exports, backups, diagnostics or logs. Only an explicit `timeout_seconds`
  lowers the header's timeout (`Action.timeoutSeconds` answers 30 s when absent); the runner and `testAction`
  do not race a Run Command step against that 30 s (`ActionType.boundsOwnTime`), the catalog and host enforce it.
  Log lines: `command: <slug> ok|error <code> <ms>`, slug `.private`; never a parameter value, argv, stdout,
  stderr, header or file contents.
  Diagnostics carry `commands` counts only (`DiagnosticsReport.CommandsSummary`: runs and failures of this session).
- `start()` never waits for backends to connect (HomeKit takes about 8 s); a trigger that cannot register becomes a
  `TriggerIssue` in `RuntimeStatus`, never a throw.

## How to extend

**Add an executor.** Implement `ActionExecutor` (FlowEngine) in a new folder under `Sources/FlowServices/`; take
its I/O as a protocol with an in-memory twin; register it in `AppRuntime.executors(database:hub:secrets:)`
(`Runtime/AppRuntime.swift`) and, for the inspector's Test button, in `testExecutors` (`AppRuntime+UI.swift`).
Add tests beside the others in `Tests/FlowServicesTests/`. New action types need an ADR first (ADR 0005).

**Add a diagnostics section.** Add a field and `CodingKeys` entry to `DiagnosticsReport`, fill it in
`diagnosticsSections` (`AppRuntime+Export.swift`) with a `do/catch` that appends to `report.errors` instead of
throwing, and run its strings through `DiagnosticsReport+Redaction.swift`. Bump `formatVersion` only for a breaking
change. A new stored setting also goes into `AppRuntime.exportedSettingKeys`.

**Record something new into the device log.** Map it in `DeviceEventRecorder.record(_:)` with a
`DeviceLogEntry` helper in `DeviceLog/DeviceLogMapping.swift` (kinds are fixed by migration v005, ADR 0030 §1);
tests go in `Tests/FlowServicesTests/DeviceLog/` over `RecorderHarness` (`FlakySink` for write failures).

**Add a runtime status field.** Add it to `RuntimeStatus` (`Runtime/RuntimeStatus.swift`), fill it in
`AppRuntime.status` (`AppRuntime.swift`), mirror it in `RuntimeStatusReport`, then read it from FlowUI through
`RuntimeObserver`. For the macOS-only host fields (login item, menu bar) see `HostStatus` in FlowUI instead.

## Testing / running

```sh
cd Packages/FlowServices && swift test --parallel
scripts/check-imports.sh
swiftformat . --config .swiftformat && swiftlint --strict
```

Tests run the whole runtime on `SimulatedBackend`, `ManualClock` and in-memory stores (`RuntimeTestSupport.swift`);
the webhook tests use a real loopback listener on an ephemeral port (`port: 0`). Runtime logs use subsystems
`sereno.services` and `sereno.flowservices`; `LogCollector` reads only `sereno.*` from this process.
Every wait in a test is bounded (`testWaitLimit`, 30 s: a hang guard, generous because parallel CI runners stall) and fails with a message instead of hanging: `waitUntil("what") { … }` in
`RuntimeTestSupport.swift`, `waitFor(count:)` on the recorders' collectors, and assertions on recorded events wait
for the events themselves, not for a counter. Prefer gates and `ManualClock` over wall-clock timing.
A wall-clock performance budget uses `PerfBudget.scaled(<local budget>)` (`Support/PerfBudget.swift`): unchanged
locally, times 3 when `CI=true`; the rule is in `Packages/FlowEngine/CLAUDE.md` "Testing".

## Gotchas

- `DeviceEventRecorder` re-runs the ADR 0034 §7 capability rewrite for a device whose cached type just changed
  from `unknown`, before that flush's rows are written; it logs counts only. `flush()` runs that rewrite before
  `catchUpQueued()` whenever `pendingRetypes` is non-empty, so the catch-up sees the new slugs.
- FlowStore returns counts, not Flow ids, so `DeviceEventRecorder+LegacyRewrite.swift` reads the device's Flows
  before and after the rewrite and hands the changed ids to the `onFlowsRewritten` callback.
  `AppRuntime.flowsRewritten(_:)` reloads those Flows, re-applies their triggers, then publishes
  `RuntimeEvent.flowsChangedInStore([FlowID])` for the UI.
- `DeviceLogCatchUp` treats a logged `0` / `1` as `false` / `true`: a row the rewrite moved to a boolean capability
  keeps its raw HAP number.
- `maxConcurrentRuns` is read at launch only; changing it needs a restart (PLAN slice 5 open items).
- `RuntimeStatus.lastRun` covers the current session only, so it is empty after a relaunch.
- `SecretStore` methods are `secret(named:)`, `setSecret(_:named:)`, `deleteSecret(named:)`, `names()`; older ADR
  text says `get/set/delete`. The Keychain store needs consistent signing: another Team ID cannot read the items.
- Same-millisecond runs tie-break by id; tests that compare ordering advance `ManualClock` between runs.
- `AppRuntime.exportedSettingKeys` is hand-kept; a new settings key is absent from backups until added.
- `SymbolicFlowExport` duplicates `AppModel.deviceRefs(for:)` in FlowUI (PLAN slice 7 open items).
- macOS drops notifications unless a delegate presents them; the App sets one (`ForegroundNotificationPresenter`).

## Read next

ADR 0026 (this package), 0023 (executors, runner), 0019 (secrets), 0020 (webhook), 0029 §3 (diagnostics),
0028 §4 (`wake()`), 0017 (actors); PRD §5.2, §5.5, §7.2; PLAN "Open items surfaced in slice 5".
