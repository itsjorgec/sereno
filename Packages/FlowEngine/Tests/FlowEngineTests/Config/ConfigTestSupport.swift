// ConfigTestSupport — helpers shared by the typed-config tests (PRD §7, task 3.1).

import FlowEngine

enum ConfigCheck {
    /// The field paths of every issue `T` finds in `config`, in order.
    static func fields<T: ActionConfig>(_: T.Type, _ config: [String: JSONValue]) -> [String] {
        T.issues(in: config).map(\.field)
    }

    /// The single issue `T` finds in `config`, or `nil` when there are none or several.
    static func only<T: ActionConfig>(_: T.Type, _ config: [String: JSONValue]) -> ConfigIssue? {
        let issues = T.issues(in: config)
        return issues.count == 1 ? issues[0] : nil
    }

    /// Whether `config` decodes cleanly: no issues and a non-nil `init(config:)`.
    static func isClean<T: ActionConfig>(_: T.Type, _ config: [String: JSONValue]) -> Bool {
        T.issues(in: config).isEmpty && T(config: config) != nil
    }

    /// The top-level keys of a declared shape.
    static func keys(_ shape: JSONValue) -> Set<String> {
        Set(shape.objectValue?.keys.map(\.self) ?? [])
    }
}
