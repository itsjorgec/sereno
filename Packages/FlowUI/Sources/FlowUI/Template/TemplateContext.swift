// TemplateContext — what the template editor knows at one action: the scope, the last-known sample per root
// and the declared-shape fallback (PRD §6.1, §11.6–§11.7; ADR 0004, ADR 0022 §6; DESIGN §8). UIKit-free.

import FlowEngine

/// Everything the template editor, its pills and the reference autocomplete need about one action's
/// template context (PRD §6.1, DESIGN §8).
public struct TemplateContext: Sendable, Hashable {
    /// The built-in roots in autocomplete order after the upstream slugs (DESIGN §8).
    public static let trailingBuiltins = ["flow", "now", "env", "credentials"]
    /// What a credential sample shows: never its value (ADR 0019, D-18).
    public static let credentialPlaceholder = "•••"

    /// Upstream slugs, other slugs, built-ins and shapes for `Template.validate` (ADR 0022 §6).
    public var scope: TemplateScope
    /// Upstream slugs nearest first (graph distance, then discovery order) — the autocomplete order.
    public var upstreamOrder: [String]
    /// The last-known value per root: trigger, upstream outputs, `flow`, `now`, `env`, and `credentials` as
    /// names → `"•••"` (ADR 0004, ADR 0019).
    public var samples: [String: JSONValue]
    /// The declared output shape per root, used when a root has no sample (ADR 0005, DESIGN §8).
    public var declaredShapes: [String: JSONValue]
    /// Action display names by slug, shown next to root rows in the autocomplete.
    public var actionNames: [String: String]
    /// The slug `trigger` aliases on this action's path, when there is one.
    public var triggerSlug: String?
    /// Roots offered before `trigger`: `item` in a Store's Row while "For each" is set (ADR 0033 §4).
    public var leadingRoots: [String] = []

    public init(
        scope: TemplateScope,
        upstreamOrder: [String] = [],
        samples: [String: JSONValue] = [:],
        declaredShapes: [String: JSONValue] = [:],
        actionNames: [String: String] = [:],
        triggerSlug: String? = nil
    ) {
        self.scope = scope
        self.upstreamOrder = upstreamOrder
        self.samples = samples
        self.declaredShapes = declaredShapes
        self.actionNames = actionNames
        self.triggerSlug = triggerSlug
    }

    /// An empty context: built-ins only, nothing upstream, no samples.
    public static let empty = TemplateContext(scope: TemplateScope(upstream: []))

    /// The context of `action` in `flow` (PRD §6.1): upstream from `FlowGraph.ancestors` ordered nearest first,
    /// `samples` keyed by slug or built-in root (the `trigger` alias falls back to the trigger slug's sample),
    /// credentials as `"•••"` placeholders only, and the declared shapes of every action plus the built-ins.
    public static func make(
        flow: Flow,
        action: Slug,
        samples: [String: JSONValue],
        credentialNames: [String]
    ) -> TemplateContext {
        let graph = flow.graph
        let order = upstreamOrder(of: action, in: graph)
        let triggerSlug = order.last { graph.action($0)?.type.isTrigger ?? false }?.rawValue

        var declared = builtinShapes(credentialNames: credentialNames)
        var names: [String: String] = [:]
        for member in flow.actions {
            // Config-aware (ADR 0033 §3): a Device Action in Get state offers `value`, `error` or `readings[]`.
            declared[member.slug.rawValue] = ActionConfigs.declaredOutputShape(for: member)
            names[member.slug.rawValue] = member.name
        }
        if let triggerSlug {
            declared["trigger"] = declared[triggerSlug]
        }

        var known = samples
        if known["trigger"] == nil, let triggerSlug, let alias = samples[triggerSlug] {
            known["trigger"] = alias
        }
        known["credentials"] = credentialSample(credentialNames)

        let upstream = order.map(\.rawValue)
        var shapes: [String: JSONValue] = [:]
        for root in upstream + ["trigger"] + trailingBuiltins {
            if let sample = known[root], !sample.isNull {
                shapes[root] = sample
            } else if let shape = declared[root] {
                shapes[root] = shape
            }
        }
        let scope = TemplateScope(
            upstream: Set(upstream),
            otherSlugs: Set(flow.actions.map(\.slug.rawValue)),
            shapes: shapes
        )
        return TemplateContext(
            scope: scope,
            upstreamOrder: upstream,
            samples: known,
            declaredShapes: declared,
            actionNames: names,
            triggerSlug: triggerSlug
        )
    }

    // MARK: - Store "For each" (ADR 0033 §4)

    /// The autocomplete detail of the `item` root (shown where an action's name would be).
    public static let itemDetail = "current item of For each"

    /// The context of the row editing `key` on an action of `type` with `config`: a Store's Row while "For each"
    /// (`each`) is set also offers `item`, first; every other row, the "For each" field itself included, gets
    /// this context unchanged (`item` exists only inside the row, `StoreConfig.eachElementRoot`). "Set" is
    /// `StoreConfig.hasEach`, the rule template validation uses, so the pills and the issue banner agree.
    public func forField(_ key: String, type: ActionType, config: [String: JSONValue]) -> TemplateContext {
        guard type == .store, key == "row", StoreConfig.hasEach(config),
              let each = config["each"]?.stringValue
        else { return self }
        return addingItem(for: each)
    }

    /// This context with `item` bound to one element of what `each` points at: the first element of its sample
    /// when the root has one, else the element of its declared shape (`get_humidity.readings[0]`), else untyped
    /// (`"any"`), so any sub-path is offered without a warning.
    func addingItem(for each: String) -> TemplateContext {
        let root = StoreConfig.eachElementRoot
        var next = self
        next.leadingRoots = [root] + leadingRoots.filter { $0 != root }
        next.scope.builtins.insert(root)
        next.samples.removeValue(forKey: root)
        var element: JSONValue = .string(Self.anyLeaf)
        if let path = Self.singlePath(each) {
            let resolved = resolve(path)
            switch resolved.value {
            case let .array(elements) where !resolved.isDeclared:
                if let first = elements.first, !first.isNull {
                    next.samples[root] = first
                }
                element = Self.declaredElement(declaredShapes[path.root].flatMap { Self.walkShape($0, path.keys) })
            case let .array(elements) where elements.count == 1:
                element = elements[0]
            default:
                break
            }
        }
        next.declaredShapes[root] = element
        next.actionNames[root] = Self.itemDetail
        if let sample = next.samples[root] {
            next.scope.shapes[root] = sample
        } else {
            next.scope.shapes[root] = element
        }
        return next
    }

    /// The element of a declared array shape, else `"any"`.
    private static func declaredElement(_ shape: JSONValue?) -> JSONValue {
        if case let .array(elements)? = shape, elements.count == 1 {
            return elements[0]
        }
        return .string(anyLeaf)
    }

    /// The static path of a template that is exactly one `{{ path }}` (`{{ get_humidity.readings }}`), `nil` for
    /// anything else (filters, arithmetic, text around it).
    static func singlePath(_ template: String) -> TemplatePath? {
        guard let program = try? Template.parse(template), program.isSingleExpression,
              case let .expression(expression, _)? = program.segments.first
        else { return nil }
        return path(of: expression)
    }

    private static func path(of expression: Expression) -> TemplatePath? {
        switch expression {
        case let .identifier(name, _):
            TemplatePath(root: name)
        case let .member(base, name, _):
            path(of: base)?.appending(.key(name))
        case let .index(base, .literal(.number(number), _), _) where number >= 0 && number == number.rounded():
            path(of: base)?.appending(.index(Int(number)))
        case let .index(base, .literal(.string(name), _), _):
            path(of: base)?.appending(.key(name))
        case let .parenthesized(inner, _):
            path(of: inner)
        default:
            nil
        }
    }

    /// Upstream slugs by breadth-first distance over predecessors (nearest first); ties keep discovery order
    /// (edge declaration order), so the result is deterministic.
    static func upstreamOrder(of action: Slug, in graph: FlowGraph) -> [Slug] {
        let ancestors = graph.ancestors(of: action)
        var seen: Set<Slug> = [action]
        var order: [Slug] = []
        var frontier = [action]
        while !frontier.isEmpty {
            var next: [Slug] = []
            for slug in frontier {
                for parent in graph.predecessors(of: slug) where ancestors.contains(parent) {
                    if seen.insert(parent).inserted {
                        order.append(parent)
                        next.append(parent)
                    }
                }
            }
            frontier = next
        }
        return order
    }

    /// The `"•••"` object standing in for the named credentials (ADR 0019).
    public static func credentialSample(_ names: [String]) -> JSONValue {
        .object(Dictionary(names.map { ($0, .string(credentialPlaceholder)) }, uniquingKeysWith: { first, _ in first }))
    }

    /// Declared shapes of the built-in roots (PRD §6.1).
    static func builtinShapes(credentialNames: [String]) -> [String: JSONValue] {
        [
            "flow": [
                "name": "string", "slug": "string", "home": "string", "home_id": "string", "run_id": "string",
                "started_at": "string",
            ],
            "now": "string",
            "env": ["timezone": "string", "sunrise": "string", "sunset": "string"],
            "credentials": .object(Dictionary(
                credentialNames.map { ($0, JSONValue.string("string")) },
                uniquingKeysWith: { first, _ in first }
            )),
        ]
    }

    // MARK: - Queries

    /// The roots in DESIGN §8 autocomplete order: `trigger`, upstream slugs nearest first, `flow`, `now`,
    /// `env`, `credentials`.
    public var rootOrder: [String] {
        leadingRoots + ["trigger"] + upstreamOrder + Self.trailingBuiltins
    }

    /// Whether `root` has a last-known sample (a `null` sample counts as none).
    public func hasSample(_ root: String) -> Bool {
        guard let sample = samples[root] else { return false }
        return !sample.isNull
    }

    /// The value at `path`: from the root's sample when it has one, else from its declared shape
    /// (`isDeclared`). `nil` when the path is missing. Declared shapes follow ADR 0022 §6: a one-element array
    /// describes every element and a `"any"` leaf admits any sub-path (it is returned as is).
    public func resolve(_ path: TemplatePath) -> (value: JSONValue?, isDeclared: Bool) {
        if let sample = samples[path.root], !sample.isNull {
            return (Self.walk(sample, path.keys), false)
        }
        if let shape = declaredShapes[path.root] {
            return (Self.walkShape(shape, path.keys), true)
        }
        return (nil, false)
    }

    static func walk(_ value: JSONValue, _ keys: [PathKey]) -> JSONValue? {
        var current = value
        for key in keys {
            let next: JSONValue? = switch key {
            case let .key(name): current[name]
            case let .index(index): current[index]
            }
            guard let next else { return nil }
            current = next
        }
        return current
    }

    static func walkShape(_ shape: JSONValue, _ keys: [PathKey]) -> JSONValue? {
        var current = shape
        for key in keys {
            switch (key, current) {
            case (_, .string(anyLeaf)):
                return current
            case let (.key(name), .object(members)):
                guard let member = members[name] else { return nil }
                current = member
            case let (.index(index), .array(elements)):
                if elements.count == 1 {
                    current = elements[0]
                } else {
                    guard elements.indices.contains(index) else { return nil }
                    current = elements[index]
                }
            default:
                return nil
            }
        }
        return current
    }

    /// The declared-shape leaf that admits any sub-path (`ActionConfig.declaredOutputShape`).
    public static let anyLeaf = "any"
}

private let anyLeaf = TemplateContext.anyLeaf
