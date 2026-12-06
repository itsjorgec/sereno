# Approvals build log (ADR 0040)

On 2026-11-29 the owner asked for the whole approval system to be built ("finish the entire approval system"), with
any open question decided and logged, and the decisions revisited at the end. This is that log: the orchestrator's
decisions during the build, lightly edited. D-numbers are the UI rules in `docs/DECISIONS.md` (D-142 to D-148,
Proposed). Where a decision and ADR 0040 disagree, the ADR wins until the owner says otherwise.

## Decisions

- D1. ADR 0040 was treated as Accepted for building, on the owner's go. Its status is now Accepted (2026-11-29).
- D2. The PRD is not edited. The nine sentences in ADR 0040 §11 stay pending the owner's approval, as PRD wording
  always does. Note 2026-12-06: approved by the owner and applied 2026-12-06 (items 1 and 3 had been overtaken by
  ADR 0042's wording; see the item list in ADR 0040's "PRD sentences" section).
- D3. Teams is built too (the owner: "entire system", "same for teams stuff"), as the last code wave. It has not
  been tried against a live tenant.
- D4. The approval UI rules take D-142 onward. The draft onboarding PRD's proposed D-142 to D-149 move to D-149 to
  D-156 when that PRD is built (done in `docs/plans/2026-11-28-onboarding-and-guided-tutorials.md`).
- D5. Onboarding tours (a separate draft PRD) are out of scope. Approvals ship static numbered setup guides (Slack,
  Discord, Teams, Tailscale Funnel, Cloudflare Tunnel) in Settings, with copy buttons.
- D6. Build order: engine and the DeviceKit guard; FlowStore and FlowFormat with the skill; FlowServices core and
  the Mac channel; Slack and Discord; D-rows, then the UI and App; Teams; docs. A QA pass followed each wave, and a
  final QA comes at the end.
- D7. The guard agent owned `DeviceEventConfig.swift` (`ignore_flow_writes`) so the first wave could run in
  parallel.
- D8. A waited child Flow that pauses is not cancelled when its parent times out; it stays answerable.
- D9. `resume` and `cancelWaiting` carry the execution id, so a late answer to an earlier question cannot resume a
  later one. New codes: `resume_failed`, `run_not_waiting`.
- D10. During a Flow write the hub buffers same-key changes announced before the backend returns, so early
  announcements are attributed to the Flow.
- D11. FlowUI got provisional `.waiting` and `.approval` cases from the engine wave so its tests stayed green
  before the real UI wave.
- D12. The Porch Light example is not copied into `Fixtures/samples`: bundled samples carry no device references.
  It lives in the skill only.
- D13. `approval_in_waited_flow` rides `.invalidConfig` with a message prefix; a real `FlowIssue` code is a
  follow-up.
- D14. Main was red in FlowServices (two backup `formatVersion == 3` asserts) between the format and services
  waves. The services wave fixed them by feeding approval channels into backup version 4.
- D15. (QA, wave 1) Cancelling a waiting run whose resume is queued but not started cancels the queued resume: the
  run is aborted, reason cancelled.
- D16. (QA, wave 1) `attributedToFlow` waits at most the flow-write window for an in-flight Flow write. Past that
  it answers false and the trigger fires, so one stuck HomeKit write cannot stall every trigger.
- D17. Known guard limits are kept and documented, not fixed: a brightness write that also turns a light on is
  attributed only on brightness; a reconcile on reconnect bypasses the guard; a debounce window skips suppressed
  changes.
- D18. (design) D-142 to D-148 are Proposed. The pane is "Approval channels". Guide text lives in
  `docs/guides/approvals-setup.md` and the UI renders it. Slack setup uses a copyable app manifest. A channel with
  open questions cannot be deleted or disabled. On-timeout Approve carries a warning.
- D19. The onboarding PRD's planned D-142 to D-149 move to D-149 onward.
- D20. Funnel prefix behaviour and Cloudflare path syntax stay unconfirmed until the hands-on pass; the guide has a
  fallback step.
- D21. (store) Run pruning never deletes waiting runs. `pending_approvals.channel_id` has no foreign key;
  FlowServices cancels a channel's pending rows before deleting it (and D-146 forbids deleting a channel with open
  questions). An answer at or after `expires_at` returns expired. The public URL is stored as `https://host[:port]`
  only.
- D22. (QA, wave 2) Backups redact approval channel names and config; a Discord `public_key` of exactly 64 hex
  characters survives (it is public). A restore recreates channels under new ids; approvals address channels by
  slug.
- D23. Open for final QA: the skill says a Flow that sends to itself while waiting is an error; the engine only
  warns. Check and align.
- D24. (services) Mac questions are re-posted at launch and wake with a fresh token. Unknown, timed-out and
  cancelled tokens all answer "This question is no longer open."; only answered ones say who. Custom labels get
  their own notification category. Disabling a channel cancels its open questions. Reachability gained an
  "unreachable" sentence.
- D25. Slack, Discord and Teams were built in parallel with the UI (split: Flow surfaces versus Settings, guides
  and App) and the services QA.
- D26. (Discord) Plain content, not an embed; `allowed_mentions` parse is empty on every message so templates
  cannot ping anyone; numeric-only ids in URL paths; display name is `global_name`, else username.
- D27. (QA, wave 3) Changing a channel's kind, or restoring a backup that would strand open questions, is refused
  (a restore is refused whole). A non-responder clicking a closed question sees who answered (this needs a signed
  request and a real token; accepted).
- D28. (Slack) "Approved by" shows the Slack handle (`user.name`), not the display name. The title is a bold
  section (a header caps at 150 characters). `response_url` must start with `https://hooks.slack.com/`. Ten-second
  timeout, no redirects.
- D29. (Teams) Refused or closed clicks answer the clicker only; accepted clicks also PUT the card for everyone.
  The responder id is the Entra object id (`aadObjectId`). The allowed tenant is `tenant_id`, else the first
  install tenant. Seven vendor details are unconfirmed (see "Owner to review").
- D30. (settings UI) New channels start off. The slug follows the name until a Flow uses it. The Public URL field
  refuses http and local addresses. A guide's credential save refuses an existing name. A notification banner click
  opens the app (D-148's "open on the waiting run" is deferred), and Back (D-101) out of a guide is deferred. No
  backup-restore path exists in the UI today, so `restoreApprovalChannels` has no caller (the same as capability
  aliases).
- D31. (QA, wave 4) Teams: a move to another conversation needs the installer on the responders list; an activity
  with no tenant connects nothing.
- D32. The Teams token's JWT does not sign the request body, so Teams needs Tailscale Funnel (TLS ends on the Mac);
  the guide and ADR say so and Cloudflare gets a warning. Teams `tenant_id` is required in the editor (no trust on
  first use). Markdown links in text rendered to Discord and Teams are escaped. Teams `service_url` must be on an
  allowlist (`*.botframework.com`, `*.trafficmanager.net`, `*.teams.microsoft.com`), checked on use and on restore.
  Key-set fetch failures back off.
- D33. (Flow UI) Channel, credential and responder checks live in the inspector (the engine has none at edit time).
  An unknown slug shows as "<slug> not on this Mac" in the popup. This Mac with notifications off reads "This Mac
  can't ask: notifications are off for Sereno."
- D34. (QA, wave 4b) Teams is single-tenant only (`tenant_id` required, token from that tenant); government-cloud
  service hosts are refused. ADR 0040 §4(d) and D-146 carry dated notes (final QA).
- D35. Mac: answers clicked while Sereno is closed are queued and applied before the launch re-post; a question
  still on screen keeps its token (re-posted only when dismissed). A plain click opens the Flow with the waiting
  run selected. Cold-launch delivery is unverified (hands-on).
- D36. (final QA) At launch, before queued Mac answers and the re-post, a pending question whose run is not
  `waiting` (the app ended between the post and the `waiting` record, so the run ended `app_restart`, or the run is
  gone) is cancelled and its message withdrawn ("Cancelled in Sereno"): it is not re-posted, cannot be "answered"
  for nothing and does not count against the 32 / 256 bounds. Launch only: at wake a run still posting is
  legitimately `running`. A store read that fails leaves the row for the next launch. The run keeps its
  `app_restart` record.
- D37. (final QA) Discord: a click is tried on every channel whose public key verified it, the one whose
  `channel_id` (trimmed) matches the click's first, until one owns the token, as Slack and Teams do. Also from the
  final QA: turning off or deleting a Flow while its question is still being posted ends that run
  (`flow_disabled` / `flow_deleted`) and withdraws the message that appears afterwards; a Mac question whose
  custom-label category was dropped at launch is re-posted so its buttons return.

## Owner to review

1. **The nine PRD sentences** in ADR 0040 §11 ("PRD sentences this ADR needs"). They are not pasted into
   `docs/PRD.md`; your approval is required for each. **Applied 2026-12-06** (owner's approval, 2026-12-06).
2. **D-142 to D-148**, all Proposed in `docs/DECISIONS.md`: Approval in the palette and canvas, the inspector, the
   Device Event "Ignore changes made by Flows" row, waiting runs in the drawer, Settings › Approval channels, the
   setup guides, and what the person answering sees. **Accepted 2026-12-06** (owner).
3. **Vendor details not confirmed against the live service** (written from documentation, checked in tests only
   against invented data):
   - Slack: the exact method names used to post and update a message.
   - Discord: the endpoint used to post a message to a channel.
   - Tailscale Funnel: whether `--set-path=/approvals` keeps the `/approvals` prefix on the forwarded request (the
     guide's last step is the fallback).
   - Cloudflare Tunnel: the exact path syntax for a published route.
   - Teams (seven details, needing a real Azure Bot):
     1. the spelling of the `serviceurl` claim in the token;
     2. whether the token's `endorsements` carry `msteams`;
     3. the issuer for a single-tenant bot;
     4. the conversation id used to post to, and PUT an update in, a channel;
     5. whether an invoke response goes to the clicker only or to everyone;
     6. the Universal Actions response envelope;
     7. how Adaptive Card 1.5 renders in Teams, and the shape of `installationUpdate`.
4. **Open decisions from the log:** D23 (skill versus engine on a Flow waiting on itself), D13 (a real `FlowIssue`
   code), and the deferred items in D30.
5. **Teams needs Tailscale Funnel** (D32): confirm you are content that Cloudflare is not offered for Teams.

### Hands-on test plan (ADR 0040, "Test plan", Hands-on)

- The Porch Light Flow on the real Home with the Mac channel.
- Funnel with Slack on your workspace.
- A relaunch while a question is open.
- A timeout.
- A replayed click from a saved request.
- The guard with a child's switch flip 2 s after the Flow's write (the documented miss, seen once on purpose).

Add to it, now that Discord and Teams exist: the same walk with a Discord channel, and the Teams guide end to end
on a real Azure Bot and tenant (the seven details above).
