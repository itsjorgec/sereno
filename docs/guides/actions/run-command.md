---
title: Run Command
description: Runs an approved script from Sereno's scripts folder.
section: Actions
order: 13
---

# Run Command

Runs a script you wrote and placed in Sereno's scripts folder, such as a speed test or a backup, and passes its
output on. A Flow never holds a command line or a path: it names the script and gives values for the parameters the
script declares.

Setting up a script (where the folder is, the `# sereno:` header, approving it with Touch ID) is in the
[Run Command guide](../run-command.md). Read it first.

## Settings

| Field | Config key | Default | What it does |
|---|---|---|---|
| Command | `command` | (required) | The script, by its file name: lowercase letters, digits and `_`, no extension, such as `ookla_speedtest`. The popup lists only approved scripts. |
| Parameters | `params` | none | One row per parameter the script's header declares. Values may be templates. |

Rules Sereno enforces when the step runs:

- Only an approved script runs. If the file changed by one byte since you approved it, the step fails with
  `command_changed` until you approve it again in **Settings › Commands**.
- Each value is one argument: there is no shell, no standard input and no environment from Sereno. A value never
  starts with `-`, has no control characters, and must match the type and pattern the header declares.
- A value can never be a credential (`credential_misuse`). A script that needs a token reads it itself.
- The script's header sets its time limit (120 seconds by default). The step's **Timeout** can only lower it, so set
  the Timeout at least as high as the header's limit.
- One run of a given script at a time; a second start while it runs fails with `command_busy`.
- **On error** Retry runs the script again; use it only when that is safe.

## What it emits

```json
{ "command": "ookla_speedtest", "params": { "server_id": 1234 }, "exit_code": 0,
  "output": { "download": { "bandwidth": 61234567 } }, "stderr": "", "stderr_truncated": false,
  "duration_ms": 31204, "started_at": "2026-12-06T15:30:00Z", "file_sha256": "…" }
```

`output` is the parsed JSON when the header says `output = json`, the text for `text`, `null` for `none`. Read a field
with `{{ <slug>.output.download.bandwidth }}`.

## Errors

| Code | Meaning |
|---|---|
| `command_unknown` | No valid script with that name in the folder. |
| `command_not_approved` | The script is not approved in Settings › Commands. |
| `command_changed` | The file changed since you approved it. |
| `command_not_executable` | The file is not executable (`chmod +x`). |
| `command_invalid` | The `# sereno:` header does not parse. |
| `command_param_invalid` | A value fails its declared type or rules. The message names the parameter, never the value. |
| `command_busy` | The same script is still running. |
| `command_timeout` | No exit within the time limit. |
| `command_failed` | The script failed (non-zero exit). |
| `command_output_invalid` | `output = json` and the output is not one JSON value. |
| `command_output_too_large` | The output passed 1 MiB. |
| `command_changed_during_run` | The file changed while it ran; the output is dropped and the approval revoked. |
| `command_unavailable` | This build of Sereno cannot run scripts. |
| `credential_misuse` | A parameter holds a credential. |

## Example

[ISP speed test](../../../.claude/skills/sereno-flows/references/examples/isp-speed-sample.flow.json) runs a speed
test every 30 minutes, stores the result and notifies when the download drops under 200 Mbps. It needs a script
named `ookla_speedtest`, which the [Run Command guide](../run-command.md) shows how to write. Importing the example
never adds or approves a script: only you can.

Related: [Run Command guide](../run-command.md), [Security](../security.md#run-command).
