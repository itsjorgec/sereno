# Multi-home build log (ADR 0041)

On 2026-11-30 the owner accepted ADR 0041 (multiple HomeKit homes) with every open-question recommendation, and asked
for it to be built. This is the log of that build: what was built in which order, the decisions taken on the way
(H1 to H15, in plain words), what still needs the owner, and a hands-on checklist. Where this log and ADR 0041
disagree, the ADR wins until the owner says otherwise.

## What was built, in order

1. **ADR and UI rules.** ADR 0041 and D-157 to D-161 (the picker, what it scopes, Duplicate to home, a dashboard's
   Home, the notice and warnings). Accepted 2026-11-30.
2. **Wave 1, engine and store.** A home id type, every Flow owns one home, slugs unique per home, the database
   upgrade (`v013_homes`: a homes table, a home on Flows, cached devices and dashboards, the built-in views gain
   Home), the new checks "device of another home" and "webhook path taken", templates `flow.home`, `flow.home_id`,
   `trigger.device.home`, and the `:home` panel parameter.
3. **Wave 2, devices.** Every device carries its home; the hub lists the homes; "any" triggers and "any" reads look
   only at the Flow's home; the simulator has two invented homes ("Home A" and a shared "Beach House").
4. **QA round 1.** Three fixes: a slug clash no longer blocks the upgrade pass, one primary home, an "any" trigger
   learns a new device's home from the hub.
5. **Wave 3, runtime.** The pass that gives each existing Flow a home, Send to Flow inside one home, webhook paths
   checked across homes, per-home sunrise and sunset, home counts in the status, the home name in Mac notifications.
6. **QA round 2.** Home syncs run one at a time; a generated webhook secret's plain name belongs to one home;
   `env.sunrise` / `env.sunset` follow the Flow's home.
7. **Wave 4, the window.** The picker, scoping of every section, opening something of another home switches the
   picker, Duplicate to home on the import sheet, the notice, Settings › HomeKit's home list, Settings › General's
   per-home location. D-162 (details) Proposed.
8. **Wave 5, dashboards, assistant tools, documents.** A dashboard's Home, `:home` in panels and samples, the
   assistant (MCP) tools take an optional home, dashboard documents version 2, backups version 5, the Claude skill.
9. **QA round 3.** Dashboards follow the picker; runs are listed per home in the database query; sample panels
   filter by home.
10. **Final QA (this log).** One defect fixed (below), end-to-end tests of the upgrade, docs checked.

## Decisions taken during the build (H1 to H15)

- **H1.** A home's id is HomeKit's own identifier stored as text; the name is only for display.
- **H2.** "Primary home" is the home Apple Home marks as primary. Whether you are an administrator of a home comes
  from HomeKit. HomeKit gives no address for a home, so each home's sunrise and sunset location is typed in
  Settings › General (falling back to the one location there).
- **H3.** A device's home is never written into exported documents. An "any" read in a Flow looks at the Flow's
  home. In the simulator, Beach House is a home shared with you (you are not its administrator). When a home
  disappears, its devices disappear with it.
- **H4.** The device cache and the built-in views know each device's home. Diagnostics carry only how many homes
  there are. The sample device file has two invented homes.
- **H5.** Homes are read through the built-in views only (Home and its id are the last columns). Saving a Flow never
  changes its home. A run resumed after a relaunch uses the Flow's current home. A webhook path is checked against
  every home, disabled Flows included. "All homes" dashboards pass an empty home to their panels.
- **H6.** The runtime finds Send to Flow targets by slug inside a home, knows each home's name, and writes a home
  into the cache before a Flow that uses it is saved.
- **H7.** A webhook's generated secret is never shared across homes. Existing secret names stay as they are; a Flow
  whose name already exists in another home gets a secret of its own; a duplicated Flow always gets a fresh secret.
- **H8.** Diagnostics carry the number of homes, never a name. The upgrade pass skips (and counts) a Flow whose
  name is already taken in the home it would go to.
- **H9.** Sunrise and sunset run per home. A Flow saved without a home is placed at once. The one-time notice keeps
  Flow ids only. Of two same-named Flows in two homes, the older keeps the plain webhook secret name and the other
  gets a home-specific one. New and imported Flows go to the shown home, else the primary.
- **H10.** A backup made with homes names each Flow's and dashboard's home by name; restoring matches homes by
  name, and a missing or repeated name leaves the Flow for the upgrade pass to place. There is no restore screen yet.
- **H11 / H12.** Home syncs never overlap. The plain webhook secret name belongs to one home, remembered on this Mac
  and never exported. `env.sunrise` / `env.sunset` follow the Flow's home. An idle per-home sunrise timer is not
  cleaned up (harmless, accepted).
- **H13.** D-162 records the picker tags, empty states and Duplicate wording; a missing home can be selected. Flows
  not yet placed in a home show under every home. The runs drawer shows the shown home's runs.
- **H14.** A dashboard document says whether it is for "one home" or "all homes", never which. A backup refers to
  homes as `home_1`, `home_2`. A dashboard whose home is missing on restore becomes All homes. The assistant's
  query, run and credential tools take no home. A dashboard's Home is chosen on the Add sheet or from the row menu.
- **H15.** A dashboard import's Home starts at the shown home for a "one home" document. The runs list includes
  Flows not yet placed; the assistant's run list matches the home exactly.

## Final QA

**Fixed.** The upgrade pass could run before Sereno had loaded the devices: HomeKit reports the homes first, then
the devices. With two homes, every existing Flow would have gone to the primary home, permanently. The pass now
waits until the devices are in. With one home (your case) it made no difference, but it is fixed and tested.

**Tested end to end** (all under `swift test`, with the simulator's two invented homes):

- The upgrade itself, from a database saved by the previous version (six Flows, history, a run waiting on a Mac
  approval, a dashboard, a sunset Flow, two webhooks): every Flow lands in the right home, nothing is switched on or
  off, the waiting approval is asked again and its answer finishes the run, the webhooks keep their secrets, the
  sunset Flow stays scheduled, old runs show their home, the dashboard is All homes.
- The same upgrade with one home: no notice, no home in notifications, no new secrets, "any" still means every
  device.
- Duplicate to another home and back, a same-named Flow in both homes, "any" and Send to Flow staying in their home,
  a webhook path clash, dashboards per home and All homes, the assistant's default and named home, a home removed
  and returning, backups with homes (existing tests, all green).

**Checked, nothing to fix.** Home names and ids appear in no log line, diagnostics report or export beyond the home
count and backup names the ADR allows. Exported Flow documents carry no home. Docs, the skill and the decisions
table agree with the build (D-162 gained where a dashboard's Home is chosen).

## Owner to review

1. **The PRD sentences** in ADR 0041 ("PRD sentences this ADR needs"); the PRD is not edited without your approval.
   **Applied 2026-12-06** (owner's approval, 2026-12-06), all five:
   - §6 Flow row: "A directed graph of Actions. Belongs to one home. Has a name, slug (unique within its home),
     description, enabled flag, version (integer, bumps on save), tags."
   - §6 Device row: "A DAL entity with a stable ID, name, home, room, type, and a set of typed **Capabilities** …"
   - §6.1 context: `"flow": { "name", "slug", "home", "home_id", "run_id", "started_at" }`.
   - §9.1: `flows(id, home_id, slug, name, …, UNIQUE(home_id, slug))`; `homes(id, name, is_primary, removed_at,
     updated_at)`; `devices_cache(…, home_id)`; `dashboards(…, home_id NULL = all homes)`.
   - §12: "Devices carry the HomeKit home they belong to; the app shows one home at a time and runs every home's
     Flows."
2. **D-162** (Proposed in `docs/DECISIONS.md`): the picker's Shared and Missing tags, empty states, the Duplicate
   sheet's wording, Settings' home lists, where a dashboard's Home is chosen (a dashboard can move between homes; a
   Flow cannot). **Accepted 2026-12-06** (owner).
3. **App version.** Flow documents that use the new home template values require Sereno 0.4.0, but the app's own
   version setting still says 0.1.0 (`App/Config/Shared.xcconfig`, older than this build). Decide when to raise it.

## Known limits

- Moving a Flow to another home is Duplicate to home, then delete the original; run history stays with the
  original.
- The upgrade guesses for Flows without devices (only a schedule or a webhook): they go with the Flows that call
  them, else to the primary home. With more than one home, check the notice.
- "Same Flow in every home" is not built (out of scope).
- Backups record homes by name, but there is no restore screen yet.
- With more than one home, a waiting approval re-asked at the very first launch after the upgrade may not show the
  home name (once).
- Your own dashboards that `SELECT *` from a built-in view now show two more columns (home id and home).
- In a home shared with you where you are not an administrator, HomeKit may refuse some changes; they fail like
  any device error.
- HomeKit has no location for a home: a second home's sunrise and sunset use Settings › General's location until
  you give that home its own.
- Not seen on a real Mac yet: which home HomeKit marks primary, and whether a home's identifier stays the same on
  another Mac (it matters only for backups, which match by name).

## Hands-on checklist

### With your one home (what you have today)

Expected: nothing looks or behaves differently.

1. Install the build and open Sereno. The sidebar has no home picker. No banner about homes appears.
2. Flows list: every Flow is there, each on or off as before. Open two or three: the settings show no Home line.
3. Wait for a sunset (or any timed) Flow: it runs at the usual time.
4. Trigger one of your webhooks from wherever you usually call it: it runs; nothing asked you for a new secret.
5. If an approval question was waiting before the update, it shows again on this Mac; answer it and the run
   finishes the way you chose.
6. Ask your assistant (MCP) to list your Flows and to save a small test Flow: it appears in Sereno, switched off.
   Delete it afterwards.
7. A Notify Flow's notification looks as before (no extra line with a home name).
8. Settings › HomeKit shows your home as before. Data › Flow runs and Device events look as before (no Home column).
9. Dashboards: every dashboard is there, with no "All homes" tag.
10. A Flow's right-click menu has no "Duplicate to home…".

### If you have, or create, a second home in Apple Home

Use an empty test home (Home app › Home Settings › Add Home, any name, no accessories). Keep your main home as the
primary one. If someone has shared a home with you, it already counts as a second home.

1. Open Sereno: a home picker appears at the top of the sidebar, your main home selected. Your Flows are all in
   your main home and keep running whichever home you show.
2. Pick the test home (or press Control-Command-2): Flows and Devices are empty with a short message; switch back.
3. Right-click a Flow › Duplicate to home… › the test home: the sheet asks you to map each device (nothing to pick
   in an empty home: leave them unmapped) and suggests a new webhook path if the Flow has one. Save: the copy opens
   in the test home, switched off.
4. Create a Flow while the test home is shown, with the same name as one in your main home: both exist.
5. Settings › HomeKit lists both homes with their counts. Settings › General shows "Sunrise and sunset per home".
6. A Notify Flow's Mac notification now shows its home's name under the title.
7. Dashboards: add one and look at its Home popup (a home, or All homes).
8. Delete the test home in Apple Home: Sereno shows it under the picker as Missing and marks its Flows "Home
   missing"; nothing in your main home changes. Delete the copied Flows, then the picker disappears again.
