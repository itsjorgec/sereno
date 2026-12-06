# FlowUI/Docs

The Docs section (ADR 0043, D-171 to D-178): the bundled `docs/guides` pages, read through `DocsKit`, shown in the
app. Pages are data; nothing here writes a file, opens a socket or runs a script.

## Map

| File | Responsibility |
|---|---|
| `DocsModel.swift` | `DocsSource` (bundled guides and examples URLs, app version; the App passes it in) and `DocsModel` (`@MainActor @Observable`): loads `DocsLibrary` + `DocsIndex` off the main actor at `AppModel.start()`, the page shown (`ui.docs.lastPage` in UserDefaults, never the database), link routing, search with ↑ ↓ ↩ ⎋, the palette's Docs results |
| `DocTopic.swift` | Learn more targets: `.action(ActionType)` → `actions/<type>`, Settings panes and error codes with a page, `.page(id, anchor:)`. `DocTopicTests` checks every one against the real tree |
| `DocsSection.swift` | The section: `DocsPageList` (Search Docs, sections with counts, results) beside `DocPageView`; `DocsSearchText` |
| `DocPageView.swift` | The reading column (`Metrics.Docs.readingWidth`), title once (`bodyBlocks` drops the page's own H1), heading highlight, footer, the not-found page |
| `DocBlockView.swift` | One view per `DocBlock` kind: headings, callouts (note uses `infoSoft`), code with Copy, tables, images (only `DocsLibrary.imageURL`, at most 4,096 px a side, else the alt-text box) |
| `DocInlineText.swift` | Inline runs to `Text`: page / anchor links are `x-sereno-docs:<n>` markers caught by an `openURL` override, `https` keeps its real address plus ↗, `.source` links read "(in Sereno's source)" with no link, other schemes are plain |
| `DocExampleCard.swift` | `json sereno-example` blocks and linked skill examples: Copy and Open in Sereno (through `AppModel.openDocsExample`, the ⌘V import sheet, marked "From Sereno Docs") |

## Rules

- Navigation: a page is `NavigationPlace.docs(pageID)`; open pages only through `AppModel.showDocs(...)`
  (`App/AppModel+Docs.swift`), never by setting `docsModel.pageID` from a view.
- An unknown page routes to the not-found page; an unknown heading opens the page's top (D-174).
- Tokens only; every new size goes in `DesignTokens.Metrics.Docs`.
- A new action type needs its `docs/guides/actions/<type>.md` page or `DocTopicTests` fails. The Settings guides
  (approvals, the Run Command script guide) are compared with their pages by `GuideDocsParityTests`.
