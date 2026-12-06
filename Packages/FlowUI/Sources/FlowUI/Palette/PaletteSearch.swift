// PaletteSearch — what the ⌘K palette lists for a query (DESIGN §5 "Add" / "Find"): grouped Actions · Flows ·
// Devices · Commands, find mode over this Flow's nodes, and ⌘⇧F across Flows. Pure and UIKit-free; the view
// (`CommandPalette`) renders the sections and `PaletteChoice` says what a row does.

import DeviceKit
import DocsKit
import FlowEngine
import Foundation

/// The palette's modes (D-05: find is the same palette).
public enum PaletteMode: Sendable, Hashable {
    /// An anchored or insert request from the canvas: only the 11 types (DESIGN §5 "Add").
    case add
    /// ⌘K: Actions, Flows, Devices, Commands.
    case commands
    /// ⌘F: this Flow's nodes.
    case findInFlow
    /// ⌘⇧F: nodes across Flows.
    case findAcrossFlows

    public var placeholder: String {
        switch self {
        case .add: "Add action…"
        case .commands: "Add an action, open a Flow or device, run a command…"
        case .findInFlow: "Find a node in this Flow…"
        case .findAcrossFlows: "Find a node across Flows…"
        }
    }
}

public enum PaletteGroup: Sendable, Hashable, CaseIterable {
    case actions
    case flows
    case devices
    case commands
    case nodes
    /// Up to three Docs pages for the query, after the other groups (D-173).
    case docs

    public var title: String {
        switch self {
        case .actions: "Actions"
        case .flows: "Flows"
        case .devices: "Devices"
        case .commands: "Commands"
        case .nodes: "Nodes"
        case .docs: "Docs"
        }
    }
}

/// What choosing a row does.
public enum PaletteChoice: Sendable, Hashable {
    case addAction(ActionType)
    case openFlow(FlowID)
    case openDevices(DeviceID)
    case command(MenuCommand)
    /// Find in this Flow: select and centre.
    case selectNode(Slug)
    /// Find across Flows: open the Flow, then select and centre.
    case openNode(FlowID, Slug)
    /// "Switch to <home>" (D-157).
    case switchHome(HomeID)
    /// A Docs search result: opens the Docs section at that page and heading (D-173).
    case openDoc(pageID: String, anchor: String?)
}

public struct PaletteItem: Identifiable, Sendable, Hashable {
    public let id: String
    public let group: PaletteGroup
    public let title: String
    public let detail: String
    /// Right-aligned shortcut hint (Commands).
    public let shortcut: String?
    public let choice: PaletteChoice
    /// The action category's colour source for Actions and nodes.
    public let type: ActionType?
}

public struct PaletteSection: Sendable, Hashable {
    public let group: PaletteGroup
    public let items: [PaletteItem]
}

/// What the palette searches.
public struct PaletteContext: Sendable {
    public var flows: [Flow]
    public var openFlowID: FlowID?
    public var devices: [Device]
    /// Menu commands that are disabled right now (`MenuActionRelay.isEnabled`); the Commands group hides them.
    public var disabledCommands: Set<MenuCommand>
    /// The homes the Commands group offers "Switch to <home>" for (D-157): the other homes, empty with one home.
    public var otherHomes: [(id: HomeID, name: String)]
    /// The Docs search index, for the Docs group (D-173); nil before the pages load.
    public var docsIndex: DocsIndex?

    public init(
        flows: [Flow] = [],
        openFlowID: FlowID? = nil,
        devices: [Device] = [],
        disabledCommands: Set<MenuCommand> = [],
        otherHomes: [(id: HomeID, name: String)] = [],
        docsIndex: DocsIndex? = nil
    ) {
        self.flows = flows
        self.openFlowID = openFlowID
        self.devices = devices
        self.disabledCommands = disabledCommands
        self.otherHomes = otherHomes
        self.docsIndex = docsIndex
    }

    /// Whether a canvas is there to insert into (Actions group, Add and Find in Flow).
    public var hasOpenFlow: Bool {
        openFlowID != nil
    }

    public var openFlow: Flow? {
        openFlowID.flatMap { id in flows.first { $0.id == id } }
    }
}

public enum PaletteSearch {
    /// Rows per group beyond the Actions and Commands groups, which list everything that matches.
    public static let flowLimit = 8
    public static let deviceLimit = 8
    public static let nodeLimit = 50

    /// Shown when Add or Find in Flow was requested with no Flow open.
    public static let openFlowHint = "Open a Flow to add actions"

    /// `mode`, or `.commands` for the modes that need an open Flow when there is none.
    public static func effectiveMode(_ mode: PaletteMode, context: PaletteContext) -> PaletteMode {
        switch mode {
        case .add, .findInFlow: context.hasOpenFlow ? mode : .commands
        case .commands, .findAcrossFlows: mode
        }
    }

    public static func sections(
        mode requested: PaletteMode,
        query rawQuery: String,
        context: PaletteContext
    ) -> [PaletteSection] {
        let mode = effectiveMode(requested, context: context)
        let query = rawQuery.trimmingCharacters(in: .whitespaces)
        let sections: [PaletteSection]
        switch mode {
        case .add:
            sections = [PaletteSection(group: .actions, items: actions(query))]
        case .commands:
            sections = [
                PaletteSection(group: .actions, items: context.hasOpenFlow ? actions(query) : []),
                PaletteSection(group: .flows, items: Array(flows(query, context).prefix(flowLimit))),
                PaletteSection(group: .devices, items: Array(devices(query, context).prefix(deviceLimit))),
                PaletteSection(
                    group: .commands,
                    items: commands(query, disabled: context.disabledCommands) + homes(query, context)
                ),
                PaletteSection(group: .docs, items: docs(query, context)),
            ]
        case .findInFlow:
            let found = context.openFlow.map { nodes(in: $0, query: query, prefixFlowName: false) } ?? []
            sections = [PaletteSection(group: .nodes, items: found.prefix(nodeLimit).map(\.item))]
        case .findAcrossFlows:
            sections = [PaletteSection(group: .nodes, items: acrossFlows(query, context))]
        }
        return sections.filter { !$0.items.isEmpty }
    }

    /// The rows in display order, for ↑↓ and ↩.
    public static func flatItems(_ sections: [PaletteSection]) -> [PaletteItem] {
        sections.flatMap(\.items)
    }

    // MARK: Groups

    /// Other words that find an action type (D-142: Approval is also found by approve, deny, ask, confirm and
    /// permission).
    static let keywords: [ActionType: [String]] = [
        .approval: ["approve", "deny", "ask", "confirm", "permission"],
        // D-169: Run Command is also found by script, shell, command and terminal.
        .runCommand: ["script", "shell", "command", "terminal"],
    ]

    static func actions(_ query: String) -> [PaletteItem] {
        let scored = ActionType.allCases.compactMap { type -> (PaletteItem, Double)? in
            guard let score = bestScore(
                query,
                primary: [type.label, type.rawValue],
                secondary: [type.summaryDescription] + (keywords[type] ?? [])
            )
            else { return nil }
            let item = PaletteItem(
                id: "action:\(type.rawValue)", group: .actions, title: type.label, detail: type.summaryDescription,
                shortcut: nil, choice: .addAction(type), type: type
            )
            return (item, score)
        }
        return rank(scored, query: query)
    }

    static func flows(_ query: String, _ context: PaletteContext) -> [PaletteItem] {
        let scored = context.flows.compactMap { flow -> (PaletteItem, Double)? in
            guard let score = bestScore(query, primary: [flow.name, flow.slug.rawValue], secondary: flow.tags)
            else { return nil }
            let detail = flow.id == context.openFlowID ? "Open" : (flow.enabled ? "Enabled" : "Disabled")
            let item = PaletteItem(
                id: "flow:\(flow.id.description)", group: .flows, title: flow.name, detail: detail,
                shortcut: nil, choice: .openFlow(flow.id), type: nil
            )
            return (item, score)
        }
        return rank(scored, query: query)
    }

    static func devices(_ query: String, _ context: PaletteContext) -> [PaletteItem] {
        guard !query.isEmpty else { return [] }
        let scored = context.devices.compactMap { device -> (PaletteItem, Double)? in
            guard let score = bestScore(query, primary: [device.name], secondary: [device.room ?? ""])
            else { return nil }
            let item = PaletteItem(
                id: "device:\(device.id.description)", group: .devices, title: device.name,
                detail: device.room ?? "No room", shortcut: nil, choice: .openDevices(device.id), type: nil
            )
            return (item, score)
        }
        return rank(scored, query: query)
    }

    static func commands(_ query: String, disabled: Set<MenuCommand> = []) -> [PaletteItem] {
        let scored = MenuCommand.allCases.filter { $0.inPalette && !disabled.contains($0) }.compactMap { command -> (
            PaletteItem,
            Double
        )? in
            guard let score = bestScore(query, primary: [command.paletteTitle], secondary: [command.title])
            else { return nil }
            let item = PaletteItem(
                id: "command:\(command.rawValue)", group: .commands, title: command.paletteTitle, detail: "",
                shortcut: command.shortcut?.display, choice: .command(command), type: nil
            )
            return (item, score)
        }
        return rank(scored, query: query)
    }

    /// "Switch to <home>" rows (D-157), one per other home, ranked like the commands.
    static func homes(_ query: String, _ context: PaletteContext) -> [PaletteItem] {
        let scored = context.otherHomes.compactMap { home -> (PaletteItem, Double)? in
            let title = "Switch to \(home.name)"
            guard let score = bestScore(query, primary: [title, home.name], secondary: []) else { return nil }
            let item = PaletteItem(
                id: "home:\(home.id.rawValue)", group: .commands, title: title, detail: "Home", shortcut: nil,
                choice: .switchHome(home.id), type: nil
            )
            return (item, score)
        }
        return rank(scored, query: query)
    }

    /// Up to three Docs results for a non-empty query (D-173): "<page title> — <heading>", the section as detail.
    static func docs(_ query: String, _ context: PaletteContext) -> [PaletteItem] {
        guard !query.isEmpty, let index = context.docsIndex else { return [] }
        return index.search(query, limit: DesignTokens.Metrics.Docs.paletteResultLimit).map { result in
            let title = result.heading.map { "\(result.title) — \($0)" } ?? result.title
            return PaletteItem(
                id: "doc:\(result.pageID)#\(result.anchor ?? "")", group: .docs, title: title, detail: result.section,
                shortcut: nil, choice: .openDoc(pageID: result.pageID, anchor: result.anchor), type: nil
            )
        }
    }

    // MARK: Find

    /// ⌘⇧F: "<flow> › <node>" rows, best match first (declaration order for an empty query).
    static func acrossFlows(_ query: String, _ context: PaletteContext) -> [PaletteItem] {
        let found = context.flows.flatMap { nodes(in: $0, query: query, prefixFlowName: true) }
        let scored = found.map { ($0.item, $0.score) }
        return Array(rank(scored, query: query).prefix(nodeLimit))
    }

    /// Node matches in `flow`; with an empty query every node, in declaration order.
    static func nodes(in flow: Flow, query: String, prefixFlowName: Bool) -> [(item: PaletteItem, score: Double)] {
        flow.actions.compactMap { action in
            guard let score = nodeScore(query, action, flowName: prefixFlowName ? flow.name : nil) else { return nil }
            let title = prefixFlowName ? "\(flow.name) › \(action.name)" : action.name
            let choice: PaletteChoice = prefixFlowName ? .openNode(flow.id, action.slug) : .selectNode(action.slug)
            let item = PaletteItem(
                id: "node:\(flow.id.description):\(action.slug.rawValue)", group: .nodes, title: title,
                detail: "\(action.slug.rawValue) · \(action.type.label)", shortcut: nil, choice: choice,
                type: action.type
            )
            return (item, score)
        }
    }

    /// Name and slug, then type label (and the Flow's name across Flows), fuzzily; config text as a case-insensitive
    /// substring (a fuzzy match over a whole
    /// config would match nearly everything).
    static func nodeScore(_ query: String, _ action: Action, flowName: String? = nil) -> Double? {
        guard !query.isEmpty else { return 0 }
        let fuzzy = bestScore(
            query,
            primary: [action.name, action.slug.rawValue],
            secondary: [action.type.label] + (flowName.map { [$0] } ?? [])
        )
        let needle = query.lowercased()
        let configHit = configText(of: action).lowercased().contains(needle)
        switch (fuzzy, configHit) {
        case let (score?, _): return score
        case (nil, true): return configScore
        case (nil, false): return nil
        }
    }

    /// Below any name match, above nothing.
    static let configScore = 0.5

    /// Every string, number and key in the action's config, space-separated.
    static func configText(of action: Action) -> String {
        var parts: [String] = []
        for key in action.config.keys.sorted() {
            parts.append(key)
            if let value = action.config[key] {
                collect(value, into: &parts)
            }
        }
        return parts.joined(separator: " ")
    }

    private static func collect(_ value: JSONValue, into parts: inout [String]) {
        switch value {
        case let .string(text): parts.append(text)
        case let .number(number): parts.append(number == number.rounded() ? String(Int(number)) : String(number))
        case let .bool(flag): parts.append(flag ? "true" : "false")
        case let .array(items): items.forEach { collect($0, into: &parts) }
        case let .object(object):
            for key in object.keys.sorted() {
                parts.append(key)
                object[key].map { collect($0, into: &parts) }
            }
        case .null: break
        }
    }

    // MARK: Scoring

    /// The best fuzzy score over `primary` strings, or over `secondary` ones at half weight; `0` for an empty
    /// query.
    static func bestScore(_ query: String, primary: [String], secondary: [String]) -> Double? {
        guard !query.isEmpty else { return 0 }
        let first = primary.compactMap { FuzzyMatch.score(query, $0) }.max()
        let second = secondary.compactMap { FuzzyMatch.score(query, $0) }.max().map { $0 / 2 }
        switch (first, second) {
        case let (one?, two?): return max(one, two)
        case let (one?, nil): return one
        case let (nil, two?): return two
        case (nil, nil): return nil
        }
    }

    /// Best score first; an empty query and equal scores keep the original order.
    static func rank(_ scored: [(PaletteItem, Double)], query: String) -> [PaletteItem] {
        guard !query.isEmpty else { return scored.map(\.0) }
        return scored.enumerated()
            .sorted { $0.element.1 != $1.element.1 ? $0.element.1 > $1.element.1 : $0.offset < $1.offset }
            .map(\.element.0)
    }
}
