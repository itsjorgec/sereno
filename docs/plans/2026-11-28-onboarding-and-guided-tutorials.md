# Help, onboarding and guided tutorials

**Date**: 2026-11-28 (revised 2026-12-06)
**Author**: Claude (Fable 5.1), from Jorge's brain dump of 2026-11-28; revision by Claude Opus 5.5 from Jorge's
decision of 2026-12-06
**Status**: Draft — written against the recommended defaults in "Questions for Jorge"; answers may change it.
The Help part is ADR 0043 (Proposed).

> Renumbered 2026-11-30: its proposed D-rows start at D-149, because ADR 0040 took D-142 to D-148.

> **Revised 2026-12-06 (Help folded in).** Retitled from "Onboarding and guided tutorials". The owner decided that
> the app shows the repository's Markdown guides as its Help: "The app just has a pretty way of displaying these
> markdown files that exist in the repo. So that way, anytime anyone else adds one, it'll automatically be rendered
> in the app at next build. Let's start working on this and the onboarding PRD." Help and onboarding are one effort,
> so this document now covers both; the architecture is ADR 0043 and the new UI rules are D-171 to D-176 (Proposed).
> What changed: a Help part in the Problem, Solution, User stories (31 to 46), Implementation decisions ("Help")
> and Testing; acceptance criteria for Help; a new first group of questions (H1 to H10) that blocks Wave 1; a table
> mapping the original 19 questions and 5 open questions to their state today; the waves restructured so the docs
> foundation is Wave 1 and the tours build on it (the original overview table is kept under "Original wave plan").
> Facts updated to what was built after 2026-11-28, each marked "(2026-12-06)" where it sits: thirteen action types
> (ADR 0040 Approval, ADR 0042 Run Command), the approval system with its five guides and the guide component
> (D-146, D-147: this PRD's Chunks C and H are built), Run Command and its "How to write a script" guide (D-163),
> multiple homes (ADR 0041), Settings › MCP (ADR 0039, D-139), Touch ID (ADR 0038, D-133). The original text is
> otherwise kept as written.

## Problem Statement

Sereno does a lot, and almost none of it is discoverable. A new user opens the app to a sidebar, an empty canvas
that says "No Flow open" and a ⌘N hint. The only onboarding that exists is the HomeKit permission sheet
(`FirstLaunchView`), and it appears only when access was refused. Nothing explains what a Flow is, that events are
JSON, that `{{ }}` reaches into them, that Devices is read-only until a Flow writes, that Data holds every device
event, that an assistant can write Flows for you, or how to read a run when something goes wrong. The keyboard map
is rich (DESIGN §7) and reachable only through Help › Keyboard Shortcuts.

The problem gets worse with every integration that needs setup outside the app. The upcoming approval channels
(Slack, Discord, maybe Teams) each need the user to create an app on the vendor's site, visit three or four
specific pages, copy a token and paste it into Credentials. Today the closest thing to such a walkthrough is
`docs/guides/google-oauth.md`, a Markdown file in the repository that no user of the built app will ever see.
Settings › MCP has a small, good "Connect" group with copy buttons; it is the only in-app how-to.

*(2026-12-06)* Since then the approval channels shipped with five in-app guides (D-147) and Run Command with a
"How to write a script" guide (D-163). Both are transcribed by hand from `docs/guides/approvals-setup.md` and
`docs/guides/run-command.md` into Swift strings, and nothing checks that the two copies agree. The rest of
`docs/guides/` and the template reference (`docs/TEMPLATE.md`) still cannot be read inside the app, and no page
anywhere explains the thirteen actions one by one. A tour can show where to click; nothing explains what a Transform
is or what the security model promises. The system "Sereno Help" item in the Help menu has no Help Book behind it.

Jorge's words: "really good tutorial and onboarding, almost like video game-esque, so that people understand the
functionality, what all you can do, and how to do it", interactive where possible ("show them where to click"),
and the approval-channel setup "should have very similar good UI instructions on how to do so, what pages to go to
in Slack, Teams, etc."

## Solution

*(2026-12-06)* **Help** comes first and the tutorials build on it:

- **Help** is the repository's Markdown under `docs/guides/`, bundled at build time and rendered natively in a
  Sereno Help window (⌘?): sections in a sidebar (Getting started, Actions with one page per action type, Templates,
  Guides, Security), full-text search, Back and Forward, offline and always the version that is running. A new
  `.md` file in that folder is a new page at the next build, with no code change; optional front matter sets the
  title, section and order. "Learn more" links lead from every action's inspector, the Settings panes and run
  errors to the right page and heading. A Flow or dashboard example in a page has an "Open in Sereno" button that
  opens the import sheet; the Flow arrives disabled. The MCP server reads the same pages (`list_docs`, `read_doc`)
  so an assistant answers from them. No web view, no network. Architecture: ADR 0043.

Two kinds of tutorial, one system behind them:

- **Tours** run over the real app. A tour is a short list of steps; each step points at one real control (the
  Flows row in the sidebar, the "Add action" button, the Run button, a node on the canvas), dims everything else,
  says what to do in one or two sentences and waits until the user has done it (or presses Next). The first
  tours: *Welcome* (what each section is, 60 seconds, offered once on a fresh database), *Your first Flow*
  (build a Schedule → Notify Flow, run it with ⌘R, read the run in the drawer; it never touches a device),
  *Reading a run*, and *Connect an assistant* (the existing MCP pane, as a tour). Tours are resumable, skippable
  at every step, replayable from Help › Tutorials, and never forced after the first completion.
- **Guides** are numbered-step panes for setup that happens outside the app, where nothing can be spotlighted.
  Each step names the exact page on the vendor's site, has an "Open …" button for it, a copy button for anything
  the user pastes there, and, where the vendor hands back a token, a "Paste it here" secret field that saves a
  Credential in the Keychain. The first guide is *Slack approvals*; it is the first customer of the system and is
  written so that Discord and Teams are data, not new code.

When this ships, a first launch reads: HomeKit permission (as today) → a one-screen welcome card → the Welcome tour
over the real sidebar → an offer to build the first Flow. *(2026-12-06)* The welcome card and the last step of
each tour link to the Help page that goes deeper ("Read more in Help"), and the empty canvas offers "New to Sereno?
Start here" (D-172). Every later feature with setup cost ships with a tour or
a guide, listed with checkmarks under Help › Tutorials. Nothing leaves the Mac: all tutorial content is bundled,
no completion is reported anywhere, and the only network traffic a guide can cause is the user's own browser
opening the vendor's page.

## Questions for Jorge

Written the way `/grill-me` would have asked them, highest leverage first. Each has the question, what hangs on
it, and the default the rest of this document assumes. Answer "defaults" for any you agree with.

### Phase 0 — Help (added 2026-12-06; H1 to H8 block Wave 1)

The same ten questions close ADR 0043; the defaults here are its recommendations.

H1. **Is Help its own window, or a section of the main window?**
    Decides whether Catalyst gets a second scene (new for this app: menu-bar mode, window restoration, no
    duplicate main window) and whether a page can sit beside the Flow it explains.
    *Default:* its own window, one instance, behind a Wave 1 spike; if the spike fails, the same views mount as a
    "Help" section and nothing else changes.

H2. **Which Markdown parser: Foundation's built-in one, Apple's `swift-markdown` package, or our own?**
    Decides whether the project takes its second external dependency and where the parser may live.
    *Default:* Foundation's `AttributedString(markdown:)` with full syntax, confirmed by a spike over the existing
    guides; `swift-markdown` behind the same block model if the spike finds a gap; never an in-house parser.

H3. **Where does the docs code live: a new `DocsKit` package, a folder in FlowFormat, or inside FlowUI?**
    Decides whether the MCP server (FlowServices) can read the pages and whether FlowFormat's public contract
    (ADR 0036: every change updates the skill) grows.
    *Default:* a new Foundation-only `DocsKit` package used by FlowUI and FlowServices.

H4. **Does `docs/TEMPLATE.md` move into `docs/guides/` so it becomes a Help page?**
    Decides the Templates section and the skill's copy rule (`references/templates.md` copies it).
    *Default:* move it to `docs/guides/templates.md`, leave a one-line pointer at the old path, update the copy rule.

H5. **Does ⌘? open Help (the macOS convention) instead of the keyboard overlay?**
    Decides D-172 and a change to DESIGN §7 and `KeyboardMap`.
    *Default:* yes; the bare `?` keeps the keyboard overlay, and Help › Keyboard Shortcuts stays.

H6. **Which pages ship in Wave 1?**
    Decides the content work, and that the "every action has a page" test can be on from the start.
    *Default:* Start here, four getting-started pages (what Sereno is, your first Flow, events and templates,
    reading a run), thirteen action pages, templates, security, and the three existing guides with front matter.

H7. **User pages that link to ADRs or DESIGN: plain text, links to the repository, or not allowed?**
    Decides how existing guides (which cite ADRs) read in the app while the repository is private.
    *Default:* plain text with "(in Sereno's source)" until the repository is public, then links to the build's tag.

H8. **Example syntax: `json sereno-example` fenced blocks plus links to the skill's example files?**
    Decides how pages are written from Wave 1 on, and that GitHub renders them sensibly.
    *Default:* yes; no custom directive syntax.

H9. **Publish the same files to GitHub Pages or Mintlify now?**
    *Default:* later, not in this PRD; front matter uses `title` and `description` so it stays possible.

H10. **Do the D-147 and D-163 guides keep their Swift copy of the Markdown?**
    *Default:* yes in v1, with a "Read the full guide" link to the Help page and a test that both name the same
    steps; sourcing them from the Markdown is a later chunk.

### Phase 1 — big picture

1. **Who is the learner: a stranger on a fresh Home with no Flows, or you and other power users learning each
   new feature as it ships?**
   Decides the tone, the length of the Welcome tour, and whether tours ship with every feature or only at launch.
   *Default:* both; the Welcome and First Flow tours are written for the stranger, and every later feature with
   setup cost gets a short tour or guide written for someone who already knows the app.

2. **What does "video game-esque" mean to you: doing the real thing with the app watching and confirming
   ("quest" style), a sandboxed practice Home where nothing is real, or clicking through a mock-up?**
   Decides the whole delivery form (see Implementation Decisions) and whether `SimulatedBackend` must be wired
   into the live runtime (an ADR-sized change).
   *Default:* quest style over the real app; no sandbox in v1; tutorial Flows use only Schedule and Notify so
   nothing can reach a device.

3. **Should the Welcome tour start by itself on a fresh database, or only be offered?**
   Decides the first-launch sequence and the one rule that could annoy every new user.
   *Default:* it starts once, by itself, only when the database has no Flows and the tour has never been seen,
   after the HomeKit sheet (if shown) is dismissed; ⎋ ends it at any step and it never auto-starts again.

4. **Which tutorials ship in v1?**
   Decides the size of Wave 2 and what the catalog tests must cover.
   *Default:* four tours (Welcome, Your first Flow, Reading a run, Connect an assistant) and one guide (Slack
   approvals, blocked on the approval ADR for the channel fields; the credential step can be built now).

5. **How will you judge that it works, given there is no telemetry and never will be?**
   Decides what the hands-on pass measures and whether the Help › Tutorials list needs completion marks at all.
   *Default:* your own hands-on pass plus two or three outside testers on a clean Mac, timed; completion marks
   in Help › Tutorials are for the user, not for us.

### Phase 2 — decision tree

6. **Confirm the primary form: anchored steps over the real UI, with static text-and-copy-button guides for
   external services, and no bundled HTML mock-up walkthrough.**
   Everything in Implementation Decisions follows from this; the mock-up route would add a web view and teach a
   UI that no longer matches the app.
   *Default:* yes, as stated.

7. **Should a tour step advance by itself when the app sees the user did the thing (Flow created, node added,
   run finished), or only on Next?**
   Decides whether the engine needs a condition vocabulary and the model has to publish events, or is a slideshow.
   *Default:* detected completion wherever the app can observe it, Next always available once the condition is
   met, "Skip this step" always; the tour never does the step for the user except pure navigation (opening a
   section, expanding the sidebar).

8. **Look: a dimmed scrim with a cut-out around the target (a true spotlight), or just an accent ring and a
   callout (quieter, more Mac-like per PRD §2.3 goal 4)?**
   Decides the overlay drawing, the Reduce Transparency rule and how "game-like" it feels.
   *Default:* scrim with a cut-out, using the existing `scrim` token, pointer events pass through everywhere;
   Reduce Transparency or VoiceOver drops the scrim and keeps the ring and callout.

9. **When a tour builds a Flow, is it a real Flow in your database (named "Tutorial: …", disabled, tagged) or
   something that disappears?**
   Decides whether the First Flow tour needs any special storage and what the user sees in the Flows list.
   *Default:* a real Flow, created only when the user reaches that step, tagged `tutorial`, and the last step
   offers "Keep it" / "Delete it".

10. **For Slack (and later Discord, Teams): should the guide open the exact vendor pages in the browser from
    bundled fixed URLs, knowing those pages and their wording drift, and should it carry screenshots of them?**
    Decides whether `openURL` to an https address is acceptable (the app itself still sends nothing) and the
    maintenance burden of screenshots.
    *Default:* yes to "Open …" buttons with fixed URLs and an "as of <date>" footnote per guide; no vendor
    screenshots in v1 (text names the page and the button exactly, like the Google guide does).

11. **The "Paste the token here" field: does it create an ordinary Credential (kind bearer, name preset such as
    `slack_approvals`, editable) through the existing Credentials path, so the future Approval action can use
    `{{ credentials.slack_approvals }}`?**
    Decides that guides need no new secret store and fixes the handshake with the approval ADR.
    *Default:* yes; the guide only ever creates or replaces a Credential, and shows "Saved as `slack_approvals`"
    with the D-129 check.

12. **Where do people find tutorials: Help › Tutorials (list with checkmarks, Replay), the ⌘K palette, and a
    "Take the tour" link in the empty canvas state, with "Show me how" links from the panes they explain?**
    Decides the menu model changes and whether Settings gets a pane (it should not).
    *Default:* all of the above, no Settings pane.

13. **Is tutorial content Swift data (typed anchors, strings in a String Catalog) or bundled JSON documents?**
    Decides compile-time safety versus writability by an agent or skill, and whether a new document format with
    `format` / `format_version` is needed.
    *Default:* Swift data; anchors are an enum so a renamed control fails the build, strings localise later;
    tours never leave the app, so a document format buys nothing.

### Phase 3 — edges

14. **What happens when the step's target is not on screen (sidebar collapsed, inspector hidden, no Flow open,
    window too small, a sheet up)?**
    Decides the precondition model and keeps a tour from ever wedging the app.
    *Default:* each step declares the state it needs and the tour puts the app in it (open the section, expand
    the pane); if it still cannot find the target it shows the callout un-anchored with a "Take me there"
    button; no step targets anything inside a system sheet in v1.

15. **Hard rule: a tutorial never writes to a real device, and the Devices tour spotlights readings only?**
    Decides the test that guards the bundled tutorial Flow and the content rules for every future tour.
    *Default:* yes, enforced by a test that the tutorial Flow's actions are a subset of {Schedule, Notify} and
    by a review rule in the Tutorials folder guide.

16. **When a D-row moves or renames a control a tour points at, who fixes the tour?**
    Decides a working rule, the same way `.claude/skills/sereno-flows/references/` must change with the format.
    *Default:* the same change; the typed anchor enum makes a removed control a build error, a moved one is
    caught by the hands-on pass and a `TourCatalogTests` check that every step's precondition is reachable.

17. **After an update adds a tour, does it announce itself (banner, dot) or stay silent until opened?**
    Decides whether there is any post-update UI at all.
    *Default:* silent; Help › Tutorials shows a dot beside tours never opened, nothing else.

18. **Should a guide offer "Test connection" (one user-initiated HTTPS call to the vendor, through the same path
    as the HTTP Request action, result shown), or stay offline?**
    This is the only place a tutorial could cause the app itself to talk to the network; it also depends on the
    approval ADR's channel shape.
    *Default:* yes, explicit button, never automatic, on the precedent of "Send test notification"; the guide
    reads "This sends one request to Slack from your Mac" beside it.

19. **English only in v1, with strings in a String Catalog so translation is later work and not a rewrite?**
    Decides nothing structural now; decides how strings are written in every chunk.
    *Default:* yes.

### Where the original questions stand (2026-12-06)

What the build since 2026-11-28 and ADR 0043 did to the 19 questions above and the 5 under "Open Questions".
"Open" means still the owner's to answer, with the default as written.

| # | State | Note |
|---|---|---|
| 1 Learner | Open, unchanged | Help pages serve both learners as reference; tours stay as the default says. |
| 2 "Video game-esque" | Open, unchanged | Help adds a reading path; no change to the quest default, no sandbox. |
| 3 Welcome auto-start | Open, unchanged | The welcome card gains a "Read more in Help" link. |
| 4 Which tutorials in v1 | Changed | The Slack guide shipped with four more (D-147); v1 tutorials are the four tours. |
| 5 How to judge | Open, unchanged | The hands-on pass adds: find any action's page from its inspector. |
| 6 Primary form | Open, narrowed | Tours stand. Form (3) is now Help for everything; still no mock-up, no web view. |
| 7 Auto-advance | Open, unchanged | |
| 8 Spotlight look | Open, unchanged | |
| 9 Tutorial Flow | Open, extended | It is created in the selected home (ADR 0041). |
| 10 Vendor pages, screenshots | Resolved by D-147 | Fixed https "Open" buttons, the "as of" line, no screenshots in v1. |
| 11 Token paste → Credential | Resolved by D-147 | Preset names `slack_approvals`, `discord_approvals`, `teams_approvals`. |
| 12 Where tutorials are found | Changed by D-172 | Help menu: Sereno Help (⌘?), Keyboard Shortcuts, Tutorials ▸; see below. |
| 13 Swift data or JSON | Open, unchanged | Tours keep typed anchors; Help pages are Markdown on purpose (no code per page). |
| 14 Target not on screen | Open, unchanged | |
| 15 Never write a device | Open, extended | Help examples open only through the import sheet, disabled (ADR 0043 §7). |
| 16 Who fixes a moved tour | Open, unchanged | For Help, the `HelpTopic` and action-page tests catch removals. |
| 17 Announce new tours | Open, unchanged | Help never announces anything either. |
| 18 "Test connection" | Resolved by D-146, D-147 | No test button in a guide; the pane's "Check reachability" is the one request. |
| 19 English only | Open, extended | Help pages are English too; localised pages are out of scope. |
| OQ 1 Slack shape | Resolved by ADR 0040 | Bot token plus signing secret (D-146). |
| OQ 2 Shortcuts under Tutorials | Resolved by D-172 | Three Help menu items, not merged. |
| OQ 3 Anchor for the first node | Open, unchanged | |
| OQ 4 Hide overlay while dragging | Open, unchanged | |
| OQ 5 Image budget | Changed | One budget for Help and tours: 5 MB a file, 10 MB for `docs/guides/images/`, tested. |

Question 12 in full: the empty canvas gets "New to Sereno? Start here" (D-172) beside "Take the tour"; panes keep
"Show me how" for guides and gain "Learn more" for pages (D-174); still no Settings pane.

## User Stories

First launch and orientation

1. As a new user, I want a one-screen welcome after the HomeKit permission step, so that I know what Sereno is
   before I see an empty canvas.
2. As a new user, I want a 60-second tour of the sidebar sections (Dashboards, Flows, Devices, Data, Credentials,
   Runs, Settings), so that I know where things live.
3. As a new user, I want the Welcome tour to start by itself only once and only when I have no Flows, so that
   returning users and restored backups are not interrupted.
4. As any user, I want ⎋ to end a tour at once from any step, so that I am never trapped.
5. As any user, I want to resume a tour where I left it, so that an interruption costs nothing.

Your first Flow

6. As a new user, I want a tour that walks me through creating a Flow, adding a Schedule trigger and a Notify
   action, enabling it and running it with ⌘R, so that I see an automation end to end in under five minutes.
7. As a new user, I want the tour to notice when I have done a step (the Flow exists, the node is on the canvas)
   and move on, so that it feels like doing, not reading.
8. As a cautious user, I want the tutorial Flow to be unable to touch my devices, so that I can follow it without
   fear.
9. As a user whose notifications are not allowed yet, I want the tour to take me to Settings › Notifications and
   wait, so that the Notify step actually produces a notification.
10. As a user who finished the tour, I want to choose "Keep it" or "Delete it" for the tutorial Flow, so that my
    Flows list stays mine.

Reading a run and other tours

11. As a user whose Flow failed, I want a tour over the runs drawer that shows where the error, the step's input
    and output and the duration are, so that I can debug without docs.
12. As a user who heard about the assistant integration, I want the MCP pane's connect steps as a tour, so that I
    copy the right thing into the right client.
13. As any user, I want every step reachable by keyboard (↩ or → next, ← back, ⎋ end) and readable by VoiceOver
    (step number, instruction, target name), so that the tutorial is not sighted-and-mouse only.
14. As a user with Reduce Motion on, I want no animated spotlight movement, so that the overlay does not make me
    ill.

Guides for external services

15. As a user setting up Slack approvals, I want numbered steps that name the exact Slack page and button, with an
    "Open" button for each page, so that I am never guessing where to click in Slack.
16. As the same user, I want a copy button for anything I have to paste into Slack (an app manifest, a request
    URL), so that I never retype a long string.
17. As the same user, I want a "Paste the token here" field that saves a Credential in the Keychain, shows the
    credential's name and never shows the token again, so that the secret goes where Flows can use it.
18. As the same user, I want to tick each step as done and come back later with my progress kept, so that a
    20-minute setup can be split.
19. As the same user, I want an explicit "Test connection" button that tells me before it sends anything, so that
    I know when the app talks to Slack and only then.
20. As a Discord or Teams user, I want the same guide shape with my vendor's pages, so that the second and third
    channels are as easy as the first.

Finding and replaying

21. As any user, I want Help › Tutorials to list every tour and guide with a checkmark for the ones I finished and
    a Replay for each, so that I can come back.
22. As a keyboard user, I want tutorials in the ⌘K palette ("Tutorial: Your first Flow"), so that I never need the
    menu.
23. As a user staring at "No Flow open", I want a "Take the tour" link right there, so that the empty state helps.
24. As a user in a pane with a guide (the future Approval channels pane), I want a "Show me how" link at the top,
    so that help is where the task is.

Edges and administration

25. As a user whose sidebar is collapsed, I want the tour to open it rather than point at nothing, so that steps
    always have a target.
26. As a user who navigates away mid-tour (Back, another section), I want the step to offer "Take me there"
    instead of breaking, so that exploring is allowed.
27. As a user who resized the window small, I want the callout to stay inside the window and the target to stay
    visible, so that the overlay never overflows.
28. As a privacy-minded user, I want a guarantee that tutorial progress stays on this Mac and no completion is
    sent anywhere, so that the no-telemetry promise (PRD §5) holds.
29. As a user restoring a backup on a new Mac, I want tutorial progress to be per Mac (not in the backup), so that
    the new Mac offers the tours again.
30. As a contributor, I want to add a tour as data with typed anchors and a test that validates it, so that the
    next feature's tutorial is an afternoon, not a project.

Help and in-app docs (added 2026-12-06)

31. As any user, I want ⌘? to open Sereno Help at the page I last read, so that the documentation is one key away.
32. As a new user, I want a "Start here" page and a short Getting started section, so that I can read what a Flow,
    an event and a template are before or after a tour.
33. As any user, I want one page per action type that says what it does, its fields, what it emits, its errors and
    an example, so that I never guess what an action will do.
34. As any user, I want to search all of Help and land on the heading that matches, so that I find an answer
    without knowing which page holds it.
35. As a user in an action's inspector, I want a Learn more button that opens that action's page, so that help is
    where the work is.
36. As a user in a Settings pane, I want a Learn more link to the page about that pane, so that setup questions are
    answered in place.
37. As a user whose run failed, I want the error to link to the part of Help that explains that error, so that I
    can fix it without searching.
38. As a user reading an example Flow in Help, I want "Open in Sereno" to open the import sheet with my devices to
    map, so that I can try it in seconds and it starts disabled.
39. As a user offline or on an old build, I want Help to work with no network and to describe exactly the version I
    run, so that it is never wrong about my app.
40. As a keyboard and VoiceOver user, I want Help's headings, links, code blocks, tables and images to be read
    properly and reachable by keys, so that Help is usable without a pointer.
41. As a privacy-minded user, I want nothing about what I read or search to be stored beyond the last page or sent
    anywhere, so that the no-telemetry promise holds.
42. As a user asking an assistant connected over MCP, I want it to read Sereno's own pages, so that its answers
    match my version.
43. As a contributor, I want to add a page by adding a Markdown file under `docs/guides/`, with optional front
    matter for title, section and order, so that documentation needs no Swift.
44. As a contributor, I want the build to fail when a page link, anchor, image or example breaks, when an action
    has no page, or when a Learn more target disappears, so that Help never rots silently.
45. As a contributor, I want the same files to read well on GitHub, so that there is one source for the
    repository, the app and a future docs site.
46. As a maintainer, I want pages rendered without HTML, scripts or remote content, so that a careless or hostile
    pull request cannot turn Help into an attack surface.

## Implementation Decisions

### Answered by the repository, so not asked

- **Nothing leaves the Mac.** PRD §5.4 (network through `URLSession` only, loopback by default), PRD §5.2 (no
  telemetry anywhere in the design), ADR 0018. All tutorial text, images and the tutorial Flow are bundled in the
  FlowUI package's resources. Progress is stored locally. Nothing reports completion. A guide's "Open …" button
  hands an https address to the user's default browser through `openURL`, the same mechanism `FirstLaunchView`
  uses for System Settings and the Devices add sheet uses for the Home app; the app itself makes no request. The
  one exception is the user-initiated "Test connection" (Question 18), which reuses the HTTP Request path.
- **No new package dependency, no new framework.** FlowUI depends on the five sibling packages only
  (`Package.swift`). `scripts/check-imports.sh` and ADR 0016 do not name WebKit, so a web view is not forbidden
  by the lint; it is rejected here on the merits (next section). No `Process`, no file access outside
  `.fileExporter` / `.fileImporter` (ADR 0018); tutorials need neither. *(2026-12-06)* Help adds one local
  package, `DocsKit` (Foundation only), read by FlowUI and FlowServices; no third-party dependency unless the
  parser spike needs Apple's `swift-markdown` (ADR 0043 §4, question H2). Help reads only its own bundle.
- **FlowUI never imports AppKit** (ADR 0016, ADR 0028). Everything here is SwiftUI, plus the existing UIKit canvas
  seam for node frames. No bridge member is needed.
- **The eleven action types are fixed** (ADR 0005). Onboarding is UI only; the tutorial Flow uses Schedule and
  Notify as they exist. *(2026-12-06: thirteen, after ADR 0040 added Approval and ADR 0042 Run Command; the set is
  still closed, and Help has one page per type, test-enforced.)*
- **Design tokens only.** Spotlight scrim is `scrim`, the ring is `accent`, the callout is `surfaceRaised` with
  the popover shadow and `r.control`; motion is `t.base`, and Reduce Motion collapses it (DESIGN §2.3). New UI
  rules are `D-NN` rows added when the work starts, not by this PRD (list below).
- **Settings panes** are added by a case in `SettingsPane`, a pane view and a `SettingsModel` slot (FlowUI
  CLAUDE.md "Add a Settings pane"). Guides do not add a pane; they are a component the future Approval channels
  pane (and the MCP pane) embed. *(2026-12-06: built that way, `Packages/FlowUI/Sources/FlowUI/Guides/`, D-147;
  Settings › Commands has its own short guide, `Settings/CommandsGuideView.swift`, D-163.)*
- **Multiple homes** *(2026-12-06, ADR 0041)*: the tutorial Flow and every Help example import into the selected
  home; the Welcome tour's "fresh database" rule counts Flows across all homes.
- **Menu commands** are added through `MenuCommand`, `MenuModel`, `ShellMenuBindings` and `KeyboardMap` (FlowUI
  CLAUDE.md "Add a menu command"). The Help menu today has one item, Keyboard Shortcuts; Tutorials joins it.
  *(2026-12-06: Sereno Help joins it first and takes ⌘?, D-172.)*
- **Copy confirmation** is D-129: `CopyButton` swaps to a green check and "Copied" for `t.copyConfirmation`.
  Guides reuse it and never toast.
- **Secrets** go through the Credentials path only (ADR 0019): `SecretFieldInput`, Keychain, name shown, value
  never shown again ("Stored in the macOS Keychain and never shown again after saving."). The guide's paste field
  is that control with a preset name and kind.
- **Sheets on Catalyst** are system-presented and cannot be drawn over from the shell's overlay (FlowUI gotcha on
  `.presentationSizing(.fitted)`; D-106 draws its own menus for the same reason). Hence Question 14's default: no
  anchored step inside a sheet in v1.
- **Back / Forward** (D-101) stand down under sheets and the palette through `navigationBlocker`. A tour is not
  modal and does not block them; it reacts instead (Question 14).
- **Touch ID** (ADR 0038, D-133): enabling a Flow may prompt when the owner turned the setting on. A tour step
  simply waits for the state it watches; it never bypasses `confirmSensitive`.
- **The Phase 0 mockups are evidence, not spec** (docs/CLAUDE.md "Gotchas"; DESIGN wins). They predate D-85 to
  D-141 and show a different Devices table, inspector and Settings. This is the strongest fact against shipping
  them as tutorials.
- **Sample Flows from the empty state** (D-69) are Proposed and not built *(2026-12-06: Accepted, still not
  built; Help's runnable examples cover the same need from a page)*; the empty state offers Add Flow and
  Import only. The First Flow tour does not depend on D-69.
- **Accessibility identifiers** are used in two places in FlowUI; the anchors this PRD adds are the first
  systematic set, so they are designed as a typed registry rather than strings.
- **Local days, local Mac**: tutorial progress is per Mac. It lives in `UserDefaults` under the `ui.` namespace
  like `ui.sleepBannerDismissed` and the window state, not in the FlowStore `settings` table, which a backup
  exports (`mcp.*` has to opt out of that explicitly). A restored backup on a new Mac therefore offers the tours
  again, which is the right behaviour.

### The three delivery forms, compared

| | (1) Tour over the real UI | (2) Bundled HTML mock-up in a web view | (3) Static screenshot pages |
|---|---|---|---|
| Teaches | the real controls, by doing | a simulation of controls | a picture of controls |
| Stays true to the app | yes, it is the app | no: mockups 01–09 already differ from DESIGN | only until the next D-row |
| Keyboard and VoiceOver | native, inherits the app's | a second accessibility tree to build | native text |
| Cost per new tutorial | data: steps, anchors, text | a new HTML page per feature | screenshots per feature |
| New framework | none | WebKit (not forbidden, not used anywhere) | none |
| Risk | anchors drift when UI moves | two UIs to keep in sync; web content can fetch | screenshots go stale, nobody notices |
| Works for Slack's UI | no | no (we cannot mock Slack) | yes |

**Primary form: (1) tours over the real UI**, driven by a declarative step list. It is the only form that teaches
the app that actually ships, it reuses the app's own accessibility and keyboard handling, and each new tutorial is
data. **Form (3) applies to external services only**, as guides: numbered text steps with exact page names, open
and copy buttons and the credential paste field; screenshots are optional per step and not used in v1 (Question
10). **Form (2) is rejected for v1**: the mockups are Phase 0 evidence and already diverge from the app, a
`WKWebView` brings a renderer with its own network stack into a package that has never loaded one (the mockups
load sibling scripts and would need a navigation delegate that refuses every non-`file:` request), and a
simulation cannot be made to match the app's state (the user's own devices, rooms and Flows). If a future tutorial
needs a sandbox, the right tool is the existing `SimulatedBackend` behind the real UI, which is an ADR, not a web
view.

The tutorial look is designed as HTML first, in a new `mockups/10-tutorials.html`, because that is how this project
designs UI (ADR 0013) and because the spotlight geometry (cut-out, callout placement, small windows) is cheaper to
get right in a browser. The mockup is for design, not for shipping.

### Modules

- **Tutorials catalog** (new, FlowUI, UIKit-free): the `Tour` and `Guide` values that are the content, one static
  list of every tutorial, the typed `TourAnchor` enum, and the bundled tutorial Flow fixture. Pure data; tested
  by `swift test`.
- **Tour engine** (new, FlowUI, UIKit-free): a value type that holds the current tour, step index and per-step
  completion, and advances on events (`next`, `back`, `skipStep`, `end`, `stateChanged(…)`). It knows nothing
  about views. Its state is encoded to the settings keys and decoded on launch. The deep module of this PRD:
  everything interesting about ordering, preconditions, completion detection, resume and replay is here and
  testable without a window.
- **Anchor registry** (new, FlowUI): a `@MainActor @Observable` map from `TourAnchor` to a frame in the shell's
  coordinate space. SwiftUI views register with one modifier (`.tourAnchor(.sidebarFlows)`) built on
  `anchorPreference` in a named coordinate space; the UIKit canvas reports node frames through an additive member
  on the existing canvas contract (`CanvasHost`, ADR 0027 §4) so a step can point at "the trigger node". A
  missing or off-screen anchor is a value, not a crash.
- **Tour overlay** (new, FlowUI, SwiftUI): drawn in the shell above every section and below sheets. A scrim with
  an even-odd cut-out around the target frame (inset by `sp2`, radius `r.control`), a 2 pt `accent` ring, and a
  callout card placed by a small pure layout function (prefers below, then right, then above, then left, always
  inside the window). Pointer events pass through everywhere; the overlay only intercepts its own buttons and
  keys. Steps without a target (the welcome card) show the card centred over a full `scrim`.
- **Guide component** (new, FlowUI, SwiftUI + a UIKit-free `GuideModel`): a numbered list of `GuideStep`s inside
  a `SettingsGroup`-style container. Each step renders its text (exact page and button names in semibold), an
  optional "Open <page>" button, optional `CopyButton`s with the values to paste, an optional secret paste field
  that saves a Credential, an optional "Test connection" button, and a Done tick. Progress is per guide in the
  settings keys.
- **State bridge** (modification, FlowUI `AppModel`): publishes the observations tours watch (current section,
  sidebar collapsed, open Flow id and its action types, selected node type, last run outcome for a Flow id,
  Settings pane shown, notification authorization, credential names) as one `TourObservedState` value, and
  performs the navigation a step's precondition asks for. It also owns the auto-start rule for Welcome.
- **Entry points** (modification, FlowUI Palette and Shell): Help › Tutorials ▸ with one item per tutorial
  (checkmark when completed, "Replay" wording when completed), palette commands, the empty-state link, and
  "Show me how" at the top of the MCP pane (the Approval channels pane when it exists).
- **Docs**: DESIGN §15 "Tutorials" (new section), the D-rows below, PLAN rows, CHANGELOG, a `CLAUDE.md` for the
  Tutorials folder, listed in docs/CLAUDE.md "Agent guides".

### Content model

A **tour** is: a slug (`welcome`, `first-flow`, `reading-a-run`, `connect-assistant`), a title, a one-line
summary for the Help list, an ordered list of steps, and an `autoStart` rule (`never` or `freshDatabase`). A
**step** is: a title ("Step 2 of 6"), the instruction (one or two sentences, imperative, plain words, no slugs or
internal names), an optional anchor (`TourAnchor?`; nil means an un-anchored card), a precondition (the app state
the step needs, from a closed vocabulary: `section(_)`, `sidebarExpanded`, `inspectorVisible`, `flowOpen`,
`settingsPane(_)`, `drawerOpen`), a completion rule (`manual`, or `when(_)` from a closed vocabulary:
`sectionShown(_)`, `flowCreatedWithTag(_)`, `flowHasAction(type, tag)`, `nodeSelected(type)`,
`flowEnabled(tag)`, `runFinished(tag)`, `notificationsAuthorized`, `credentialExists(name)`), an optional image
(an SF Symbol name or a bundled PNG under 600 px wide; none in v1 tours), and an optional "do it" action the tour
may perform itself, limited to navigation (`showSection`, `expandSidebar`, `openSettings(pane)`).

A **guide** is: a slug (`slack-approvals`), a title, a vendor name, an "as of" date for the vendor wording, and
ordered `GuideStep`s: text, optional `OpenPage(title, url)`, zero or more `CopyValue(label, value)` (values may be
computed, such as the Webhook base URL from Settings), an optional `SecretPaste(credentialName, kind, label)`,
an optional `TestConnection`, and whether the step is required before the next one is enabled (a token step is).

The **tutorial Flow** is a fixture bundled in FlowUI resources, a `sereno.flow` document that validates clean, with
a Schedule trigger ("every day at 8:00") and one Notify action ("Good morning from Sereno"), tagged `tutorial`,
and an example device name nowhere: it has no device refs at all. A test asserts its action types are a subset of
{Schedule, Notify}.

### Engine contract

The engine is a value type with `start(tour)`, `resume(from: saved)`, `next()`, `back()`, `skipStep()`, `end()`,
`replay()`, and `observe(state: TourObservedState)`. It exposes `current: (tour, step, index, count)?`,
`stepIsComplete: Bool`, `missingPrecondition: Precondition?` and `pendingNavigation: NavigationAction?`. Rules:

- `next()` is allowed whenever the step is complete or its rule is `manual`; `skipStep()` is always allowed;
  `back()` returns to the previous step and marks it incomplete only if its rule is `manual`.
- `observe(state:)` evaluates the current step's completion rule and, when it turns true, marks the step complete;
  the UI shows "Next" as the primary button but never advances by itself, so the user reads what happened.
  Exception: steps whose rule is `sectionShown(_)` advance at once (the user asked to go there and is there).
- A precondition that is not met sets `pendingNavigation`; the state bridge performs it once and reports back
  through the next `observe`. If the state still does not satisfy the precondition, the overlay shows the
  un-anchored callout with "Take me there".
- `end()` saves the step index as the resume point; `replay()` starts at step 0; completing the last step records
  `completed` with the date and clears the resume point.
- Persistence: `ui.tutorials.<slug>.step` (integer, absent when not started or completed) and
  `ui.tutorials.<slug>.completed` (ISO-8601 date string). `ui.tutorials.welcome.seen` is set when Welcome has
  auto-started once, whether or not it completed, so it never auto-starts again. Guides use
  `ui.guides.<slug>.done` (an array of step indexes).

### Overlay look and behaviour (to become D-rows)

- Scrim `scrim` over the whole window below sheets, even-odd cut-out around the anchor inset by `sp2` with
  `r.control`; a 2 pt `accent` ring on the cut-out edge. With no anchor, the scrim is uniform and the callout is
  centred. With Reduce Transparency, or when VoiceOver is running, no scrim: ring and callout only.
- Callout: `surfaceRaised`, the popover shadow, `r.control`, 320 pt wide, `sp4` padding; header "Step n of N" in
  `fs.sm` `textSecondary`, the instruction in `body` `textPrimary`, then a row of buttons: "Skip tour" (text
  button, leading), then Back (secondary), Next or Done (primary). Placement below the target, else right, above,
  left, always inside the window with `sp3` margin; a one-line "Take me there" variant when un-anchored because
  the precondition failed.
- Keys while a tour is up and no field is editing: ↩ and → Next (when allowed), ← Back, ⎋ end the tour (saving
  the resume point). The bare `?` help and ⌘K keep working; the palette closes the callout while it is up and
  the callout returns when it closes.
- Motion: the cut-out and callout move with `t.base` and `ease`; Reduce Motion makes them jump.
- Pointer events pass through the scrim; nothing is modal; clicking outside the callout does nothing.
- The callout is a single accessibility container labelled "Tutorial, step n of N: <instruction>", VoiceOver
  focus moves to it when a step appears (`accessibilityFocused`), and an announcement is posted. While a step
  is active its anchored control carries the accessibility hint "Tutorial: <instruction>". The scrim and ring are
  accessibility-hidden. Every button has a label; Next carries the key equivalent in its tooltip.
- Window too small for the callout beside the target: the callout docks to the bottom edge of the window, full
  width minus margins, and the ring stays on the target.

### Guides look and behaviour (to become D-rows)

- A guide is a vertical list of numbered steps in the pane that owns it, under a one-paragraph preface that says
  where the work happens ("Everything below happens on Slack's site, in your browser. Sereno sends nothing until
  you press Test connection.") and the "as of" date.
- Step row: number in a 24 pt circle (`accent` once done, `border` otherwise, a check inside when done), the text
  with exact page and button names in semibold, then its controls on one line: "Open <page>" (secondary), copy
  buttons (D-129), then on the next line the secret paste field with its "Save as credential" button and the
  Credential name (editable, monospace, preset), and "Test connection" where declared.
- A required step (the token) disables the steps after it until done; every other step can be ticked in any
  order. Ticks persist per Mac.
- A saved token shows "Saved as `slack_approvals`" with the D-129 check and the field clears; saving over an
  existing name uses the Credentials "Replace secret" path and says so first.
- "Open <page>" opens the fixed https address in the default browser and never passes anything but that address.
- "Show me how" at the top of a pane scrolls to the guide and opens its first undone step.

### Help (ADR 0043; added 2026-12-06)

The architecture, security model and tests are in ADR 0043; this section names the modules and the content rules.

**Modules**

- **DocsKit** (new package, Foundation only): `FrontMatter` (the YAML subset of ADR 0043 §3 and its fallbacks),
  `DocParser` (Foundation's Markdown parser folded into the `DocBlock` / `DocInline` tree, GitHub alerts as
  callouts, GitHub heading anchors, raw HTML dropped, the size and depth limits), `DocLinkResolver` (relative links,
  aliases, anchors, images confined to the root, the scheme allowlist, the host-disguise rule), `DocsLibrary` (loads
  the bundled tree once, off the main actor; pages by id, sections in order), `DocsIndex` (the search). The deep
  module of Help: everything that can be wrong about a page is decided here and tested without a window.
- **Bundling** (App): two folder references in `App/project.yml` (`docs/guides` → `guides/`, the skill's examples
  → `examples/`), the composition root handing their URLs to `DocsLibrary`, and the copy check at the end of
  `scripts/build-app.sh`.
- **Help views** (new FlowUI folder `Help/`): `HelpModel` (`@MainActor @Observable`: route, history for Back and
  Forward, search text and results, `ui.help.lastPage`), the Help window scene, the sidebar, `DocPageView` and one
  small view per block kind, the example card, the not-found page.
- **`HelpTopic`** (FlowUI `Help/HelpTopic.swift`): the typed Learn more targets and their routes, one table.
- **Learn more wiring**: the inspector header button, the Settings title-row link, the run-error link (D-174).
- **Entry points**: Help › Sereno Help (⌘?), the palette's "Open Sereno Help" and Help group, the empty-canvas
  "Start here" link (D-172, D-173).
- **MCP**: `list_docs` and `read_doc` in `FlowServices/MCP/MCPTools+Docs.swift` (ADR 0043 §8); SKILL.md §11 rule.
- **Content**: the pages of question H6, each in plain words for a person using the app.

**Content rules** (they go into a `docs/guides/CLAUDE.md` written in Chunk O)

- Outcome-level, plain words; no internal type names, no settings keys; slugs and field names in `code` only where
  the user types them.
- An action page has, in order: what it does (two sentences), when to use it, its fields (a table: field, what it
  means, default), what it emits (a JSON example), its errors (one `###` heading per code, so Learn more can land
  there), one runnable example, "See also".
- Examples write to no lock, garage door or security system unless the page is about that, and then the prose says
  so before the card. No credential values, no raw device ids, no real names of people, homes or rooms.
- Images go in `images/<page>/`, with alt text, at most 5 MB each and 10 MB in all.
- A page added under `docs/guides/` is a page users see at the next build; drafts start with `_`.

**Acceptance criteria (Help)**

- [ ] A new `.md` file under `docs/guides/` with no front matter appears in the Help window after a rebuild, in the
      right section, titled from its first heading, with no code change.
- [ ] ⌘? opens Sereno Help at the last page; the bare `?` still opens the keyboard overlay.
- [ ] Every action type's inspector has Learn more, and it opens that action's page; every Settings pane with a page
      has Learn more; a run error whose code has a topic links to its heading.
- [ ] Search finds a word from any page's body and opens the page at the matching heading; ⌘K lists Help results.
- [ ] Headings, paragraphs, lists, code blocks with Copy, tables, callouts, images and links render with tokens only,
      in light and dark, and match `mockups/12-help.html`.
- [ ] An example card's Open in Sereno opens the import sheet into the selected home and the Flow arrives disabled.
- [ ] Help works with networking off; no request leaves the Mac from Help except a clicked `https` link, which
      opens in the browser.
- [ ] Raw HTML, a `javascript:` link, a remote image and a `../../` image path in a test page render inertly.
- [ ] `list_docs` and `read_doc` answer over MCP with the shapes of ADR 0043 §8 and log tool names only.
- [ ] The drift tests of ADR 0043 §10 run in CI and fail on a broken link, anchor, image, example, front matter, a
      missing action page or a missing Learn more target.
- [ ] VoiceOver reads headings with levels, links, code blocks and callouts; every control works by keyboard.

### D-rows this PRD will need

Added to `docs/DECISIONS.md` when the work starts (status Proposed), with the rule written in DESIGN §15:

- D-149 Tutorials exist: tours over the real UI and guides for external services; Help › Tutorials, palette
  commands, the empty-state link, "Show me how" in panes; progress per Mac, never forced after completion.
- D-150 Welcome tour auto-starts once on a fresh database after the HomeKit sheet; ⎋ ends it; never again.
- D-151 Tour overlay anatomy: scrim with cut-out, ring, callout placement, docking in small windows, pointer
  pass-through, Reduce Transparency and VoiceOver rules.
- D-152 Tour keys: ↩ / → Next, ← Back, ⎋ end; interplay with `?` and ⌘K.
- D-153 Tour steps advance only on Next (except section steps); completion is detected and shown, never acted on.
- D-154 Tutorial Flows are real Flows tagged `tutorial`, Schedule and Notify only, Keep / Delete at the end.
- D-155 Guide anatomy: numbered steps, exact page names, Open and Copy buttons, the secret paste field that saves
  a Credential, required steps, the "as of" footnote, "Test connection" wording.
- D-156 Help › Tutorials list: checkmarks, Replay, the dot for never-opened tours; no Settings pane.

*(2026-12-06)* D-155's subject was decided and built as D-147; D-149 to D-156 stay reserved for the tours. Help's
rules are already rows, Proposed: D-171 the Help window, D-172 opening Help and ⌘?, D-173 search, D-174 Learn more,
D-175 the example card, D-176 links and images. DESIGN §15 becomes "Help and tutorials" (§15.1 Help window, §15.2
Learn more, §15.3 examples, §15.4 tours, §15.5 guides), written by Chunk J from what was built.

### Trade-offs accepted

- Anchors drift when UI moves; the typed enum catches removals at build time, but a control that moved to a
  different pane needs a human. Accepted because the alternative (screenshots) drifts silently.
- No sandbox: the First Flow tour uses the user's real database. Accepted because the tutorial Flow cannot touch
  a device and is deletable at the end, and because a practice Home is an ADR of its own.
- No steps inside sheets in v1. Accepted; the Credentials sheet and Import sheet are already self-explanatory, and
  the guide keeps its paste field outside any sheet.
- Tours do not do the step for the user. Accepted; a "Do it for me" button is a cheap later addition once the
  navigation actions exist, and the quest feel depends on the user doing it.
- No vendor screenshots in v1. Accepted; text with exact names ages better and the owner's screenshot convention
  (docs/guides/images) can be applied later per step.

## Testing Strategy

- **Tour engine** (unit, `swift test`, no UI): ordering, Next allowed only when complete or manual, Back marks a
  manual step incomplete, Skip always allowed, section steps advance at once, precondition sets
  `pendingNavigation` once, resume from a saved step, replay from zero, completion recorded with a date and the
  resume point cleared, Welcome's `seen` flag set on auto-start even when ended at step 1. These are the tests
  that make the feature trustworthy; the view is thin.
- **Catalog** (unit): every tour has 3 to 10 steps; every step's instruction is under 200 characters and contains
  no slug, no `ui.` key and no device name from the simulator fixtures; every anchored step's precondition is one
  that can show that anchor (a table in the test maps anchors to the preconditions that reveal them); slugs are
  unique; the tutorial Flow validates clean through `FlowFormat`'s validator and its action types are a subset of
  {Schedule, Notify}; it has no `device_refs`. Prior art: `KeyboardMap`'s check that every command has a row,
  `SkillExamplesTests`, `FormChecklistTests`.
- **Anchor registry** (unit): registering, updating and removing frames; a query for a missing anchor returns nil;
  the callout placement function stays inside a given window rect for targets at every edge and corner, and docks
  when nothing fits. Pure geometry, table-driven.
- **Guide model** (unit): step ticks persist and reload; a required step gates the next; the secret paste calls a
  stub credential saver with the preset name and kind and clears the field; a name collision routes to replace;
  "Test connection" is never called without the user action. Prior art: `StartupModel` tests with a stub
  `HostServices`.
- **State bridge** (unit against the in-memory `AppRuntime` on `SimulatedBackend`): `TourObservedState` reflects
  a created Flow with the tag, an added action type, an enabled Flow, a finished run; the Welcome auto-start rule
  is true only with zero Flows and no `seen` flag.
- **Persistence**: keys written and read through the same `UserDefaults` suite the model already uses for
  `ui.sleepBannerDismissed`; a test with an ephemeral suite.
- **Hosted tests**: none required. If the overlay's cut-out layout needs a body-count check, it joins the one
  `.serialized` `SectionGridInvalidationTests` suite under the Controls guide's rules.
- **Hands-on**: the owner's pass on a clean database (Welcome auto-start, First Flow end to end, notification
  arrives, ⎋ and resume, Help › Tutorials checkmarks), a VoiceOver pass (focus lands on each callout, the hint on
  the target reads), a Reduce Motion / Reduce Transparency pass, and a 900 × 600 window pass for docking.
  The Slack guide is walked by the owner with his own workspace; agents never sign in anywhere.
- **Lint**: `swiftformat`, `swiftlint --strict`, `scripts/check-imports.sh` (no new frameworks),
  `awk 'length > 120'` over the docs.
- **Help** *(2026-12-06; detail in ADR 0043 §10)*: DocsKit unit tests (parser per block kind, alerts, anchors and
  duplicates, front matter and fallbacks, raw HTML dropped, limits, link schemes, the host-disguise rule, search
  ranking); drift tests over the repository's `docs/guides` (front matter, links, anchors, images, no symlinks,
  examples validate through FlowFormat, no credential-shaped strings, every `ActionType` has a page, every
  `HelpTopic` resolves); `HelpModel` tests (Back / Forward history, last page, search state, not-found route);
  MCP tool tests; the bundle copy check in `scripts/build-app.sh`; the owner's hands-on: read, search, Learn more
  from three inspectors and two panes, open an example, VoiceOver over one page.

## Out of Scope

- The Approval action, its ADR, the Approval channels Settings pane and the channel configuration fields (channel
  id, signing secret, which messages). This PRD only promises that the guide component can host that pane's
  walkthrough and that the token step creates a Credential.
- A practice Home: `SimulatedBackend` wired into the live runtime so tutorials can touch fake devices. Its own
  ADR when wanted.
- Video, animated GIFs or recorded screen captures inside the app.
- A WKWebView or any web content in the app (rejected above; for Help too, ADR 0043).
- *(2026-12-06)* Publishing the pages to GitHub Pages or Mintlify (later; the files stay compatible).
- *(2026-12-06)* A registered URL scheme (`sereno://`) for Help or anything else (ADR 0043 §6).
- *(2026-12-06)* Help pages downloaded, edited or added by the user at run time; an Apple Help Book.
- *(2026-12-06)* Sourcing the D-147 and D-163 guides from their Markdown (question H10: a later chunk).
- Steps anchored inside system sheets (Import, Credentials, panel editor).
- "Do it for me" buttons beyond navigation.
- Vendor screenshots in guides (v1 ships text; the slot exists).
- Localisation beyond putting strings in a String Catalog.
- Any form of usage reporting, completion counting or remote content.
- Changes to the Claude skill (`.claude/skills/sereno-flows`): the Flow document format does not change.
  *(2026-12-06: one exception, SKILL.md §11 gains the rule to read Help through `read_doc`; and if question H4
  moves `TEMPLATE.md`, the copy rule's source path changes.)*

## Open Questions

Beyond "Questions for Jorge":

- The Approval ADR will decide whether Slack is reached by Incoming Webhooks (no token to paste, a URL to store as
  a Credential of kind custom) or by a bot token plus Events API (a token and a signing secret). The guide's step
  list is written once that is known; the component does not care. *(Resolved by ADR 0040: bot token and signing
  secret, D-146.)*
- Should Help › Tutorials also carry "Keyboard Shortcuts" so Help has one coherent list, or stay two items?
  *(Resolved by D-172: Sereno Help, Keyboard Shortcuts, Tutorials ▸.)*
- Does the canvas need an anchor for "the first action node" (the First Flow tour's "select the Notify node" step)
  or is "any selected node of type Notify" detection enough without a ring? Default: detection without a ring on
  the node; the ring stays on the inspector.
- Whether the tour overlay should hide while the user drags on the canvas, to keep the canvas's 60 fps budget
  (ADR 0015). Measure with `scripts/perf-canvas.sh` once built; the scrim is one layer and should be free.
- Image budget: cap bundled tutorial PNGs at 2 MB total; none are needed in v1. *(Changed 2026-12-06: one budget
  with Help, 5 MB a file and 10 MB for `docs/guides/images/`.)*

## Risks & Mitigations

| Risk | Mitigation |
|---|---|
| A tour points at a control that moved after a D-row and nobody notices | typed `TourAnchor` enum (removal is a build error); catalog test maps anchors to preconditions; PLAN working rule: a D-row that moves an anchored control updates the tour in the same change; owner's hands-on pass replays every tour before a signed build |
| The Welcome auto-start annoys returning users or testers | fires only with zero Flows and no `seen` flag; ⎋ at any step; `seen` set on start, not completion |
| Overlay steals pointer or key events from the app | pass-through scrim; only the callout's buttons and the three tour keys are intercepted; keys stand down while a field edits, like the bare `?` |
| The tutorial Flow does something real | Schedule + Notify only, no device refs, test-enforced; the Notify step needs notification permission and the tour asks for it through the existing pane |
| Vendor pages and wording drift | "as of <date>" per guide, exact names in semibold, no screenshots in v1, the Google guide's convention ("if a button reads slightly differently, take the one that means the same") |
| A token is leaked through the guide | `SecretFieldInput`, saved through the Credentials path only, never echoed, never logged; the guide shows the credential name only; no autocomplete or clipboard read |
| VoiceOver users get a dimmed screen and no idea why | with VoiceOver running, no scrim; focus moves to the callout; the target carries the step as its hint |
| Scope creep into a tutorial authoring platform | content is Swift data in one folder; the step and completion vocabularies are closed enums; new tours are data, new vocabulary is a PRD change |
| Canvas performance under a full-window overlay | one scrim layer, no per-frame work; measure with the perf script; hide the overlay during a drag if needed |
| Help pages go stale or wrong (2026-12-06) | drift tests (ADR 0043 §10); one page per action enforced; content rules in `docs/guides/CLAUDE.md`; a change to an action's fields updates its page in the same change (a working rule beside ADR 0036's) |
| A hostile or careless pull request uses a page as an attack surface | no HTML, no web view, `https`-only links after a click, images confined to the bundle, size limits, review of `docs/` (ADR 0043 §9) |
| Foundation's Markdown parser lacks a block kind the pages need | Wave 1 spike over every existing guide; `swift-markdown` behind the same block model |
| A second window destabilises Catalyst scene handling or menu-bar mode | Wave 1 spike; fallback to a Help section in the main window with the same views |
| An incremental build ships stale Help | the copy check at the end of `scripts/build-app.sh` fails the build |

## Project Management

Branch `p1/onboarding-prd` carries this document only. Implementation branches follow the working rules: one
`p1/<task>` per chunk, exclusive file lists, `--no-ff` merges, Swift Testing, conventional commits. Chunks in the
same wave touch disjoint folders. The owner's answers to "Questions for Jorge" gate Wave 1 (Questions 2, 6, 7 and 8
change the engine's vocabulary and the overlay's drawing).

*(2026-12-06)* The waves are restructured so Help is the foundation: **Wave 1** builds the docs foundation
(DocsKit, bundling and drift tests, the two mockups, the first pages, then the Help window); **Wave 2** puts Help in
context (Learn more, examples, MCP) while the tour engine and anchors are built beside it; **Wave 3** builds the
tours, whose steps and welcome card link to Help pages; **Wave 4** integrates and closes the docs; **Wave 5** is the
hands-on pass. Questions H1 to H8 gate Wave 1; Questions 2, 6, 7 and 8 now gate Wave 2's Chunks A and B. Chunks C
and H were built with the approval system (D-147). The original plan is kept below the new overview.

### Overview

| Chunk | Wave | Status | Dependencies |
|-------|------|--------|-------------|
| L. DocsKit: front matter, parser spike, block model, links, library, search | 1a | pending | — |
| M. Bundling, copy check and drift tests | 1a | pending | — (uses L's API names; lands after L) |
| N. Mockup 12: Help window, page, search, Learn more, example card | 1a | pending | — |
| D. Mockup 10: tutorial overlay and guide look | 1a | pending | — |
| O. First pages and `docs/guides/CLAUDE.md` | 1a | pending | H4, H6 answered |
| P. Help window, renderer, search, ⌘? and menu | 1b | pending | L, N |
| Q. Learn more: `HelpTopic`, inspector, Settings, run errors | 2 | pending | M, O, P |
| R. Runnable examples and the palette's Help group | 2 | pending | P |
| S. MCP `list_docs`, `read_doc`, SKILL.md §11 | 2 | pending | L, M |
| A. Tour model, engine and persistence | 2 | pending | — |
| B. Anchor registry, modifier, canvas seam | 2 | pending | — |
| C. Guide component and model | — | ☑ built (D-147, `Guides/`) | — |
| E. Tour overlay view | 3 | pending | A, B, D |
| F. Catalog: Welcome, First Flow, Reading a run, Connect an assistant | 3 | pending | A, O (steps link to pages) |
| G. Entry points: Help › Tutorials, palette, empty state, "Show me how" | 3 | pending | A, P (the Help menu) |
| H. Slack approvals guide content | — | ☑ built (D-147, five guides) | — |
| I. State bridge and shell integration | 4 | pending | E, F, G |
| J. Docs close: D-149 to D-156, D-171 to D-176, DESIGN §15, PLAN, CHANGELOG, folder guides | 4 | pending | E, F, G, Q, R, S |
| K. Hands-on and accessibility pass (tours and Help) | 5 | pending | I, J |

### Original wave plan (2026-11-28, superseded by the overview above)

| Chunk | Wave | Status | Dependencies |
|-------|------|--------|-------------|
| A. Tour model, engine and persistence | 1 | pending | — |
| B. Anchor registry, modifier, canvas seam | 1 | pending | — |
| C. Guide component and model | 1 | pending | — |
| D. Mockup 10: tutorial overlay and guide look | 1 | pending | — |
| E. Tour overlay view | 2 | pending | A, B, D |
| F. Catalog: Welcome, First Flow, Reading a run, Connect an assistant | 2 | pending | A |
| G. Entry points: Help menu, palette, empty state, "Show me how" | 2 | pending | A |
| H. Slack approvals guide content | 2 | pending | C (channel fields ⏸ approval ADR) |
| I. State bridge and shell integration | 3 | pending | E, F, G |
| J. Docs close: D-149 to D-156, DESIGN §15, PLAN, CHANGELOG, folder guide | 3 | pending | E, F, G, H |
| K. Hands-on and accessibility pass | 4 | pending | I, J |

### Wave 1 — Docs foundation (added 2026-12-06)

1a: L, M, N, D and O run in parallel (M lands after L's types merge; it only adds tests, the App spec and the
script). 1b: P, once L and N are in.

#### Chunk L: DocsKit
- **What**: the new `Packages/DocsKit` package (Foundation only): first a spike that parses every file in
  `docs/guides/` and `docs/TEMPLATE.md` with Foundation's Markdown parser and records what each block kind yields
  (a dated note in `docs/research/`); then `FrontMatter`, `DocParser` with `DocBlock` / `DocInline`, `DocLinkResolver`,
  `DocsLibrary` and `DocsIndex` per ADR 0043 §3 to §5 and §9. If the spike finds a gap, `swift-markdown` replaces the
  parser behind the same types and the report says why.
- **Why this wave**: everything in Help reads through it.
- **Modules/files touched**: new `Packages/DocsKit/` (sources, tests, `CLAUDE.md`); `scripts/check-imports.sh`
  rule (ii) extended to DocsKit; the CI loop over packages (`.github/workflows/ci.yml`) gains DocsKit.
- **Depends on**: H2, H3 answered.
- **Produces**: the library, parser and index for P, Q, R, S and the drift tests of M.
- **Acceptance criteria**:
  - [ ] Every block kind, GitHub alerts, anchors with duplicates, front matter with every fallback, raw HTML
        dropped, the limits, link schemes and the host-disguise rule each have a test.
  - [ ] Imports Foundation only; plain `swift test` passes.
- **Verification**: `cd Packages/DocsKit && swift test`; `scripts/check-imports.sh`.

#### Chunk M: Bundling, copy check and drift tests
- **What**: the two folder references in `App/project.yml`; the composition root passing the bundle URLs to a
  `DocsLibrary`; the copy check at the end of `scripts/build-app.sh`; the drift tests of ADR 0043 §10 that need only
  DocsKit and FlowFormat (front matter, links, anchors, images, symlinks, examples, credential shapes).
- **Why this wave**: from now on a broken page fails CI, before the window exists.
- **Modules/files touched**: `App/project.yml`, `App/Sereno/` (composition root only), `scripts/build-app.sh`,
  `Packages/DocsKit/Tests/DocsKitTests/Drift*` (test target gains FlowFormat).
- **Depends on**: L's types.
- **Produces**: the bundled `guides/` and `examples/` folders; CI coverage of the tree.
- **Acceptance criteria**:
  - [ ] A new `.md` file appears in the built bundle without `xcodegen`; a missing one fails `build-app.sh`.
  - [ ] Each drift test fails on a planted bad page (a test fixture outside `docs/guides`).
- **Verification**: `xcodegen generate --spec App/project.yml`; `scripts/build-app.sh --no-sign`; `swift test`.

#### Chunk N: Mockup 12, Help
- **What**: `mockups/12-help.html` on the shared tokens: the Help window (sidebar, sections, a long page with every
  block kind, callouts, a table, an image, links), search with results and the no-result state, Learn more in an
  inspector header and a Settings title row, the heading highlight, the example card collapsed and open, light and
  dark, a 640 × 420 window.
- **Why this wave**: HTML first (ADR 0013); gives P its measurements and the owner something to react to.
- **Modules/files touched**: `mockups/12-help.html` only.
- **Depends on**: none.
- **Produces**: measurements for D-171 to D-176 and DESIGN §15.1 to §15.3.
- **Acceptance criteria**:
  - [ ] `scripts/lint-mockups.py` clean; opens from `file://`; both themes; proposed tokens (`help.readingW`) in a
        `/* PROPOSED TOKENS */` block.
- **Verification**: `python3 scripts/lint-mockups.py mockups/12-help.html`; `scripts/screenshot-mockup.sh`.

#### Chunk O: First pages
- **What**: the pages of question H6 with front matter: `index.md` (Start here), `getting-started/` (four pages),
  `actions/` (thirteen pages in the content rules' shape, from PRD §7, the skill's `references/actions.md` and the
  inspector schemas), `templates.md` (if H4), `security.md`; front matter on the three existing guides and their
  maintainer notes turned into HTML comments; `docs/guides/CLAUDE.md` with the content rules; `docs/CLAUDE.md`
  "Agent guides" lists it.
- **Why this wave**: the "every action has a page" test is on from Wave 2, and P needs real pages to show.
- **Modules/files touched**: `docs/guides/**` (new files and front matter only), `docs/TEMPLATE.md` (pointer, if
  H4), `.claude/skills/sereno-flows/references/templates.md` copy rule (if H4), `docs/CLAUDE.md`.
- **Depends on**: H4, H6, H7, H8 answered.
- **Produces**: the content P renders and Q links to.
- **Acceptance criteria**:
  - [ ] Every action page has the sections of the content rules, one `###` heading per error code it can emit, and
        one runnable example that validates (`sereno-validate`).
  - [ ] Plain words; no secret, no real home, room or person names; lines at most 120 columns.
- **Verification**: M's drift tests; `swift run --package-path Packages/FlowFormat sereno-validate <example>`.

#### Chunk P: Help window, renderer, search, ⌘? and menu
- **What**: first a spike of the second scene on Catalyst (H1: one instance, no duplicate main window, menu-bar
  mode, frame restoration, quit); then FlowUI `Help/`: `HelpModel`, the window (or the section fallback), the
  sidebar, `DocPageView` and the block views per D-171 and D-176, search per D-173, Back / Forward, the footer, the
  not-found page; Help › Sereno Help with ⌘? and Keyboard Shortcuts on `?` only (D-172; `MenuCommand`,
  `KeyboardMap`, `App/Sereno/MenuBar.swift`); the empty canvas's "Start here" link; a `Help/CLAUDE.md`.
- **Why this wave**: the end of the foundation: Help readable in the app.
- **Modules/files touched**: new `Packages/FlowUI/Sources/FlowUI/Help/`; `Palette/{MenuCommand,KeyboardMap}.swift`;
  `Shell/AppShellView.swift` (the "No Flow open" state, one link); `App/Sereno/{SerenoApp,MenuBar}.swift`;
  `App/project.yml` if the scene manifest needs a key; `Packages/FlowUI/Package.swift` (DocsKit); `Theme/DesignTokens.swift` (additive).
- **Depends on**: L, N.
- **Produces**: the window Q, R and the tours open.
- **Acceptance criteria**:
  - [ ] The Help acceptance criteria above on rendering, ⌘?, search, offline and inert content pass.
  - [ ] `KeyboardMap` consistency test updated and green; tokens only; `#Preview` per block kind in both themes.
  - [ ] VoiceOver: headings with levels, links, code blocks and callouts read as ADR 0043 §11 says.
- **Verification**: `swift test` in FlowUI and DocsKit; `scripts/build-app.sh --no-sign`; the orchestrator's AX pass.

### Wave 2 — Help in context, and the tour foundation (added 2026-12-06)

Q, R and S run in parallel with the tour Chunks A and B (moved here from Wave 1; their sections follow). Q touches
the inspector, Settings and Runs; R the Help folder and the import entry; S FlowServices and the skill; A and B the
new Tutorials folder and the canvas contract.

#### Chunk Q: Learn more
- **What**: `HelpTopic` and its route table; the inspector header button, the Settings title-row link and the
  run-error link per D-174; the heading highlight; the FlowUI test that every `ActionType` has a page and every
  `HelpTopic` resolves against the repository's `docs/guides`.
- **Modules/files touched**: `Help/HelpTopic.swift`; `Inspector/` (the header only), `Settings/` (title rows only),
  `Runs/` (the error panel only); tests `HelpTopicTests`.
- **Depends on**: M, O, P.
- **Acceptance criteria**:
  - [ ] Learn more on all thirteen inspectors and every Settings pane with a page; a run error with a topic links to
        its heading; removing a heading in a fixture fails the test.
- **Verification**: `swift test --filter HelpTopic`; Catalyst build; AX pass.

#### Chunk R: Runnable examples and the palette's Help group
- **What**: the example card (D-175) for `json sereno-example` blocks and links to bundled examples; Open in Sereno
  through the ⌘V import path into the selected home; the "doesn't open in this version" state; the ⌘K Help group
  and "Open Sereno Help" (D-172, D-173).
- **Modules/files touched**: `Help/` (card), `Import/` (an entry that takes a document and a source label only),
  `Palette/` (the group); tests.
- **Depends on**: P.
- **Acceptance criteria**:
  - [ ] Open in Sereno shows the import sheet with "From Sereno Help. It starts disabled."; the imported Flow is
        disabled and in the selected home; nothing runs.
- **Verification**: `swift test --filter Example`; Catalyst build; hands-on with one example.

#### Chunk S: MCP docs tools
- **What**: `list_docs` and `read_doc` per ADR 0043 §8 in `FlowServices/MCP/MCPTools+Docs.swift`; FlowServices
  depends on DocsKit; the runtime receives the `DocsLibrary` from the composition root; SKILL.md §11 rule; a dated
  note in ADR 0039 §4 when ADR 0043 is accepted.
- **Modules/files touched**: `Packages/FlowServices/Sources/FlowServices/MCP/`, `Packages/FlowServices/Package.swift`,
  `.claude/skills/sereno-flows/SKILL.md`, tests.
- **Depends on**: L, M.
- **Acceptance criteria**:
  - [ ] Both shapes, the anchor cut, aliases, the 256 KB cut and `isError` cases tested; logs carry tool names only.
- **Verification**: `swift test --filter MCP` in FlowServices; a live call from an assistant in the hands-on pass.

### Wave 2 (continued) — Tour foundation (was Wave 1)

A and B run in parallel with Q, R and S. C was built with the approvals (D-147). D moved to Wave 1 so both mockups
are designed together; its section stays here.

#### Chunk A: Tour model, engine and persistence
- **What**: `Tour`, `Step`, `Precondition`, `Completion`, `NavigationAction`, `TourObservedState`, `TourAnchor`
  (the enum, cases for every control the v1 tours need), the engine value type with the contract above, and
  the settings-key codec.
- **Why this wave**: the deep module everything else consumes; no UI.
- **Modules/files touched**: new `Packages/FlowUI/Sources/FlowUI/Tutorials/Engine/` and its tests under
  `Packages/FlowUI/Tests/FlowUITests/Tutorials/Engine*`.
- **Depends on**: none.
- **Produces**: the types Chunks E, F, G and I import; the key names.
- **Acceptance criteria**:
  - [ ] Every rule in "Engine contract" has a test, including resume, replay, `seen` on auto-start, and the
        section-step exception.
  - [ ] No `import UIKit` / `SwiftUI`; compiles and tests under plain `swift test`.
  - [ ] Keys are `ui.tutorials.<slug>.step`, `.completed`, `ui.tutorials.welcome.seen`.
- **Verification**: `cd Packages/FlowUI && swift test --filter Tutorials`.

#### Chunk B: Anchor registry, modifier, canvas seam
- **What**: `TourAnchorRegistry` (`@MainActor @Observable`), the `.tourAnchor(_:)` modifier on a named shell
  coordinate space, the pure callout placement function (below / right / above / left / dock), and an additive
  canvas-contract member that reports the frame of a node by id or by first node of a type.
- **Why this wave**: pure geometry plus one seam; independent of the engine.
- **Modules/files touched**: new `Packages/FlowUI/Sources/FlowUI/Tutorials/Anchors/`; additive change to
  `Packages/FlowUI/Sources/FlowUI/Canvas/CanvasContract.swift` and its UIKit implementation (one member); tests
  under `Packages/FlowUI/Tests/FlowUITests/Tutorials/Anchor*`.
- **Depends on**: none (uses the `TourAnchor` enum name agreed with Chunk A; the enum itself lands in A, so B keys
  its registry on a generic `Hashable` and E binds the two).
- **Produces**: registry API and placement function for Chunk E.
- **Acceptance criteria**:
  - [ ] Placement stays inside the window for targets at every edge and corner (table-driven test).
  - [ ] A missing anchor yields nil, never a zero rect.
  - [ ] The canvas member returns nil when no node matches; UIKit code stays under `#if canImport(UIKit)`.
- **Verification**: `swift test --filter Anchor`; `scripts/build-app.sh --no-sign` compiles the canvas change.

#### Chunk C: Guide component and model

*Status 2026-12-06: ☑ built with the approval system as `Packages/FlowUI/Sources/FlowUI/Guides/` (D-147). The
text below is the original plan.*
- **What**: `GuideStep`, `Guide`, `GuideModel` (ticks, required gating, persistence under `ui.guides.<slug>.done`,
  a `CredentialSaving` seam, a `ConnectionTesting` seam), and the SwiftUI `GuideView` with the anatomy above,
  reusing `SettingsGroup`, `LabeledRow`, `CopyButton`, `SecretFieldInput`, `SecondaryButton`.
- **Why this wave**: independent of tours; the approval work can embed it as soon as it exists.
- **Modules/files touched**: new `Packages/FlowUI/Sources/FlowUI/Tutorials/Guides/`; tests under
  `Packages/FlowUI/Tests/FlowUITests/Tutorials/Guide*`.
- **Depends on**: none.
- **Produces**: the component Chunk H fills and the MCP / Approval panes embed.
- **Acceptance criteria**:
  - [ ] A required step gates the following steps; ticks persist and reload.
  - [ ] Saving a token calls the seam with the preset name and kind, clears the field, shows the D-129 check and
        the name; a collision routes to replace with a confirm.
  - [ ] "Test connection" is only ever called from its button; the wording names the vendor and "from your Mac".
  - [ ] Every view has a `#Preview`, tokens only, labels on every control.
- **Verification**: `swift test --filter Guide`; preview compiles in the Catalyst build.

#### Chunk D: Mockup 10, tutorial overlay and guide look

*Moved to Wave 1a on 2026-12-06, designed alongside mockup 12 (Chunk N) so Help and tours share one look.*
- **What**: `mockups/10-tutorials.html` on the shared tokens: the spotlight cut-out and ring over the sidebar and
  the inspector, callout placement in a wide and a 900 × 600 window, the un-anchored welcome card, the docked
  variant, the Reduce Transparency variant, and a guide pane with the step anatomy; light and dark; a `?` overlay
  as the brief requires.
- **Why this wave**: the project designs UI as HTML first (ADR 0013); gives Chunk E its spec and the owner a
  thing to react to before Swift.
- **Modules/files touched**: `mockups/10-tutorials.html` only (never `mockups/shared/*`).
- **Depends on**: none.
- **Produces**: measurements for Chunk E and the DESIGN §15 text for Chunk J.
- **Acceptance criteria**:
  - [ ] `scripts/lint-mockups.py` clean; opens from `file://`; both themes checked.
  - [ ] Proposed tokens, if any, in a `/* PROPOSED TOKENS */` block and listed in the report.
- **Verification**: `python3 scripts/lint-mockups.py mockups/10-tutorials.html`; `scripts/screenshot-mockup.sh`.

### Wave 3 — Tours (was Wave 2)

Begins after Wave 2. E needs A, B and D; F and G need A; H needs C. *(2026-12-06: H is built. F's steps and the
welcome card link to Help pages (Chunk O); G adds Tutorials ▸ to the Help menu that P made.)*

#### Chunk E: Tour overlay view
- **What**: `TourOverlay` (scrim with even-odd cut-out, ring, callout, docking), the key commands (↩ → ← ⎋) under
  the shell's rules for editing fields, Reduce Motion / Reduce Transparency / VoiceOver behaviour, the
  accessibility container, focus move and announcement, and the hint on the anchored control.
- **Why this wave**: needs the engine's state, the registry's frames and the mockup's measurements.
- **Modules/files touched**: new `Packages/FlowUI/Sources/FlowUI/Tutorials/Overlay/`; a `Metrics.Tutorial`
  group and any motion token in `Theme/DesignTokens.swift` (additive).
- **Depends on**: A, B, D.
- **Produces**: the view Chunk I mounts in the shell.
- **Acceptance criteria**:
  - [ ] Pointer events pass through the scrim; only the callout's buttons react.
  - [ ] VoiceOver running: no scrim, focus on the callout, hint on the target (checked by the agent through the
        accessibility tree on a `--no-sign` build; the orchestrator's AX pass).
  - [ ] Reduce Motion: no animation; Reduce Transparency: ring only.
  - [ ] Tokens only; `#Preview` for anchored, un-anchored and docked states in both themes.
- **Verification**: Catalyst build; previews; AX inspection.

#### Chunk F: Catalog, the four v1 tours
- **What**: the Welcome, Your first Flow, Reading a run and Connect an assistant tours as Swift data; the tutorial
  Flow fixture; the catalog tests (step counts, text rules, anchor-to-precondition table, fixture validation,
  action-type subset, no device refs).
- **Why this wave**: needs the vocabulary from A.
- **Modules/files touched**: new `Packages/FlowUI/Sources/FlowUI/Tutorials/Catalog/` and
  `Packages/FlowUI/Sources/FlowUI/Resources/Tutorials/first-flow.flow.json`; tests under
  `Packages/FlowUI/Tests/FlowUITests/Tutorials/Catalog*`.
- **Depends on**: A.
- **Produces**: the content Chunks G and I list and run.
- **Acceptance criteria**:
  - [ ] Instructions are outcome-level plain words: no slugs, keys, internal names, real device or room names.
  - [ ] The fixture validates clean (`sereno-validate`) and is Schedule + Notify only, tagged `tutorial`.
  - [ ] Welcome is 5 to 7 steps and reads in about a minute; First Flow is at most 10 steps.
- **Verification**: `swift test --filter Catalog`;
  `swift run --package-path Packages/FlowFormat sereno-validate <fixture>`.

#### Chunk G: Entry points
- **What**: `MenuCommand` cases for Help › Tutorials ▸ (one per tutorial, dynamic checkmark and "Replay" title),
  palette commands "Tutorial: <title>", the "Take the tour" text button in the "No Flow open" empty state, and a
  "Show me how" row at the top of the MCP pane that starts the Connect an assistant tour.
- **Why this wave**: needs the catalog's slugs and titles (F) only as names; it can stub against A's types.
- **Modules/files touched**: `Packages/FlowUI/Sources/FlowUI/Palette/{MenuCommand,ShellMenuBindings,KeyboardMap}.swift`,
  `Packages/FlowUI/Sources/FlowUI/Shell/AppShellView.swift` (empty state only),
  `Packages/FlowUI/Sources/FlowUI/Settings/MCPPane.swift` (one row), `App/Sereno` menu builder if the dynamic
  submenu needs it; tests on the menu model.
- **Depends on**: A (types); coordinates names with F.
- **Produces**: the commands Chunk I routes to the engine.
- **Acceptance criteria**:
  - [ ] Help menu shows Tutorials ▸ with the items; completed ones show a check and read "Replay <title>".
  - [ ] The `KeyboardMap` consistency test still passes (no new shortcuts, so no rows).
  - [ ] Empty state and MCP row use `TextButton` / existing styles; no new tokens.
- **Verification**: `swift test --filter Menu`; Catalyst build; menu visible in the AX tree.

#### Chunk H: Slack approvals guide content

*Status 2026-12-06: ☑ built with the approval system: five guides in `Guides/ApprovalGuideCatalog.swift` (D-147).
The text below is the original plan.*
- **What**: the `slack-approvals` guide as data: preface, "as of" date, steps for creating the Slack app from a
  copied manifest, the pages to visit, the token step saving `slack_approvals` (kind bearer), the optional Test
  connection, and the vendor-neutral shape so Discord and Teams are later data. The channel-configuration steps
  are written as placeholders marked ⏸ until the approval ADR fixes the shape.
- **Why this wave**: needs the component from C; everything else is prose.
- **Modules/files touched**: new file(s) under `Packages/FlowUI/Sources/FlowUI/Tutorials/Catalog/Guides/`; tests
  on the guide (unique slugs, every Open has an https URL, the required step is the token step).
- **Depends on**: C. Partially ⏸ on the approval ADR.
- **Produces**: the first real guide for the hands-on pass; the pattern for Discord and Teams.
- **Acceptance criteria**:
  - [ ] Every step names the exact Slack page and button in semibold text; no screenshots.
  - [ ] The token step is required and creates a Credential through the seam; nothing in the guide ever shows a
        token.
  - [ ] "Open …" URLs are fixed https addresses bundled in the data; no query strings carrying anything local.
- **Verification**: `swift test --filter Guide`; the owner walks it with his own workspace.

### Wave 4 — Integration (was Wave 3)

Begins after E, F and G (I) and after E, F, G and H (J). *(2026-12-06: J also waits for Q, R and S, and closes
Help's docs: D-171 to D-176 stated in DESIGN §15, the Help and DocsKit folder guides listed in docs/CLAUDE.md, the
PRD sentences of ADR 0043 once approved.)*

#### Chunk I: State bridge and shell integration
- **What**: `TourObservedState` publication from `AppModel` (section, sidebar, open Flow and its action types,
  selected node type, last run per Flow, Settings pane, notification authorization, credential names),
  `NavigationAction` execution, the Welcome auto-start rule after the HomeKit sheet, mounting `TourOverlay` in
  the shell above sections and below sheets, routing the Help / palette / empty-state commands to the engine,
  the Keep / Delete prompt at the end of First Flow, and the engine's persistence hooked to the model's defaults.
- **Why this wave**: touches the shell and the model; everything it wires must exist first.
- **Modules/files touched**: new `Packages/FlowUI/Sources/FlowUI/App/AppModel+Tutorials.swift`;
  `Packages/FlowUI/Sources/FlowUI/Shell/AppShellView.swift` (overlay mount, auto-start); tests on the bridge
  against the in-memory runtime.
- **Depends on**: E, F, G.
- **Produces**: the working feature.
- **Acceptance criteria**:
  - [ ] Auto-start only with zero Flows and no `seen`; never after.
  - [ ] Creating the tutorial Flow, adding Notify, enabling and running it are each detected and shown complete.
  - [ ] Back / Forward (D-101) are not blocked by a tour; leaving the place shows "Take me there".
  - [ ] Nothing in the bridge reads or writes a device; no new network call.
- **Verification**: `swift test --filter Tutorials`; Catalyst build; the full `swift test` per package; lint;
  `scripts/check-imports.sh`.

#### Chunk J: Docs close
- **What**: D-149 to D-156 rows (Proposed), DESIGN §15 "Tutorials" written from the mockup and the built overlay,
  PLAN rows for this slice and the working rule about anchored controls, CHANGELOG entry, the Tutorials folder
  `CLAUDE.md` (content rules: plain words, no device writes, how to add a tour or guide) listed in docs/CLAUDE.md
  "Agent guides" and FlowUI's Sub-maps, and this PRD's status moved to In Progress with a changelog line.
- **Why this wave**: documents what was built, not what was planned.
- **Modules/files touched**: `docs/DECISIONS.md`, `docs/DESIGN.md`, `docs/PLAN.md`, `CHANGELOG.md`,
  `docs/CLAUDE.md`, `Packages/FlowUI/CLAUDE.md`, new `Packages/FlowUI/Sources/FlowUI/Tutorials/CLAUDE.md`, this
  file.
- **Depends on**: E, F, G, H.
- **Produces**: the rules the hands-on pass checks against.
- **Acceptance criteria**:
  - [ ] `awk 'length > 120'` clean over docs; every cited path exists; rows numbered after the current last row.
- **Verification**: the awk line; `ls` of each cited path.

### Wave 5 — Hands-on (was Wave 4)

*(2026-12-06)* K also covers Help: read and search, Learn more from three inspectors and two panes, open an
example, an assistant answering through `read_doc`, VoiceOver over one page, networking off.

#### Chunk K: Hands-on and accessibility pass
- **What**: the owner's pass on a clean database per "Testing Strategy"; the orchestrator's AX pass on a
  `--no-sign` build (callout focus, hints, menu items, pass-through); Reduce Motion, Reduce Transparency and a
  900 × 600 window; the Slack guide walked by the owner; fixes as follow-up chunks; D-rows moved to Accepted.
- **Why this wave**: needs everything.
- **Modules/files touched**: fixes wherever found, each on its own branch.
- **Depends on**: I, J.
- **Produces**: Accepted D-rows and a signed build.
- **Acceptance criteria**:
  - [ ] Every tour completes end to end by keyboard alone and with VoiceOver.
  - [ ] The tutorial Flow's notification arrives; no device changed state during the pass.
- **Verification**: the owner's word, then CI.
