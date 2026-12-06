// AppModel+Docs — the ways into the Docs section (ADR 0043 §5 to §7): the sidebar row, Help › Sereno Help (⌘?) and
// the palette's "Open Docs" open the page shown last (`ui.docs.lastPage`, else Start here); Learn more and links open
// a `DocTopic` / `DocRoute`. Each sets the page and the section in the same turn, so the window's history records one
// entry (D-101). An example's Open in Sereno hands the JSON to the ⌘V import path (D-122, D-127, D-178).

import DocsKit
import Foundation

extension AppModel {
    /// The sidebar's Docs row, ⌘? and "Open Docs": the page shown last.
    func showDocs() {
        docsModel.start()
        selectedSection = .docs
    }

    /// Learn more and in-page links (D-174): that page, scrolled to its heading. A topic with no page does nothing.
    func showDocs(_ topic: DocTopic) {
        guard let route = topic.route else { return }
        showDocs(route)
    }

    func showDocs(_ route: DocRoute) {
        docsModel.start()
        docsModel.show(route)
        selectedSection = .docs
    }

    /// Open in Sereno on an example card (D-178): the import sheet over Docs, as ⌘V does, into the selected home and
    /// disabled. After Import the app switches to Flows (or Dashboards) with the new document open; Back returns to
    /// the page. Returns whether a sheet will open.
    @discardableResult
    func openDocsExample(_ json: String) -> Bool {
        let data = Data(json.utf8)
        guard ImportPlan.isFlowDocument(data) || ImportPlan.isDashboardDocument(data) else { return false }
        importFromDocs = true
        pendingPaste = data
        return true
    }
}
