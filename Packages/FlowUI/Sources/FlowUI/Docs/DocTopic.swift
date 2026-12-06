// DocTopic — every place in the code that links into Docs names its target here (ADR 0043 §6, D-174): an action's
// page, a Settings pane's guide, a run error's explanation or a page by id. Routing stays inside the process as a
// `DocRoute`; no URL scheme is registered. `DocTopicTests` resolves every case against the real `docs/guides` tree,
// so a renamed page or heading fails the build.

import DocsKit
import FlowEngine
import Foundation

/// A typed Docs target (ADR 0043 §6).
enum DocTopic: Hashable, Sendable {
    /// The action type's page, `actions/<type>` with `-` for `_`.
    case action(ActionType)
    /// The page that explains a Settings pane; panes without one have no topic (``route`` is nil).
    case settings(SettingsPane)
    /// A run error code's explanation, from ``errorRoutes``.
    case error(code: String)
    /// A page by id, and maybe a heading.
    case page(String, anchor: String? = nil)

    /// The page Docs opens with nothing remembered.
    static let startPageID = "start-here"

    /// The page id of an action type's page.
    static func pageID(for type: ActionType) -> String {
        "actions/" + type.rawValue.replacingOccurrences(of: "_", with: "-")
    }

    /// The Settings panes that have a page (D-174 "Learn more" in the pane's title row).
    static let settingsRoutes: [SettingsPane: DocRoute] = [
        .approvals: DocRoute(pageID: "approvals-setup"),
        .commands: DocRoute(pageID: "run-command"),
    ]

    /// Run error codes that have an explanation (D-174 "Learn more" after an error message).
    static let errorRoutes: [String: DocRoute] = {
        let commandErrors = [
            "command_unavailable", "command_unknown", "command_not_approved", "command_changed",
            "command_not_executable", "command_invalid", "command_param_invalid", "credential_misuse", "command_busy",
            "command_timeout", "command_failed", "command_output_invalid", "command_output_too_large",
            "command_changed_during_run",
        ]
        let route = DocRoute(pageID: "run-command", anchor: "error-codes-in-run-history")
        return Dictionary(uniqueKeysWithValues: commandErrors.map { ($0, route) })
    }()

    /// Where the topic opens; nil when it has no page.
    var route: DocRoute? {
        switch self {
        case let .action(type): DocRoute(pageID: Self.pageID(for: type))
        case let .settings(pane): Self.settingsRoutes[pane]
        case let .error(code): Self.errorRoutes[code]
        case let .page(id, anchor): DocRoute(pageID: id, anchor: anchor)
        }
    }

    /// Every topic the app links to, for the drift test.
    static var allLinked: [DocTopic] {
        ActionType.allCases.map(DocTopic.action)
            + settingsRoutes.keys.map(DocTopic.settings)
            + errorRoutes.keys.sorted().map { DocTopic.error(code: $0) }
            + [.page(startPageID)]
    }
}
