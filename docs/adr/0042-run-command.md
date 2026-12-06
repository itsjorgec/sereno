# 0042. Run Command: a thirteenth action that runs approved scripts from the user scripts folder

- Status: Accepted (Jorge, 2026-12-05)
- Date: 2026-12-05
- Deciders: Jorge Castro (owner), Claude Opus 5.5
- PRD: §1 D5, §3 C2, §5.4 (no shelling out), §5.5 (secrets), §7 (the action list, §7.3 the count), §15 (Phase 3
  App Store); ADR 0003, 0005 (amended again), 0011, 0016 (rule amended), 0018, 0019, 0023, 0028 (bridge v6),
  0029, 0036, 0038, 0039 (one more tool), 0040 (the model for adding a type); DESIGN §3, §8, §10; D-11, D-105,
  D-124, D-129, D-133, D-147

## Context

### 1. The case

The owner runs a speed-test automation today as a launchd job: every 30 minutes it runs Ookla's `speedtest`
command-line tool, normalizes the JSON it prints and stores a row. He wants it as a Sereno Flow:

```
Schedule (:00, :30) → Run Command ookla_speedtest → Transform → Store isp_speedtests
  → Condition download < 200 → Notify
```

Sereno has no way to run a program. ADR 0005 fixed the vocabulary (twelve types since ADR 0040), ADR 0003 and
PRD §7.2 A4 rule out a scripting language, and ADR 0016 / ADR 0018 / PRD §5.4 forbid shelling out: `Process` and
`NSTask` are banned and `scripts/check-imports.sh` rule (v) greps for them. Those rules exist for one reason that
still holds: PRD §3 C2. Apple does not allow the HomeKit entitlement in Developer ID builds, so the only public
distribution Sereno can ever have is the Mac App Store, which means the App Sandbox. A sandboxed app cannot
`fork`/`exec` arbitrary programs, and App Review guideline 2.5.2 forbids an app from executing code that changes
its features. Whatever this ADR adds must work unchanged in that build.

### 2. Apple's mechanism for exactly this

macOS has one sanctioned way for a sandboxed app to run a program the user chose: **user scripts**. Every app has
a folder `~/Library/Application Scripts/<code-signing identifier>/`, returned by
`FileManager.url(for: .applicationScriptsDirectory, …)`. The user puts files there; the app may read and list them
but not write there; `NSUserUnixTask` runs one of them outside the sandbox, as the user. Checked against the
macOS 27.2 SDK (`xcrun --sdk macosx --show-sdk-path`, `Foundation.framework/Headers/NSUserScriptTask.h` and
`NSPathUtilities.h`, 2026-12-05):

| Question | What the header says | Status |
|---|---|---|
| Availability | `NSUserScriptTask`, `NSUserUnixTask` and `NSApplicationScriptsDirectory` (= 23) are all `API_AVAILABLE(macos(10.8)) API_UNAVAILABLE(ios, watchos, tvos)`. Mac Catalyst code compiles against iOS availability, so **none of the three is callable from the Catalyst app or any package**. They are callable from `App/macOSBridge`, a plain AppKit bundle built against the macOS SDK (ADR 0028). | Verified |
| Purpose and sandbox | Header comment: these classes "are intended to execute user-supplied scripts, and will execute them outside of the application's sandbox, if any"; "If the application is sandboxed, then the script must be in the 'application scripts' folder"; "A sandboxed application may read from, but not write to, this folder." They are "*not* intended to execute scripts built into an application". | Verified |
| Folder name | `NSApplicationScriptsDirectory`: "The user scripts folder for the calling application (`~/Library/Application Scripts/<code-signing-id>`)". The name is the **code-signing identifier**, not necessarily the bundle id; Sereno reads it from the API and never builds the path itself. | Verified |
| Arguments | `executeWithArguments:completionHandler:` takes `NSArray<NSString *>`; "The arguments do not undergo shell expansion, so you do not need to do special quoting, and shell variables are not resolved." | Verified |
| stdin / stdout / stderr | `standardInput`, `standardOutput`, `standardError` are `NSFileHandle` properties; "Setting to `nil` will bind the stream to `/dev/null`. The default is `nil`." So no stdin is the default, and output needs a pipe the caller supplies. | Verified |
| Environment | No environment property exists. The app **cannot** set, add or remove environment variables, so it cannot inject a secret that way, and cannot set `PATH`. What environment the script does get (expected: a minimal launchd-style `PATH=/usr/bin:/bin:/usr/sbin:/sbin`, no Homebrew) is not documented. | Property absence verified; contents unverified |
| Working directory | No property. | Unverified what it is |
| Termination and exit code | The completion handler receives only `NSError *_Nullable`; `nil` "If the script completed normally". No exit-status property. Whether a non-zero exit produces an error, and whether the error carries the status (domain, code, `userInfo` key), is not stated. | Unverified |
| Timeout and cancellation | No timeout, no `terminate`, no process id. "This method should be invoked no more than once for a given instance." The class holds a private `NSXPCConnection`, i.e. the script is launched by a system XPC service, not by the app. **The app cannot kill a running script.** | Verified (absence) |
| Creating the folder | The header says a sandboxed app may not write to the folder; it does not say whether the system creates it, or whether `url(for:…create: true)` may create it from inside the sandbox. | Unverified |

### 3. Decisions made with the owner (2026-12-05; settled, written up here)

1. A thirteenth action type, **Run Command** (`run_command`), amending ADR 0005 as ADR 0040 did.
2. Execution only through `NSUserUnixTask` on files in the Application Scripts folder, routed through the AppKit
   bridge. No `Process`, `NSTask` or `posix_spawn` anywhere.
3. **The folder is the allowlist.** Neither Sereno, a Flow, an import nor MCP can add a command. Each command
   needs a Touch ID / password approval before its first run and again whenever its file's SHA-256 changes.
4. No shell on Sereno's side: typed parameters declared by the script, separate argv entries, a value starting
   with `-` refused, no secrets, no stdin, capped output, a timeout, one run at a time per command, every run in
   run history.
5. A convention for the folder: each command is one small executable wrapper that `exec`s the real program by
   absolute path with fixed flags, and declares itself in a comment header Sereno reads without executing it.

## Decision

Sereno gains a thirteenth fixed action type, **Run Command** (`run_command`), that runs one executable file the
user placed in Sereno's Application Scripts folder, through `NSUserUnixTask` in `App/macOSBridge`, with arguments
built only from parameters the file's own comment header declares. A file runs only after the owner approved its
exact SHA-256 with Touch ID or the account password in Settings › Commands; any change to the file refuses runs
until it is approved again. Sereno never writes to the folder, never passes a secret, never uses a shell, and
gives a Flow nothing it can use to add, change or approve a command.

### 1. ADR 0005 amended again: thirteen fixed types, still no plugins, still no scripting language

ADR 0005's rule, as amended by ADR 0040 §1, becomes **exactly thirteen types: three triggers and ten actions,
closed**. Everything else stands: no plugin mechanism, behaviour grows through config fields and template filters,
a new type needs an ADR.

This does not reopen ADR 0005's rejected "general scripting/code action" or ADR 0003's "no scripting language".
Sereno gains no language, no editor and no code in a Flow document: a Flow names a file by slug and fills typed
parameters. The code lives in a file the user wrote and placed outside Sereno, in a folder Sereno cannot write.
The reason for a type rather than a config field is structural, as in ADR 0040: no existing action can start a
process, and the approval state, the catalog and the bridge call cannot be expressed as an option of HTTP Request.

The count is written in one place per surface and each is a test, as ADR 0040 §1 listed: `ActionType.allCases.count
== 13`, the `type` enum of `flow.v1.schema.json`, the skill's `references/actions.md` heading, PRD §7.3 (last
section), `Packages/DeviceKit/CLAUDE.md` and `Packages/FlowServices/CLAUDE.md`.

### 2. The `run_command` action (A10)

`ActionType.runCommand = "run_command"`, label "Run Command", category `.io` (beside HTTP Request and Notify: it
reaches outside the app), declared last so existing `allCases` order is unchanged. Description "Runs an approved
script from Sereno's scripts folder." Ports: input, the default output, `error`.

Config (`RunCommandConfig`, `Packages/FlowEngine/Sources/FlowEngine/Config/RunCommandConfig.swift`):

| Key | Type | Required | Default | Meaning |
|---|---|---|---|---|
| `command` | string | yes | | The command slug: the file name in the scripts folder (§4) |
| `params` | object | no | `{}` | Parameter id → value: a literal or a template (string, number, boolean) |

Plus the common fields. `timeout_seconds` may lower the script's own `timeout` (§4), never raise it: the effective
limit is the smaller of the two. `on_error` behaves as for every action; `retry` re-runs the script, so it is
offered only as the user sets it (never by default).

Emits on success:

```json
{ "command": "ookla_speedtest", "params": { "server_id": 1234 }, "exit_code": 0,
  "output": { "type": "result", "download": { "bandwidth": 61234567 } },
  "stderr": "", "stderr_truncated": false, "duration_ms": 31204,
  "started_at": "2026-12-05T15:30:00Z", "file_sha256": "3f2a9c…e81b" }
```

`output` is the parsed JSON value for `output = json`, the text with one trailing newline removed for `text`, and
`null` for `none`. `exit_code` is the status when the bridge can learn it and `null` when it cannot (open
question 1). `params` are the typed values passed. There is no declared output shape: autocomplete comes from the
last Test run (PRD D4), which is the reason the inspector's Test button exists.

Errors, each with `{ code, message, action }` and, where a run happened, `exit_code`, `stderr`, `duration_ms` in
the error object (strings in D-167):

| Code | When |
|---|---|
| `command_unavailable` | The bridge did not load or lacks the v6 members |
| `command_unknown` | No valid file with that slug |
| `command_not_approved` | No approval for this file |
| `command_changed` | The file's SHA-256 differs from the approved one (re-checked in the bridge before exec, §3) |
| `command_not_executable` | The owner execute bit is off |
| `command_invalid` | The header does not parse (§4) |
| `command_param_invalid` | A value fails its type or rules (§5); names the parameter, never echoes the value |
| `credential_misuse` | A `{{ credentials.… }}` reference or `$credential:` placeholder in a parameter (ADR 0026 §4) |
| `command_busy` | The same command is still running, including an abandoned run that has not exited (§6) |
| `command_timeout` | No exit within the effective timeout |
| `command_failed` | The completion handler reported an error (non-zero exit when the status is known) |
| `command_output_invalid` | `output = json` and stdout is not one JSON value |
| `command_output_too_large` | stdout passed 1 MiB |
| `command_changed_during_run` | File identity changed between the pre- and post-run checks; output dropped, approval revoked |

### 3. Execution path and layering

```
FlowServices  RunCommandExecutor ──▶ CommandCatalog (actor) ──▶ protocol CommandHost (FlowServices)
App/Sereno    BridgeCommandHost: CommandHost ──▶ MacBridge v6 members (@objc optional)
App/macOSBridge  ScriptsFolder.swift: list / read / hash / run via NSUserUnixTask
```

**FlowEngine** (pure): `ActionType.runCommand`, `RunCommandConfig`, `CommandHeader` (the §4 parser over `Data`,
returning a `CommandSpec` or a list of `(line, message)` issues), `CommandArguments.build(spec:values:)` (§5, pure:
typed values in, `[String]` argv or a `command_param_invalid` out). Both are table-tested at 100 % line coverage
like the template parser (added to `scripts/coverage-gate.sh`).

**FlowServices**: `CommandCatalog` actor (scans through the host, parses headers, joins approvals, holds the busy
set and the abandoned-run set, publishes `RuntimeEvent.commandsChanged`), `RunCommandExecutor`, `CommandApprovals`
(HMAC check, §8), `protocol CommandHost: Sendable` with `scriptsFolder() async -> URL?`, `listScripts() async ->
[ScriptFile]` (name, regular-file flag, link flag, owner-executable flag, size, modification date, inode and device,
SHA-256, the first 256 KiB of bytes), `run(name:expectedSHA256:arguments:) async -> ScriptRunResult`,
`reveal(name:)`, `openFolder()`. `AppRuntime` gets the host injected like `DeviceBackend`; `FakeCommandHost` serves
`swift test`. FlowServices still never starts a process.

**App/Sereno**: `BridgeCommandHost` forwards to the bridge and owns the pipes: it creates two `Pipe`s, passes the
write ends, closes its own copies of the write ends once the bridge has started the task (or EOF never comes), and
reads the read ends on a background task with the caps of §6.

**App/macOSBridge** (ADR 0028 §3, bridge v6, all `@objc optional`, so an older bundle loads and Run Command
reports `command_unavailable`):

- `applicationScriptsDirectory() -> URL?` — `FileManager.url(for: .applicationScriptsDirectory, in: .userDomainMask,
  appropriateFor: nil, create: false)`. Never `create: true` (open question 4).
- `scriptsListing() -> [[String: Any]]` — one dictionary per directory entry, from `lstat` and an
  `open(O_RDONLY | O_NOFOLLOW)` + `fstat` + read + CryptoKit SHA-256 of the same descriptor. Entries over 256 KiB are
  listed without bytes and marked too large.
- `runUserScript(_ name: String, expectedSHA256: String, arguments: [String], standardOutput: FileHandle,
  standardError: FileHandle, completion: @escaping ([String: Any]) -> Void) -> String?` — refuses synchronously
  (returns the refusal code) when `name` fails the slug rule, the entry is not a regular file, is a link, is not
  owner-executable, or its SHA-256 (hashed again from an `O_NOFOLLOW` descriptor) differs from `expectedSHA256`.
  Otherwise it records `(st_dev, st_ino, st_size, st_mtimespec, st_ctimespec)` from that `fstat`, creates
  `NSUserUnixTask(url:)` on the folder URL + name, leaves `standardInput` nil (`/dev/null`), sets the two handles,
  calls `execute(withArguments:)`, and on completion `lstat`s the path again and reports `{ error_domain,
  error_code, exit_code (if derivable), identity_changed }`.
- `revealScript(_ name: String)` (`NSWorkspace.activateFileViewerSelecting`) and `openScriptsFolder()`
  (`NSWorkspace.open`).

Everything that touches the folder is in one file, `App/macOSBridge/ScriptsFolder.swift`, which uses no write API.

**ADR 0016 / ADR 0018 rule, amended precisely.** "No `Process`/`NSTask` anywhere" becomes: **no process creation
anywhere in `Packages/` or `App/`: no `Process`, `NSTask`, `posix_spawn`, `fork`, `exec*`, `system(`, `popen(`,
`NSAppleScript`, `NSUserAppleScriptTask`, `NSUserAutomatorTask`. The single exception is `NSUserUnixTask`, which
may appear only in `App/macOSBridge/ScriptsFolder.swift`.** `scripts/check-imports.sh` rule (v) gains the extra
patterns and the one-file allowance, and a new rule (vii): `applicationScriptsDirectory` appears only in that
file, and that file contains none of `write(`, `createFile`, `createDirectory`, `moveItem`, `copyItem`,
`removeItem`, `replaceItem`, `setAttributes`, `FileHandle(forWriting`, `forUpdating`, `O_WRONLY`, `O_RDWR`,
`O_CREAT`, `chmod`, `rename(`, `unlink(`. In the MVP build there is no sandbox to stop a write, so this rule is what
keeps "the app never writes there" true until Phase 3 makes the kernel enforce it.

Defense in depth: FlowServices checks approval and hash before calling the host; the bridge checks the name, the
file type and the hash again on its own descriptor; the sandbox (Phase 3) checks the folder.

### 4. The folder convention and the header grammar

**One command = one file.** The file name is the command slug that Flows use: `[a-z][a-z0-9_]{0,47}`, no
extension. A file named `foo.sh`, `Foo` or `my-script` is not a command; it is listed under "Other files" with the
reason (D-164). No extension because the slug is what a Flow stores (`ookla_speedtest`, not `ookla_speedtest.sh`),
because the kernel picks the interpreter from the `#!` line and not from an extension, and because `x.sh` beside
`x.py` would be two files with one name. Names starting with `.` are skipped silently (`.DS_Store`).

**What a valid command file is**, in the order Sereno checks (the first failure is the status):

1. A regular file, not a symbolic link, directory or other type (`lstat`). A link is refused even if its target is
   fine: approving a link would pin the link text, and the target is outside what Sereno can read in the sandbox.
2. At most 256 KiB, UTF-8, LF line endings (a CR on line 1 breaks the kernel's `#!` parse).
3. Line 1 is `#!` followed by an absolute path (starts with `/`) and at most one argument. `/usr/bin/env` is
   refused: it searches `PATH`, which under `NSUserUnixTask` is minimal and undocumented. Binaries (Mach-O) fail
   here, on purpose: put a wrapper in the folder, not the program.
4. The header (below) parses and has a `name`.
5. The owner execute bit is set (`S_IXUSR`); otherwise status "Not executable" (checked last because a file with a
   bad header should say so first).

**Why absolute paths everywhere.** `NSUserUnixTask` gives the script an environment Sereno cannot set, and Homebrew
(`/opt/homebrew/bin`, `/usr/local/bin` on Intel) is not on a launchd `PATH`. `speedtest` alone would fail with
"command not found"; `/opt/homebrew/bin/speedtest` works. The same holds for the interpreter on line 1.

**The header.** Sereno reads the leading comment block of the file as text; it never executes the file to learn
about it. The leading block is line 2 onward up to the first line that is neither blank nor starts with `#`.
Header lines are lines of that block that start exactly with `# sereno:`; other comment lines are ignored. A
`# sereno:` line after the leading block makes the file invalid ("header lines must come before the first
command"). Grammar (whitespace around `=` and `,` is trimmed; keys are lowercase and case-sensitive; at most 64
header lines of at most 500 characters):

```
header-line   = "# sereno:" SP key-and-value
key-and-value = "name" "=" text                    ; required, 1–60 characters, the display name
              | "description" "=" text             ; optional, up to 200 characters
              | "output" "=" ("json" | "text" | "none")              ; optional, default text
              | "timeout" "=" integer              ; seconds, 1–3600, default 120
              | "param" SP id "=" type *("," option)                 ; 0–16 parameters, in argv order
              | "help" SP id "=" text              ; optional inspector help for a declared param, up to 200
id            = [a-z][a-z0-9_]{0,31}
type          = "string" | "integer" | "number" | "boolean" | "enum(" value *("|" value) ")"
value         = [A-Za-z0-9_.:]{1,64}               ; enum members, 2–32 of them, unique
option        = "required" | "optional"            ; default required
              | "default" SP literal               ; implies optional; must itself pass the rules
              | "min" SP number | "max" SP number  ; integer/number: value range; string: length
              | "flag" SP flag                     ; see argv mapping
              | "pattern" SP regex                 ; string only; must be the LAST option (takes the rest of the line)
flag          = "-"? "-" [A-Za-z0-9][A-Za-z0-9-]* "="?
```

A file is invalid, with the line number, when: a key is unknown or (except `param`/`help`) repeated; `name` is
missing; a value is out of its range; a `param` id is repeated or malformed; an option does not fit the type
(`pattern` on an integer, `min` on a boolean, `flag --x=` on a boolean); `min` > `max`; a `default` fails the
param's own rules; a `pattern` does not compile as an ICU regular expression (`NSRegularExpression`) or is over 200
characters; a `help` names an undeclared param; an enum member repeats; or a required positional parameter follows
an optional positional one (omitting the optional one would shift the next).

**Argv mapping** (`CommandArguments.build`, in declaration order; a parameter with no value and no default adds
nothing):

| Declared | Value | argv entries |
|---|---|---|
| no `flag` (positional) | `v` | `v` |
| `flag --server-id` | `v` | `--server-id`, `v` |
| `flag --server-id=` | `v` | `--server-id=v` (one entry) |
| boolean, `flag --verbose` | `true` / `false` | `--verbose` / nothing |
| boolean, positional | `true` / `false` | `true` / `false` |

The wrapper passes them on with a quoted `"$@"`. Sereno never adds `--`; a wrapper whose program takes positional
values should write `-- "$@"` itself when the program supports it.

**The honest limit: the approval pins the wrapper, not the program it execs.** Sereno hashes the file in the folder.
It cannot hash `/opt/homebrew/bin/speedtest`: a sandboxed app cannot read `/opt/homebrew`, and even unsandboxed the
program can load libraries, read config files and update itself. A Homebrew upgrade of `speedtest` changes what the
approved command does and Sereno will not notice. That is accepted and stated in the approval sheet (D-165) and the
guide. The same for interpreters: a Python script whose code is **in the folder file itself**
(`#!/opt/homebrew/bin/python3 -I`, `# sereno:` lines are Python comments) has its whole logic pinned, though not the
interpreter or the modules it imports (`-I`, isolated mode, at least ignores `PYTHONPATH`, the user site directory
and the current directory). A wrapper that `exec`s `/opt/homebrew/bin/python3 /Users/…/speedtest.py` pins only the
wrapper; the `.py` elsewhere can change freely. The guide recommends the first form when pinning matters.

**Best-effort lint** (warnings in the row detail, never blocking approval or runs): the body contains `eval`,
`sh -c`, `bash -c`, `zsh -c`, an unquoted `$@` or `$*`, or `exec` with a relative path. Sereno does not try to
understand shell; the lint catches the common ways a wrapper turns arguments back into code.

### 5. Parameter values

Each value is rendered by the template engine as a typed value (ADR 0022) and then checked; any failure is
`command_param_invalid` naming the parameter and the rule, never the value:

- **Every type:** the rendered value is a scalar; no control characters (U+0000–U+001F, U+007F); at most 1,024
  UTF-8 bytes; **the resulting text never starts with `-`** (so a value cannot become an option, and negative
  numbers are not expressible in v1); a template that contains `{{ credentials.… }}`, or a rendered value that
  contains a `$credential:` placeholder, is `credential_misuse` (checked by the validator at edit time as well).
- **string:** fully matches `pattern` (anchored implicitly) or, when none is declared, `[A-Za-z0-9._:/@+ -]*`;
  length within `min`/`max` (default max 256).
- **integer:** a JSON number with no fraction, or a string of digits; within `min`/`max`; written in decimal, no
  exponent. **number:** finite; within range; written as the shortest decimal without exponent.
- **boolean:** `true`/`false` or the strings `"true"`/`"false"`. **enum:** exactly one member.
- A `params` key the header does not declare is ignored at run time with a warning in the step record (the
  inspector and import sheet flag it). A required parameter with no value is `command_param_invalid`.

No secrets ever: no credential in a parameter, no environment injection (the API has no environment property, §2),
no stdin (`nil` is `/dev/null`). A script that needs a token reads it itself (the macOS `security` tool, its own
config file); the guide says so and Sereno offers no bridge to its Keychain items (ADR 0019).

### 6. Output, limits, concurrency, run history

- **stdout:** read up to 1 MiB; at 1 MiB + 1 byte the read end is closed (the script gets `SIGPIPE`/`EPIPE` on its
  next write) and the step fails `command_output_too_large`. `json`: the bytes, trimmed of whitespace, must be one
  JSON value (`JSONValue` decoder). `text`: UTF-8 with invalid sequences replaced. `none`: read and discarded.
- **stderr:** the last 8 KiB kept (`stderr_truncated` when more came); reading stops at 4 MiB total and the read end
  is closed.
- **Timeout:** the header's `timeout` (default 120 s, max 3,600 s), lowered by the step's `timeout_seconds`. On
  timeout Sereno fails the step `command_timeout`, closes both read ends and stops waiting. **It cannot kill the
  script** (§2). The run is moved to the catalog's abandoned set until its completion handler fires; the command is
  busy meanwhile and Settings shows "Still running" (D-164).
- **One run at a time per command,** app-wide (Flows, Test, Settings test run): a second request fails at once with
  `command_busy`; it is not queued. At most 4 commands run at once across the app; a fifth waits for a slot within
  its own timeout. The runtime's existing per-Flow serial actor and global cap (PRD §5.2) still apply.
- **Run history:** every run is an ordinary step record (ADR 0023): input holds the rendered `params` and the argv
  as passed; output holds the emitted event, with `output` subject to the run record's existing size rule. These
  records are local user data in SQLite, like HTTP bodies.
- **Logging:** one console line per run, `command: <slug> ok|error <code> <ms>`, with the slug `.private` and the
  outcome, code and duration `.public`. Parameter values, argv, stdout and stderr are **never** passed to
  `os.Logger`, at any privacy level. Diagnostics carry counts only (commands, ready, needing approval, runs and
  failures in 24 h), never a slug, header, hash or output.

### 7. Approval

Settings › Commands is the only place a command is approved. **Approve…** opens a sheet showing the whole file
(D-165) and, on its primary button, calls `HostServices.authenticateOwner(reason:)`, a new host member that
**always** presents `LAContext.evaluatePolicy(.deviceOwnerAuthentication)`, whether or not the ADR 0038 setting
"Confirm sensitive actions with Touch ID" is on (that setting gates convenience prompts; this one is the approval
itself). When the policy cannot be evaluated, Approve is disabled with the D-164 line. On success FlowUI calls
`AppRuntime.approveCommand(slug:sha256:)` with the hash the sheet displayed; the runtime re-scans, refuses if the
hash moved in between, and writes the record.

- One approval per command slug: approving a new version replaces the old record. Reverting a file to an earlier
  approved content needs approval again (simple, and every approval is a decision the owner saw).
- Renaming a file is a new command (the slug is part of what was approved).
- **Revoke approval** (row menu) needs no prompt: it removes power.
- Deleting the file leaves the record; the row disappears; a file that comes back identical is Ready again.
- Approval records are per Mac: never in a Flow export, a backup ("Export everything", ADR 0029) or diagnostics.
  After a restore the owner approves each command again.

### 8. Where approvals are stored, and why they are MACed

FlowStore migration (next number) adds `command_approvals(slug TEXT PRIMARY KEY, sha256 TEXT NOT NULL,
approved_at TEXT NOT NULL, content BLOB NOT NULL, mac TEXT NOT NULL)`. `content` is the approved file (≤ 256 KiB),
kept so "Review changes…" can show a line diff against what was approved. `mac` is HMAC-SHA256 over
`"v1\n" + slug + "\n" + sha256 + "\n" + approved_at` with a 256-bit key generated on first approval and kept in the
data-protection Keychain (`sereno.commands.approval-key`, ADR 0019's attributes, never exported). A row whose MAC
does not verify is treated as no approval ("Needs approval"). The table is excluded from backups, the Data
section's system tables and MCP `query_table`.

The MAC is there because the SQLite file is writable by any process running as the user, and a forged row would
silently make an attacker's file runnable. The Keychain item is bound to Sereno's signing team, so another
unsigned process cannot read the key without a Keychain prompt naming Sereno. This raises the bar; it does not
claim to stop same-user code in general (§9).

### 9. Security review (threat model)

Assets: the owner's account (scripts run as the user, outside any sandbox), the home (a script can do anything
the user can, including talking to devices by other means), the owner's data. Trust boundary: everything that can
reach a Flow's parameters (templates, webhook bodies, device values, HTTP responses, imported documents, MCP
clients) is untrusted; the scripts folder, the approval gesture and the file contents the owner reviewed are
trusted.

| Threat | Mitigation | Residual |
|---|---|---|
| **Injection into argv** from template, webhook or HTTP values | No shell anywhere on Sereno's side (`NSUserUnixTask` does no expansion, §2); one value = one argv entry; types, patterns and ranges from the header; leading `-` refused; control characters refused; joined `--flag=value` form available; lint flags `eval`/`-c`/unquoted `$@` | A wrapper or program that itself treats an argument as code (`eval "$1"`, a program's own template language) is the script's bug; the default string pattern and the lint reduce it |
| **Option injection** | Leading `-` refused for every type, including after rendering | A program that treats non-dash values specially (`@file` syntax) — the default pattern allows `@`; the guide says to declare a tighter pattern |
| **Confused deputy: a Flow, an import, a webhook or MCP adds or approves a command** | Sereno never writes the folder (rule vii; sandbox in Phase 3); approval only from the Settings gesture + `deviceOwnerAuthentication`; no `AppRuntime` path reaches `approveCommand` from MCP (a test asserts the MCP tool table and handlers never call it); imported, pasted and MCP-saved Flows arrive disabled (ADR 0036, 0039) | An imported or MCP-written Flow may call an **already approved** command with parameters inside the header's rules once the owner enables it. The import sheet and canvas name the script (D-168); the header bounds what can be passed |
| **TOCTOU between the hash check and execution** | The bridge hashes the file from an `O_NOFOLLOW` descriptor and starts the task in the same call; it re-`lstat`s after completion and compares device, inode, size, mtime and ctime with the pre-run `fstat`; a mismatch fails the step `command_changed_during_run`, discards output and revokes the approval | `NSUserUnixTask` takes a URL, not a descriptor, so a writer running as the user can swap the file in the microseconds between hash and exec and swap it back before the post-check. That attacker can equally edit `~/.zshrc` or the program the wrapper execs; same-user code is out of scope, as in ADR 0038 §5 |
| **Symlinks** | Entries that are links are refused (status "Other files: a link"); the bridge opens with `O_NOFOLLOW` and refuses non-regular files at run time | The folder itself is used as the API returns it; if the user replaces it with a link, that is the user's choice |
| **File replaced or edited while running** | The wrapper convention `exec`s on its first command, so the shell stops reading the file almost at once; the post-run identity check fails the step and revokes approval | A long script in the folder that is edited mid-run may execute a mix of old and new lines before the post-check notices; the output is discarded but the side effects happened |
| **Approval store tampering** | HMAC with a Keychain key (§8); table excluded from backups, Data and MCP | Same-user code that obtains the key through a Keychain prompt the owner accepts |
| **Program behind the wrapper changes** (Homebrew upgrade, malware edits `/opt/homebrew/bin/speedtest`) | Stated in the approval sheet and guide; Python-in-folder form pins more | Not detectable by a sandboxed app; accepted |
| **Output size, slow or hung scripts (DoS)** | 1 MiB stdout cap, 8 KiB stderr tail with a 4 MiB read cap, timeout, one run per command, 4 at once app-wide, existing per-Flow serial runner | A hung script cannot be killed by Sereno; it keeps that command busy until it exits (shown in Settings, with Activity Monitor named) |
| **Secrets leaking into scripts or logs** | No credential in parameters (validator and runtime), no environment property, no stdin; argv and output never logged; run records local | A script prints a secret it read itself; it lands in run history like any HTTP body a Flow fetched |
| **Exfiltration through output** | Output goes only where the Flow sends it (PRD §5: nothing leaves unless a Flow says so) | As for HTTP Request |

**Logging rules** (restated as test assertions): no `os.Logger` call in `RunCommandExecutor`, `CommandCatalog`,
`BridgeCommandHost` or `ScriptsFolder.swift` interpolates params, argv, stdout, stderr, header text or file
contents; slugs are `.private`.

**App Review guideline 2.5.2.** 2.5.2 forbids an app to "download, install, or execute code which introduces or
changes features or functionality of the app". Sereno's position: it ships no scripts, downloads none, writes none,
and offers no way to fetch one; Run Command executes only files the user placed in the Apple-designated Application
Scripts folder, through `NSUserUnixTask`, the API Apple provides for sandboxed apps to run user-supplied scripts
outside the sandbox (header comment, §2). The app is fully functional with the folder empty; the feature does not
change the app, it runs the user's own tools on the user's request, as Automator-style "run script" features do.
Review risk is App Review's discretion; the fallback is a build setting that compiles Run Command out of a Mac App
Store build (the palette hides the type and the importer reports `run_command` as needing a build with commands).
Proposed review-notes wording:

> Sereno can run scripts that the user writes and places in Sereno's Application Scripts folder
> (~/Library/Application Scripts/<bundle id>), using NSUserUnixTask. Sereno does not include, download, create or
> modify any script, and cannot write to that folder. Each script must be approved by the user with Touch ID or
> their password before it runs, and again after any change. The feature is optional; with the folder empty the
> app is fully functional. To try it: create the example shown in Settings › Commands, approve it, and add a
> "Run Command" step to a Flow.

### 10. UI, import, MCP

**Settings › Commands** (D-163, D-164, D-165): a new pane after Approval channels, before MCP; folder row with Open
Scripts Folder and the path; empty state with numbered steps and a copyable Terminal command that creates an
example and runs `chmod +x`; one row per file with status, Approve…, Test run, Reveal in Finder; "Other files" for
names that are not commands. Folder changes are picked up when the pane appears, on app activation and before
every run (the bridge re-hashes anyway).

**Inspector** (D-166): the picker lists Ready commands; parameters come from the header; the ⓘ tooltip reads "Only
scripts you put in Sereno's scripts folder can run. Sereno can't add or change them."; Test runs the script for
real with the sample event and feeds autocomplete.

**Run history** (D-167), **import sheet and canvas** (D-168), **node and palette** (D-169).

**MCP** (ADR 0039, amended: eleven tools). A new read-only tool **`list_commands`**: input none; result
`commands: [{ name (the slug), title, description, output, timeout_seconds, params: [{ id, type, required,
default, min, max, pattern, enum, flag, help }], status ("ready" | "needs_approval" | "changed" |
"not_executable" | "invalid"), issue_line (number or null) }]`. No file contents, no hash, no path, no stderr, no
last-run output. There is no approve, run, test, reveal or write tool, and none may be added without a new ADR.
`validate_flow` and `create_or_update_flow` accept `run_command` through `FlowFormat.decode`; inside the app the
validator adds catalog findings (below). Saved Flows stay disabled.

**FlowFormat.** `run_command` joins the `type` enum (format version stays 1: additive). `FlowValidator`, which
knows no folder: `command` matches the slug rule; `params` is an object whose keys match the id rule and whose
values are strings, numbers or booleans; a credential reference in any value is an error (`credential_misuse`). The
app's validator (inspector, import sheet, MCP `validate_flow`) adds, from the catalog: `command_unknown` and
`command_not_ready` (warnings: catalogs are per Mac and a document travels), `command_param_unknown` (warning),
`command_param_missing` and literal values failing the rules (warnings in documents, errors in the inspector). The
`sereno-validate` command checks only the document rules. `appMinVersion(for:)` returns the next minor app version
when any action is `run_command`. `SecretRedactor` is unchanged: configs carry a slug and parameter values, and a
credential cannot be among them.

### 11. Docs, skill, fixtures (planned; written with the build, not in this change)

- **`docs/guides/run-command.md`**, also the in-app guide `run-command` (D-147 catalog, opened from Settings ›
  Commands "How to write a script ›"): what the folder is and why only it; the four steps; the wrapper convention
  with the speed-test example; the header reference (every key, type, option, the argv table); "Why full paths";
  the execute bit; Python in the folder vs a wrapper, with the pinning consequence; what approval does and does not
  pin; secrets (read them in the script, never pass them); timeouts and that Sereno cannot stop a stuck script;
  troubleshooting by status word and error code.
- **Skill** (ADR 0036, same change as the build): `references/actions.md` becomes "The thirteen actions" with the
  `run_command` table, the emitted shape and the error codes; a new `references/run-command.md` with the header
  grammar so the assistant can draft a wrapper **for the user to place**; `SKILL.md` safety rules: never invent a
  command slug (use MCP `list_commands` or ask), never put a credential or secret in `params`, never tell the user
  to weaken a pattern to fit untrusted input, say that the user must place the file, `chmod +x` it and approve it
  in Settings; example `references/examples/speedtest.flow.json` (§12), asserted by `SkillExamplesTests`.
- **Fixtures:** `Fixtures/scripts/ookla_speedtest` (the §12 wrapper), `Fixtures/scripts/hello` (the Settings
  example), `Fixtures/scripts/invalid/` (one file per header error, with the expected line and message, driving
  `CommandHeaderTests`), `Fixtures/samples/speedtest.flow.json`, `Fixtures/runner/ookla-output.json` (a captured
  result with invented server and ISP names) for executor tests; `Fixtures/README.md` gains the entries.

### 12. The speed test, end to end

**The wrapper**, `~/Library/Application Scripts/<bundle id>/ookla_speedtest`, mode 755:

```zsh
#!/bin/zsh
# sereno: name = Ookla speed test
# sereno: description = Measures download, upload and ping with Ookla's CLI
# sereno: output = json
# sereno: timeout = 120
# sereno: param server_id = integer, optional, min 1, flag --server-id=
# sereno: help server_id = An Ookla server number. Leave empty for the nearest server.
exec /opt/homebrew/bin/speedtest --format=json --accept-license --accept-gdpr "$@"
```

(`/usr/local/bin/speedtest` on an Intel Mac. With `server_id` empty argv is empty; with 1234 it is
`--server-id=1234`.)

**The Flow** ("ISP speed test"):

| Step (slug) | Type | Config |
|---|---|---|
| `every_30_min` | Schedule | `mode: cron`, `expression: "0,30 * * * *"`, `catch_up: false` |
| `speedtest` | Run Command | `command: "ookla_speedtest"`, `params: {}` |
| `result` | Transform | `mode: build`, the template below |
| `save` | Store | `table: "isp_speedtests"`, `mode: insert`, `row: "{{ result }}"` |
| `slow` | Condition | `{{ result.download_mbps }}` `<` `200` |
| `alert` | Notify (on `slow` → `true`) | title "Internet is slow", body below |
| `failed` | Notify (on `speedtest` → `error`) | title "Speed test failed", body "{{ speedtest.error.message }}" |

The `alert` body: `Download {{ result.download_mbps }} Mbps, upload {{ result.upload_mbps }} Mbps
({{ result.isp }}, {{ result.server_name }}).` (one line in the config).

**The Transform** (`bandwidth` is bytes per second in Ookla's JSON; `packetLoss` is absent when Ookla could not
measure it, which gives `null`):

```json
{
  "measured_at":          "{{ speedtest.output.timestamp }}",
  "download_mbps":        "{{ (speedtest.output.download.bandwidth * 8 / 1000000) | round: 2 }}",
  "upload_mbps":          "{{ (speedtest.output.upload.bandwidth * 8 / 1000000) | round: 2 }}",
  "ping_ms":              "{{ speedtest.output.ping.latency }}",
  "jitter_ms":            "{{ speedtest.output.ping.jitter }}",
  "packet_loss_pct":      "{{ speedtest.output.packetLoss }}",
  "download_latency_iqm": "{{ speedtest.output.download.latency.iqm }}",
  "upload_latency_iqm":   "{{ speedtest.output.upload.latency.iqm }}",
  "isp":                  "{{ speedtest.output.isp }}",
  "server_id":            "{{ speedtest.output.server.id }}",
  "server_name":          "{{ speedtest.output.server.name }}",
  "server_location":      "{{ speedtest.output.server.location }}",
  "result_id":            "{{ speedtest.output.result.id }}",
  "result_url":           "{{ speedtest.output.result.url }}"
}
```

Each value is a whole-template field, so numbers stay numbers (TEMPLATE §1) and the Store table gets numeric
generated columns for charts. The owner's existing rows can be brought over with the Data section's CSV import into
`isp_speedtests` using the same field names.

## Consequences

### Positive

- Anything the owner can do in Terminal can feed a Flow, without Sereno gaining a language, a shell or a plugin
  system, and the same design works in a sandboxed Mac App Store build.
- The allowlist is a folder the user controls with Finder; the app has no code path that can grow it.
- Every run is pinned to a file the owner reviewed and approved with Touch ID; a change is visible ("Changed since
  approval") and stops runs instead of silently running new code.
- FlowServices and every package stay free of process creation; the one exception is one bridge file, checked by CI.

### Negative / risks

- The approval pins the wrapper, not the program; a Homebrew upgrade changes behaviour unnoticed (§4).
- Sereno cannot kill a stuck script; a hang blocks that command until it exits (§6).
- Exit status, environment, working directory and TCC attribution under `NSUserUnixTask` are undocumented and must
  be measured (open questions 1–3, 5).
- Scripts run unsandboxed as the user; a careless script is as dangerous as any shell script the user runs. The
  feature makes that power reachable from triggers, including webhooks, bounded by the header's rules.
- App Review may still object; the compile-out fallback exists (§9).
- The thirteenth type adds a pane, an inspector schema, a bridge surface, a migration and an MCP tool.

### Work breakdown (one `p1/<task>` branch each, in order)

1. FlowEngine: `ActionType.runCommand`, `RunCommandConfig`, `CommandHeader`, `CommandArguments`, tests at 100 %.
2. FlowFormat: schema enum, validator rules, `appMinVersion`, skill references and examples (ADR 0036 rule).
3. FlowStore: `command_approvals` migration and repository.
4. FlowServices: `CommandHost`, `CommandCatalog`, `CommandApprovals`, `RunCommandExecutor`, MCP `list_commands`,
   app-side validator findings; `FakeCommandHost` tests.
5. App: bridge v6 `ScriptsFolder.swift`, `BridgeCommandHost`, `HostServices.authenticateOwner`;
   `check-imports.sh` rules (v) and (vii).
6. FlowUI: Settings › Commands, the inspector schema, run-history rendering, import sheet section, node.
7. Docs: the guide, DESIGN lines for D-163..D-169, CHANGELOG, Fixtures.
8. Spike before 5 lands: a sandboxed build of a throwaway Catalyst app with the same bridge, answering open
   questions 1–5.

### Test plan (beyond the per-section tests above)

- `CommandHeaderTests`: every row of the grammar, every invalid case with its line, the leading-block rule, CRLF,
  `/usr/bin/env`, Mach-O magic, 256 KiB, Python shebang with `-I`.
- `CommandArgumentsTests`: the argv table, leading `-` after rendering, control characters, patterns, ranges,
  enums, booleans with and without flags, decimal formatting, required/optional/default, undeclared keys.
- `RunCommandExecutorTests` (FakeCommandHost): each error code; timeout leaves the command busy until the fake
  completes; second run `command_busy`; 1 MiB + 1; stderr tail; JSON/text/none; changed-during-run revokes; the
  approval hash re-checked; no logger call carries a value (a recording logger).
- `CommandApprovalsTests`: MAC verifies, a hand-edited row or a wrong key is "Needs approval", backup excludes the
  table.
- `MCPToolsTests`: eleven tools in fixed order; `list_commands` shape; no handler references `approveCommand`.
- `check-imports.sh` self-test: a planted `Process(` in a package and `NSUserUnixTask` outside the bridge file fail.
- Hands-on (owner): the speed-test Flow for a day beside the launchd job; approve, edit the wrapper, see "Changed
  since approval" and a refused run, re-approve; Not executable; an invalid header; a symlink; Test run.

## Alternatives considered

- **`Process`/`posix_spawn` from FlowServices** — rejected: forbidden in the sandbox, banned by ADR 0016/0018, and
  would make the Mac App Store build a rewrite.
- **`NSUserUnixTask` from the Catalyst app or a package** — impossible: `API_UNAVAILABLE(ios)` (§2).
- **A privileged helper or `SMAppService` launch agent that runs programs** — rejected: a second executable with
  broad power, not allowed to do this in a sandboxed App Store app, and App Review 2.5.2 exposure is worse.
- **Shortcuts as the runner (Run Shell Script inside a Shortcut)** — rejected for v1: Sereno would need to run a
  shortcut (another user-scripts path, `NSUserAutomatorTask`/URL schemes), output plumbing is poor, and the owner
  asked for a direct design. Can be revisited as a separate idea.
- **A command allowlist edited inside Sereno** (a path, a list of flags) — rejected: the app would be the thing
  that grows the allowlist, and a confused deputy (import, MCP, webhook) could reach that code path; in the sandbox
  it could not run the program anyway.
- **Allow a shell string with templates** — rejected: injection by construction.
- **Executing the file to learn its parameters (`--sereno-describe`)** — rejected: running code before approval.
  The header is read as text.
- **Approval stored in plain SQLite** — rejected for the MAC (§8). **Approval stored only in the Keychain** —
  workable, but the diff content and listing are simpler in FlowStore with the key in the Keychain.
- **Keep approvals of every past hash** — rejected: reverting to old content should be a fresh decision.
- **`.sh`/`.py` extensions allowed, slug = name minus extension** — rejected (§4): collisions and a false hint that
  the extension matters.

## Open questions (with recommended answers)

1. **Exit status.** Does `NSUserUnixTask` report a non-zero exit as an error, and is the status recoverable from
   the `NSError`? *Recommend:* measure in the spike (exit 0, 1, 2, 137, a signal). If the status is not exposed,
   keep `exit_code: null`, treat any error as `command_failed`, and document that a wrapper wanting a detailed
   status prints it in its JSON.
2. **Environment and working directory.** *Recommend:* the spike prints `env` and `pwd`; document what is found in
   the guide; the convention (absolute paths, no reliance on cwd) stays regardless.
3. **Does it work in a sandboxed Catalyst process through a dynamically loaded macOS bundle, with Hardened Runtime
   and no extra entitlement?** *Recommend:* the spike in work item 8, before the bridge work merges. If it fails,
   this ADR returns to Proposed with the finding.
4. **Who creates the folder.** In the MVP build `create: true` would work, but the sandbox may forbid it.
   *Recommend:* never create it from the app (keeps MVP behaving as sandboxed, ADR 0018); the Terminal command in
   the empty state runs `mkdir -p`; the spike checks whether the system creates the folder for a sandboxed app,
   and if so the empty state drops the `mkdir`.
5. **TCC attribution.** If a script touches Documents, Desktop or the camera, which app does the prompt name?
   *Recommend:* measure; document in the guide. Speed test needs no TCC.
6. **Approval when the Touch ID setting is off or unavailable.** *Recommend:* always authenticate for an approval
   (§7), ignoring the ADR 0038 switch; disable Approve when the policy cannot be evaluated.
7. **Should enabling a Flow that contains Run Command count as a sensitive gesture (ADR 0038 §2)?** *Recommend:*
   no; the script approval already says "may run whenever a Flow asks", and the header bounds parameters. Revisit
   if the owner wants webhook-triggered Flows with Run Command to prompt on enable.
8. **Negative numbers.** The leading-`-` rule makes them inexpressible. *Recommend:* keep it in v1; if needed,
   allow them only through the joined `--flag=` form, where the argv entry starts with the flag.
9. **Queue instead of `command_busy`?** *Recommend:* no queue in v1; a 30-minute schedule never collides, and a
   queue behind a hung script would grow without bound.
10. **Run Command in a Mac App Store build if review objects.** *Recommend:* argue the §9 position first; keep the
    compile-out build setting ready.
11. **Store the approved file content (for the diff)?** *Recommend:* yes (§8); it is the owner's own file, local,
    excluded from backups and MCP. If the owner prefers not to keep it, the sheet shows the current file only.
12. **Lint as warnings, or refuse `eval`?** *Recommend:* warnings; Sereno cannot parse shell reliably and a false
    refusal would push users to obfuscate.

## Note 2026-12-06 (security review)

Correction to §8: the key lives in the data-protection Keychain, which shows no prompt. Another process cannot
read it because the item is bound to Sereno's code signature (team and access group), not because macOS asks.
A process running as the user that cannot read the key still cannot forge a valid row; it can only delete rows
(which revokes) or copy one and put it back later, which the key rotation below stops.

An independent review of the built feature found six issues, all fixed in one change:

1. **Leading dash judged on bytes.** A parameter value is refused when its first UTF-8 byte is `-` (a grapheme
   check let `"-\u{301}rf"` and `"-\u{200D}x"` through), and when its first scalar is a combining mark (M*) or a
   format character (Cf): "Can't start with an accent or an invisible character." (`CommandParamRule.leadingMark`).
2. **Slot wait re-checked.** A run that waited for one of the four slots looks the command up again once it has
   the slot: it must still be Ready, at the same SHA-256 as the first check, with an approval store attached
   (runtime not stopped); else the slot is released and the run fails `command_not_approved` /
   `command_changed` without reaching the host.
3. **Key rotation on revoke.** Every revoke (the button, and the automatic one after
   `command_changed_during_run`) deletes the row, then replaces the HMAC key and re-seals every remaining record
   that verifies under the old key (others are deleted). A saved copy of a revoked row no longer verifies.
   Approve and revoke run one at a time. Fail closed: if the old key cannot be read or the new one cannot be
   stored, no record validates for the rest of the session, the remaining rows are deleted (best effort), and
   the next approval mints a new key first.
4. **Cheaper listing.** The bridge members are synchronous and main-actor by contract (ADR 0028), so the scan
   stays on the main thread; instead `scriptsListing()` lists at most the first 256 entries by name (the rest are
   left out, counted in one log line) and answers an unchanged regular file (same `st_dev`, `st_ino`, `st_size`,
   mtime, ctime as when it was read) from a cache. `readUserScript(_:)` and the pre-run hash in `runUserScript`
   always read the file again. `CommandCatalog.snapshot()` is coalesced: calls made during a scan share one later
   scan, so a burst of runtime events costs at most two scans. Moving the scan off the main thread needs a
   completion-based bridge member (a later bridge version).
5. **Invisible characters.** A file containing a bidi override or isolate (U+202A–202E, U+2066–2069), a
   zero-width or direction mark (U+200B–200F), U+2028, U+2029, U+0085, U+FEFF (a leading BOM included) or a C0
   control other than tab and line feed is Invalid ("Line N: invisible or direction-changing character
   (U+XXXX)."), so it cannot be approved.
6. **Import guard.** `scripts/check-imports.sh` rule (viii) also refuses `dlsym` of a spawn/exec/fork/system
   symbol, `NSClassFromString` of a task class (including the `"NSTa…"` prefix), `openApplication`, `LSOpen*`,
   `OSAScript` and `NSAppleEventDescriptor`, and allows `NSWorkspace` open / `activateFileViewerSelecting` only in
   `App/macOSBridge/ScriptsFolder.swift`. Names built by string concatenation are out of scope.

## Related

ADR 0003 and 0005 (no language; the set grows to thirteen), 0011 (no App Store for MVP; this keeps Phase 3 open),
0016 and 0018 (the process rule, amended in §3), 0019 (no secrets passed; the approval key is a Keychain item),
0022 (typed rendering of parameters), 0023 (step records, timeouts), 0026 §4 (`credential_misuse`), 0028 (bridge
v6), 0029 (approvals stay out of backups), 0036 (skill in the same change), 0038 (owner authentication; §7 always
prompts), 0039 (`list_commands`, the eleventh tool; still no run or approve), 0040 (the precedent for a new type).
D-11, D-105, D-124, D-129, D-133, D-147; new D-163 to D-169.

## PRD sentences this ADR needs (old → new; the PRD is not edited here)

The PRD today still reads eleven types: ADR 0040's PRD sentences (its last section) are not applied yet. The new
text below counts Approval and Run Command; if ADR 0040's sentences land first, apply these over them (its §7
heading and §7.3 lines are replaced by these).

1. §1, row D5.
   Old: `| D5 | Exactly 11 action types (§7). Everything else is a plugin later. | Minimalism: a few building blocks an enthusiast learns in an afternoon. |`
   New: `| D5 | Exactly 13 action types (§7): the MVP's 11, Approval (ADR 0040) and Run Command (ADR 0042). The set stays closed; there is no plugin mechanism and no scripting language. | Minimalism: a few building blocks an enthusiast learns in an afternoon. |`
2. §5.4, the clause "no shelling out;".
   Old: `no shelling out;`
   New: `no shelling out: the app never creates a process (\`Process\`, \`NSTask\`, \`posix_spawn\` and the like are forbidden), with one exception, the Run Command action (§7.2 A10), which runs only an executable file the user placed in Sereno's Application Scripts folder, through Apple's \`NSUserUnixTask\` in the AppKit bridge, after the owner approved that file's exact contents (ADR 0042); the app never writes to that folder;`
3. §7, the heading.
   Old: `## 7. Action specification (the 11)`
   New: `## 7. Action specification (the 13)`
4. §7.2, after the A9 Approval block (or after A8 Send to Flow if ADR 0040's sentences are not applied), before §7.3:
   ```
   **A10. Run Command**
   - Config: `command` (the slug of an executable file in Sereno's Application Scripts folder, `~/Library/Application Scripts/<bundle id>/`; the file name is the slug), `params` (values for the parameters the file's `# sereno:` header declares; templated; typed and checked; a value never starts with `-`; never a credential) — 2026-12-05, ADR 0042.
   - Emits: `{ "command", "params", "exit_code", "output" (parsed JSON, text or null, per the header), "stderr", "stderr_truncated", "duration_ms", "started_at", "file_sha256" }`.
   - Runs only a file the owner approved with Touch ID or the account password in Settings › Commands; a changed file is refused until approved again. No shell, no stdin, no environment from Sereno; stdout capped at 1 MiB; default timeout 120 s; one run at a time per command. Sereno never adds, changes or approves a command on behalf of a Flow, an import or the MCP server.
   ```
5. §7.3.
   Old: `### 7.3 Counted: 3 triggers + 8 actions = 11. No others in MVP.`
   New: `### 7.3 Counted: 3 triggers + 10 actions = 13 (ADR 0005 as amended by ADR 0040 and ADR 0042). No others.`
6. §15, the Phase 3 bullet, after "Before an App Store build, remove the SPI sleep-timer read (`SleepSettingsReader`, ADR 0028 §5 note, 2026-10-30)." add:
   `Verify Run Command in the sandboxed build and put the ADR 0042 §9 wording in the App Review notes.`
