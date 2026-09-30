// HTTPRequestConfig — the typed config of the HTTP Request action (PRD §7.2 A1).

import Foundation

/// A1 HTTP Request: calls an endpoint and emits the response (PRD §7.2 A1; field kinds from
/// `mockups/shared/sample-flow.js` `ACTION_TYPES.http_request`).
///
/// The request timeout and retries are the common `timeout_seconds` and `on_error: retry` fields (PRD §7, D-11),
/// read by `Action`, not here. Every string may be a template; templated values are checked when rendered.
public struct HTTPRequestConfig: ActionConfig {
    /// How `body` is encoded (PRD §7.2 A1 `body (raw / JSON / form)`).
    public enum ContentType: String, CaseIterable, Sendable, Hashable {
        /// `application/json`; `body` is any JSON document.
        case json
        /// `application/x-www-form-urlencoded`; `body` is an object of fields.
        case form
        /// The text of `body` as is.
        case raw
    }

    /// One entry of `fail_on_status` (PRD §7.2 A1 `fail_on_status: 4xx,5xx`).
    public enum StatusMatcher: Sendable, Hashable {
        /// A status class: `4` for `4xx`.
        case statusClass(Int)
        /// One exact status code, 100–599.
        case code(Int)

        /// Whether `status` is matched.
        public func matches(_ status: Int) -> Bool {
            switch self {
            case let .statusClass(leading): status / 100 == leading
            case let .code(code): status == code
            }
        }

        /// Parses `4xx` or `404`.
        init?(_ token: Substring) {
            let digits = token.prefix(1)
            if token.count == 3, token.hasSuffix("xx"), let leading = Int(digits), (1 ... 5).contains(leading) {
                self = .statusClass(leading)
            } else if token.count == 3, token.allSatisfy(\.isASCII), let code = Int(token),
                      (100 ... 599).contains(code)
            {
                self = .code(code)
            } else {
                return nil
            }
        }
    }

    public static let actionType = ActionType.httpRequest

    /// The method; `GET` when absent (mockup default).
    public var method: HTTPMethod
    /// The URL; an `http` or `https` URL when it is not a template.
    public var url: TemplateField
    /// Request headers; each value may be a template.
    public var headers: [String: TemplateField]
    /// Query parameters: scalar JSON values or templates.
    public var query: [String: JSONValue]
    /// The request body, a JSON document whose strings may be templates; `nil` for no body.
    public var body: JSONValue?
    /// How `body` is encoded; `json` when absent (mockup default).
    public var contentType: ContentType
    /// Whether 3xx responses are followed; true when absent.
    public var followRedirects: Bool
    /// Statuses that make the action fail; empty (never) when absent (PRD §7.2 A1).
    public var failOnStatus: [StatusMatcher]
    /// Whether certificate errors are ignored; false when absent, warned in the inspector (PRD §7.2 A1).
    public var insecureTLS: Bool

    public static func issues(in config: [String: JSONValue]) -> [ConfigIssue] {
        ConfigReader.issues(in: config, Self.init(reading:))
    }

    public init?(config: [String: JSONValue]) {
        guard let decoded = ConfigReader.decode(config, Self.init(reading:)) else { return nil }
        self = decoded
    }

    public static let declaredOutputShape: JSONValue = [
        "status": ShapeLeaf.number,
        "headers": ShapeLeaf.any,
        "body": ShapeLeaf.any,
        "duration_ms": ShapeLeaf.number,
    ]

    private init(reading reader: inout ConfigReader) {
        method = reader.choice("method", default: .get)
        url = reader.template("url", required: true) ?? TemplateField(raw: "")
        if !url.raw.isEmpty, !url.isTemplate, !Self.isHTTPURL(url.raw) {
            reader.report("url", "expected an http or https URL, got \(JSONValue.quote(url.raw)).")
        }
        headers = Self.headers(&reader)
        query = Self.query(&reader)
        contentType = reader.choice("content_type", default: .json)
        body = reader.value("body")
        Self.checkBody(body, contentType, &reader)
        followRedirects = reader.bool("follow_redirects", default: true)
        failOnStatus = Self.failOnStatus(&reader)
        insecureTLS = reader.bool("insecure_tls", default: false)
    }

    private static func isHTTPURL(_ text: String) -> Bool {
        guard let components = URLComponents(string: text), let scheme = components.scheme?.lowercased(),
              let host = components.host else { return false }
        return ["http", "https"].contains(scheme) && !host.isEmpty
    }

    private static func headers(_ reader: inout ConfigReader) -> [String: TemplateField] {
        guard let members = reader.object("headers") else { return [:] }
        var result: [String: TemplateField] = [:]
        for (name, value) in members.sorted(by: { $0.key < $1.key }) {
            guard let text = value.stringValue else {
                reader.report(field: reader.memberPath("headers", name), "expected a string, got \(value.typeName).")
                continue
            }
            result[name] = TemplateField(raw: text)
        }
        return result
    }

    private static func query(_ reader: inout ConfigReader) -> [String: JSONValue] {
        guard let members = reader.object("query") else { return [:] }
        for (name, value) in members.sorted(by: { $0.key < $1.key }) where value.arrayValue != nil
            || value.objectValue != nil
        {
            reader.report(
                field: reader.memberPath("query", name),
                "expected a string, number or boolean, got \(value.typeName)."
            )
        }
        return members
    }

    private static func checkBody(_ body: JSONValue?, _ contentType: ContentType, _ reader: inout ConfigReader) {
        guard let body, !TemplateField.isTemplate(body) else { return }
        switch contentType {
        case .json:
            break
        case .form where body.objectValue == nil:
            reader.reportType("body", expected: "an object of form fields", got: body)
        case .raw where body.stringValue == nil:
            reader.reportType("body", expected: "a string for a raw body", got: body)
        case .form, .raw:
            break
        }
    }

    private static func failOnStatus(_ reader: inout ConfigReader) -> [StatusMatcher] {
        guard let text = reader.string("fail_on_status") else { return [] }
        var result: [StatusMatcher] = []
        for token in text.split(separator: ",").map({ $0.trimmingCharacters(in: .whitespaces) }) where !token.isEmpty {
            guard let matcher = StatusMatcher(Substring(token.lowercased())) else {
                reader.report(
                    "fail_on_status",
                    "expected status classes or codes such as 4xx,5xx or 404, got "
                        + JSONValue.quote(token) + "."
                )
                continue
            }
            result.append(matcher)
        }
        return result
    }
}
