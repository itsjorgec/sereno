// RunCommandForm — the words and checks of the Run Command inspector (D-166, ADR 0042 §2, §5), the node's subtitle
// (D-169) and the import sheet's Commands rows (D-168). Pure and UIKit-free; the catalog comes from
// `AppModel.commandCatalog` (FlowServices `CommandsService`). The engine stays the only validator of the stored
// config; the checks here are the header's parameter rules (`CommandArguments.check`) applied to literals so the
// form can say what a run would refuse.

import FlowEngine
import Foundation

public enum RunCommandForm {
    // MARK: - Fixed words (D-166)

    /// The ⓘ tooltip after the Command label.
    public static let tooltip = "Only scripts you put in Sereno's scripts folder can run. Sereno can't add or change "
        + "them."
    /// The popup's action after the divider.
    public static let openSettingsAction = "Open Settings › Commands…"
    /// The popup's title when no command is Ready.
    public static let noScripts = "No approved scripts"
    /// The line under a disabled popup.
    public static let noScriptsLine = "Add a script to Sereno's scripts folder and approve it."
    /// The link after a status line.
    public static let openSettingsLink = "Open Settings › Commands ›"
    public static let noParameters = "This script takes no parameters."
    public static let templateHelp = "Checked when the step runs."
    public static let credential = CommandParamRule.credential.message
    public static let removeKey = "Remove"
    public static let testTooltip = "Runs the script now with these values."
    public static let stopWaiting = "Stop waiting"
    public static let stopWaitingHelp = "Sereno stops waiting; the script may keep running."
    /// The node subtitle with no command chosen (D-169).
    public static let noScript = "No script"

    /// The settings deep link Settings › Commands answers to (`SettingsPane.init(deepLink:)`).
    public static let settingsLink = "commands"

    /// "Running… 12 s" while a Test runs (D-166).
    public static func running(seconds: Int) -> String {
        "Running… \(max(0, seconds)) s"
    }

    // MARK: - Config

    /// The chosen slug, trimmed; empty when none.
    public static func slug(_ config: [String: JSONValue]) -> String {
        (config["command"]?.stringValue ?? "").trimmingCharacters(in: .whitespaces)
    }

    /// The stored parameter values (any JSON; the engine reports wrong kinds).
    public static func params(_ config: [String: JSONValue]) -> [String: JSONValue] {
        config["params"]?.objectValue ?? [:]
    }

    // MARK: - Popup

    /// One popup row: Ready commands by header name, the slug after it (D-166).
    public struct Choice: Sendable, Hashable, Identifiable {
        public var slug: String
        public var name: String
        public var id: String {
            slug
        }
    }

    /// The Ready commands, by header name then slug.
    public static func choices(_ catalog: CommandCatalogSnapshot?) -> [Choice] {
        (catalog?.commands ?? []).filter(\.status.isReady)
            .map { Choice(slug: $0.slug, name: $0.displayName) }
            .sorted { ($0.name.lowercased(), $0.slug) < ($1.name.lowercased(), $1.slug) }
    }

    /// The status line under the popup and its link words, or `nil` when the command is Ready, none is chosen or
    /// the catalog is not read yet (D-166).
    public struct StatusLine: Sendable, Hashable {
        public var text: String
        public var link: String
    }

    public static func statusLine(slug: String, catalog: CommandCatalogSnapshot?) -> StatusLine? {
        guard !slug.isEmpty, let catalog, catalog.available else { return nil }
        let listing = catalog.command(slug)
        let name = listing?.displayName ?? slug
        switch catalog.status(of: slug) {
        case .ready:
            return nil
        case .missing:
            return StatusLine(text: "No script “\(slug)” in Sereno's scripts folder.", link: openSettingsLink)
        case .needsApproval:
            return StatusLine(
                text: "“\(name)” needs your approval before it can run.",
                link: "Approve it in Settings › Commands ›"
            )
        case .changedSinceApproval:
            return StatusLine(
                text: "“\(name)” changed since you approved it. Runs are refused until you approve it again.",
                link: "Review it in Settings › Commands ›"
            )
        case let status:
            return StatusLine(text: "“\(slug)” can't run: \(detail(status))", link: openSettingsLink)
        }
    }

    /// The D-164 detail of a status that cannot run.
    public static func detail(_ status: CommandStatus) -> String {
        switch status {
        case .notExecutable: "Run chmod +x on it in Terminal."
        case .invalid: status.detail ?? status.word
        default: status.word
        }
    }

    // MARK: - Parameters

    /// The row label: the id with `_` shown as spaces, first letter capital (D-166, D-47).
    public static func label(_ id: String) -> String {
        let spaced = id.replacingOccurrences(of: "_", with: " ")
        return spaced.prefix(1).uppercased() + spaced.dropFirst()
    }

    /// The help under a parameter row, built from the header (D-166).
    public static func help(_ param: CommandParam) -> String {
        var sentences: [String] = []
        let optional = param.isRequired ? "" : " Optional."
        sentences.append(typeSentence(param) + optional)
        if let flag = param.flag {
            if param.type == .boolean {
                sentences.append("Passed as \(flag.name) when on.")
            } else {
                sentences.append("Passed as \(flag.name)\(flag.joined ? "=" : " ")<value>.")
            }
        }
        var text = sentences.joined(separator: " ")
        if let help = param.help, !help.isEmpty {
            text += "\n" + help
        }
        return text
    }

    private static func typeSentence(_ param: CommandParam) -> String {
        switch param.type {
        case .integer: "Whole number" + range(param) + "."
        case .number: "Number" + range(param) + "."
        case .boolean: "On or off."
        case let .enumeration(members): "One of \(members.joined(separator: ", "))."
        case .string: stringSentence(param)
        }
    }

    private static func stringSentence(_ param: CommandParam) -> String {
        let limit = Int(param.max ?? Double(CommandArguments.defaultStringMaxLength))
        let pattern = param.pattern.map { " matching ^\($0)$" } ?? ""
        let minimum = param.min.map { "at least \(Int($0)) and " } ?? ""
        return "Text\(pattern), \(minimum)up to \(limit) characters."
    }

    private static func range(_ param: CommandParam) -> String {
        switch (param.min, param.max) {
        case let (min?, max?): ", \(CommandArguments.decimalText(min)) to \(CommandArguments.decimalText(max))"
        case let (min?, nil): ", \(CommandArguments.decimalText(min)) or more"
        case let (nil, max?): ", \(CommandArguments.decimalText(max)) or less"
        case (nil, nil): ""
        }
    }

    /// One parameter problem, drawn under its row (or under the group for a key the header lacks).
    public struct ParamProblem: Sendable, Hashable, Identifiable {
        public enum Severity: Sendable, Hashable {
            case error
            case warning
        }

        /// The parameter id (declared or not).
        public var parameter: String
        public var text: String
        public var severity: Severity
        /// The key is not in the header: the row offers "Remove".
        public var isUndeclared: Bool

        public var id: String {
            parameter + ":" + text
        }
    }

    /// The value of `param` as the form sees it: absent for a missing key, `null` or the empty string.
    static func given(_ value: JSONValue?) -> JSONValue? {
        guard let value, !value.isNull, value != .string("") else { return nil }
        return value
    }

    /// Whether a stored value is a template (checked when the step runs).
    public static func isTemplate(_ value: JSONValue?) -> Bool {
        value?.stringValue.map(Template.containsExpression) ?? false
    }

    /// The problems of every declared parameter, in header order, then one warning per key the header lacks
    /// (sorted). A value that references a credential (``RunCommandConfig/credentialFields(in:)``) reads the
    /// credential sentence; a template is checked when the step runs.
    public static func problems(spec: CommandSpec, config: [String: JSONValue]) -> [ParamProblem] {
        let values = params(config)
        let credentials = credentialIDs(config)
        var result: [ParamProblem] = []
        for param in spec.params {
            if credentials.contains(param.id) {
                result.append(ParamProblem(
                    parameter: param.id,
                    text: credential,
                    severity: .error,
                    isUndeclared: false
                ))
                continue
            }
            guard let value = given(values[param.id]) else {
                if param.isRequired, param.defaultValue == nil {
                    result.append(ParamProblem(
                        parameter: param.id, text: CommandParamRule.required.message, severity: .error,
                        isUndeclared: false
                    ))
                }
                continue
            }
            guard !isTemplate(value) else { continue }
            if case let .failure(rule) = CommandArguments.check(value, for: param) {
                result.append(ParamProblem(
                    parameter: param.id, text: rule.message, severity: .error, isUndeclared: false
                ))
            }
        }
        for key in undeclaredKeys(spec: spec, config: config) {
            result.append(ParamProblem(
                parameter: key, text: undeclared(key), severity: .warning, isUndeclared: true
            ))
        }
        return result
    }

    /// The `params` keys the header does not declare, sorted.
    public static func undeclaredKeys(spec: CommandSpec, config: [String: JSONValue]) -> [String] {
        let declared = Set(spec.params.map(\.id))
        return params(config).keys.filter { !declared.contains($0) }.sorted()
    }

    /// The ids whose value references a credential.
    static func credentialIDs(_ config: [String: JSONValue]) -> Set<String> {
        let prefix = "params["
        return Set(RunCommandConfig.credentialFields(in: config).compactMap { field -> String? in
            guard field.hasPrefix(prefix), field.hasSuffix("]") else { return nil }
            let quoted = field.dropFirst(prefix.count).dropLast()
            guard let data = String(quoted).data(using: .utf8),
                  let id = try? JSONDecoder().decode(String.self, from: data) else { return nil }
            return id
        })
    }

    public static func undeclared(_ key: String) -> String {
        "The script has no parameter “\(key)”. It is ignored."
    }

    // MARK: - Output and timeout

    /// The read-only Output line (D-166).
    public static func outputLine(_ mode: CommandOutputMode) -> String {
        switch mode {
        case .json: "JSON, parsed for the next steps"
        case .text: "Text"
        case .none: "Nothing (output is ignored)"
        }
    }

    /// The footer's Timeout help (D-11, D-166).
    public static func timeoutHelp(_ spec: CommandSpec) -> String {
        "The script allows up to \(spec.timeoutSeconds) s; the lower limit applies."
    }

    // MARK: - Canvas (D-168, D-169)

    /// The node's second line, and the D-166 line when the command is not Ready or its params mismatch.
    public struct NodeLine: Sendable, Hashable {
        public var text: String
        /// The warning sentence; `nil` when the node needs none.
        public var warning: String?
    }

    public static func nodeLine(config: [String: JSONValue], catalog: CommandCatalogSnapshot?) -> NodeLine {
        let slug = slug(config)
        guard !slug.isEmpty else { return NodeLine(text: noScript, warning: nil) }
        guard let catalog, catalog.available else { return NodeLine(text: slug, warning: nil) }
        if let line = statusLine(slug: slug, catalog: catalog) {
            return NodeLine(text: slug, warning: line.text)
        }
        let listing = catalog.command(slug)
        let name = listing?.displayName ?? slug
        if let spec = listing?.spec, let mismatch = mismatches(spec: spec, config: config).first {
            return NodeLine(text: name, warning: mismatch)
        }
        return NodeLine(text: name, warning: nil)
    }

    /// Parameter mismatches in D-168 words: a key the header lacks, a required parameter not set.
    public static func mismatches(spec: CommandSpec, config: [String: JSONValue]) -> [String] {
        let values = params(config)
        var lines = undeclaredKeys(spec: spec, config: config).map {
            "Sets “\($0)”, which the script doesn't declare. It is ignored."
        }
        for param in spec.params where param.isRequired && param.defaultValue == nil && given(values[param.id]) == nil {
            lines.append("Doesn't set “\(param.id)”, which the script requires.")
        }
        return lines
    }
}
