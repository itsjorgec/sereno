// HTTPAuth — the HTTP Request Auth tab (D-138): a convenience over Headers and Params, never a config field of its
// own. It reads which credential the request sends and how, and writes the `Authorization` header or the query
// entry that does it, with `{{ credentials.<name> }}`. A header it cannot read back is "Custom". The credential's
// value is never read or shown (ADR 0019). UIKit-free.

import FlowEngine
import Foundation

public enum HTTPAuth {
    /// How the credential is sent.
    public enum Style: String, Sendable, Hashable, CaseIterable, Identifiable {
        case bearer
        case basic
        case query

        public var id: String {
            rawValue
        }

        public var title: String {
            switch self {
            case .bearer: "Bearer header"
            case .basic: "Basic header"
            case .query: "Query parameter"
            }
        }
    }

    /// What the request sends today.
    public enum State: Sendable, Hashable {
        /// No `Authorization` header and no query entry that is only a credential.
        case none
        /// `credential` sent as `style`; `queryKey` names the query entry for `.query`.
        case credential(name: String, style: Style, queryKey: String?)
        /// An `Authorization` header this tab cannot read back (typed by hand).
        case custom

        public var credentialName: String? {
            if case let .credential(name, _, _) = self {
                return name
            }
            return nil
        }

        public var style: Style? {
            if case let .credential(_, style, _) = self {
                return style
            }
            return nil
        }
    }

    public static let headerName = "Authorization"
    public static let defaultQueryKey = "key"

    /// Reads the auth the config sends (headers first, then the query).
    public static func state(in config: [String: JSONValue]) -> State {
        let headers = config["headers"]?.objectValue ?? [:]
        if let entry = headers.first(where: { $0.key.caseInsensitiveCompare(headerName) == .orderedSame }) {
            guard let text = entry.value.stringValue else { return .custom }
            for style in [Style.bearer, .basic] {
                if let rest = text.strippingPrefix(prefix(of: style)), let name = credentialName(in: rest) {
                    return .credential(name: name, style: style, queryKey: nil)
                }
            }
            return .custom
        }
        let query = config["query"]?.objectValue ?? [:]
        for (key, value) in query.sorted(by: { $0.key < $1.key }) {
            if let name = value.stringValue.flatMap(credentialName(in:)) {
                return .credential(name: name, style: .query, queryKey: key)
            }
        }
        return .none
    }

    /// The edits that make the config send `new` instead of what it sends now: the old header or query entry goes,
    /// the new one is written. `nil` for `headers` / `query` when it becomes empty.
    public static func edits(setting new: State, in config: [String: JSONValue]) -> [String: JSONValue?] {
        var headers = config["headers"]?.objectValue ?? [:]
        var query = config["query"]?.objectValue ?? [:]
        let old = state(in: config)
        if case let .credential(_, .query, key?) = old {
            query[key] = nil
        } else if old != .none {
            for key in headers.keys where key.caseInsensitiveCompare(headerName) == .orderedSame {
                headers[key] = nil
            }
        }
        switch new {
        case let .credential(name, style, queryKey):
            let reference = "{{ credentials.\(name) }}"
            if style == .query {
                query[queryKey ?? defaultQueryKey] = .string(reference)
            } else {
                for key in headers.keys where key.caseInsensitiveCompare(headerName) == .orderedSame {
                    headers[key] = nil
                }
                headers[headerName] = .string(prefix(of: style) + reference)
            }
        case .none, .custom:
            break
        }
        var edits: [String: JSONValue?] = [:]
        // `JSONValue` is `ExpressibleByNilLiteral` (`.null`): `.none` removes the key.
        edits["headers"] = .some(headers.isEmpty ? JSONValue?.none : .object(headers))
        edits["query"] = .some(query.isEmpty ? JSONValue?.none : .object(query))
        return edits
    }

    static func prefix(of style: Style) -> String {
        switch style {
        case .bearer: "Bearer "
        case .basic: "Basic "
        case .query: ""
        }
    }

    /// The name in a text that is exactly `{{ credentials.<name> }}`.
    static func credentialName(in text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard trimmed.hasPrefix("{{"), trimmed.hasSuffix("}}") else { return nil }
        let inner = trimmed.dropFirst(2).dropLast(2).trimmingCharacters(in: .whitespaces)
        guard let name = inner.strippingPrefix("credentials."), !name.isEmpty,
              name.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" })
        else { return nil }
        return name
    }
}

private extension String {
    func strippingPrefix(_ prefix: String) -> String? {
        hasPrefix(prefix) ? String(dropFirst(prefix.count)) : nil
    }
}
