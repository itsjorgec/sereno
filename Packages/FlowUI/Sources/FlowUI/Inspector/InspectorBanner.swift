// InspectorBanner — the validation banner under the type description (DESIGN §8 "Validation banner"): errors in
// `danger`, warnings in `warning`, off-path references muted; a click jumps to the first issue's field.
// Built from `Flow.validate(context:)` findings (ADR 0022 §6) and `TemplateValidationSummary`. UIKit-free.

import FlowEngine

/// The banner of one action, or empty when nothing needs saying ("only when needed").
public struct InspectorBanner: Sendable, Hashable {
    /// One line of the banner.
    public struct Line: Sendable, Hashable {
        public enum Style: Sendable, Hashable {
            case error
            case warning
            case muted
        }

        public var text: String
        public var style: Style
    }

    /// Lines in order: errors, warnings, then the muted off-path line.
    public private(set) var lines: [Line] = []
    /// The top-level config key the click focuses, `nil` when no issue names a field.
    public private(set) var jumpKey: String?

    /// The banner of `action` given the document's issues. With the action's `config`, an imported device still
    /// open heads the warnings with the field's sentence (D-94).
    public init(issues: [FlowIssue], action: Slug, type: ActionType? = nil, config: [String: JSONValue]? = nil) {
        let own = issues.filter { $0.action == action }
        let templates = TemplateValidationSummary(flowIssues: own, action: action)
        let templateCodes: Set<FlowIssue.Code> = [.templateSyntax, .unresolvedReference, .offPathReference]
        let others = own.filter { !templateCodes.contains($0.code) }
        let configErrors = others.filter { $0.code == .invalidConfig }
        let otherErrors = others.filter { $0.severity == .error && $0.code != .invalidConfig }
        let warnings = others.filter { $0.severity == .warning }

        if let syntax = templates.syntaxLine {
            lines.append(Line(text: syntax, style: .error))
        }
        switch configErrors.count {
        case 0: break
        case 1: lines.append(Line(text: Self.fieldMessage(configErrors[0], type: type, config: config), style: .error))
        default: lines.append(Line(text: "\(configErrors.count) configuration errors", style: .error))
        }
        lines += otherErrors.map { Line(text: $0.message, style: .error) }
        let deviceLines = config.map(Self.deviceLines) ?? []
        lines += deviceLines
        if let unresolved = templates.unresolvedLine {
            lines.append(Line(text: unresolved, style: .warning))
        }
        lines += warnings.map { Line(text: $0.message, style: .warning) }
        if let offPath = templates.offPathLine {
            lines.append(Line(text: offPath, style: .muted))
        }

        let firstError = own.first { $0.severity == .error && $0.field != nil }
        let firstTemplate = templates.jumpTarget?.field
        let firstWarning = own.first { $0.severity == .warning && $0.field != nil }
        let field = firstError?.field ?? firstTemplate ?? firstWarning?.field
        jumpKey = field.map(InspectorFieldCoding.topLevelKey(of:)) ?? (deviceLines.isEmpty ? nil : "device_id")
    }

    /// The import sentence for the first device an import left open, "Choose a device" in the field (D-94).
    static func deviceLines(_ config: [String: JSONValue]) -> [Line] {
        let ids = InspectorFieldCoding.deviceIDs(in: config)
        guard let open = ids.lazy.compactMap(UnmappedRef.ref(in:)).first else { return [] }
        return [Line(text: DeviceFieldText.importLine(ref: open), style: .warning)]
    }

    /// The row that edits `key`: the visible one for `config` when it is known, else the type's first.
    static func schema(_ key: String, type: ActionType, config: [String: JSONValue]?) -> FieldSchema? {
        let visible = config.map { ActionSchemas.visibleFields(for: type, config: $0) } ?? []
        return visible.first { $0.key == key } ?? ActionSchemas.fields(for: type).first { $0.key == key }
    }

    public var isEmpty: Bool {
        lines.isEmpty
    }

    /// The banner's style: `error` when any line is an error, else `warning`, else `muted`.
    public var style: Line.Style {
        if lines.contains(where: { $0.style == .error }) {
            return .error
        }
        return lines.contains { $0.style == .warning } ? .warning : .muted
    }

    /// `invalid_config` messages read "Action "x", field url: is required."; the banner says "Request URL is
    /// required." when the type's schema knows the field (D-47), else "url: is required.". With the action's
    /// `config` the row is the one the form shows for it, so a Device Event's value is "Threshold" or "Range"
    /// (D-92), in the row's own words.
    static func fieldMessage(_ issue: FlowIssue, type: ActionType? = nil, config: [String: JSONValue]? = nil)
        -> String
    {
        guard let field = issue.field, let range = issue.message.range(of: "field \(field): ") else {
            return issue.message
        }
        let rest = String(issue.message[range.upperBound...])
        let topKey = String(field.prefix { $0 != "." && $0 != "[" })
        if let type, let schema = schema(topKey, type: type, config: config) {
            return InspectorFieldMessages.text(path: field, message: rest, field: schema)
        }
        return field + ": " + rest
    }
}
