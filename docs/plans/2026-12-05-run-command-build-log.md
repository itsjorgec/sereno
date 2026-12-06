# Run Command build log (ADR 0042)

On 2026-12-05 the owner accepted ADR 0042 (Run Command, a thirteenth action that runs approved scripts from the
user-scripts folder) and the UI rules D-163 to D-169. This is the log of that build. Where this log and the ADR
disagree, the ADR wins until the owner says otherwise.

## Goal

Replace the owner's launchd speed-test job with a Sereno Flow: Schedule every 30 minutes, Run Command
`ookla_speedtest`, Transform, Store in `isp_speedtests`, Condition download under 200 Mbps, Notify. Nothing is
shelled out from the sandboxed app: the script runs through Apple's user-scripts mechanism from the app's scripts
folder, after the owner approved that exact file.

## The waves

- **Wave 0, contracts.** ADR 0042 accepted, D-163 to D-169, PRD sentences applied, the names, strings, header
  grammar and limits the other waves build against.
- **Wave 1, in parallel, each on its own branch with its own files:**
  - FlowFormat and the skill: `run_command` in the document, validator rules, `appMinVersion`, skill references
    and the speed-test example.
  - FlowStore: the approvals table (file copy, hash and a MAC) and its repository.
  - App: the macOS bridge (scripts folder, run, file identity checks), the host side and owner authentication.
  - FlowServices: the command catalog, approvals, the executor, the MCP `list_commands` tool, catalog findings
    for the validator.
  - FlowUI: Settings › Commands, the inspector form, run history, import sheet section, node and palette entry.
  - Docs: `docs/guides/run-command.md`, DESIGN lines for D-163 to D-169, CHANGELOG, this log.
- **Wave 2, integration.** Merge in ADR order, `xcodegen`, signed build, CI, fixtures (`Fixtures/scripts`).
- **Open spike.** A sandboxed throwaway build to answer the ADR's open questions (exit status, environment) before
  the bridge is final.

## Hands-on checklist

For the owner, in outcome words:

- [ ] Open Settings › Commands and see the scripts folder and the "No scripts yet" steps.
- [ ] Paste the setup command from step 2 into Terminal; the example script appears in the list as "Needs approval".
- [ ] Place the `ookla_speedtest` wrapper in the folder, make it executable, and see it listed.
- [ ] Approve it: you see the whole file, then a Touch ID prompt; the row turns Ready.
- [ ] Press Test run on it: you see "Exit 0", the seconds it took and the speed-test numbers.
- [ ] Build the Flow (Schedule, Run Command, Transform, Store, Condition, Notify) and check the Run Command step
      offers the script and its Test button shows the output.
- [ ] Enable the Flow; after the next :00 or :30 see a new row in the `isp_speedtests` table in Data.
- [ ] Make a dashboard of download and upload over time from that table.
- [ ] Edit the wrapper (add a blank comment line): the row says "Changed since approval" and the Flow's next run
      is refused with a message that names the script.
- [ ] Approve the new version with Review changes…; runs work again.
- [ ] Delete the wrapper: the Flow's step reads as missing and the run fails with a clear message.
- [ ] Ask an assistant over MCP for the list of scripts; it sees names and status, never the file contents.

## Known limits

From the ADR, not bugs:

- Sereno cannot stop a script. After the timeout it stops waiting, the row shows "Still running" and the script
  cannot be started again until it exits.
- The approval pins the file in the folder, not the program it starts. A Homebrew upgrade of `speedtest`, or a
  Python file the wrapper runs from elsewhere, can change without Sereno noticing.
- Scripts run as you, outside the sandbox, with a minimal environment: use full paths everywhere.
- No secrets in parameters and no standard input; a script reads its own secrets.
- 1 MiB of output, 8 KiB of error output kept, 256 KB script size, 16 parameters, one run per script at a time,
  four scripts at once app-wide.
- A value cannot start with `-`, so negative numbers are not expressible in this version.
- Approvals are per Mac: a restore or a second Mac needs each script approved again.
- Hashing the target program, killing a run, and an approve or run tool for an assistant are out of scope without
  a new ADR.
