---
section: Guides
order: 1
---

# Run Command: run your own script from a Flow

Run Command lets a Flow run a script you wrote, such as a speed test, a backup or a call to a tool Sereno has no
action for. It is for people who are comfortable in Terminal. Why it works the way it does is in
[ADR 0042](https://github.com/itsjorgec/sereno/blob/main/docs/adr/0042-run-command.md); how it looks is in [DESIGN.md](https://github.com/itsjorgec/sereno/blob/main/docs/DESIGN.md).

## What it is, and why only one folder

A Run Command step does not run a command line. It runs one **script file** that you placed in Sereno's scripts
folder, and that you approved. Three rules follow:

- A Flow never contains a path or a shell command. It holds the script's file name, for example `ookla_speedtest`,
  and parameter values.
- Sereno can read and run files in the folder but cannot write there. That is Apple's rule for user scripts (the
  folder is `~/Library/Application Scripts/<Sereno's signing id>`). So a Flow, an imported document or an
  assistant can never create or change a script; only you can.
- You approve each script once, with Touch ID or your password, after reading the whole file. If the file changes
  by one byte, runs stop until you approve it again.

A script runs as you, outside Sereno's sandbox, so it can do anything you can. Approve only what you read.

## Where the folder is

Open **Settings › Commands** and press **Open Scripts Folder**. The path is shown there with a Copy Path button.
In a development build it is `~/Library/Application Scripts/com.jorgecastro.sereno`. Other builds use their own
signing identifier, so trust the pane over this page. If the folder does not exist yet, the pane's second step
creates it.

## The four steps

1. Settings › Commands › **Open Scripts Folder**.
2. Create a script there. The empty pane has a Terminal block to copy that makes an example called `hello`.
3. Back in Settings › Commands, press **Approve…**, read the file and confirm with Touch ID.
4. In a Flow, add a **Run Command** step and pick the script.

Sereno never runs the setup block for you. You paste it, so you see what it does.

## The convention: one small wrapper per command

One command is one file. Its name is what Flows use: lowercase letters, digits and `_`, starting with a letter,
up to 48 characters, no extension. `speedtest.sh`, `My-Script` and `Speedtest` are listed under **Other files**
with the reason, and cannot run. Names that start with `.` are ignored.

Keep the file a small **wrapper**: a header that describes it, then one line that starts the real program.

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

What makes a file valid, checked in this order (the first failure is the status you see):

1. A regular file. A symbolic link is refused.
2. At most 256 KB, UTF-8, with LF line endings (not Windows ones).
3. Line 1 is `#!` and a full path starting with `/`, with at most one argument. `/usr/bin/env` is refused. A
   compiled program does not qualify: put a wrapper in the folder instead.
4. The header parses and has a `name`.
5. The owner execute bit is on (see below).

### Why full paths

Sereno starts at login and the script gets a minimal environment, with a short `PATH` that does not include
Homebrew. `speedtest` alone fails with "command not found"; `/opt/homebrew/bin/speedtest` works (on an Intel Mac,
`/usr/local/bin/speedtest`). Use full paths for the interpreter on line 1 and for every program the script starts.
Find one with `which speedtest` in Terminal.

### Make it executable

In Terminal:

```sh
chmod +x ~/Library/Application\ Scripts/com.jorgecastro.sereno/ookla_speedtest
```

Until you do, the row says "Not executable" and shows a copy button with the exact command.

## The header

Header lines are the comment lines that start exactly with `# sereno:`, in the comment block that follows line 1.
The block ends at the first line that is neither blank nor a comment. A `# sereno:` line after that makes the file
invalid. Other comment lines are ignored. Spaces around `=` and `,` do not matter; keys are lowercase. At most 64
header lines of 500 characters.

| Line | Required | Meaning |
|---|---|---|
| `# sereno: name = <text>` | yes | The name shown in lists, 1 to 60 characters |
| `# sereno: description = <text>` | no | A line shown under the command picker, up to 200 characters |
| `# sereno: output = json` (or `text`, `none`) | no | What stdout is. Default `text` |
| `# sereno: timeout = <seconds>` | no | 1 to 3600, default 120 |
| `# sereno: param <id> = <type>, <option>, …` | no | Declares a parameter. Up to 16, in the order they go on the command line |
| `# sereno: help <id> = <text>` | no | Help shown under that parameter in the inspector, up to 200 characters |

A parameter `id` is lowercase letters, digits and `_`, starting with a letter, up to 32 characters.

**Types:** `string`, `integer`, `number`, `boolean`, and `enum(a|b|c)` with 2 to 32 members made of letters,
digits and `_ . :`.

**Options** (after the type, separated by commas):

| Option | Applies to | Meaning |
|---|---|---|
| `required` or `optional` | all | Default is required |
| `default <value>` | all | A value used when the Flow gives none. Implies optional |
| `min <n>`, `max <n>` | integer, number (the value); string (the length) | A range. A string's length defaults to a maximum of 256 |
| `flag <flag>` | all | Passes the value as an option, see below |
| `pattern <regex>` | string | The whole value must match. Must be the **last** option, takes the rest of the line, up to 200 characters |

A file is invalid, with the line number shown, when a key is unknown or repeated (except `param` and `help`),
`name` is missing, a value is out of range, a parameter id repeats, an option does not fit the type, `min` is above
`max`, a default breaks its own rules, a pattern does not compile, a `help` names a parameter that is not declared,
an enum member repeats, or a required positional parameter comes after an optional positional one.

### How parameters become arguments

| Declared | Value | What the script receives |
|---|---|---|
| no flag (positional) | `v` | `v` |
| `flag --server-id` | `v` | `--server-id` `v` |
| `flag --server-id=` | `v` | `--server-id=v` |
| boolean, `flag --verbose` | true / false | `--verbose` / nothing |
| boolean, positional | true / false | `true` / `false` |

A parameter with no value and no default adds nothing. Your wrapper hands them on with a quoted `"$@"`. Sereno
never goes through a shell, so values are never split or expanded. Sereno never adds `--`; if your program takes
positional values and supports it, write `-- "$@"` yourself.

## Parameters in a Flow

Pick the script in the Run Command inspector and the parameter form appears, built from the header: a text field
for string, a number field for integer and number, a switch for boolean, a popup for enum. Each has a `{{ }}`
button so a value can come from an earlier step, for example `{{ trigger.payload.server }}`.

Every value must pass these rules, or the step fails with `command_param_invalid` naming the parameter (never the
value):

- One plain value (text, number or true/false), no control characters, at most 1,024 bytes.
- It never starts with `-`, so a value cannot turn into an option. Negative numbers cannot be passed in this
  version.
- A string matches its `pattern`, or, without one, only letters, digits and `. _ : / @ + -` and spaces.
- An integer has no fraction or exponent, a number is finite, and both stay within `min` and `max`.
- An enum is exactly one member.

A key in the step that the header does not declare is ignored with a warning, and a Remove button.

## The output and how to use it

With `output = json`, stdout must be one JSON value. The step emits it as `output`. With `text`, `output` is the
text without its trailing newline. With `none`, `output` is `null`.

The step also emits `command`, `params`, `exit_code` (a number, or `null` when the status can't be learned),
`stderr` (the last 8 KB), `stderr_truncated`, `duration_ms`, `started_at` and `file_sha256`. In a template, if the
step's slug is `speedtest`:

```
{{ speedtest.output.download.bandwidth }}
{{ (speedtest.output.download.bandwidth * 8 / 1000000) | round: 2 }}
{{ speedtest.duration_ms }}
```

Sereno cannot know the shape of your JSON in advance. Press **Test this action** in the inspector once and the
result feeds autocomplete for the steps after it. The Test button really runs the script.

On failure, send the step's `error` port to a Notify step and use `{{ speedtest.error.message }}`.

## Limits

- **Output:** 1 MiB on stdout. More fails with `command_output_too_large`. Only the last 8 KB of stderr is kept.
- **Time:** the header's `timeout`, default 120 seconds, up to 3,600. The step's own timeout can only lower it.
- **One run at a time per script**, across every Flow, Test and Settings. A second request fails at once with
  `command_busy` instead of waiting. At most four scripts run at once in the whole app.
- **Sereno cannot stop a script.** After the timeout it stops waiting and fails the step. The script may keep
  running; the row shows "Still running" until it exits. Quit it in Activity Monitor if it is stuck.
- **No input:** nothing is sent to the script's standard input.

## Secrets

Sereno never passes a secret to a script: not as a parameter (`{{ credentials.… }}` and `$credential:` are
refused as `credential_misuse`), and not in the environment. A script that needs a token reads it itself. On a
Mac the Keychain is the usual place:

```zsh
token=$(/usr/bin/security find-generic-password -s my_service -w)
```

Store it first with `security add-generic-password -s my_service -a "$USER" -w`. The first time, macOS may ask
you to allow `security` to read it. Do not put a token in the script file itself: the whole file is shown in the
approval sheet and a copy is kept with the approval.

## What approval pins, and what it does not

Sereno hashes the file in the scripts folder and checks it before every run. It does **not** check the programs
that file starts: `/opt/homebrew/bin/speedtest` can be upgraded, a library can change, and nothing will notice.
The approval sheet says so. Approvals are per Mac and are never exported or backed up; after a restore, approve
each script again. Revoke an approval from the row's ⋯ menu at any time, with no prompt.

Renaming a file makes it a new command. Deleting it removes the row; putting back an identical file makes it Ready
again. Putting back an older version needs approval again.

## Python

You can put Python **in the folder** or keep it **elsewhere** behind a wrapper. The pinning differs.

**Script in the folder.** The whole logic is the approved file. Header lines are Python comments. Name the file
without `.py`, here `disk_usage`:

```python
#!/opt/homebrew/bin/python3 -I
# sereno: name = Disk usage
# sereno: output = json
# sereno: param path = string, default /, pattern ^[A-Za-z0-9/_.-]+$
import json, shutil, sys

path = sys.argv[1] if len(sys.argv) > 1 else "/"
total, used, free = shutil.disk_usage(path)
print(json.dumps({"path": path, "used_pct": round(used * 100 / total, 1)}))
```

Line 1 may have one argument: `-I` runs Python in isolated mode, which ignores `PYTHONPATH`, the user site folder
and the current folder. The interpreter and the modules it imports are still not pinned.

**Wrapper calling a `.py` elsewhere.** Easier to edit and test, but only the wrapper is pinned; the `.py` can
change freely without a new approval:

```zsh
#!/bin/zsh
# sereno: name = Disk usage
# sereno: output = json
exec /opt/homebrew/bin/python3 /Users/you/scripts/disk_usage.py "$@"
```

Choose the first form when a change to the logic should need your approval. Choose the second when you edit often
and trust that folder.

## Worked example: the Ookla speed test

Goal: every 30 minutes measure the connection, keep a row, and get a notification when it is slow.

### 1. The wrapper

Install Ookla's `speedtest` (for example with Homebrew), then place the wrapper above as `ookla_speedtest` in the
scripts folder, run `chmod +x` on it, approve it in Settings › Commands and press **Test run**. You should see the
exit status, about 30 seconds and the JSON Ookla printed.

### 2. The Flow

"ISP speed test":

| Step | Type | Config |
|---|---|---|
| `every_30_min` | Schedule | Cron `0,30 * * * *`, catch up off |
| `speedtest` | Run Command | Command `ookla_speedtest`, no parameters |
| `result` | Transform | Build mode, the fields below |
| `save` | Store | Table `isp_speedtests`, insert, row `{{ result }}` |
| `slow` | Condition | `{{ result.download_mbps }}` less than `200` |
| `alert` | Notify, from `slow` true | "Internet is slow" |
| `failed` | Notify, from `speedtest` error | "Speed test failed", body `{{ speedtest.error.message }}` |

The `alert` body: `Download {{ result.download_mbps }} Mbps, upload {{ result.upload_mbps }} Mbps
({{ result.isp }}, {{ result.server_name }}).` (on one line in the config).

### 3. The Transform

Ookla reports bandwidth in bytes per second, so Mbps is bytes × 8 ÷ 1,000,000. `packetLoss` is missing when
Ookla could not measure it, which gives a null value.

| Field | Value |
|---|---|
| `measured_at` | `{{ speedtest.output.timestamp }}` |
| `download_mbps` | `{{ (speedtest.output.download.bandwidth * 8 / 1000000) \| round: 2 }}` |
| `upload_mbps` | `{{ (speedtest.output.upload.bandwidth * 8 / 1000000) \| round: 2 }}` |
| `ping_ms` | `{{ speedtest.output.ping.latency }}` |
| `jitter_ms` | `{{ speedtest.output.ping.jitter }}` |
| `packet_loss_pct` | `{{ speedtest.output.packetLoss }}` |
| `download_latency_iqm` | `{{ speedtest.output.download.latency.iqm }}` |
| `upload_latency_iqm` | `{{ speedtest.output.upload.latency.iqm }}` |
| `isp` | `{{ speedtest.output.isp }}` |
| `server_id` | `{{ speedtest.output.server.id }}` |
| `server_name` | `{{ speedtest.output.server.name }}` |
| `server_location` | `{{ speedtest.output.server.location }}` |
| `result_id` | `{{ speedtest.output.result.id }}` |
| `result_url` | `{{ speedtest.output.result.url }}` |

(In the table the pipe before `round` is escaped; in the field it is a plain `|`.)

Each field is a single template, so numbers stay numbers and the Store table gets numeric columns you can chart.
To bring in old rows, use Data's CSV import into `isp_speedtests` with the same field names.

### 4. A dashboard

A line chart of `download_mbps` and `upload_mbps` over `measured_at`, a stat tile with the latest `ping_ms`, and a
table of the ten slowest results with `result_url`. Ask an assistant over MCP to write the panels from the
`isp_speedtests` table, or build them in Dashboards.

## Troubleshooting

### Status in Settings › Commands

| Status | What it means | What to do |
|---|---|---|
| Ready | Valid, executable and approved | Nothing |
| Needs approval | Not approved yet | **Approve…**, read the file, confirm with Touch ID |
| Changed since approval | The file differs from what you approved | **Review changes…** shows the difference; approve again if it is yours |
| Not executable | The execute bit is off | Run `chmod +x` on it (the row has a copy button) |
| Invalid | The header or line 1 is wrong | Fix the line the row names. Common: no `#!` full path, `/usr/bin/env`, Windows line endings, an invisible or direction-changing character, a missing `name`, an unknown key |
| Running… | A run is in progress | Wait |
| Still running | It passed its timeout and Sereno can't stop it | Quit it in Activity Monitor; find out why it hangs |

If Approve… is disabled, the Mac cannot confirm with Touch ID or a password. A file under **Other files** has a bad
name (extension, capitals, hyphen), is a link or is a folder.

### Error codes in run history

| Code | Meaning | Fix |
|---|---|---|
| `command_unavailable` | Sereno's macOS helper did not load | Reinstall Sereno |
| `command_unknown` | No script with that name in the folder | Check the name and where you placed it |
| `command_not_approved` | Never approved | Approve it in Settings › Commands |
| `command_changed` | The file changed since you approved it | Review and approve it again |
| `command_not_executable` | The execute bit is off | `chmod +x` |
| `command_invalid` | The header does not parse (a line is named) | Fix that line |
| `command_param_invalid` | A value failed its type or rule | Check the named parameter; a value can't start with `-`, an accent or an invisible character |
| `credential_misuse` | A credential was used as a parameter | Read the secret inside the script instead |
| `command_busy` | The same script is still running | Wait, or space out the schedule |
| `command_timeout` | It did not finish in time | Raise `timeout` in the header (up to 3600) and approve the new file; check the script |
| `command_failed` | It exited with an error | Open the Error output in the Event pane |
| `command_output_invalid` | `output = json` but stdout was not one JSON value | Print only the JSON; send other messages to stderr |
| `command_output_too_large` | More than 1 MiB on stdout | Make the program print less |
| `command_changed_during_run` | The file changed while it ran; output dropped, approval revoked | Review the file and approve it again |

Common problems:

- **"command not found" in the error output:** use a full path (see above).
- **Works in Terminal, fails in Sereno:** the environment is minimal; set what you need inside the script.
- **Works in Test run, nothing happens on schedule:** check the Flow is enabled and the status is Ready.
- **A Flow shows "Script needs approval", "Script changed" or "Script missing" in Automation health:** fix the
  script's status as above.
