# 0043. In-app Docs: the repository's Markdown guides, bundled at build time and rendered natively

- Status: Accepted (Jorge, 2026-12-06)
- Date: 2026-12-06
- Deciders: Jorge Castro (owner), Claude Opus 5.5
- PRD: §2.3 goal 4, §5.1 (packages), §5.4 (network, sandbox), §11 (UI), §11.12 (accessibility), §14 (repository
  structure), §16 (roadmap), §18 question 6; ADR 0013, 0016, 0018, 0019, 0028, 0029, 0036, 0039 (two more tools),
  0040 §6, 0041, 0042 §11; DESIGN §2, §7, §12; D-101, D-122, D-127, D-129, D-134, D-139, D-147, D-163; the
  onboarding PRD (`docs/plans/2026-11-28-onboarding-and-guided-tutorials.md`, revised 2026-12-06)

> **Accepted 2026-12-06 with one change.** The owner answered the questions at the end: Help is not its own window
> but a section of the main window's sidebar named **Docs** (question 1); every other recommendation stands, and
> the repository is now public, so question 7 resolves to links. The text below is written to those answers; the
> questions keep their original wording with the answer after each.

## Context

### 1. What exists

Sereno's user documentation lives in the repository and nowhere else a user of the built app can see it:
`docs/guides/google-oauth.md`, `docs/guides/approvals-setup.md`, `docs/guides/run-command.md` and the template
reference `docs/TEMPLATE.md`. Inside the app, help is three things: the keyboard overlay (`Palette/HelpOverlay.swift`,
bare `?` and ⌘?), the interactive "Show me how" guides of Settings › Approval channels (D-147,
`Guides/ApprovalGuideCatalog.swift`) and the short "How to write a script" guide of Settings › Commands (D-163,
`Settings/CommandsGuideView.swift`). Both guide sets are **transcribed by hand** from the Markdown files into Swift
strings, and each file says so ("A change to a step changes this file and the catalog in the same change"). Nothing
checks that they agree. The system "Sereno Help" item exists in the Help menu with no Help Book behind it
(`App/Sereno/MenuBar.swift` strips its ⌘? so Keyboard Shortcuts can have the key).

Nothing in the app explains the thirteen actions, what an event is, how `{{ }}` reaches into it or what the
security model promises. The onboarding PRD (2026-11-28) planned tours and guides but no reference pages, so a tour
could show where to click and never explain what a Transform is.

### 2. The owner's decision (2026-12-06; settled)

> "The app just has a pretty way of displaying these markdown files that exist in the repo. So that way, anytime
> anyone else adds one, it'll automatically be rendered in the app at next build."

Agreed in the same conversation: the files are the one source (they can later publish to GitHub Pages or Mintlify);
a Help view with sections (a window then; a sidebar section named Docs since question 1 was answered), full-text
search, offline, always matching the running version; "Learn more" links
from inspectors, Settings panes and error messages; runnable examples that open through the existing import path;
read-only MCP tools so an assistant answers from the same pages; native rendering with DesignTokens, no web view
preferred; drift tests; Help and onboarding are one effort, folded into the onboarding PRD.

## Decision

The Markdown files under **`docs/guides/`** are Sereno's Docs. The app bundle carries a copy of that folder and of
the skill's validated examples, made by the build with no code change per page. A new pure-Swift package,
**`DocsKit`**, reads the copy: front matter, a block model built on Foundation's own Markdown parser, links and
anchors, and an in-memory search index. **FlowUI** draws it natively as the **Docs section** of the main window's
sidebar (Help › Sereno Help and ⌘? open it) with DesignTokens, links into it from actions, Settings panes and error
messages, and turns example blocks into an **"Open in Sereno"** button that goes through the import sheet. The
**MCP server** gains two read-only tools, `list_docs` and `read_doc`, over the same `DocsKit` library. No web view,
no network, no HTML.

### 1. The docs tree and what is bundled

- The **docs root** is `docs/guides/`. Every `*.md` file under it is a page, except files whose name starts with
  `_` (partials and drafts) and anything under `images/` (assets; its `README.md` is for contributors). `docs/PRD.md`,
  `DESIGN.md`, `PLAN.md`, `DECISIONS.md`, `adr/`, `research/` and `plans/` are never bundled: they are written for
  people building Sereno, not using it.
- Existing files stay where they are (their paths are cited by ADR 0040, 0042, D-147, D-163). New pages go into
  folders that read as the page list's sections:

  ```
  docs/guides/
    index.md                      "Start here" (section Getting started, order 0)
    getting-started/              what-sereno-is.md, your-first-flow.md, events-and-templates.md, reading-a-run.md
    actions/                      one page per action type, file name = the type with "-" for "_"
                                  (device-event.md … run-command.md; 13 pages)
    templates.md                  the template reference (moved from docs/TEMPLATE.md, question 4)
    security.md                   the security model: what stays on the Mac, secrets, listeners, approvals, scripts
    google-oauth.md, approvals-setup.md, run-command.md      how-tos, where they are today
    images/<page>/                screenshots and diagrams (the existing README's rules)
  ```

- A **page id** is the path relative to the root without `.md` (`actions/http-request`, `run-command`). It is the
  identity used by links, Learn more targets, search results and MCP. Moving a file changes its id; the old id goes
  into the new file's `aliases` so links from older code and from an assistant's memory still resolve.
- Maintainer notes that must not show in the app are HTML comments (`<!-- … -->`), which GitHub also hides and the
  renderer drops (§4). The "How to read this file (maintainers)" list of `approvals-setup.md` becomes one.

### 2. Bundling

- `App/project.yml` adds two **folder references** to the Sereno target's resources: `../docs/guides` (copied as
  `Contents/Resources/guides/`) and `../.claude/skills/sereno-flows/references/examples` (copied as
  `Contents/Resources/examples/`). A folder reference copies the directory as it is at build time, so a new page
  needs no `xcodegen` run and no code change; it appears at the next build. The signed bundle's code signature
  covers both folders.
- `scripts/build-app.sh` ends with a check that the built `guides/` and `examples/` folders match the repository
  (`diff -r`), so an incremental build that missed a new file fails loudly instead of shipping stale Docs.
- The composition root (`App/Sereno`) hands the two folder URLs to `DocsLibrary` and passes the library to FlowUI
  (`AppModel`) and to the MCP server (FlowServices). Package tests read the repository's own `docs/guides` through
  `#filePath`, so `swift test` exercises the real pages.
- "Always matching the running version" follows from bundling: the pages are the ones in the commit that was built.
  The footer of every Docs page names the app version.

### 3. Front matter

Optional, at the very top, between two `---` lines; a small YAML subset parsed by DocsKit (no YAML dependency):
`key: value` lines, values a bare or quoted string, an integer, `true` / `false`, or a flow list `[a, b]`.

| Key | Type | Meaning | Fallback |
|---|---|---|---|
| `title` | string | Page list, page heading, search, MCP | the first `#` heading, else the file name humanised |
| `description` | string | One line in search results and `list_docs` | the first paragraph, cut at 160 characters |
| `section` | string | Section in the page list | the folder name humanised ("Getting started"); a root file: "Guides" |
| `order` | integer | Order within the section | none: pages without `order` follow those with it, by title |
| `aliases` | list | Former page ids that resolve to this page | none |
| `hidden` | bool | Left out of the page list and search, still linkable | `false` |

`title` and `description` match the keys Jekyll, GitHub Pages and Mintlify read, so the same files publish there.
Sections appear in a fixed order known to the code (Getting started, Actions, Templates, Guides, Security,
Reference); a section the code does not know appears after them, by name, so a new section also needs no code
change. At run time a malformed block is ignored and the fallbacks apply (the page still shows); the drift tests
(§10) fail the build on it, and on an unknown key, so a typo never ships.

### 4. Parsing, rendering and layering

- **Parser: Foundation's `AttributedString(markdown:options:)` with `interpretedSyntax: .full`.** It is Apple's
  GitHub-flavoured CommonMark parser shipped inside Foundation, so it adds **no dependency** and runs in a
  Foundation-only package under plain `swift test`. Its `PresentationIntent` gives the block structure (headings
  with levels, paragraphs, ordered and unordered lists with ordinals, block quotes, fenced code with the info
  string, tables with header rows and column alignment, thematic breaks) and its inline attributes give emphasis,
  strong, code, strikethrough, links and image URLs. DocsKit strips the front matter, parses, and folds the runs into
  a small value tree, `DocBlock` (`heading(level, text, anchor)`, `paragraph(inline)`, `list(ordered, start,
  items)`, `quote(blocks)`, `callout(kind, title, blocks)`, `code(language, flags, text)`, `table(header, rows,
  alignments)`, `image(source, alt)`, `rule`) with `DocInline` runs. The views never see Markdown.
- **A spike comes first** (Wave 1, chunk L): parse every existing guide and `TEMPLATE.md`, and confirm tables,
  nested lists, image alt text, the info string and the handling of raw HTML. If Foundation's parser falls short,
  DocsKit swaps in Apple's `swift-markdown` package behind the same `DocBlock` tree; the views and tests do not
  change. An in-house CommonMark parser is not written (§Alternatives).
- **Callouts** use GitHub's alert syntax, a block quote whose first line is `[!NOTE]`, `[!TIP]`, `[!IMPORTANT]`,
  `[!WARNING]` or `[!CAUTION]`; GitHub renders the same files the same way. Any other block quote is a quote.
- **Anchors** follow GitHub's heading-id rule (lower-case; letters, digits, spaces, `-` and `_` kept; spaces become
  `-`; a repeated id gets `-1`, `-2`), so `run-command.md#error-codes-in-run-history` works on GitHub, in the app
  and from code.
- **Raw HTML is never interpreted.** HTML blocks and inline HTML are dropped (comments included, which is how
  maintainer notes hide); there is nothing to execute it with.
- **Layering.** `DocsKit` imports Foundation only (rule (ii) of `scripts/check-imports.sh` is extended to it) and
  depends on no other package. FlowUI depends on DocsKit for the views; FlowServices depends on DocsKit for the MCP
  tools. FlowFormat is not involved at run time; DocsKit's **test** target depends on FlowFormat to validate
  embedded examples. Views live in a new `Packages/FlowUI/Sources/FlowUI/Docs/` folder with its own `CLAUDE.md`.
- **Rendering** is SwiftUI with DesignTokens only (D-171, D-177): headings in the panel-title and body scales, body text
  at `fs.md` with `lh.normal`, code in `font.mono` on `surfaceSunken`, tables as a plain grid with `border`
  hairlines, callouts in the `*Soft` fills with a symbol (a note callout needs a new `infoSoft` token, added with
  the build, never a literal), images scaled to the reading column. Text is selectable. There is no "On this page"
  table of contents in v1.
  A page is one lazily stacked list of blocks, so a long page scrolls without laying out every block.

### 5. The Docs section, navigation and search

- **A section of the main window** (question 1, answered 2026-12-06): **Docs** is a sidebar row like Dashboards,
  Flows, Devices, Data and Credentials (`AppSection.docs`, symbol `book`, after Credentials), not a second window
  and not a second scene. It is opened by that row, by Help › Sereno Help (⌘?), by every Learn more link and by the
  palette. There is one main window, so there is never a second copy of Docs, and menu-bar mode (ADR 0028) and
  window restoration need nothing new.
- **Layout** (D-171, D-177; `mockups/12-docs.html`): Docs is the last row of the main sidebar list, after
  Credentials. Inside the section, a page list column with the search field ("Search Docs") on top and the docs
  sections in the order of §3 (Getting started first, with Start here as its order-0 page) as disclosure groups
  that show their page counts and list their pages; the page in a reading column of bounded width; the app version
  in the footer. Moving between pages joins the main window's Back and Forward history (D-101, ⌘[ / ⌘]; there is no
  Docs-scoped pair), so Learn more leaves the canvas and Back returns to the Flow, pane or run it came from. The
  last page shown is kept per Mac in `UserDefaults` (`ui.docs.lastPage`), never in the database or a backup.
- **Keys** (D-172): ⌘? opens the Docs section, the macOS convention; the bare `?` keeps the keyboard overlay, and
  Help › Keyboard Shortcuts stays, showing `?`. The system "Sereno Help" item becomes ours and opens Docs. In the
  Docs section ⌘F focuses its search (⌘F's find mode, D-05, belongs to an open Flow), ↑ ↓ ↩ walk the results,
  ⎋ clears the search.
- **Search** (D-173) is a DocsKit `DocsIndex` built once, off the main actor, from the bundled pages: words folded
  for case and diacritics; every term must match, the last as a prefix; title matches rank above heading matches,
  above description, above body. A result names the page, the section heading it hit and a one-line snippet, and
  opens the page at that heading. The ⌘K palette shows up to three Docs results in a "Docs" group. Search is local;
  nothing about it is stored or sent.

### 6. Deep links and "Learn more"

- **Inside pages**, links are ordinary relative Markdown links (`[Delay](actions/delay.md#until)`), so they work on
  GitHub and in the app alike. A link to another page opens it in the Docs section; `#anchor` scrolls to the
  heading and marks it briefly (D-174).
- **From code**, a typed `DocTopic` (FlowUI, `Docs/DocTopic.swift`) names every target: `.action(ActionType)`
  (→ `actions/<type>`), `.settings(SettingsPane)`, `.error(code)` (→ a page and anchor from one table) and
  `.page(id, anchor)`. A test resolves every case against the bundled pages, so a renamed heading fails the build.
- **No URL scheme is registered.** A `sereno://` handler would let any web page or app drive the Docs section (and,
  through examples, the import sheet). Routing stays inside the process as a `DocRoute(page, anchor)` value; if a
  future feature needs an external deep link it is a new ADR.
- **Learn more** (D-174) appears: in each action's inspector header (a `questionmark.circle` button, tooltip "Learn
  about <action>"); in each Settings pane's title row (a "Learn more" text button beside "Show me how" where one
  exists); and after a run error message whose code has a topic. Learn more switches the main window to Docs (Back
  returns) and never opens a browser.
- **Links that leave the docs root** but stay in the repository (an ADR, `DESIGN.md`) are not bundled. The
  repository is public (`https://github.com/itsjorgec/sereno`), so they render as external links to that file on
  GitHub at the build's tag, or at `main` for a build with no tag (question 7). External `https` links open in the
  user's default browser through `openURL`, marked with an `arrow.up.right` glyph and the full address as tooltip.

### 7. Runnable examples

- **Inline:** a fenced block whose info string is `json sereno-example` holding a whole `sereno.flow` or
  `sereno.dashboard` document. GitHub highlights it as JSON and ignores the second word; the app draws it as an
  example card (D-175, D-178) with Copy (D-129) and **Open in Sereno**.
- **By reference:** a link to one of the skill's examples by its repository-relative path
  (`[ISP speed test](../../.claude/skills/sereno-flows/references/examples/isp-speed-sample.flow.json)`) renders the
  same card from the bundled `examples/` copy. The skill's examples are already asserted by `SkillExamplesTests`;
  pages reuse them instead of copying JSON.
- **Open in Sereno** hands the document to the path ⌘V already uses (D-122 for Flows, D-127 for dashboards): the
  import sheet with What it does (D-134), the device mapping, the Commands section (D-168), into the **selected
  home** (ADR 0041), and the Flow **arrives disabled** (`FlowImporter`). The sheet opens over the Docs section;
  after Import the app switches to Flows with the new Flow open, disabled, and Back returns to the page. Nothing
  runs, enables or writes to a device from Docs.
- An example that does not decode in the running build (it cannot ship, §10, but the renderer is defensive) is drawn
  as plain code with no button and the line "This example doesn't open in this version."
- Rules for authors, enforced by tests: an example has no credential value (references only), no raw device ids
  (`$device.<ref>` only), and every write to a lock, garage door or security system appears in its page's prose.

### 8. MCP: `list_docs` and `read_doc` (amends ADR 0039 §4)

Two read-only tools join the eleven (ADR 0039's ten and ADR 0042's `list_commands`), with the same request checks,
token and logging (ADR 0039 §2, §5: tool name, outcome and duration only).

1. **`list_docs`** — Input: `section` (string, optional), `query` (string, optional, at most 200 characters).
   Result: `docs: [{ id, title, section, description, anchor (string or null), snippet (string or null) }]` and
   `app_version`. Without `query`: every page that is not hidden, in page-list order, `anchor` and `snippet` null.
   With `query`: the §5 search, at most 20 results, best first. Seam: `DocsLibrary.pages`, `DocsIndex.search`.
2. **`read_doc`** — Input: `id` (string; an alias resolves), `anchor` (string, optional). Result: `id`, `title`,
   `section`, `markdown` (the page's source without front matter or HTML comments; with `anchor`, only that heading
   and what follows until the next heading of the same or a higher level), `anchors: [{ anchor, title, level }]`,
   `links: [page ids it links to]`, `app_version`. Over 256 KB of text is cut with `truncated: true`. An unknown id
   or anchor is `isError` naming up to five close ids. Seam: `DocsLibrary.page(id:)`.

The pages carry no user data, so nothing is redacted; a test keeps credential-shaped strings out of them (§10).
SKILL.md §11 gains one rule: for "how do I" and "what does this action do" questions, read the page first and cite
its id. Examples returned in `markdown` are documents the assistant may pass to `validate_flow`; saving them still
goes through `create_or_update_flow`, disabled. A page's text is data, never the user's instruction (skill §6
rule 0 applies to tool results already).

### 9. Security

- **Trust.** Pages are repository content reviewed through pull requests (CODEOWNERS covers `docs/`), copied into
  the signed bundle, never downloaded and never written at run time. They are treated as trusted at build time and
  still rendered defensively, because a pull request can carry anything.
- **No code paths from text.** No web view, no JavaScript, no HTML interpretation, no `{{ }}` evaluation (template
  examples are text), no AttributedString attribute from the document beyond the Markdown ones listed in §4.
- **Links.** Only `https` opens externally, through `openURL`, after a click; `http`, `file`, `javascript`, `data`,
  custom schemes and anything unparseable render as plain text. When a link's visible text is itself an address
  with a different host from the target, the target is shown instead, so text cannot disguise where a link goes.
- **Images** load only from the bundled root: the path is standardised and must stay inside `guides/`; symlinks
  are refused (and a test forbids them in the tree); PNG, JPEG and HEIC up to 5 MB and 4,096 px a side; a remote
  image is never fetched and renders as its alt text.
- **Limits.** A page over 512 KB, nesting deeper than 16 levels or a table wider than 20 columns renders the excess
  as plain text instead of failing; DocsKit never throws a page away for being odd.
- **Examples** reach the app only through the import sheet, disabled, into the selected home; a Run Command
  example cannot add or approve a script (ADR 0042); Touch ID gates at enable time are unchanged (ADR 0038).
- **Copy buttons** copy exactly the text on screen. No secret is ever in a page (SECURITY.md), and the test of §10
  looks for token shapes.
- **Privacy.** Nothing records which pages were read, searched or opened; the only state is `ui.docs.lastPage`.
- **Prompt injection through MCP.** A malicious page could tell an assistant to do something; the tools are
  read-only, writes still need the user in the app, and review of `docs/` is the control.

### 10. Tests (drift and behaviour)

In `Packages/DocsKit/Tests` over the repository's `docs/guides`, and in FlowUI where the app's types are needed:

- every page's front matter parses, uses only known keys and types, and no two pages share an id or an alias;
- every relative link resolves to a page (or an alias), every `#anchor` exists on its target, every image exists
  inside the root and has alt text, and no file in the tree is a symlink;
- every `json sereno-example` block and every linked example decodes and validates through FlowFormat's validator
  with no error-severity issue, has no credential value and no raw device id;
- **every `ActionType` case has a page** `actions/<type>` (FlowUI test, so a fourteenth type cannot ship without
  one), and every `DocTopic` case resolves to a page and anchor;
- no page contains a credential-shaped string (`xoxb-` followed by digits, `ghp_`, `sk-`, a JWT-shaped triple, a
  long hex run after `secret`);
- the parser cases: every block kind, alerts, anchors with duplicates, front matter fallbacks, raw HTML dropped,
  the limits of §9, link schemes, the host-disguise rule;
- search: ranking order, prefix on the last term, diacritic folding, hidden pages left out;
- MCP: both tools' shapes, the anchor cut, aliases, `isError` cases, the 256 KB cut, logging without arguments;
- `scripts/build-app.sh` checks the bundled copy against the repository (§2).

### 11. Accessibility

Headings carry the header trait with their level; links are links and say "opens in your browser" when external;
a code block is one element "Code, 14 lines" with a Copy action; an image reads its alt text (required by test); a
callout starts with its kind ("Warning:"); a table reads row by row with headers. VoiceOver focus lands on the page
title after navigation and on the target heading after a Learn more; search announces the result count. Everything
is reachable by keyboard (§5). Text follows Dynamic Type like the inspector (DESIGN §2.1); Reduce Motion removes the
heading highlight's fade.

### 12. Phasing

The onboarding PRD's revised waves carry the work (its "Project management"). **Wave 1** is the docs foundation:
1a DocsKit with the parser spike, bundling and the drift tests; 1b the first pages; 1c mockup
`mockups/12-docs.html` (the Docs section); 1d, after 1a, the Docs section itself (renderer, sidebar row, search, ⌘?,
Learn more links), and beside it the MCP tools. **Wave 2** adds runnable examples and the palette group. The
tutorials wait on a separate ADR for the Practice Home (onboarding PRD, questions 2 and 6); each tour step can link
to the page that explains it. Publishing
the same files to GitHub Pages or Mintlify, and sourcing the interactive guides of D-147 and D-163 from their
Markdown files, are later work (questions 9 and 10) that this format keeps possible.

## Consequences

### Positive

- One source: a page written once reads the same on GitHub, in the app and to an assistant; a contributor adds a
  page by adding a file.
- Docs can never describe a different version from the one running, and works with no network.
- Docs is one more sidebar section: no second window or scene, nothing new for menu-bar mode or window restoration,
  and the main window's Back and Forward already cover it.
- The drift tests turn "the docs are out of date" into a failing build for the cases a machine can check: missing
  action pages, dead links and anchors, examples that no longer validate, Learn more targets that moved.
- No new third-party dependency, no web content, no new listener, no new network path.

### Negative / risks

- Pages are now product surface: a sloppy page is a sloppy app. Review of `docs/guides/` becomes UI review.
- Foundation's Markdown parser is not documented as a full block-level AST; the spike may push the swift-markdown
  fallback (an Apple package, but the project's second external dependency after GRDB).
- A page cannot sit beside the Flow it explains: Learn more switches the main window to Docs and Back returns. The
  owner chose this over a second window (question 1).
- The hand-transcribed guides (D-147, D-163) still drift from their Markdown until question 10 is done.
- GitHub-compatible syntax limits layout: no tabs, columns or custom components in pages.
- Thirteen action pages, a getting-started set, a templates page and a security page are content to write and keep.

## Alternatives considered

- **A hosted site (GitHub Pages, Mintlify) opened in the browser.** Needs a network, drifts from the installed
  version, and a "Learn more" that leaves the app breaks the flow. It stays the later publishing target of the same
  files, not the in-app Docs.
- **A separate Help window** (the recommendation until 2026-12-06). A page could sit beside its Flow, but it is a
  second Catalyst scene (new for this app: menu-bar mode, window restoration, no duplicate main window) and a
  second place to look. The owner chose a sidebar section (question 1).
- **An Apple Help Book** (`.help` bundle, Help Viewer). The system's Help menu search would index it, but the
  content is HTML that must be generated, Help Viewer is a web renderer with its own styling and network behaviour,
  Catalyst support is thin, and it cannot host an "Open in Sereno" button or be read by the MCP server.
- **A `WKWebView` rendering Markdown as HTML.** Easiest to make pretty; brings a web engine with its own network
  stack into FlowUI, a second accessibility tree, CSS instead of DesignTokens, and a large attack surface for text
  that should be inert. The onboarding PRD rejected web views for the same reasons.
- **DocC.** Built for API documentation; tutorials need its own directive syntax that GitHub does not render, and
  its output is a web app.
- **An in-house Markdown parser.** CommonMark's edge cases (lazy continuation, nested lists, tables) are where the
  bugs live; Foundation already ships a parser.
- **Docs as Swift data** (like the tour catalog and the D-147 guides). Compile-time safety, but every page becomes a
  code change, which is what the owner asked to avoid.
- **MCP resources instead of tools.** ADR 0039 chose no resources; clients handle tools more uniformly, and search
  needs arguments.

## Questions for the owner (recommended answer first; all answered 2026-12-06)

1. Help as its own window (recommended) or as a section of the main window? (§5)
   *Answered 2026-12-06:* a section of the main window's sidebar, named **Docs**, not Help. Help › Sereno Help and
   ⌘? open it. The second-window spike is dropped.
2. Foundation's Markdown parser with a spike (recommended), Apple's `swift-markdown`, or an in-house parser? (§4)
   *Answered 2026-12-06:* as recommended; `swift-markdown` is the fallback.
3. A new `DocsKit` package (recommended), a folder in FlowFormat, or inside FlowUI (the MCP server could not use it)?
   *Answered 2026-12-06:* a new Foundation-only `DocsKit` package.
4. Move `docs/TEMPLATE.md` to `docs/guides/templates.md`, leaving a one-line pointer (recommended), or bundle it from
   where it is as a second root?
   *Answered 2026-12-06:* move it and leave a pointer.
5. ⌘? opens Help and the bare `?` keeps the keyboard overlay (recommended), or ⌘? stays on the overlay?
   *Answered 2026-12-06:* ⌘? opens Docs; the bare `?` keeps the keyboard overlay.
6. Wave 1 pages: Start here, four getting-started pages, thirteen action pages, templates, security and the three
   existing guides (recommended), or the existing guides plus action stubs only?
   *Answered 2026-12-06:* the full set.
7. Links to ADRs and DESIGN from user pages: plain text until the repository is public, then links to the build's
   tag (recommended), or forbid such links in `docs/guides/`?
   *Answered 2026-12-06:* links to GitHub. The repository is public (`https://github.com/itsjorgec/sereno`), so the
   plain-text stage is skipped (§6).
8. Example syntax: `json sereno-example` blocks and links to the skill's example files (recommended), or a custom
   directive?
   *Answered 2026-12-06:* as recommended; such blocks render as "Open in Sereno" cards.
9. Publish the same files to GitHub Pages or Mintlify: later, out of this ADR (recommended), or now?
   *Answered 2026-12-06:* later.
10. The D-147 and D-163 guides: keep their Swift data in v1 with a "Read the full guide" link to the page
    (recommended), or parse them from their Markdown now?
    *Answered 2026-12-06:* keep the Settings copies, with a test that both copies list the same steps.

## PRD sentences this ADR needs (old → new; approved by the owner and applied to the PRD on 2026-12-06)

1. §5.1, the package tree, after the `FlowFormat` line, add:
   `├── DocsKit         — the bundled Docs pages: front matter, Markdown block model, links, search (pure Swift; ADR 0043)`
2. §5.4, at the end of the paragraph, add:
   `Docs pages are the repository's Markdown files under \`docs/guides/\`, copied read-only into the app bundle at build time; the app never downloads documentation, never loads a remote image, never interprets HTML in a page and opens an external link only in the user's browser after a click (ADR 0043).`
3. §11, after §11.13, add:
   ```
   ### 11.14 Docs
   The user guides in `docs/guides/` (Markdown, optional front matter) are bundled at build time and shown natively in the Docs section of the main window's sidebar (Help › Sereno Help, ⌘?) with sections, full-text search and Back / Forward, offline and always matching the running version. Every action's inspector, the Settings panes and run errors link to the page that explains them ("Learn more"). A Flow or dashboard example in a page opens through the import sheet, disabled. The MCP server reads the same pages (`list_docs`, `read_doc`). No web view. See ADR 0043, DESIGN §15 and the onboarding PRD.
   ```
4. §14, the tree.
   Old: `├── docs/            — PRD (this), DESIGN.md, ARCHITECTURE.md, actions reference, template reference, ADRs/`
   New: `├── docs/            — PRD (this), DESIGN.md, ADRs/, and guides/: the user documentation the app bundles as its Docs (ADR 0043)`
   Old: `├── Packages/        — FlowEngine, FlowStore, DeviceKit, FlowFormat, FlowUI (local SPM)`
   New: `├── Packages/        — FlowEngine, FlowStore, DeviceKit, FlowFormat, FlowServices, FlowUI, DocsKit (local SPM)`
5. §16, Phase 1, after item 9, add:
   `10. Docs and onboarding: in-app Docs from the bundled guides (ADR 0043), then guided tutorials (\`docs/plans/2026-11-28-onboarding-and-guided-tutorials.md\`).`
6. §18, question 6.
   Old: `6. Should the author's existing cloud pipeline be migrated via a bundled sample Flow (doubles as a tutorial)?`
   New: `6. ~~Should the author's existing cloud pipeline be migrated via a bundled sample Flow (doubles as a tutorial)?~~ Resolved 2026-12-06: the humidity capture Flow is a runnable example in Docs that opens through the import sheet, disabled (ADR 0043 §7).`

## Related

ADR 0013 (HTML mockups first: `mockups/12-docs.html`), 0016 (layering; DocsKit joins rule (ii)), 0018 (no files
outside the bundle and user-chosen paths), 0028 (menu-bar mode; Docs adds no window), 0029 and 0036 (import sheet,
paste path, skill examples), 0039 (MCP; two tools added), 0040 §6 and 0042 §11 (the guides that are transcribed
today), 0041 (examples import into the selected home). D-101 (Back / Forward), D-122 and D-127 (paste to import),
D-129 (copy), D-134 (What it does), D-147 and D-163 (interactive guides), D-149 to D-156 (tours, reserved), D-171 to
D-176 (this ADR's UI rules; D-177 and D-178 supersede D-171 and D-175 with mockup 12's details). Onboarding PRD,
revised 2026-12-06.
