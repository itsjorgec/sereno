# The thirteen actions: every config field

<!-- Mirrors the typed configs in Packages/FlowEngine/Sources/FlowEngine/Config/*.swift (the one validator), the
     common keys in Packages/FlowEngine/Sources/FlowEngine/Model/Action.swift and OnErrorPolicy.swift, the field
     labels in Packages/FlowUI/Sources/FlowUI/Inspector/ActionSchemas.swift, and the emitted shapes
     (`declaredOutputShape`). Capability slugs and values: Packages/DeviceKit/Sources/DeviceKit/Capability.swift.
     Regenerate this file whenever one of those changes (ADR 0036). Last synced 2026-12-06. -->

Every action is one entry of `actions[]`: `{ "slug", "type", "name", "config", "position", "notes"?, "enabled"? }`.
The `type` strings are exactly the thirteen below. `config` holds the fields of its type **plus** the common keys.
A `{{ … }}` string is accepted in any config field unless a row says otherwise; it is checked when rendered.

Defaults are what the engine uses when the key is absent. "Required" means the validator reports `invalid_config`
without it. Write JSON types as shown (a number is a JSON number, not `"60"`, unless a template).

## Common keys (every action, inside `config`)

| Key | Type | Default | Meaning |
|---|---|---|---|
| `on_error` | `"stop"` \| `"continue"` \| `"retry"` | `"stop"` | Stop the Run; carry on down `default` with the error event; or retry |
| `retry` | `{ "count": int, "backoff": "fixed" \| "exponential" }` | `{3, "exponential"}` | Read only with `on_error: "retry"` |
| `timeout_seconds` | number | `30` | Per-attempt timeout; bounds Send to Flow's `wait`. Delay ignores it |

Errors are events `{ "error": { "code", "message", "action" } }` sent out of the `error` port that every non-trigger
action has. Triggers have no input port and no error port.

## Ports and edges

`edges[]` entries are `{ "from": slug, "port": "default" | "true" | "false" | "approved" | "denied" | "error", "to": slug }`.
Every type emits on `default` except Condition (`true` / `false`) and Approval (`approved` / `denied`). `error`
exists on the ten actions, not on triggers. No edge
may point at a trigger; no self-edges; duplicates are warnings. Several edges from one port fan out (each successor
runs); several edges into one action fan in (it runs once per arriving event).

## Triggers (start a Run; no input)

### `device_event` — Device Event

Fires when a device capability changes or meets a condition.

| Key | Type | Required | Default | Notes |
|---|---|---|---|---|
| `device_id` | string | yes | | `"$device.<ref>"` (declared in `device_refs`) or `"any"` = every device in the Flow's home that reports `capability` |
| `capability` | string | yes | | A capability slug (table below) |
| `condition` | `"changed"` \| `"equals"` \| `"greater_than"` \| `"less_than"` \| `"between"` \| `"crosses_above"` \| `"crosses_below"` | no | `"changed"` | |
| `value` | any JSON | with every condition but `changed` | | `equals`: any JSON (`true`, `"open"`, `21`); ordering and crosses: a number; `between`: `[low, high]` numbers. A template here is rendered once at registration with no context: constants only |
| `debounce_ms` | int ≥ 0 | no | `0` | Quiet period before firing |
| `only_if_changed` | bool | no | `true` | Ignore an unchanged value reported again |
| `ignore_flow_writes` | bool | no | `false` | Drop a change a Flow's own Device Action wrote to this device within the last 5 seconds, so a Flow that reacts to a light does not react to its own write. A change by a person, a wall switch or another app still fires, except one that sets the same value within those 5 seconds (it cannot be told apart and is dropped too). Setting it `true` raises `requires.app_min_version` to `"0.3.0"` |
| `held_for` | duration | no | none | Fire once the condition has held this long: `"30s"`, `"10m"`, `"1h30m"` or a number of seconds, at least 1 s, no template. Only with `equals`, `greater_than`, `less_than` or `between`; not with `debounce_ms` > 0; not on `button` |

Emits `{ "device": { "id", "name", "room", "type" }, "capability", "capability_name", "value", "value_text",
"previous_value", "previous_value_text", "changed_at" }` (`changed_at` ISO-8601). Downstream, `trigger` is this event.

With `held_for`, the trigger fires once per stretch: a change that makes the condition true starts a hold (per device
for `"any"`), a change that makes it false cancels it, a change that keeps it true (26 → 27 above 25) does not restart
it, and nothing fires again until the condition has been false and true again. The event is the one above with
`value` the value now, `previous_value` the value before the hold started (`null` when unknown) and `changed_at` when
the hold started, plus `"held_since"` (ISO-8601, the same instant as `changed_at`) and `"held_for_seconds"` (a
number). If the value already matches when the Flow is enabled or the app starts, the hold starts then. Use it
instead of a trigger followed by a `delay` and a re-read: "light off for 10 minutes" is one run per real
ten-minute-off.

### `schedule` — Schedule

| Key | Type | Required | Default | Notes |
|---|---|---|---|---|
| `mode` | `"cron"` \| `"interval"` \| `"daily_at"` \| `"sunrise"` \| `"sunset"` | no | `"daily_at"` | |
| `expression` | string | for `cron`, `interval`, `daily_at` | | `cron`: five POSIX fields `"0 7 * * 1-5"` (no seconds, no `@` macros); `interval`: `"30s"`, `"5m"`, `"2h"`, `"1h30m"` or seconds, at least 5 s; `daily_at`: `"HH:mm"` 24-hour, two digits each |
| `offset_minutes` | int | no | `0` | Solar modes only; negative for before |
| `timezone` | string | no | system | an IANA name such as `"Europe/Madrid"`; omit it for the Mac's zone |
| `days_of_week` | `["mon", "tue", "wed", "thu", "fri", "sat", "sun"]` subset | no | `[]` = every day | Any case |
| `catch_up` | bool | no | `false` | Replay the single most recent missed occurrence after wake or relaunch |

Solar modes need a location in Settings › General (warning `location_required` otherwise). Emits
`{ "scheduled_for", "fired_at", "mode" }`.

### `webhook` — Webhook

An HTTP request to `http://127.0.0.1:8642/hooks/<path>` (port in Settings; loopback unless the user opts into LAN).

| Key | Type | Required | Default | Notes |
|---|---|---|---|---|
| `path` | string | yes | | Letters, digits and `- _ . ~ /` only |
| `methods` | `["GET","POST","PUT","PATCH","DELETE","HEAD"]` subset | no | `["POST"]` | Not empty |
| `secret` | string | no | none | The **name** of a credential holding the shared secret, checked as `X-Sereno-Secret` or `?secret=`. Never the value. Omit = Sereno generates one, named `webhook.<flow>.<trigger>`, in Credentials (the user copies it from the inspector behind Touch ID; it is never shown, ADR 0047); a secret is always required |
| `respond_with` | `"202 immediately"` \| `"wait for flow result"` | no | `"202 immediately"` | Waiting returns the Flow's `return_action` output or times out at 30 s |

A path is unique across **all** homes (one listener serves them all); a second Flow using it is the error `webhook_path_taken`.

Emits `{ "method", "path", "headers", "query", "body", "received_at" }` (`body` parsed when JSON, else a string).

## Actions

### `http_request` — HTTP Request

| Key | Type | Required | Default | Notes |
|---|---|---|---|---|
| `url` | string | yes | | `http` or `https` URL, or a template |
| `method` | `"GET"` \| `"POST"` \| `"PUT"` \| `"PATCH"` \| `"DELETE"` \| `"HEAD"` | no | `"GET"` | |
| `headers` | object of strings | no | `{}` | Values may be templates: `"Authorization": "Bearer {{ credentials.api_token }}"` |
| `query` | object of string / number / bool | no | `{}` | Added as `?name=value` |
| `content_type` | `"json"` \| `"form"` \| `"raw"` | no | `"json"` | How `body` is encoded |
| `body` | any JSON (`json`), object (`form`), string (`raw`) | no | none | Strings may be templates |
| `follow_redirects` | bool | no | `true` | |
| `fail_on_status` | string | no | `""` = never | `"4xx,5xx"` or codes `"404"`; otherwise a non-2xx is not an error |
| `insecure_tls` | bool | no | `false` | Accept bad certificates; the inspector warns |

Emits `{ "status", "headers", "body", "duration_ms" }` (`body` parsed when JSON, else a string).

### `device_action` — Device Action

| Key | Type | Required | Default | Notes |
|---|---|---|---|---|
| `mode` | `"set"` \| `"get"` | no | `"set"` | `set` writes and verifies; `get` reads live and never writes |
| `device_id` | string | one of the two | | `"$device.<ref>"`; `"any"` only in `get` (every device in the Flow's home) |
| `device_ids` | array of strings | one of the two | | Several devices; not empty; not with `device_id` |
| `capability` | string | yes | | `set`: a writable capability (★ in the table); `get`: any |
| `value` | any JSON or template | `set` only | | Must fit the capability's value kind (table) |
| `verify` | bool | no | `true` | `set` only: read back within 5 s |
| `transition_ms` | int ≥ 0 | no | none | `set` only, for capabilities with a fade |

Emits, `set`: `{ "device", "capability", "requested_value", "confirmed_value", "verified", "latency_ms" }`.
`get` with one `device_id`: a reading `{ "device": { "id", "name", "room", "type" }, "capability",
"capability_name", "value", "value_text", "previous_value", "observed_at", "error" }` (`error` null on success; a
device that does not answer within 5 s fails the step). `get` with `device_ids` or `"any"`: `{ "capability",
"capability_name", "readings": [reading, …], "count", "failed_count", "observed_at" }`; a device that does not
answer gives a reading with `value: null` and an `error`, and the step still succeeds.

### `condition` — Condition

| Key | Type | Required | Default | Notes |
|---|---|---|---|---|
| `match` | `"all"` \| `"any"` | no | `"all"` | |
| `rules` | array of `{ "left", "operator", "right"? }` | yes, not empty | | |

`operator`: `==`, `!=`, `>`, `>=`, `<`, `<=`, `contains`, `starts_with`, `ends_with`, `matches_regex`, `is_null`,
`is_not_null`, `in`. `is_null` / `is_not_null` take no `right`. Each side is a `{{ … }}` template or a literal; a
bare `true`, `false`, `null` or number string is typed, `"quoted"` text is a string. `matches_regex`'s right side is
the pattern verbatim and must compile. Output ports `true` and `false`. Emits `{ "result", "rules": [{ "left_value",
"right_value", "passed" }] }`.

### `transform` — Transform

| Key | Type | Required | Default | Notes |
|---|---|---|---|---|
| `mode` | `"build"` \| `"extract"` \| `"pick"` | no | `"build"` | |
| `template` | `build`: any JSON whose strings may be templates; `extract`: one `"{{ expression }}"`; `pick`: array of path strings | yes | | `pick` copies each path (`"fetch_weather.body.main.temp"`) into the output |

Emits the constructed JSON. A field that is exactly one `{{ }}` keeps the typed value (number, object, …).

### `delay` — Delay

| Key | Type | Required | Default | Notes |
|---|---|---|---|---|
| `duration` | string or number | one of the two | | `"30s"`, `"5m"`, `"2h"`, `"1h30m"`, seconds, or a template |
| `until` | string | one of the two | | ISO-8601 instant `"2026-10-02T18:30:00Z"` or a template |

Emits `{ "delayed_ms", "resumed_at" }`. Exempt from `timeout_seconds`; does not survive an app restart.

### `store` — Store

Writes rows to the user table `user_<table>` (created on first write). The only way a Flow writes data; a Flow
never contains SQL.

| Key | Type | Required | Default | Notes |
|---|---|---|---|---|
| `table` | string | yes | | `[a-z][a-z0-9_]*`, e.g. `"humidity"` |
| `row` | object whose strings may be templates, or one `"{{ expr }}"` rendering to an object | yes | | Top-level scalar keys become indexed columns; the first value's type fixes the column type |
| `mode` | `"insert"` \| `"upsert"` | no | `"insert"` | |
| `key_fields` | array of strings | with `upsert` | | Row fields that identify the row to replace |
| `each` | `"{{ expr }}"` rendering to an array | no | none | One row per element, `item` bound to it inside `row`, all in one transaction, at most 1 000 elements |

Emits `{ "table", "row_id", "inserted_at" }`; with `each` also `"row_ids"` and `"count"`.

### `notify` — Notify

| Key | Type | Required | Default | Notes |
|---|---|---|---|---|
| `title` | string | title or body | | Template allowed |
| `body` | string | title or body | | Template allowed |
| `sound` | string | no | `"default"` | `"default"`, `"none"` or a system sound (`"Glass"`, `"Ping"`, `"Submarine"`) |
| `actions` | array of strings | no | `[]` | Button labels; clicking does nothing yet |
| `channel` | `"macos"` | no | `"macos"` | The only channel |

Emits `{ "channel", "delivered", "notification_id" }`.

### `send_to_flow` — Send to Flow

| Key | Type | Required | Default | Notes |
|---|---|---|---|---|
| `target_flow` | string | yes | | The other Flow's slug, resolved in the caller's home only (warning `unknown_flow` when no such Flow exists in that home) |
| `payload` | any JSON whose strings may be templates | no | `{}` | Becomes the target's trigger event |
| `mode` | `"wait"` \| `"fire_and_forget"` | no | `"wait"` | `wait` emits the target's `return_action` output (bounded by `timeout_seconds`); `fire_and_forget` emits `{ "run_id" }` |

Calls nest at most 8 deep. A Flow that `wait`s on itself (its own slug as `target_flow`) saves without an error
(the validator only warns `approval_in_waited_flow` when that Flow contains an Approval) but the step fails with
`flow_cycle` every time it runs, so never write one (a Flow that must start itself again uses `fire_and_forget`,
8 deep at most). Cycles are a save-time warning and a run-time stop.

### `approval` — Approval

Pauses the Run until a person approves or denies, or the wait runs out. Ports: input, `error`, and two outputs,
`approved` and `denied` (edges use `"port": "approved"` / `"denied"`). A timeout is not a third port: it takes the
port `on_timeout` names and emits `decision: "timed_out"`. A document with an Approval needs
`requires.app_min_version` `"0.3.0"`.

| Key | Type | Required | Default | Notes |
|---|---|---|---|---|
| `channel` | string | no | `"mac"` | Slug of an approval channel set up in Settings › Approval channels on the user's Mac (`mac` always exists). An unknown slug fails the step with `approval_channel_unknown` |
| `title` | string, template | title or body | | The question's first line |
| `body` | string, template | title or body | | The question's text |
| `timeout` | duration or template | no | `"10m"` | `"30s"` to `"7d"` (the Delay grammar); outside that range is `invalid_config` |
| `on_timeout` | `"denied"` \| `"approved"` | no | `"denied"` | The port taken when nobody answers |
| `responders` | array of strings | no | `[]` | Vendor user ids who may answer (Slack `U…`, Discord user ids, Teams Entra object ids); `[]` means the channel's own list; ignored on `mac`. A non-`mac` channel with no responders anywhere fails the step |
| `labels` | `{ "approve": string, "deny": string }` | no | `{"Approve", "Deny"}` | Button titles, templates allowed, at most 24 characters |

Emits, on either port:

```json
{ "decision": "approved", "decided_by": { "channel": "slack", "id": "U0123ABCD", "name": "Ana" },
  "decided_at": "2026-11-28T15:42:07Z", "waited_ms": 48210, "comment": null, "channel": "slack-home" }
```

`decision` is `approved`, `denied` or `timed_out`; `decided_by` is `null` on a timeout and
`{ "channel": "mac", "id": null, "name": "This Mac" }` on the Mac; `comment` is always `null` for now. Downstream use
`{{ ask.decision }}`, `{{ ask.decided_at }}` (slug `ask` here).

Rules for the text. The person sees the rendered `title`, `body`, `labels`, the Flow's name and "Sereno", nothing
else. **Never put a device id, a credential name or a table name in `title`, `body` or `labels`**; name the device
with `{{ trigger.device.name }}`, which is the Flow deciding what leaves the Mac. Never put a `$credential:` or
`{{ credentials.… }}` value in them (`credential_misuse`). Text over 2,000 characters is cut. An Approval never counts
as the user's confirmation for a sensitive write (SKILL.md §6). A Flow that is the `target_flow` of a `wait` call
gets the warning `approval_in_waited_flow` when it contains an Approval: prefer `fire_and_forget`, or put the
Approval in the caller. A `notify` `actions[]` button is not an approval surface.

### `run_command` — Run Command

Runs one executable script the **user** placed in Sereno's scripts folder (`~/Library/Application
Scripts/<Sereno's signing id>/`, shown in Settings › Commands) and approved there with Touch ID or their password
(ADR 0042). Ports: input, `default`, `error`. A document with a Run Command needs `requires.app_min_version`
`"0.5.0"`.

| Key | Type | Required | Default | Notes |
|---|---|---|---|---|
| `command` | string | yes | | The command slug = the script's file name: `[a-z][a-z0-9_]{0,47}`, no extension (`"ookla_speedtest"`, never `"ookla_speedtest.sh"` or a path) |
| `params` | object | no | `{}` | Parameter id (`[a-z][a-z0-9_]{0,31}`) → a string, number, boolean or `{{ }}` template; `null` or `""` counts as not set. Only the ids the script's header declares are used |

`timeout_seconds` can only **lower** the script's own `timeout` (header default 120 s); the effective limit is the
smaller one, so set `timeout_seconds` to at least the header's value (the common default 30 would cut a 120 s script
short). Set `on_error: "retry"` only when the user asks: a retry runs the script again.

Emits on `default`:

```json
{ "command": "ookla_speedtest", "params": { "server_id": 1234 }, "exit_code": 0,
  "output": { "type": "result", "download": { "bandwidth": 61234567 } },
  "stderr": "", "stderr_truncated": false, "duration_ms": 31204,
  "started_at": "2026-12-05T15:30:00Z", "file_sha256": "3f2a…e81b" }
```

`output` is the parsed JSON for a script whose header says `output = json`, the text (one trailing newline removed)
for `text`, `null` for `none`. `exit_code` may be `null`. There is no declared shape for `output`: read the fields the
user's program prints (`{{ speedtest.output.download.bandwidth }}`).

Errors (out of the `error` port, `{{ <slug>.error.code }}` / `.message`):

| Code | When |
|---|---|
| `command_unavailable` | This build cannot run scripts |
| `command_unknown` | No valid script with that slug in the folder |
| `command_not_approved` | The script is not approved in Settings › Commands |
| `command_changed` | The file changed since it was approved (approve it again) |
| `command_not_executable` | The execute bit is off (`chmod +x`) |
| `command_invalid` | The `# sereno:` header does not parse |
| `command_param_invalid` | A value fails its declared type or rules (names the parameter, never the value) |
| `credential_misuse` | A `{{ credentials.… }}` or `$credential:` value in a parameter |
| `command_busy` | The same script is still running |
| `command_timeout` | No exit within the effective timeout (Sereno cannot stop the script; it stays busy until it exits) |
| `command_failed` | The script failed (non-zero exit when known) |
| `command_output_invalid` | `output = json` and stdout is not one JSON value |
| `command_output_too_large` | stdout passed 1 MiB |
| `command_changed_during_run` | The file changed while it ran; output dropped, approval revoked |

What the validator checks in a document: `command` matches the slug rule; `params` is an object of scalars or
templates with valid ids; a credential in any value is an **error** `credential_misuse` (the Flow will not import).
`sereno-validate` cannot see the user's folder. Inside the app (inspector, import sheet, MCP `validate_flow`) a
script that is not there or not approved, a `params` key the header does not declare, a missing required parameter
or a literal value that breaks the header's rules is a **warning**: the Flow still imports, disabled.

**Parameter values** (checked when the step runs): a scalar; no control characters; at most 1,024 bytes; **never
starts with `-`** (so negative numbers cannot be passed), nor with an accent or invisible character; a string matches the header's `pattern`, or by default only
letters, digits, spaces and `. _ : / @ + -`, at most 256 characters; integers have no fraction; booleans are
`true`/`false`; an enum value is one of its members. Each value is one argument; there is no shell, no stdin and no
environment from Sereno, and **never a secret**: a script that needs a token reads it itself (the `security` tool,
its own config file).

#### The folder and the wrapper convention (for drafting a script the user places)

Never invent a command slug: use MCP `list_commands` when it is connected (SKILL.md §11), else ask the user what
their script is called. When the user wants a new command, you may draft the file for **them** to save: one file per
command, named the slug, no extension, kept a small **wrapper** that `exec`s the real program by absolute path with
fixed flags and passes the parameters on with a quoted `"$@"`:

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

A valid file, in the order Sereno checks: a regular file (not a link); at most 256 KiB, UTF-8, LF line endings;
line 1 is `#!` plus an **absolute** interpreter path with at most one argument (`/usr/bin/env` is refused, and so is
a compiled binary); the header parses and has a `name`; the owner execute bit is set. Use absolute paths for every
program (`/opt/homebrew/bin/…` on Apple silicon, `/usr/local/bin/…` on Intel): the script's `PATH` is minimal and
has no Homebrew. Sereno reads the header as text and never runs a file to learn about it.

Header grammar: lines in the leading comment block (line 2 up to the first line that is neither blank nor a comment)
that start exactly with `# sereno:`; a `# sereno:` line after the first command makes the file invalid. Spaces
around `=` and `,` are trimmed; keys are lowercase; at most 64 header lines of 500 characters. A file containing an
invisible or direction-changing character anywhere (bidi controls, zero-width characters, U+2028/2029, U+0085, a
BOM, a control character other than tab) is invalid and cannot be approved.

```
# sereno: name = <text>                    required, 1–60 characters
# sereno: description = <text>             optional, up to 200
# sereno: output = json | text | none      default text
# sereno: timeout = <seconds>              1–3600, default 120
# sereno: param <id> = <type>[, <option>]… 0–16 parameters, in argv order; id [a-z][a-z0-9_]{0,31}
# sereno: help <id> = <text>               inspector help for a declared param, up to 200

type   = string | integer | number | boolean | enum(a|b|c)    enum: 2–32 unique members of [A-Za-z0-9_.:]
option = required | optional                                  default required
       | default <literal>                                    implies optional; must pass the param's rules
       | min <n> | max <n>                                    integer/number: value; string: length
       | flag <flag>                                          -x, --name, or --name= (joined form)
       | pattern <regex>                                      string only; LAST option, rest of the line, ≤ 200
```

Argv, in declaration order (a parameter with no value and no default adds nothing): positional `v` → `v`;
`flag --server-id` → `--server-id`, `v`; `flag --server-id=` → `--server-id=v` (one entry); boolean with a flag →
the flag for `true`, nothing for `false`; positional boolean → `true` / `false`. Sereno never adds `--`. A required
positional parameter may not follow an optional positional one. A Python script may hold its code in the file itself
(`#!/opt/homebrew/bin/python3 -I`; `# sereno:` lines are Python comments), which pins the whole logic in the
approval; a wrapper pins only itself, not the program it execs (a Homebrew upgrade changes behaviour unnoticed).

Rules when you draft one:

- **Never** write a Flow (or suggest one) that creates, edits, moves or `chmod`s files in the scripts folder, or
  that uses HTTP Request, a webhook or any other step to get a script there. Sereno cannot write the folder and a
  Flow must never try; only the user adds a command.
- Say that the **user** must save the file in the folder (Settings › Commands › Open Scripts Folder), run
  `chmod +x` on it, read it and approve it in Settings › Commands; until then the step fails `command_unknown` or
  `command_not_approved`. Never tell the user to approve a file they have not read.
- No `eval`, `sh -c`, `bash -c`, unquoted `$@` / `$*` or relative `exec` in a wrapper: they turn arguments back into
  code. Declare a tight `pattern` for any string that comes from a webhook, an HTTP response or a device; never tell
  the user to loosen a pattern so untrusted input fits.
- Never put a credential, token or password in `params` or in the script text; the script reads its own secret.

## Capability slugs (`capability` fields, `device_refs[].capabilities`)

★ = writable with Device Action `set`. Values are what `value` must be and what `trigger.value` holds.

| Slug | Value | | Slug | Value |
|---|---|---|---|---|
| `on_off` ★ | bool | | `fan_speed` ★ | number 0–100 (%) |
| `brightness` ★ | number 0–100 (%) | | `fan_direction` ★ | `"clockwise"` \| `"counter_clockwise"` |
| `color_temperature` ★ | number (K) | | `oscillate` ★ | bool |
| `color_hsb` ★ | object | | `fan_mode` ★ | `"manual"` \| `"auto"` |
| `temperature` | number (°C) | | `target_temperature` ★ | number 10–38 (°C) |
| `humidity` | number (%) | | `thermostat_mode` ★ | `"off"` \| `"heat"` \| `"cool"` \| `"auto"` |
| `motion` | bool | | `thermostat_state` | `"off"` \| `"idle"` \| `"heating"` \| `"cooling"` |
| `contact` | `"open"` \| `"closed"` | | `heating_threshold` ★ | number 0–25 (°C) |
| `occupancy` | bool | | `cooling_threshold` ★ | number 10–35 (°C) |
| `lock` ★ | `"secured"` \| `"unsecured"` \| `"jammed"` \| `"unknown"` | | `target_humidity` ★ | number 0–100 (%) |
| `target_position` ★ | `"open"` \| `"closed"` | | `humidifier_threshold` ★, `dehumidifier_threshold` ★ | number 0–100 (%) |
| `current_position` | `"open"` \| `"closed"` \| `"opening"` \| `"closing"` \| `"stopped"` | | `humidifier_mode` ★ | `"auto"` \| `"humidify"` \| `"dehumidify"` |
| `battery` | number (%) | | `humidifier_state` | `"off"` \| `"idle"` \| `"humidifying"` \| `"dehumidifying"` |
| `power_state` | `"on"` \| `"off"` | | `position` ★, `percent_open` | number 0–100 (%) |
| `air_quality` | `"excellent"` \| `"good"` \| `"fair"` \| `"inferior"` \| `"poor"` | | `position_state` | `"closing"` \| `"opening"` \| `"stopped"` |
| `co2` | number (ppm) | | `obstruction_detected` | bool |
| `light_level` | number (lux) | | `security_system` ★ | `"home"` \| `"away"` \| `"night"` \| `"off"` \| `"triggered"` |
| `leak`, `smoke` | bool | | `carbon_monoxide` | bool |
| `button` | event | | `carbon_monoxide_level` | number (ppm) |
| | | | `co2_detected`, `tampered`, `fault`, `low_battery`, `in_use` | bool |
| | | | `pm2_5`, `pm10`, `voc` | number (µg/m³) |

A Flow that names any slug from `fan_speed` onwards (the 29 added in capability set v2) sets
`requires.app_min_version` to `"0.2.0"`; otherwise `"0.1.0"`. An `approval` action, or `ignore_flow_writes: true` on a
`device_event`, sets it to `"0.3.0"`; a template that reads `flow.home`, `flow.home_id` or `trigger.device.home` sets it to `"0.4.0"` (FlowFormat `multiHomeAppMinVersion`); a `run_command` action sets it to `"0.5.0"` (FlowFormat `runCommandAppMinVersion`), which wins over all of them.

**Custom capabilities.** Beyond the table, a device may report `custom(<UUID>)` capabilities (a vendor
characteristic). Use one as `capability` only when the user pasted a device listing or alias file that shows that
UUID; never invent one. A characteristic the user has **treated as** a standard capability is used by the standard
slug from the table; a plain alias is used by its `custom(<UUID>)` slug. A `set` on a custom works only when the
user turned Writable on for it in Settings › Custom capabilities and HomeKit does not mark it read only; otherwise
the step fails. See `capability-aliases.md`.

**Homes.** A step that names a device of another home than the Flow's gets the warning `device_in_other_home` (only from an upgrade or a hand-edited document; the import sheet maps `device_refs` to the selected home's devices). To put a Flow in another home the user uses Duplicate to home… (saved disabled); there is no move.

Device `type` strings for `device_refs`: `light`, `sensor`, `outlet`, `lock`, `garage_door`, `humidifier`,
`thermostat`, `switch`, `fan`, `door`, `window`, `window_covering`, `doorbell`, `button`, `air_purifier`,
`heater_cooler`, `valve`, `security_system`. The type and capabilities only rank the user's devices in the mapping
sheet; the `hint` is the name the user gave you.
