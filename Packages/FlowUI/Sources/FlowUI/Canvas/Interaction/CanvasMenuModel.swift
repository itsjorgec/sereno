// CanvasMenuModel — the canvas context menus of DESIGN §6 as data: items, order, separators, shortcut hints
// and checkmarks. Pure so the exact lists are tested on macOS; the controller turns them into `UIMenu`s.

import FlowEngine

/// A keyboard shortcut hint on a menu item (DESIGN §6, §7).
public struct CanvasShortcut: Sendable, Hashable {
    public struct Modifiers: OptionSet, Sendable, Hashable {
        public let rawValue: Int
        public init(rawValue: Int) {
            self.rawValue = rawValue
        }

        public static let command = Modifiers(rawValue: 1)
        public static let shift = Modifiers(rawValue: 2)
        public static let option = Modifiers(rawValue: 4)
    }

    /// The key: a character, or `"\u{8}"` for ⌫.
    public var input: String
    public var modifiers: Modifiers

    public init(_ input: String, _ modifiers: Modifiers = []) {
        self.input = input
        self.modifiers = modifiers
    }

    public static let delete = "\u{8}"

    /// "⇧⌥L", "⌘D", "⌫" — the glyphs the menus show.
    public var display: String {
        var text = ""
        if modifiers.contains(.shift) {
            text += "⇧"
        }
        if modifiers.contains(.option) {
            text += "⌥"
        }
        if modifiers.contains(.command) {
            text += "⌘"
        }
        return text + (input == Self.delete ? "⌫" : input.uppercased())
    }
}

/// What a menu item does; the controller maps each to a `CanvasHost` call or a canvas command.
public enum CanvasMenuCommand: Sendable, Hashable {
    case runFromHere(Slug)
    case testAction(Slug)
    case rename(Slug)
    case duplicate
    case toggleEnabled(enable: Bool)
    case copy
    case copyAsJSON
    case setReturn(Slug?)
    case addNote(Slug)
    case openDevice(Slug)
    case delete
    case insertAction(Edge)
    case deleteEdge(Edge)
    case addAction
    case paste
    case selectAll
    case fitToScreen
    case autoLayout
    case toggleGrid
    case toggleSnap
    case toggleMinimap
    case connect(Edge)
    case disconnectAllInputs(Slug)
}

public struct CanvasMenuItem: Sendable, Hashable {
    public var title: String
    public var command: CanvasMenuCommand?
    public var shortcut: CanvasShortcut?
    /// ✓ toggles (DESIGN §6: Show grid · Snap to grid · Show minimap).
    public var isChecked: Bool
    public var isDestructive: Bool
    public var isEnabled: Bool
    /// A "Connect to…" submenu (port menus).
    public var children: [CanvasMenuItem]

    public init(
        _ title: String,
        _ command: CanvasMenuCommand?,
        shortcut: CanvasShortcut? = nil,
        checked: Bool = false,
        destructive: Bool = false,
        enabled: Bool = true,
        children: [CanvasMenuItem] = []
    ) {
        self.title = title
        self.command = command
        self.shortcut = shortcut
        isChecked = checked
        isDestructive = destructive
        isEnabled = enabled
        self.children = children
    }
}

/// A menu is sections separated by `—` (DESIGN §6).
public typealias CanvasMenuSections = [[CanvasMenuItem]]

public enum CanvasMenuModel {
    /// Node: Run from here ⌘R · Test this action ⌘⇧R — Edit name ⌘L · Duplicate ⌘D · Disable/Enable ⌘E —
    /// Copy ⌘C · Copy as JSON — Set as Flow return · Add note — Open device (device types) — Delete ⌫.
    public static func node(_ action: Action, isReturn: Bool) -> CanvasMenuSections {
        let slug = action.slug
        var sections: CanvasMenuSections = [
            [
                CanvasMenuItem("Run from here", .runFromHere(slug), shortcut: .init("r", .command)),
                CanvasMenuItem("Test this action", .testAction(slug), shortcut: .init("r", [.command, .shift])),
            ],
            [
                CanvasMenuItem("Edit name", .rename(slug), shortcut: .init("l", .command)),
                CanvasMenuItem("Duplicate", .duplicate, shortcut: .init("d", .command)),
                CanvasMenuItem(
                    action.enabled ? "Disable" : "Enable",
                    .toggleEnabled(enable: !action.enabled),
                    shortcut: .init("e", .command)
                ),
            ],
            [
                CanvasMenuItem("Copy", .copy, shortcut: .init("c", .command)),
                CanvasMenuItem("Copy as JSON", .copyAsJSON),
            ],
            [
                isReturn
                    ? CanvasMenuItem("Clear Flow return", .setReturn(nil))
                    : CanvasMenuItem("Set as Flow return", .setReturn(slug)),
                CanvasMenuItem("Add note", .addNote(slug)),
            ],
        ]
        if action.type == .deviceAction || action.type == .deviceEvent {
            sections.append([CanvasMenuItem("Open device", .openDevice(slug))])
        }
        sections.append([
            CanvasMenuItem("Delete", .delete, shortcut: .init(CanvasShortcut.delete), destructive: true),
        ])
        return sections
    }

    /// Edge: Insert action… — Delete edge.
    public static func edge(_ edge: Edge) -> CanvasMenuSections {
        [
            [CanvasMenuItem("Insert action…", .insertAction(edge))],
            [CanvasMenuItem("Delete edge", .deleteEdge(edge), destructive: true)],
        ]
    }

    /// Canvas: Add action… ⌘K · Paste ⌘V — Select all ⌘A — Fit to screen ⌘0 · Auto-layout ⇧⌥L —
    /// ✓ Show grid · ✓ Snap to grid · ✓ Show minimap.
    public static func canvas(options: CanvasOptions, canAutoLayout: Bool) -> CanvasMenuSections {
        [
            [
                CanvasMenuItem("Add action…", .addAction, shortcut: .init("k", .command)),
                CanvasMenuItem("Paste", .paste, shortcut: .init("v", .command)),
            ],
            [CanvasMenuItem("Select all", .selectAll, shortcut: .init("a", .command))],
            [
                CanvasMenuItem("Fit to screen", .fitToScreen, shortcut: .init("0", .command)),
                CanvasMenuItem(
                    "Auto-layout", .autoLayout, shortcut: .init("l", [.shift, .option]), enabled: canAutoLayout
                ),
            ],
            [
                CanvasMenuItem("Show grid", .toggleGrid, checked: options.showGrid),
                CanvasMenuItem("Snap to grid", .toggleSnap, checked: options.snapToGrid),
                CanvasMenuItem("Show minimap", .toggleMinimap, checked: options.showMinimap),
            ],
        ]
    }

    /// Output port: Connect to… (every valid target, by name, slug as the hint — the mockup's list).
    public static func outputPort(_ source: CanvasPortRef, in flow: Flow) -> CanvasMenuSections {
        [[connectTo(
            validTargets(from: source, in: flow).map { Edge(from: source.slug, port: source.port, to: $0) },
            in: flow,
            showsSlug: \.to
        )]]
    }

    /// Input port: Connect to… (every node that can feed it, on its default/first port) · Disconnect all
    /// inputs (D-07).
    public static func inputPort(_ slug: Slug, in flow: Flow) -> CanvasMenuSections {
        let hasInputs = flow.edges.contains { $0.to == slug }
        return [[
            connectTo(validSources(to: slug, in: flow), in: flow, showsSlug: \.from),
            CanvasMenuItem("Disconnect all inputs", .disconnectAllInputs(slug), enabled: hasInputs),
        ]]
    }

    private static func connectTo(_ edges: [Edge], in flow: Flow, showsSlug: KeyPath<Edge, Slug>) -> CanvasMenuItem {
        let graph = flow.graph
        let children = edges.map { edge in
            let slug = edge[keyPath: showsSlug]
            let name = graph.action(slug)?.name ?? slug.rawValue
            return CanvasMenuItem("\(name)  \(slug.rawValue)", .connect(edge))
        }
        return CanvasMenuItem(
            "Connect to…",
            nil,
            enabled: !children.isEmpty,
            children: children.isEmpty ? [CanvasMenuItem("No valid targets", nil, enabled: false)] : children
        )
    }

    /// Targets a connection drag from `source` may end on: `Flow.canConnect`, not already connected
    /// (DESIGN §5 "a node cannot connect to itself; a trigger has no input port; duplicates are ignored").
    public static func validTargets(from source: CanvasPortRef, in flow: Flow) -> [Slug] {
        let existing = Set(flow.edges)
        return flow.actions.compactMap { action in
            let edge = Edge(from: source.slug, port: source.port, to: action.slug)
            return flow.canConnect(edge) && !existing.contains(edge) ? action.slug : nil
        }
    }

    /// Sources that can connect into `slug`, each on its first output port.
    public static func validSources(to slug: Slug, in flow: Flow) -> [Edge] {
        let existing = Set(flow.edges)
        return flow.actions.compactMap { action in
            guard let port = action.type.outputPorts.first else { return nil }
            let edge = Edge(from: action.slug, port: port, to: slug)
            return flow.canConnect(edge) && !existing.contains(edge) ? edge : nil
        }
    }
}
