// HTTPRequestLayout — which HTTP Request rows go in the request bar and in each tab, the tab titles with their
// counts, and the tab a problem jumps to (D-138). Read from `FieldSchema.httpPlacement`, so the form stays generated
// from the schema. UIKit-free.

import FlowEngine

public enum HTTPRequestLayout {
    /// The visible rows of the request bar (Method, then URL) for `config`.
    public static func barFields(config: [String: JSONValue]) -> [FieldSchema] {
        ActionSchemas.visibleFields(for: .httpRequest, config: config).filter { $0.httpPlacement == .requestBar }
    }

    /// The visible rows of `tab` for `config`, in schema order. Auth has none (it writes Headers or Params).
    public static func fields(in tab: HTTPTab, config: [String: JSONValue]) -> [FieldSchema] {
        ActionSchemas.visibleFields(for: .httpRequest, config: config).filter { $0.httpPlacement == .tab(tab) }
    }

    /// The config keys `tab` writes: its rows, plus the common keys for Settings and the keys Auth writes.
    public static func keys(in tab: HTTPTab) -> Set<String> {
        var keys = Set(ActionSchemas.fields(for: .httpRequest).filter { $0.httpPlacement == .tab(tab) }
            .flatMap(\.writtenKeys))
        if tab == .settings {
            keys.formUnion(ActionSchemas.commonKeys)
        }
        return keys
    }

    /// Where the row writing `key` sits; the common keys are in Settings.
    public static func placement(ofKey key: String) -> HTTPPlacement? {
        if ActionSchemas.commonKeys.contains(key) {
            return .tab(.settings)
        }
        return ActionSchemas.fields(for: .httpRequest).first { $0.writtenKeys.contains(key) }?.httpPlacement
    }

    /// "Params (2)", "Headers", "Body", "Auth", "Settings": the count of entries in Params and Headers, plus the
    /// rows kept unticked in the editor (D-138).
    public static func title(of tab: HTTPTab, config: [String: JSONValue], unticked: Int = 0) -> String {
        let key: String? = switch tab {
        case .params: "query"
        case .headers: "headers"
        default: nil
        }
        guard let key else { return tab.title }
        let count = (config[key]?.objectValue?.count ?? 0) + unticked
        return count == 0 ? tab.title : "\(tab.title) (\(count))"
    }

    /// The tab after (`step` 1) or before (`step` -1) `tab`, wrapping (⌘⌥→ / ⌘⌥←, D-138).
    public static func tab(after tab: HTTPTab, step: Int) -> HTTPTab {
        let all = HTTPTab.allCases
        let index = all.firstIndex(of: tab) ?? 0
        return all[(index + step + all.count) % all.count]
    }

    /// The placeholder of the grid's ghost row (D-138).
    public static func ghostTitle(forKey key: String) -> String {
        switch key {
        case "query": "Add a parameter\u{2026}"
        case "headers": "Add a header\u{2026}"
        default: "Add a field\u{2026}"
        }
    }
}
