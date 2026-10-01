// CanvasPreviewHost — an in-memory `CanvasHost` over a `Flow` value with trivial, undo-less edits, for the
// canvas `#Preview`s, tests and the interactive perf harness. The real host is `EditorDocument` (task 6.1).

import CoreGraphics
import FlowEngine
import FlowFormat
import Foundation
import Observation

@MainActor
@Observable
public final class CanvasPreviewHost: CanvasHost {
    public private(set) var flow: Flow
    public private(set) var selection: Set<Slug> = []
    public private(set) var selectedEdge: Edge?
    /// A fake run overlay: "Run from here" marks everything downstream as succeeded (for trying D-23 styles).
    public private(set) var runOverlay: CanvasRunOverlay?
    public private(set) var viewport: CanvasViewport = .identity
    /// Called after every change (the UIKit harness pushes to its controller; SwiftUI observes instead).
    @ObservationIgnored public var onChange: (() -> Void)?
    /// Every host call, newest last (tests and the harness overlay).
    @ObservationIgnored public private(set) var log: [String] = []
    @ObservationIgnored private var clipboard: [Action] = []

    public init(flow: Flow) {
        self.flow = flow
    }

    /// The perf fixture or any `.flow.json`.
    public convenience init(contentsOf url: URL) throws {
        let document = try FlowFormat.decode(Data(contentsOf: url))
        self.init(flow: Flow(
            slug: document.flow.slug,
            name: document.flow.name,
            actions: document.actions.map {
                Action(
                    slug: $0.slug, type: $0.type, name: $0.name, config: $0.config, position: $0.position,
                    notes: $0.notes ?? "", enabled: $0.enabled ?? true
                )
            },
            edges: document.edges,
            returnAction: document.flow.returnAction
        ))
    }

    private func changed(_ entry: String) {
        log.append(entry)
        onChange?()
    }

    private func mutateActions(_ slugs: Set<Slug>, _ body: (inout Action) -> Void) {
        for index in flow.actions.indices where slugs.contains(flow.actions[index].slug) {
            body(&flow.actions[index])
        }
    }

    // MARK: Selection and viewport

    public func setSelectedEdge(_ edge: Edge?) {
        if edge != nil {
            selection = []
        }
        selectedEdge = edge
        changed("select edge \(edge.map { "\($0.from)→\($0.to)" } ?? "none")")
    }

    public func setSelection(_ selection: Set<Slug>) {
        selectedEdge = nil
        self.selection = selection
        changed("select \(selection.map(\.rawValue).sorted())")
    }

    public func viewportChanged(_ viewport: CanvasViewport) {
        self.viewport = viewport
    }

    // MARK: Graph edits

    public func moveActions(_ positions: [Slug: Point], coalescing: Bool) {
        for index in flow.actions.indices {
            if let position = positions[flow.actions[index].slug] {
                flow.actions[index].position = position
            }
        }
        if !coalescing {
            changed("move \(positions.count)")
        } else {
            onChange?()
        }
    }

    public func connect(_ edge: Edge) {
        guard flow.canConnect(edge) else { return }
        flow = flow.addingEdge(edge)
        changed("connect \(edge.from)->\(edge.to)")
    }

    public func deleteEdge(_ edge: Edge) {
        flow.edges.removeAll { $0 == edge }
        if selectedEdge == edge {
            selectedEdge = nil
        }
        changed("delete edge \(edge.from)->\(edge.to)")
    }

    public func disconnectAllInputs(of slug: Slug) {
        flow.edges.removeAll { $0.to == slug }
        changed("disconnect \(slug)")
    }

    /// `A → C` becomes `A → B → C` (DESIGN §5 "Insert between").
    public func splice(_ slug: Slug, into edge: Edge) {
        guard let action = flow.action(slug), let port = action.type.outputPorts.first else { return }
        flow.edges.removeAll { $0 == edge }
        flow = flow.addingEdge(Edge(from: edge.from, port: edge.port, to: slug))
            .addingEdge(Edge(from: slug, port: port, to: edge.to))
        changed("splice \(slug)")
    }

    public func deleteActions(_ slugs: Set<Slug>, reconnecting: Bool) {
        for slug in slugs {
            flow = flow.removingAction(slug, reconnecting: reconnecting)
        }
        selection.subtract(slugs)
        changed("delete \(slugs.count)")
    }

    /// Copies offset 24 pt with fresh slugs; edges between the copies follow (DESIGN §5).
    public func duplicateActions(_ slugs: Set<Slug>) {
        let copies = insertCopies(of: flow.actions.filter { slugs.contains($0.slug) }, offset: 24)
        selection = Set(copies)
        changed("duplicate \(slugs.count)")
    }

    public func setEnabled(_ enabled: Bool, for slugs: Set<Slug>) {
        mutateActions(slugs) { $0.enabled = enabled }
        changed("enabled \(enabled)")
    }

    public func setReturnAction(_ slug: Slug?) {
        flow.returnAction = slug
        changed("return \(slug?.rawValue ?? "nil")")
    }

    public func rename(_ slug: Slug, to name: String) {
        mutateActions([slug]) { $0.name = name }
        changed("rename \(slug) \(name)")
    }

    public func setNotes(_ slug: Slug, to notes: String) {
        mutateActions([slug]) { $0.notes = notes }
        changed("notes \(slug)")
    }

    // MARK: Adding nodes

    /// No palette here: a Delay is added at the point (auto-connected when a port drag ended there).
    public func presentPalette(at canvasPoint: CGPoint, connectingFrom source: CanvasPortRef?) {
        addAction(.delay, at: canvasPoint, connectingFrom: source)
    }

    /// No palette here: a Transform is spliced into the edge.
    public func presentInsertPalette(on edge: Edge) {
        guard let from = flow.action(edge.from), let to = flow.action(edge.to) else { return }
        let point = CGPoint(
            x: (from.position.x + to.position.x) / 2,
            y: (from.position.y + to.position.y) / 2 + CanvasGeometry.nodeMinHeight
        )
        let slug = insert(.transform, at: point)
        splice(slug, into: edge)
    }

    public func addAction(_ type: ActionType, at canvasPoint: CGPoint, connectingFrom source: CanvasPortRef?) {
        let slug = insert(type, at: CGPoint(x: canvasPoint.x - CanvasGeometry.nodeWidth / 2, y: canvasPoint.y))
        if let source {
            flow = flow.addingEdge(Edge(from: source.slug, port: source.port, to: slug))
        }
        selection = [slug]
        changed("add \(type.rawValue)")
    }

    @discardableResult
    private func insert(_ type: ActionType, at point: CGPoint) -> Slug {
        let slug = Slug.derive(from: type.label).uniqued(against: flow.usedSlugs)
        let x = (point.x / CanvasInteractionMetrics.snapStep).rounded() * CanvasInteractionMetrics.snapStep
        let y = (point.y / CanvasInteractionMetrics.snapStep).rounded() * CanvasInteractionMetrics.snapStep
        flow.actions.append(Action(slug: slug, type: type, name: type.label, position: Point(x: x, y: y)))
        return slug
    }

    // MARK: Commands

    public func focusInspector() {
        changed("focus inspector")
    }

    /// A fake finished run from `slug` (or every trigger): every reachable node succeeded (D-23 preview).
    public func runFlow(from slug: Slug?) {
        let graph = flow.graph
        let starts = slug.map { [$0] } ?? graph.triggers.map(\.slug)
        var reached = Set(starts)
        for start in starts {
            reached.formUnion(graph.descendants(of: start))
        }
        var nodes: [Slug: CanvasRunOverlay.NodeRun] = [:]
        for (index, slug) in reached.sorted().enumerated() {
            nodes[slug] = CanvasRunOverlay.NodeRun(status: .succeeded, durationMilliseconds: Double(12 + index * 37))
        }
        var edges: [Edge: CanvasRunOverlay.EdgeState] = [:]
        for edge in flow.edges where reached.contains(edge.from) && reached.contains(edge.to) {
            edges[edge] = .onPath
        }
        runOverlay = CanvasRunOverlay(runID: RunID(), nodes: nodes, edges: edges, isLive: false)
        changed("run \(slug?.rawValue ?? "all")")
    }

    /// Clears the fake overlay.
    public func clearRun() {
        runOverlay = nil
        changed("clear run")
    }

    public func testAction(_ slug: Slug) {
        changed("test \(slug)")
    }

    public func openDevice(for slug: Slug) {
        changed("open device \(slug)")
    }

    public func copySelection(cut: Bool) {
        clipboard = flow.actions.filter { selection.contains($0.slug) }
        if cut {
            deleteActions(selection, reconnecting: false)
        }
        changed(cut ? "cut" : "copy")
    }

    public func paste(at canvasPoint: CGPoint) {
        guard let first = clipboard.first else { return }
        let dx = canvasPoint.x - first.position.x
        let dy = canvasPoint.y - first.position.y
        selection = Set(insertCopies(of: clipboard, offset: 0, dx: dx, dy: dy))
        changed("paste \(clipboard.count)")
    }

    private func insertCopies(of actions: [Action], offset: Double, dx: Double = 0, dy: Double = 0) -> [Slug] {
        var renamed: [Slug: Slug] = [:]
        for action in actions {
            var copy = action
            copy.id = ActionID()
            copy.slug = action.slug.uniqued(against: flow.usedSlugs)
            copy.position = action.position.offset(dx: offset + dx, dy: offset + dy)
            renamed[action.slug] = copy.slug
            flow.actions.append(copy)
        }
        for edge in flow.edges {
            if let from = renamed[edge.from], let to = renamed[edge.to] {
                flow = flow.addingEdge(Edge(from: from, port: edge.port, to: to))
            }
        }
        return actions.compactMap { renamed[$0.slug] }
    }
}

public extension CanvasPreviewHost {
    /// A small Flow in the shape of `mockups/shared/sample-flow.js` for previews.
    static func sample() -> CanvasPreviewHost {
        let actions = [
            Action(
                slug: "motion_detected", type: .deviceEvent, name: "Motion detected",
                config: ["device_id": "hallway_motion", "capability": "motion", "condition": "changed"],
                position: Point(x: 360, y: 40)
            ),
            Action(
                slug: "after_sunset", type: .condition, name: "After sunset?",
                config: ["match": "all", "rules": [["left": "{{ now }}"], ["left": "{{ motion_detected.value }}"]]],
                position: Point(x: 360, y: 180)
            ),
            Action(
                slug: "lamp_on", type: .deviceAction, name: "Turn on hallway lamp",
                config: ["device_id": "hallway_lamp", "capability": "on_off", "value": true],
                position: Point(x: 120, y: 340)
            ),
            Action(
                slug: "fetch_weather", type: .httpRequest, name: "Fetch weather",
                config: ["method": "GET", "url": "https://api.openweathermap.org/data/2.5/weather"],
                position: Point(x: 600, y: 340), notes: "Free tier: 60 calls/min"
            ),
            Action(
                slug: "notify_arrival", type: .notify, name: "Notify arrival",
                config: ["channel": "macos", "title": "Someone's home"],
                position: Point(x: 600, y: 500)
            ),
            Action(
                slug: "wait_10m", type: .delay, name: "Wait 10 minutes",
                config: ["duration": "10m"], position: Point(x: 120, y: 500)
            ),
            Action(
                slug: "lamp_off", type: .deviceAction, name: "Turn off hallway lamp",
                config: ["device_id": "hallway_lamp", "capability": "on_off", "value": false],
                position: Point(x: 120, y: 640), enabled: false
            ),
        ]
        let edges = [
            Edge(from: "motion_detected", to: "after_sunset"),
            Edge(from: "after_sunset", port: .true, to: "lamp_on"),
            Edge(from: "after_sunset", port: .false, to: "fetch_weather"),
            Edge(from: "fetch_weather", to: "notify_arrival"),
            Edge(from: "fetch_weather", port: .error, to: "notify_arrival"),
            Edge(from: "lamp_on", to: "wait_10m"),
            Edge(from: "wait_10m", to: "lamp_off"),
        ]
        return CanvasPreviewHost(flow: Flow(
            slug: "hallway_lights", name: "Hallway lights", actions: actions, edges: edges, returnAction: "lamp_off"
        ))
    }
}
