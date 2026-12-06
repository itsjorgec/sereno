# 0038. Touch ID confirmation for sensitive actions

- Status: Accepted (Jorge, 2026-12-06)
- Date: 2026-11-15
- Deciders: Jorge (author); orchestrator (Claude Fable 5.1)
- PRD: §3 C4 (always-on), §5.4 (listeners), §5.5 (secrets), §7.2 A2 (Device Action); ADR 0016, 0019, 0020, 0028,
  0029, 0036 §6 (the skill's safety rules); DESIGN §10 (Settings › General); D-105, D-133

## Context

Sereno runs unattended on a Mac that is already logged in: Flows fire at night, the window is often closed
(menu-bar mode, ADR 0028) and the person at the keyboard is whoever sits at the unlocked Mac. A few gestures in
the UI arm or expose more than the rest: enabling a Flow that unlocks a door or disarms an alarm, opening the
webhook listener to the network (ADR 0020), writing a backup or a diagnostics file (ADR 0029), deleting a
credential (ADR 0019). Today each of them is one click, or a click and a red confirm button (D-105). The skill that
writes Flows for users already treats lock, garage-door and security-system writes as a class apart (ADR 0036 §6,
`.claude/skills/sereno-flows/SKILL.md` rule 1); the app itself does not.

The owner asked for it on 2026-11-15: "go ahead and add the touchid as a verification step if it's not too bad".
`LocalAuthentication` is available to Mac Catalyst apps and `LAContext.evaluatePolicy(.deviceOwnerAuthentication,
localizedReason:)` presents the system's Touch ID dialog from a Catalyst process, with the account password as the
fallback and an Apple Watch accepted when the user turned "Use your Apple Watch to unlock" on in System Settings.

## Decision

### 1. A confirmation step, not a login

Sereno has nothing to log into. The Mac session already authenticated the user, Flows run with no one present, and
a login screen would block the runtime or be bypassed by it. This ADR adds a **confirmation step**: a gesture in the
UI that arms or exposes something waits for `LAContext.evaluatePolicy(.deviceOwnerAuthentication)` (Touch ID when
the Mac has it and the user enrolled; otherwise the account password; an Apple Watch counts) and proceeds only on
success. It lives entirely in FlowUI's gesture handlers. Nothing in `FlowServices` or the runner knows about it: a
Flow that is already enabled keeps running, scheduled and triggered runs never prompt, and `AppRuntime` methods are
unchanged.

### 2. The gestures that confirm

Exactly these, each once, at the moment the gesture would take effect:

1. **Arming a sensitive Flow.** (a) Turning a Flow's enabled switch on (`AppModel.setEnabled(true, for:)`, the
   toolbar switch, the sidebar menu) when the Flow has a sensitive write. (b) Saving an enabled Flow
   (`EditorDocument.performSave()`: ⌘S, the 1 s autosave, flush on close) when the saved version has a sensitive
   write the last saved version did not. A Flow becomes sensitive when any `device_action` in it has `mode: set`
   and its `capability` is `lock` or `security_system`, or is `target_position` and any targeted device is a
   `garage_door` (or the target is "any device"); the node's own enabled flag does not matter. That is the skill's
   list (ADR 0036 §6 rule 1), by slug, so a custom characteristic treated as `lock` (ADR 0037 §2) is covered
   because the Flow writes the standard slug. Imported and pasted Flows arrive disabled (ADR 0036) and prompt only
   when enabled. The check is a pure function in FlowUI, `SensitiveWrites.find(in:deviceType:)`, taking the Flow
   and a device-type lookup, so one unit test covers every rule above.
2. **Switching the webhook server off loopback-only** (`SettingsModel.applyWebhook()` when `bindLAN` turns on
   over the applied configuration; ADR 0020). Going back to `127.0.0.1` does not prompt.
3. **Export everything** and **Export diagnostics** (`ExportModel.exportEverything()`, `exportDiagnostics()`;
   ADR 0029). Exporting one Flow does not: it carries names and device refs only.
4. **Deleting a credential** (`CredentialsModel.delete(name:)` after the D-105 sheet's red Delete).
5. **Turning the confirmation setting itself off** (§3). Turning it on does not prompt.

Not on: Run now, Test, ordinary device writes from the device page or a Flow, Flow edits that do not add a
sensitive write, disabling a Flow, deleting a Flow or anything else D-105 already covers.

**Cancel means the gesture does nothing**: the switch stays off, the configuration stays as applied, no file is
written, the credential stays, the setting stays on. No toast, no error line; the system dialog closing is the
feedback. For 1(b) the document returns to its last saved version and the dropped edits become one undo entry, so
⌘Z brings them back for another attempt. **One prompt per gesture, never a loop**: a gesture asks once; while a
prompt is up, a second gesture is refused without asking; a save that was refused does not retry until the next
edit. A failed or cancelled attempt is logged as a count only (`sensitive confirmation refused, n this launch`),
never with a Flow, device or credential name.

### 3. The setting and the fallback

Settings › General gains a "Security" group with the switch **"Confirm sensitive actions with Touch ID"** (D-133),
on by default whenever the Mac can evaluate the policy (`LAContext.canEvaluatePolicy(.deviceOwnerAuthentication,
error:)` at launch and when the pane appears). When the policy cannot be evaluated (no Touch ID and no account
password, or the policy call itself fails) the switch is hidden and a one-line note takes its place: "This Mac
cannot confirm with Touch ID or a password. Sensitive actions ask the usual confirmation only." The fallback is
then today's behaviour: the D-105 confirm sheets stay where they exist (Delete credential) and the other gestures
proceed as they do now. The same fallback applies while the setting is off. The preference is a host preference,
not a Flow setting: `ui.confirmSensitiveActions` in `UserDefaults`, beside `ui.keepAwake` (ADR 0028 §2), never in
a backup.

### 4. Mechanism

`HostServices` (ADR 0028 §1, `Packages/FlowUI/Sources/FlowUI/App/HostServices.swift`) grows additively:
`HostStatus.sensitiveConfirmation` (`unavailable` / `off` / `on`), `setConfirmSensitiveActions(_ on: Bool)` and
`confirmSensitiveAction(reason: String) async -> Bool`. The protocol extension defaults them to `unavailable`, a
no-op and `true`, so `NoHostServices`, previews and existing fakes never prompt. `AppModel.confirmSensitive(_:)`
is the one place the gestures call: it returns `true` at once unless the status is `on`, otherwise awaits the host
and enforces the single prompt. `SerenoHostServices` (`App/Sereno`) implements it with `LocalAuthentication`
directly: a fresh `LAContext` per prompt, `deviceOwnerAuthentication`, every thrown error (user cancel, fallback
declined, lockout) is `false`. No bridge member is needed: `LocalAuthentication` is a Catalyst framework and the
dialog is presented by the system, so this is the `SMAppService` case of ADR 0028, not the `NSStatusItem` case.
FlowUI never imports it: tests run under `swift test` against a fake host that records the reasons, and
`scripts/check-imports.sh` gains the rule that `import LocalAuthentication` appears only under `App/Sereno/`.

The reason is the sentence the dialog shows after "Sereno is trying to", in product words and never an id, a slug
or a secret: "enable “Night lock”, which controls the Front Door lock" (two or more devices: "the Front Door lock
and 2 more"; a garage door: "the Garage Door"; a security system: "the Alarm security system"), "save “Night lock”
while it is enabled; it now controls the Front Door lock", "accept webhooks from other devices on your network",
"export everything Sereno stores to a file", "export diagnostics to a file", "delete the credential “Gmail”",
"stop asking for Touch ID before sensitive actions".

### 5. What this protects, and what it does not

The prompt protects against a person at an unlocked Mac: a child, a guest, a colleague, anyone who can click.
It does not protect against software running as the user: such a process reads the SQLite database and the
credential Keychain items without any dialog, and could call the same `AppRuntime` methods if it linked the
packages. **This ADR does not add user-presence access control to credentials**, and will not: ADR 0019's items
stay `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly` with no `SecAccessControl`, because Flows must read secrets
unattended (an HTTP Request at 03:00, a webhook secret check with nobody home) and a `.userPresence` or
`.biometryAny` item would prompt, or fail, on every such run, defeating PRD §3 C4. The gate is a UI gate, by
design.

## Consequences

### Positive

- The five gestures that change what Sereno may do to a home, or expose what it knows, now need the owner's
  finger or password; everything else keeps its one-click feel.
- The runtime is untouched: no prompt can ever stall a run, and `swift test` never sees `LocalAuthentication`.
- The list of sensitive writes is the skill's list, so the assistant's rule and the app's gate agree (ADR 0036 §6).

### Negative / risks

- A pure slug check cannot see intent: a Flow that locks the door at night prompts like one that unlocks it. That
  is accepted; the value is often a template, and both arm a write to a lock.
- The 1 s autosave means the dialog can appear while the user is still editing an enabled Flow; the alternative
  (prompting on the edit itself) would put an async wait inside a synchronous binding. Cancel reverts to the saved
  version, which can surprise; the undo entry limits the loss.
- Touch ID availability is read at launch and when the pane appears; a Touch ID enrolment while the app runs is
  seen on the next pane visit. The password fallback is always there when the policy is evaluable.
- A development-signed app loses nothing here (no Keychain change), but a Catalyst build without a Touch ID Mac
  (CI, a Mac mini without the Magic Keyboard) exercises only the password path.

## Alternatives considered

- **A login screen or a lock on the window** — rejected (§1): nothing to log into; the runtime must keep running.
- **User-presence access control on the Keychain items** — rejected (§5): breaks unattended runs.
- **A bridge member** — rejected: `LocalAuthentication` works from Catalyst; the bridge is for AppKit-only work
  (ADR 0028 §3).
- **Prompting on Run now and Test** — rejected: both are the user's own click, visible on the canvas, and a run
  can be started by a trigger without a prompt anyway; prompting there would only teach people to click through.
- **Prompting on every write to a lock from the device page** — rejected: the device page is the user operating
  their own home by hand; HomeKit itself does not ask.
- **A FlowStore `settings` key** — rejected: the setting gates the UI of this Mac, like Keep awake, and must never
  travel in a backup that a restore could flip off.
- **`deviceOwnerAuthenticationWithBiometrics`** (Touch ID only, no password) — rejected: a Mac without Touch ID
  would have no confirmation at all; the password fallback keeps the gate on every Mac.

## Test plan

- `SensitiveWritesTests` (FlowUI, pure): `lock` and `security_system` sets are found; `get` is not; `target_position`
  counts only for a `garage_door` or "any device"; a disabled node still counts; a Flow without a Device Action
  is empty; the found set names device ids and capabilities, which the reason builder turns into product words
  ("the Front Door lock and 2 more").
- `SensitiveActionsTests` (FlowUI, `StubHostServices` recording reasons): enabling a sensitive Flow asks once with
  the expected reason and stays disabled on `false`; a non-sensitive Flow never asks; saving an enabled Flow that
  gained a lock write asks, and `false` restores the saved version with one undo entry; a second gesture while one
  prompt is up is refused without a second reason recorded; `off` and `unavailable` never ask; webhook `bindLAN`
  on asks before `reconfigureWebhook`, off does not; both exports ask; `delete(name:)` asks after the blocked-uses
  check; turning the setting off asks, turning it on does not.
- `StartupModelTests`: the row is hidden and the note shown when `unavailable`; the setter is called with the
  switch's value.
- `NoHostServices` keeps `unavailable` and `true`, so every existing test is unchanged.
- Hands-on (owner): Touch ID, password fallback, Apple Watch, cancel on each of the five gestures, the setting off.

## Note, 2026-11-16: custom characteristics on lock / security / garage devices count

An independent security review found that a write to a custom (vendor) characteristic never asked: a vendor lock
or garage opener can expose a writable proprietary characteristic, and once the owner turns Writable on, a Flow
writing `custom(<UUID>)` there was enabled without a prompt. A Device Action `set` on any `custom(…)` capability
now counts as a sensitive write (§2 rule 1) when the target device's type is lock, security system or garage
door, or when the target is "any device" (the rule `target_position` already follows). The reason reads, for
example, "a custom characteristic on Front Door (lock)". The import sheet's "What it does" marks the same writes
as sensitive. Custom writes on any other device type (a light, an energy meter) still do not ask.

## Note, 2026-11-17: the MCP access gestures (ADR 0039 §3, D-139)

Four gestures of Settings › MCP join the §2 list, each once at the moment it would take effect: turning "Allow MCP
clients on this Mac" on (reason "allow MCP clients on this Mac"), "Reveal" on the token ("show the MCP token"),
"Copy for Claude Code" and "Copy JSON for other clients", one gesture with one reason ("copy the MCP token into a
connect line"; copying the URL beside them never asks), and "Rotate" after its D-105 red confirm ("rotate the MCP
token").
Turning the switch off does not prompt. Cancel leaves the switch off, the token masked, the pasteboard untouched and
the token as it was. The token is not a credential (ADR 0039 §3) and §5 is unchanged: its Keychain item has no access
control, because the server answers unattended.

## Related

ADR 0016 (layering; the new import rule), 0019 (Keychain items unchanged), 0020 (loopback default), 0028 (the
seam this extends), 0029 (the two exports), 0036 §6 (the sensitive list), 0037 §2 (treated slugs), 0039 §3 (the
four Claude access gestures). D-105 (destructive confirms stay), D-133 (the setting and the prompt's place in the
UI), D-139 (Settings › Claude).
