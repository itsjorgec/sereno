// HTTPRequestRendering — the HTTP Request config rendered with the run context, before credentials are
// resolved (PRD §7.2 A1, ADR 0026 §2, ADR 0023 §2).
//
// Rendering happens in two stages so that placeholder misuse is refused before any secret is read: this file
// renders templates and rejects `$credential:` placeholders everywhere they are not allowed; the resolution
// stage (`HTTPRequestResolution.swift`) then swaps placeholders for secrets in the allowed places only.

import FlowEngine
import Foundation

/// The body after template rendering, still carrying `$credential:` placeholders (PRD §7.2 A1 `content_type`).
enum RenderedHTTPBody: Sendable, Hashable {
    /// A JSON document; string leaves may hold placeholders, keys never do.
    case json(JSONValue)
    /// Form fields in name order; values may hold placeholders, names never do.
    case form([HTTPField])
    /// The raw text; may hold placeholders.
    case raw(String)
}

/// One name/value pair of a header list, query or form body.
struct HTTPField: Sendable, Hashable {
    var name: String
    var value: String
}

/// An HTTP Request config rendered with the run context (ADR 0026 §2). The URL is validated and placeholder
/// free; header values, query values and body strings may still hold `$credential:` placeholders.
struct RenderedHTTPRequest: Sendable, Hashable {
    var method: HTTPMethod
    var url: URLComponents
    var headers: [HTTPField]
    var query: [HTTPField]
    var body: RenderedHTTPBody?
    var contentType: HTTPRequestConfig.ContentType

    /// Renders every templated field of `config` with `context` and refuses a placeholder in the URL, a header
    /// name, a query name, a form field name or a JSON key (`credential_misuse`, ADR 0026 §2).
    init(_ config: HTTPRequestConfig, context: [String: JSONValue]) throws {
        method = config.method
        contentType = config.contentType
        url = try Self.renderURL(config.url, context: context)
        headers = try config.headers.sorted { $0.key < $1.key }.map { name, field in
            try Self.refusePlaceholder(inName: name, of: "headers")
            return try HTTPField(name: name, value: Self.renderText(field.raw, context: context))
        }
        query = try config.query.sorted { $0.key < $1.key }.map { name, value in
            try Self.refusePlaceholder(inName: name, of: "query")
            return try HTTPField(name: name, value: Self.text(of: Template.renderValue(value, context: context)))
        }
        body = try config.body.map { try Self.renderBody($0, as: config.contentType, context: context) }
    }

    // MARK: - URL

    private static func renderURL(_ field: TemplateField, context: [String: JSONValue]) throws -> URLComponents {
        let text = try renderText(field.raw, context: context)
        if CredentialPlaceholderScanner.contains(text) {
            throw ActionError(
                code: HTTPRequestExecutor.ErrorCode.credentialMisuse,
                message: "url must not contain a $credential: placeholder; send credentials in a header, "
                    + "a query value or the body."
            )
        }
        guard let components = URLComponents(string: text),
              let scheme = components.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = components.host, !host.isEmpty
        else {
            // The rendered text is never quoted: it may carry context values (ADR 0022 §7).
            throw ActionError(
                code: HTTPRequestExecutor.ErrorCode.invalidURL,
                message: "url did not render to an http or https URL."
            )
        }
        return components
    }

    // MARK: - Body

    private static func renderBody(
        _ body: JSONValue,
        as contentType: HTTPRequestConfig.ContentType,
        context: [String: JSONValue]
    ) throws -> RenderedHTTPBody {
        let rendered = try Template.renderValue(body, context: context)
        switch contentType {
        case .json:
            try refusePlaceholderKeys(in: rendered)
            return .json(rendered)
        case .raw:
            return .raw(text(of: rendered))
        case .form:
            return try .form(formFields(rendered))
        }
    }

    private static func formFields(_ rendered: JSONValue) throws -> [HTTPField] {
        guard let members = rendered.objectValue else {
            throw ActionError(
                code: ActionError.RunnerCode.invalidConfig,
                message: "body must render to an object of form fields, got \(rendered.typeName)."
            )
        }
        return try members.sorted { $0.key < $1.key }.map { name, value in
            try refusePlaceholder(inName: name, of: "body")
            guard value.arrayValue == nil, value.objectValue == nil else {
                throw ActionError(
                    code: ActionError.RunnerCode.invalidConfig,
                    message: "form body values must be strings, numbers or booleans, got \(value.typeName)."
                )
            }
            return HTTPField(name: name, value: text(of: value))
        }
    }

    private static func refusePlaceholderKeys(in value: JSONValue) throws {
        switch value {
        case let .object(members):
            for (key, member) in members {
                try refusePlaceholder(inName: key, of: "body")
                try refusePlaceholderKeys(in: member)
            }
        case let .array(elements):
            for element in elements {
                try refusePlaceholderKeys(in: element)
            }
        case .null, .bool, .number, .string:
            break
        }
    }

    // MARK: - Helpers

    /// A placeholder is only ever a value; in a name it would be sent verbatim or, worse, resolved into a
    /// position that logs and proxies record (ADR 0026 §2).
    private static func refusePlaceholder(inName name: String, of field: String) throws {
        guard CredentialPlaceholderScanner.contains(name) else { return }
        throw ActionError(
            code: HTTPRequestExecutor.ErrorCode.credentialMisuse,
            message: "\(field) names must not contain a $credential: placeholder; use it as a value."
        )
    }

    private static func renderText(_ source: String, context: [String: JSONValue]) throws -> String {
        guard Template.containsExpression(source) else { return source }
        return try text(of: Template.render(source, context: context))
    }

    /// The text a rendered value sends: strings as is, `null` as empty, anything else as compact JSON — the
    /// same rule template interpolation uses (PRD §8).
    static func text(of value: JSONValue) -> String {
        switch value {
        case .null: ""
        case let .string(text): text
        case .bool, .number, .array, .object: value.description
        }
    }
}
