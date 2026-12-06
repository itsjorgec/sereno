# Scripts folder fixtures (ADR 0042)

Files shaped like the ones a user puts in Sereno's scripts folder (`~/Library/Application Scripts/<signing id>/`) for
the Run Command action. Tests read them as bytes and build `ScriptFile` values from them; nothing here is ever run by
a test, and nothing copies them into the real folder. See [docs/guides/run-command.md](../../docs/guides/run-command.md)
for the convention and the header grammar.

| File | What it is | Used by |
|---|---|---|
| `ookla_speedtest` | The ADR 0042 §12 wrapper: a `# sereno:` header (name, description, `output = json`, `timeout = 120`, one optional `server_id` integer passed as `--server-id=<n>`) and one `exec` of `/opt/homebrew/bin/speedtest` with fixed flags and a quoted `"$@"`. Committed with the execute bit (mode 755), as the convention requires | FlowFormat `RunCommandDocumentTests` (the catalog the import sheet and validator read) and `SkillExamplesTests` (the skill's `isp-speed-sample.flow.json` runs this command) |

Rules for adding a file here: the file name is the command slug (`[a-z][a-z0-9_]{0,47}`, no extension), LF line
endings, line 1 an absolute interpreter path, and invented names only. Set the bit in git with
`git update-index --chmod=+x Fixtures/scripts/<name>` when the file is meant to be executable.
