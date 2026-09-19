# Phase 0 mockup brief

Audience: the subagents building `mockups/01`–`04`. Read `docs/PRD.md` §2.3, §4, §6, §7, §11 first.
This brief is the shared contract between the four mockups. The PRD is the source of truth; if the two
conflict, the PRD wins and you report the conflict.

## 1. Rules for every mockup

- One HTML file at `mockups/NN-name.html`. Loads `shared/tokens.css`, `shared/theme.js`, `shared/sample-flow.js`
  (and `shared/node.css` if it renders nodes). Everything else inline in that file. Vanilla JS. No build step,
  no CDN, no frameworks. Must open from `file://` in Safari and Chrome.
- **Tokens only.** No hard-coded colors, font sizes, radii, shadows, or timings; use `var(--…)`. If you need a
  token that doesn't exist, define it in a `/* PROPOSED TOKENS */` block at the top of your `<style>` and list it
  in your report. **Never edit `shared/*`.**
- **Data only from `window.APP`** (`ACTION_TYPES`, `FLOW`, `EVENTS`, `DEVICES`, `FLOWS`, `RUNS`, `KEYMAP`, helpers).
  Do not invent parallel sample data. Node subtitles come from `APP.subtitle(action)`.
- Theme: a toolbar button with `data-theme-toggle` (theme.js wires it). Check both themes before reporting.
- Keyboard: ⌘ = `metaKey`. Call `preventDefault()` where the browser allows. Provide a `?` help overlay listing
  `APP.KEYMAP` and marking shortcuts the browser swallows (⌘N ⌘W ⌘Q ⌘, and sometimes ⌘1/⌘2/⌘R/⌘F) —
  offer an alternate key for those in the mockup (e.g. ⌃ instead of ⌘) and say so in the overlay.
- Context menus are custom-rendered (not native). Use the exact PRD §11.4 items and order, with shortcut
  hints right-aligned and separators between groups. ↑↓ navigate, ↩ activates, ⎋ closes, click-outside closes.
- Accessibility: visible focus rings (tokens handle it), ARIA roles (`menu/menuitem`, `listbox/option`,
  `tree/treeitem`, `tablist/tab`), `aria-label` on icon-only buttons. Motion goes through tokens so Reduce Motion works.
- **Native Mac feel** (PRD §2.3 goal 4). Quiet and precise: system font, 13px body, 11px secondary, 4pt grid,
  small radii, subtle shadows, no gradients, no "web app" buttons or cards. Sidebar reads like a Finder/Xcode
  source list. Inspector reads like Xcode/Keynote inspectors: label left (11px secondary), control right, rows
  28px tall, section headers in 11px semibold uppercase-tracked secondary text.
- Toolbar buttons: 28px tall, icon 15px, radius `--r-control`, hover `--surface-hover`, active `--surface-active`.
  Primary action (Run) uses `--accent` fill + `--text-on-accent`.
- Performance: transforms not layout; `requestAnimationFrame` for drag/pan; cache edge paths; only redraw what changed.
- Do not put APP_NAME's real name anywhere. The placeholder `APP_NAME` is intentional.

## 2. Node anatomy (contract in `shared/node.css`)

See the markup comment at the top of `node.css`. Summary: 280px card, left 4px category stripe, 26px tinted icon
tile, name (13px semibold) + subtitle (11px secondary, `APP.subtitle`), 8px status badge on the right
(`data-status` = ok / error / never / running), optional footer line for notes or the last error.
Ports: input top-center, outputs bottom (56px apart, labels below for Condition `true`/`false`), `error` port
rightmost and hidden until hover/selection/connected. Disabled = 50% opacity + dashed border.
Selected = 2px accent ring, no fill.

Category → color (tokens `--cat-*`) and type → category:

| Category | Color token | Types |
|---|---|---|
| trigger | `--cat-trigger` (orange) | device_event, schedule, webhook |
| device | `--cat-device` (green) | device_action |
| logic | `--cat-logic` (purple) | condition, delay, send_to_flow |
| data | `--cat-data` (indigo) | transform, store |
| io | `--cat-io` (cyan) | http_request, notify |

## 3. Edges

Cubic bezier from output port to input port with vertical tangents. Control-point offset
`clamp(|dy| / 2, 40, 120)`. When the target is above the source, use an S-curve with a minimum offset of 60.
Stroke 2px `--edge`; hover/selected accent; a 14px transparent hit path underneath (`.edge-hit`).
Running edges animate with `.is-running`. Executed path in a run view uses `.is-on-path`.

## 4. Decided interaction details (do not re-decide; PRD §11.3 is the base)

- Pan: plain wheel/trackpad scroll, space+drag, middle-drag. Zoom: ⌘+wheel and pinch (`ctrlKey` wheel), ⌘+/⌘−
  in 1.2× steps, ⌘0 fit (24px padding, 240ms), ⌘⇧0 → 100%. Always zoom around the cursor. Range 10%–300%.
  Show zoom % in the toolbar; clicking it opens a small menu (Fit, 100%, 50%, 200%).
- Selection: click; ⇧click add/remove; drag-marquee on empty canvas (1px accent stroke, `--accent-soft` fill);
  ⌘A. Multi-select → inspector shows "N actions selected" + bulk Enable/Disable/Delete.
- Move: drag selection; ↑↓←→ nudge 1px, ⇧ = 10px. Snap-to-grid 8px (toggle in canvas context menu, default on).
  Smart guides: 1px accent lines against neighbor edges/centers, snap threshold 6px at 100%.
- Connect: drag from an output port; valid input ports scale 1.3× as you approach; drop on node body = its
  input; drop on empty canvas = open Add Action palette at that point and auto-connect the new node.
  ⌥-drag from a port = same as empty-canvas drop. A node cannot connect to itself.
- Insert between: dragging a node so its center is within 24px of an edge highlights the edge
  (`.is-splice-target`); release splices A→B→C.
- Delete: ⌫ removes selection and reconnects through (A→B→C, delete B → A→C). ⇧⌫ leaves the gap.
- Add: ⌘K palette (centered, top at 16% of window height, 560px wide, search field, grouped results
  Actions / Flows / Devices / Commands, shortcut hints right-aligned, ↑↓ ↩ ⎋); double-click empty canvas opens
  the same palette anchored to that point in "add action" mode; left-rail action tray (icons per type, grouped
  by category, drag onto canvas).
- Duplicate ⌘D offsets by 24px. ⌘C puts export-format JSON on the clipboard (`{ "actions": [...], "edges": [...] }`);
  ⌘V pastes such JSON; pasting plain text does nothing.
- Undo/redo ⌘Z/⇧⌘Z for every graph and config change. Coalesce typing in one field within 500ms.
- Minimap bottom-right (180×120), hidden when the canvas is under 600px wide; click to jump; drag the viewport.
- Auto-layout ⇧⌥L: top-down layered layout, 340px column pitch, 140px row pitch, animated 240ms.
- Inline rename: double-click the node name → contenteditable; ↩ commits, ⎋ cancels; slug auto-derives unless
  the user has edited the slug manually.
- Template fields: monospace; `{{ … }}` rendered as pills — accent = resolved, `--warning` = unresolved
  (unknown slug/path), `--text-tertiary` + tooltip = references a branch that did not execute. Hover shows the
  sample value and type.

## 5. The sample Flow and the exit test

`APP.FLOW` is "Evening motion lights": 10 actions, 9 edges, one unconnected `false` port, one intentional
sibling-branch reference (`notify_arrival` references `fetch_weather`, which is on a different branch → grey
pill). `APP.RUNS[0]` is live (Delay running), `APP.RUNS[2]` failed at `fetch_weather`, `APP.RUNS[4]` was aborted by
an app restart. `APP.EVENTS` are the outputs from the last successful run and feed autocomplete.

PRD §4.2 exit test, which Jorge will perform in `01` + `02`: rebuild this Flow from an empty canvas.
Layout phase uses only the mouse/trackpad (tray drag, port drag, splice, marquee, context menus).
Configuration phase uses only the keyboard (⌘K to add, ⇥ to move between nodes, ↩ to enter the inspector,
`{{` autocomplete to reference upstream fields, ⎋ back to canvas). Every interaction in PRD §11 must be
demonstrated or explicitly listed as cut in your report.

## 6. Ownership

| Mockup | Owns | Stubs |
|---|---|---|
| `01-canvas.html` | Full window chrome (§11.1), canvas and every §11.3 interaction, node rendering, edges, context menus (§11.4), keyboard map (§11.5), ⌘K palette, minimap, auto-layout, undo/redo, theme toggle, a working-but-minimal inspector (name, slug, enabled, plain config fields) | Runs drawer (⌘J toggles a placeholder panel), sidebar (static list from `APP.FLOWS`) |
| `02-inspector-autocomplete.html` | Inspector (§11.6) in full: header, schema-generated config form from `ACTION_TYPES[type].fields`, template mode with pills, `{{` autocomplete popover (§11.7), sample-event tree with copy-path, footer (Test / On error / Timeout), validation states | A left "context strip" listing the Flow's actions to switch which action is being edited; no canvas |
| `03-run-and-events.html` | Runs & events drawer (§11.8): run list with filters, executed path highlighted on a read-only canvas, per-node mini status, Input/Output/Error tabs with a JSON viewer (search, collapse, copy), live run animation, "Test this action" flow, error state on a node, "Re-run with this event" | Read-only canvas (render `APP.FLOW` with `node.css`, pan/zoom only), toolbar, no inspector |
| `04-flows-list-and-devices.html` | Sidebar (Flows list with search, tags, context menu §11.4), Devices view (§11.9: table, live updates, detail with manual controls, "Create Flow from this device"), Data tab (§9.3: tables, row counts, grid, export, delete), Settings shell (General, HomeKit health §12, Notifications, Webhook server, Credentials, Advanced), first-launch HomeKit permission + recovery (§3 C5) and sleep warning (§3 C4) | Canvas area shows a static placeholder |

## 7. Report format (end of your work)

1. Summary — what was built, ≤10 bullets.
2. Interactions implemented vs. cut — table, with a one-line reason per cut.
3. Proposed tokens — name, value (light/dark), why.
4. Open questions for the orchestrator — decisions you had to make that the PRD/brief did not cover.
5. PRD ambiguities or conflicts you noticed.
