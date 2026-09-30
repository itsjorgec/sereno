// Template validation — references, edit-time issues and slug rename (ADR 0022 §6, DESIGN §8, D-12).

/// A path in a template whose root is an identifier: the root, its static prefix, and the range of the whole
/// path (ADR 0022 §6). Consumed by the inspector pills, autocomplete (ADR 0004) and validation.
public struct TemplateReference: Sendable, Hashable {
    /// The root identifier (a slug or a built-in).
    public var root: String
    /// The `.key` and literal `[…]` segments after the root, up to the first dynamic bracket.
    public var path: [PathKey]
    /// The UTF-16 range of the whole path; it starts at the root identifier.
    public var range: SourceRange

    /// Creates a reference (the parser builds them; FlowUI tests and pill fixtures need this too).
    public init(root: String, path: [PathKey], range: SourceRange) {
        self.root = root
        self.path = path
        self.range = range
    }
}

/// What a template may refer to at one action (ADR 0022 §6): upstream slugs, the Flow's other slugs, the
/// built-ins, and optionally the last-known value shape per root.
public struct TemplateScope: Sendable, Hashable {
    /// The built-in roots of PRD §6.1.
    public static let defaultBuiltins: Set<String> = ["trigger", "flow", "now", "env", "credentials"]

    /// Slugs on the action's upstream path (`FlowGraph.ancestors`).
    public var upstream: Set<String>
    /// Every other slug in the Flow (off the upstream path).
    public var otherSlugs: Set<String>
    /// Roots that always resolve.
    public var builtins: Set<String>
    /// The last-known value per root, for `unknownPath` checks.
    public var shapes: [String: JSONValue]

    /// Creates a scope (ADR 0022 §6).
    public init(
        upstream: Set<String>,
        otherSlugs: Set<String> = [],
        builtins: Set<String> = TemplateScope.defaultBuiltins,
        shapes: [String: JSONValue] = [:]
    ) {
        self.upstream = upstream
        self.otherSlugs = otherSlugs
        self.builtins = builtins
        self.shapes = shapes
    }
}

/// One edit-time finding about a template (ADR 0022 §6, DESIGN §8 amber pills and banner).
public struct TemplateIssue: Sendable, Hashable {
    public enum Kind: Sendable, Hashable {
        /// The template does not parse; blocks save and import.
        case syntax(TemplateError)
        /// The root is neither a built-in nor a slug in the Flow.
        case unresolvedRoot(String)
        /// The root is a slug that is not upstream: it resolves to `null` when its branch did not execute.
        case offPathReference(String)
        /// The static path is missing from the root's last-known shape.
        case unknownPath(root: String, path: [PathKey])
    }

    /// Syntax problems are errors; everything else is a warning that never blocks (ADR 0022 §6).
    public enum Severity: String, Sendable, Hashable {
        case error
        case warning
    }

    public var kind: Kind
    public var severity: Severity
    /// The UTF-16 range the issue points at.
    public var range: SourceRange
    /// A human-readable explanation (identifiers only, never values; ADR 0022 §7).
    public var message: String

    /// Creates an issue (validation builds them; FlowUI tests and banner fixtures need this too).
    public init(kind: Kind, severity: Severity, range: SourceRange, message: String) {
        self.kind = kind
        self.severity = severity
        self.range = range
        self.message = message
    }
}

public extension Template {
    /// Every path whose root is an identifier, in source order (ADR 0022 §6). Paths inside `map:`/`filter:`
    /// expressions are not references: their roots are the elements (§5).
    static func references(in program: TemplateProgram) -> [TemplateReference] {
        var collector = ReferenceCollector()
        for case let .expression(expression, _) in program.segments {
            collector.collect(expression)
        }
        return collector.references
    }

    /// The issues of every reference against `scope` (ADR 0022 §6).
    static func validate(_ program: TemplateProgram, scope: TemplateScope) -> [TemplateIssue] {
        references(in: program).flatMap { issues(for: $0, in: scope) }
    }

    /// Parses and validates `source`; a parse failure is one `syntax` error issue (ADR 0022 §6).
    static func validate(_ source: String, scope: TemplateScope) -> [TemplateIssue] {
        do {
            return try validate(parse(source), scope: scope)
        } catch {
            return [TemplateIssue(kind: .syntax(error), severity: .error, range: error.range, message: error.message)]
        }
    }

    /// `source` with every root identifier `old` replaced by `new`, all other bytes preserved (ADR 0022 §6,
    /// D-12). Strings without `{{` and strings that fail to parse are returned unchanged; `map:`/`filter:`
    /// inner identifiers are never touched.
    static func renaming(_ source: String, root old: String, to new: String) -> String {
        guard old != new, containsExpression(source), let program = try? parse(source) else { return source }
        let starts = references(in: program).filter { $0.root == old }.map(\.range.start).sorted()
        let units = Array(source.utf16)
        var output: [UInt16] = []
        var cursor = 0
        for start in starts {
            output += units[cursor ..< start]
            output += new.utf16
            cursor = start + old.utf16.count
        }
        output += units[cursor...]
        return String(decoding: output, as: UTF16.self)
    }

    // MARK: - Helpers

    private static func issues(for reference: TemplateReference, in scope: TemplateScope) -> [TemplateIssue] {
        let root = reference.root
        var issues: [TemplateIssue] = []
        if !scope.builtins.contains(root), !scope.upstream.contains(root) {
            issues.append(scope.otherSlugs.contains(root)
                ? warning(
                    .offPathReference(root),
                    at: reference,
                    "'\(root)' is not on this action's upstream path; it is null when its branch did not run"
                )
                : warning(
                    .unresolvedRoot(root),
                    at: reference,
                    "'\(root)' is not an action in this Flow or a built-in; it resolves to null"
                ))
        }
        if let shape = scope.shapes[root], !resolves(reference.path, in: shape) {
            issues.append(warning(
                .unknownPath(root: root, path: reference.path),
                at: reference,
                "'\(display(reference))' is not in the last known output of '\(root)'"
            ))
        }
        return issues
    }

    private static func warning(
        _ kind: TemplateIssue.Kind,
        at reference: TemplateReference,
        _ message: String
    ) -> TemplateIssue {
        TemplateIssue(kind: kind, severity: .warning, range: reference.range, message: message)
    }

    /// Whether the static path exists in a last-known or declared shape. An index into an empty array, or
    /// anything below a `null` or a `"any"` leaf (the declared-shape wildcard, ``ActionConfig/declaredOutputShape``),
    /// cannot be judged and counts as resolved. A one-element array describes every element, so any index
    /// resolves against that element (declared shapes such as Condition's `rules`).
    private static func resolves(_ path: [PathKey], in shape: JSONValue) -> Bool {
        var current = shape
        for key in path {
            switch (key, current) {
            case let (.key(name), .object(members)):
                guard let member = members[name] else { return false }
                current = member
            case let (.index(index), .array(elements)):
                guard !elements.isEmpty else { return true }
                guard elements.count == 1 || elements.indices.contains(index) else { return false }
                current = elements.count == 1 ? elements[0] : elements[index]
            case (_, .null), (_, .string(anyShapeLeaf)):
                return true
            default:
                return false
            }
        }
        return true
    }

    /// The declared-shape leaf that admits any sub-path (``ActionConfig/declaredOutputShape``).
    private static let anyShapeLeaf = "any"

    private static func display(_ reference: TemplateReference) -> String {
        reference.path.reduce(reference.root) { text, key in
            switch key {
            case let .key(name):
                ASCII.isIdentifier(name) ? text + "." + name : text + "[" + JSONValue.quote(name) + "]"
            case let .index(index):
                text + "[\(index)]"
            }
        }
    }
}

/// Walks an AST collecting references (ADR 0022 §6).
private struct ReferenceCollector {
    private enum Step {
        case key(String)
        case bracket(Expression)
    }

    private(set) var references: [TemplateReference] = []

    mutating func collect(_ expression: Expression) {
        switch expression {
        case .literal:
            break
        case let .identifier(name, range):
            references.append(TemplateReference(root: name, path: [], range: range))
        case .member, .index:
            collectPath(expression)
        case let .unary(_, operand, _):
            collect(operand)
        case let .binary(_, lhs, rhs, _):
            collect(lhs)
            collect(rhs)
        case let .filter(base, application, _):
            collect(base)
            application.arguments.forEach { collect($0) }
        case let .parenthesized(inner, _):
            collect(inner)
        }
    }

    private mutating func collectPath(_ path: Expression) {
        var steps: [Step] = []
        var root = path
        while let peeled = Self.peel(root) {
            steps.insert(peeled.step, at: 0)
            root = peeled.base
        }
        if case let .identifier(name, _) = root {
            let prefix = steps.lazy.map(Self.staticKey).prefix { $0 != nil }.compactMap(\.self)
            references.append(TemplateReference(root: name, path: Array(prefix), range: path.range))
        } else {
            collect(root)
        }
        for case let .bracket(key) in steps {
            collect(key)
        }
    }

    private static func peel(_ expression: Expression) -> (base: Expression, step: Step)? {
        switch expression {
        case let .member(base, name, _): (base, .key(name))
        case let .index(base, key, _): (base, .bracket(key))
        case .literal, .identifier, .unary, .binary, .filter, .parenthesized: nil
        }
    }

    /// A literal string or whole-number bracket is static; any other bracket ends the static prefix.
    private static func staticKey(_ step: Step) -> PathKey? {
        switch step {
        case let .key(name): .key(name)
        case let .bracket(.literal(.string(name), _)): .key(name)
        case let .bracket(.literal(value, _)): value.intValue.map(PathKey.index)
        case .bracket: nil
        }
    }
}
