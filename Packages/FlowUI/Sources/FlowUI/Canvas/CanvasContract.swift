// CanvasContract — the seam between the editor document and the canvas component (ADR 0027 §2, §4).
//
// UIKit-free on purpose: the document side (`EditorDocument`, task 6.1) and the canvas side
// (`CanvasController`, task 6.2) are built in parallel against these types, and `swift test` on macOS
// exercises both sides' logic without a Catalyst build.

import CoreGraphics
import FlowEngine
import Foundation

/// One output port of one node — where a connection drag starts (DESIGN §5 "Connect").
public struct CanvasPortRef: Sendable, Hashable {
    public var slug: Slug
    public var port: FlowEngine.Port

    public init(slug: Slug, port: FlowEngine.Port) {
        self.slug = slug
        self.port = port
    }
}

/// Canvas-level toggles from the canvas context menu (DESIGN §6, D-07) and the level-of-detail rule (ADR 0015).
public struct CanvasOptions: Sendable, Hashable {
    /// "Show grid" (DESIGN §6).
    public var showGrid = true
    /// "Snap to grid", 8 pt, bypassed while ⌥ is held (DESIGN §5, D-07).
    public var snapToGrid = true
    /// "Show minimap" (DESIGN §5; hidden anyway when the canvas is narrower than 600 pt).
    public var showMinimap = true
    /// Below this zoom, nodes draw no text and no port labels (ADR 0015 binding follow-up, "~35%").
    public var levelOfDetailZoom: CGFloat = 0.35

    public init() {}
}

/// How a selected Run maps onto the canvas (DESIGN §9, D-23). Built by `RunPathHighlighter` (task 6.8) from a
/// `Run` and its `ActionExecution`s; consumed by the canvas. Nodes absent from `nodes` dim to 35%; edges
/// absent from `edges` keep their default style.
public struct CanvasRunOverlay: Sendable, Hashable {
    /// One node's execution as the badge and footer show it (DESIGN §9: status in the badge, duration in a
    /// small label, error message in the footer).
    public struct NodeRun: Sendable, Hashable {
        public var status: ExecutionStatus
        public var durationMilliseconds: Double?
        public var error: RunError?
        /// An Approval step's footer words (D-142 "Run view"): "Waiting for This Mac · 8 min left" in `accent`
        /// while it waits, "Approved by Ana · 3:42 PM" once decided; `nil` for every other step.
        public var note: String?

        public init(
            status: ExecutionStatus, durationMilliseconds: Double? = nil, error: RunError? = nil, note: String? = nil
        ) {
            self.status = status
            self.durationMilliseconds = durationMilliseconds
            self.error = error
            self.note = note
        }
    }

    /// Edge styles of D-23: on the executed path `accent`; into a failed node `danger`; into an aborted step
    /// dashed `warning`; the live run's active edge animated (6/6 dash at 20 pt/s, DESIGN §4).
    public enum EdgeState: Sendable, Hashable {
        case onPath
        case error
        case aborted
        case live
    }

    public var runID: RunID
    public var nodes: [Slug: NodeRun]
    public var edges: [Edge: EdgeState]
    /// The run is still going: running nodes pulse, the active edge animates (DESIGN §3, §9).
    public var isLive: Bool

    public init(runID: RunID, nodes: [Slug: NodeRun], edges: [Edge: EdgeState], isLive: Bool) {
        self.runID = runID
        self.nodes = nodes
        self.edges = edges
        self.isLive = isLive
    }
}

/// What the canvas asks of the document that owns the Flow (ADR 0027 §2). Every graph edit goes through the
/// host so undo, autosave and validation live in one place; the canvas never edits a `Flow` itself and never
/// persists anything. All calls are on the main actor.
@MainActor
public protocol CanvasHost: AnyObject {
    /// The Flow as the canvas should draw it (positions included).
    var flow: Flow { get }
    /// The selected action slugs.
    var selection: Set<Slug> { get }

    // MARK: Selection and viewport

    func setSelection(_ selection: Set<Slug>)
    /// The viewport moved or zoomed; the host persists it per Flow and updates the toolbar's zoom percentage.
    func viewportChanged(_ viewport: CanvasViewport)

    // MARK: Graph edits (each undoable; DESIGN §5)

    /// Moves nodes. `coalescing: true` during a drag (one undo entry for the whole drag), `false` on the final
    /// position, nudge and auto-layout.
    func moveActions(_ positions: [Slug: Point], coalescing: Bool)
    /// A port drag ended on a node body or input port; the host applies `Flow.canConnect` (duplicates ignored).
    func connect(_ edge: Edge)
    func deleteEdge(_ edge: Edge)
    /// Input-port menu "Disconnect all inputs" (D-07).
    func disconnectAllInputs(of slug: Slug)
    /// A node dragged onto an edge: `A → B → C` from `A → C` (DESIGN §5 "Insert between").
    func splice(_ slug: Slug, into edge: Edge)
    /// ⌫ (`reconnecting: true`, D-04) or ⇧⌫ (`false`).
    func deleteActions(_ slugs: Set<Slug>, reconnecting: Bool)
    /// ⌘D: copies offset 24 pt with fresh slugs (DESIGN §5).
    func duplicateActions(_ slugs: Set<Slug>)
    /// ⌘E and the node menu (DESIGN §6).
    func setEnabled(_ enabled: Bool, for slugs: Set<Slug>)
    /// "Set as Flow return" (D-06); `nil` clears.
    func setReturnAction(_ slug: Slug?)
    /// Inline rename (double-click, ⌘L); the slug follows until edited by hand (DESIGN §5, §8).
    func rename(_ slug: Slug, to name: String)
    /// "Add note" (DESIGN §6) and the footer note editor.
    func setNotes(_ slug: Slug, to notes: String)

    // MARK: Adding nodes

    /// The Add Action palette anchored at a canvas point: double-click on empty canvas, a port drag dropped on
    /// empty canvas or ⌥-drag from a port (`connectingFrom` set, the new node is auto-connected), the canvas
    /// menu "Add action…" (DESIGN §5).
    func presentPalette(at canvasPoint: CGPoint, connectingFrom source: CanvasPortRef?)
    /// Edge menu "Insert action…": the chosen type is spliced into `edge` (DESIGN §6).
    func presentInsertPalette(on edge: Edge)
    /// A type dropped from the action tray at a canvas point (DESIGN §5 "Add"; D-10 cascades when implicit).
    func addAction(_ type: ActionType, at canvasPoint: CGPoint, connectingFrom source: CanvasPortRef?)

    // MARK: Commands routed through the canvas (DESIGN §6, §7)

    /// ↩ on the selection: focus moves into the inspector (DESIGN §8).
    func focusInspector()
    /// "Run from here" / ⌘R with `slug`, the toolbar Run with `nil`.
    func runFlow(from slug: Slug?)
    /// "Test this action" / ⌘⇧R (D-20).
    func testAction(_ slug: Slug)
    /// "Open device" on device-type nodes (DESIGN §6).
    func openDevice(for slug: Slug)
    /// ⌘C / ⌘X as export-format JSON (D-09).
    func copySelection(cut: Bool)
    /// ⌘V at the cursor's canvas point (D-09).
    func paste(at canvasPoint: CGPoint)

    // MARK: Options, layout, badges, edges (task 6.13; every member has a default below)

    /// The canvas options as last persisted (`ui.canvas.options`), so a new canvas starts from them; `nil` keeps the
    /// caller's.
    var storedCanvasOptions: CanvasOptions? { get }
    /// A canvas menu toggle changed the options; the host persists them.
    func optionsChanged(_ options: CanvasOptions)
    /// "Auto-layout" ⇧⌥L (DESIGN §5): the given slugs, or `nil` for the selection (two or more nodes) else the
    /// whole Flow. One undo entry.
    func autoLayout(_ slugs: Set<Slug>?)
    /// Each node's status in the Flow's last run, for badges when no run is selected (PRD §11.2).
    var lastRunStatus: [Slug: ExecutionStatus] { get }
    /// The selected edge, if any (⌫ deletes it).
    var selectedEdge: Edge? { get }
    func setSelectedEdge(_ edge: Edge?)
}

/// Defaults so hosts written against the first contract keep compiling.
public extension CanvasHost {
    var storedCanvasOptions: CanvasOptions? {
        nil
    }

    func optionsChanged(_: CanvasOptions) {}
    func autoLayout(_: Set<Slug>?) {}
    var lastRunStatus: [Slug: ExecutionStatus] {
        [:]
    }

    var selectedEdge: Edge? {
        nil
    }

    func setSelectedEdge(_: Edge?) {}
}
