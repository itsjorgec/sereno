# DocsKit

The Docs pages (ADR 0043): reads the Markdown files under a docs root (the bundle's `guides/`, a copy of the
repository's `docs/guides/`), parses front matter and Markdown into a value tree the views draw, resolves links and
anchors, and builds an in-memory search index. Pure Swift on Foundation only. It never renders, never fetches,
never writes a file and never interprets HTML. Repo-wide rules are in the root `CLAUDE.md`.

**This file is also the authoring contract for `docs/guides/`.** The section "Writing a page" is what the drift tests
enforce; a page that breaks it fails `swift test` here, and CI with it.

## Layering

- Imports: Foundation only; `Package.swift` lists no dependency for the library. `scripts/check-imports.sh` rule (ii)
  fails on any other `import` under `Packages/DocsKit/Sources`.
- The **test** target depends on FlowFormat to validate the pages' examples (ADR 0043 §4, §10). Tests may cross
  the layering rule's package line; the library may not, so FlowUI and FlowServices get DocsKit without FlowFormat
  being involved at run time (they have it anyway).
- Imported by: FlowServices (MCP `list_docs` / `read_doc`, ADR 0043 §8: `MCP/MCPDocs.swift`, `MCPTools+Docs.swift`)
  and FlowUI (the Docs section).
- The app bundles `docs/guides` and `.claude/skills/sereno-flows/references/examples` as folder references
  (`App/project.yml`), copied as `Contents/Resources/guides/` and `examples/`; `scripts/build-app.sh` fails if a
  copy differs from the repository. The composition root hands both URLs to `DocsLibrary(root:examplesRoot:)`.

## Map

| File (`Sources/DocsKit/`) | Responsibility | Key types |
|---|---|---|
| `FrontMatter.swift` | The `---` block: a YAML subset, known keys, typed values, issues | `DocFrontMatter`, `DocFrontMatterParser`, `DocFrontMatterIssue` |
| `DocMarkdown.swift` | `AttributedString(markdown:)` runs → block tree; HTML dropped; limits | `DocMarkdown.parse(_:pageID:)` |
| `DocBlock.swift` | The value tree the views draw | `DocBlock`, `DocInline`, `DocRun`, `DocLink`, `DocLinkTarget`, `DocImageSource`, `DocCalloutKind`, `DocLinkAttribute` |
| `DocAnchor.swift` | GitHub's heading-id rule, `-1` / `-2` for repeats | `DocAnchor`, `DocAnchorSlugger` |
| `DocLinks.swift` | Link and image destinations → targets; the host-disguise rule | `DocLinks` |
| `DocPage.swift` | One page: id, fallbacks, blocks, anchors, links, `markdown` without comments | `DocPage`, `DocText` |
| `DocsLibrary.swift` | Discovery, sidebar order, ids and aliases, route resolution, image and example files | `DocsLibrary`, `DocSection`, `DocRoute` |
| `DocsValidation.swift` | The drift checks, as data | `DocIssue`, `DocsLibrary.validate(repositoryRoot:)` |
| `DocsIndex.swift` | Search: folded words, every term must match, last as prefix, field ranking, snippet | `DocsIndex`, `DocSearchResult` |

## Writing a page

**Where.** Every `*.md` under `docs/guides/` is a page, except names starting with `_` (drafts, partials) or `.`, and
anything in an `images/` folder. The **page id** is the path without `.md` (`actions/http-request`). A folder is a
sidebar section. Moving a file changes its id: put the old id in the new file's `aliases`.

**Front matter** (optional; first line `---`, closed by `---`). One `key: value` per line; `#` lines are comments.

| Key | Value | If absent |
|---|---|---|
| `title` | string | the first `#` heading, else the file name humanised (a drift failure: give a title) |
| `description` | string, one line | the first paragraph, cut at 160 characters (not ranked as description) |
| `section` | string | the top folder humanised (`getting-started` → "Getting started"); a root file: "Guides" |
| `order` | integer, bare | after the pages that have one, by title |
| `aliases` | flow list `[old-id, "other/id"]` | none |
| `hidden` | `true` or `false`, bare | `false` (hidden: linkable, not in the sidebar or search) |

Strings are bare or quoted (`"…"` with `\"`, or `'…'` with `''`); a bare value may not contain `"`. Any other key,
a repeated key, a wrong type or a line that is not `key: value` fails the tests (at run time the page still shows
with the fallbacks). Known sections sort first in this order: Getting started, Actions, Templates, Guides,
Security, Reference; any other section follows by name.

**Markdown.** GitHub-flavoured: headings, paragraphs, emphasis, strong, `code`, ~~strike~~, ordered and unordered
lists (nested; an ordered list keeps its start number), block quotes, fenced code with an info string, tables
(at most 20 columns), `---` rules, images. Callouts are GitHub alerts: a quote whose **first line is only**
`[!NOTE]`, `[!TIP]`, `[!IMPORTANT]`, `[!WARNING]` or `[!CAUTION]`. Raw HTML never renders; HTML comments
(`<!-- … -->`) are how maintainer notes hide (GitHub hides them too).

**Links.**

- Another page: a relative path to its `.md` file, optionally with `#anchor`: `[Delay](actions/delay.md#until)`.
  The target page (or an alias) must exist, and the anchor must be a heading on it.
- Same page: `[Errors](#error-codes)`. Anchors follow GitHub: lower-case, letters, digits, spaces, `-` and `_` kept,
  other characters dropped, each space a `-` (`## Part 1 — Setup` is `#part-1--setup`); a repeated heading is
  `-1`, `-2`.
- External: `https://` only. `http`, `mailto`, `file`, `javascript`, `data`, custom schemes and `/absolute` paths
  fail the tests (and render as plain text). A bare `www.x.com` autolink becomes `http://` and fails: write
  `<https://www.x.com>`. If a link's text looks like an address on another host, the app shows the real target.
- Repository files outside `docs/guides/` (an ADR, `DESIGN.md`): a relative path climbing out of the root
  (`../adr/0042-run-command.md`). Allowed by ADR 0043 §6; the file must exist; the app shows the text with "(in
  Sereno's source)" and no link. Prefer the GitHub `https` address when the reader should open it.
- A skill example by reference: a relative path into `.claude/skills/sereno-flows/references/examples/`
  (`../../.claude/skills/sereno-flows/references/examples/isp-speed-sample.flow.json` from a folder page). The file
  must exist; the app draws it as an example card.

**Images.** `![Alt text that says what the screen shows](images/<page>/<file>.png)`: relative, inside
`docs/guides/`, `.png`, `.jpg`, `.jpeg` or `.heic`, at most 5 MB, alt text required (an empty `![]()` fails), never a
remote address, never a symbolic link (no symlinks anywhere in the tree).

**Examples.** A fenced block whose info string is exactly `json sereno-example` holding a whole `sereno.flow` or
`sereno.dashboard` document. It must validate through FlowFormat's `DocumentReport` with no error, use
`$device.<ref>` (no `homekit:` id) and hold no credential value. Any other info string (`json`, `zsh`, …) is a plain
code block. No page anywhere may contain a credential-shaped string (`xoxb-` and digits, `ghp_…`, `sk-…`, a JWT, a
long hex run after "secret").

## Invariants

- Swift 6 mode; every public type is a `Sendable` value. The tree builder's `Node` class never leaves `parse`.
- Parsing is Foundation's `AttributedString(markdown:options:)` with `interpretedSyntax: .full` and
  `.returnPartiallyParsedIfPossible`; no swift-markdown, no in-house CommonMark (ADR 0043 §4).
- Runs with `inlineHTML` or `blockHTML` are dropped before the tree is built. No attribute from the document
  survives except emphasis, strong, code, strikethrough, links and image URLs.
- A page is never thrown away: over 512 KB the rest is one plain paragraph, nesting past 16 levels is plain text, a
  table over 20 columns is a plain code block, a malformed front matter block applies the fallbacks.
- `DocInline.attributedString` sets `.link` only for `https` targets; every link's `DocLink` rides in
  `DocLinkAttribute` so the view routes page links itself. No URL scheme is registered (ADR 0043 §6).
- `DocsLibrary.imageURL(for:)` returns a regular file inside the root, never a symlink, at most 5 MB. Pixel size
  (4,096 px a side) is the renderer's check: ImageIO is not Foundation.
- Search keeps nothing: no query history, no counts (ADR 0043 §5).

## How to extend

- **A front matter key**: `DocFrontMatter` (property, `knownKeys`), `DocFrontMatterParser.apply`, `DocPage`, the
  table above, a test in `FrontMatterTests`.
- **A block kind**: a `DocBlock` case, the `Folder.blocks(for:depth:)` switch, `flattened` / `inlines` /
  `plainText`, `GuidesDriftTests.kind`, a case in `MarkdownTests.everyBlockKind`. The views follow in FlowUI.
- **A drift rule**: a `DocIssue.Code`, the check in `DocsValidation.swift`, a line in `validationFindsEveryKindOfDrift`,
  and the rule in "Writing a page" above.

## Testing / running

```sh
cd Packages/DocsKit && swift test
```

`GuidesDriftTests` reads the repository's `docs/guides` through `#filePath` and fails with one line per problem
(`path: code: message`). `Tests/DocsKitTests/Fixtures/docs` is a small tree covering sections, order, aliases,
hidden pages, partials, images and links; it is excluded from the target and read from disk.

## Gotchas

- Foundation drops an image with empty alt text entirely (no run). `DocText.imagesWithoutAlt` reads the source for
  `![](…)` so the drift test still catches it.
- A soft line break is its own run (text `" "`), so a GitHub alert's `[!NOTE]` is the quote's first run and the
  break after it is stripped with it.
- A list item's ordinal is in `PresentationIntent.Kind.listItem(ordinal:)` for unordered lists too; only an ordered
  list's first ordinal is used as `start`.
- `swiftformat` from a worktree under `.claude/` picks up the main checkout's `.swiftformat` (which excludes
  `.claude`) and skips everything: pass `--config .swiftformat`.

## Read next

ADR 0043 (the spec), 0016 (layering), 0036 (skill examples); `docs/guides/images/google-oauth/README.md` (screenshot
rules); FlowFormat's `CLAUDE.md` (`DocumentReport`).
