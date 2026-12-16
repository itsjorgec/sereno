// EditorDocument — the one writer of the open Flow (ADR 0027 §2): snapshot undo with coalescing, the
// UndoManager bridge, validation after every edit, autosave (1 s debounce → FlowRepository.save →
// AppRuntime.apply), ⌘S, selection and the per-Flow viewport. The CanvasHost conformance is in
// EditorDocument+CanvasHost.swift, the clipboard in EditorDocument+Clipboard.swift.

import CoreGraphics
import DeviceKit
import FlowEngine
import FlowServices
import Foundation
import Observation
import os

/// Identifies a run of edits that coalesce into one undo entry (DESIGN §5: typing in one field within 500 ms,
/// one drag). The inspector (task 6.7) passes `.field(actionID, "url")` and friends to ``EditorDocument/update(_:_:)``.
public struct EditToken: Sendable, Hashable {
    public let rawValue: String
    /// How long after the previous edit with this token a new one still coalesces.
    public let window: TimeInterval

    public init(_ rawValue: String, window: TimeInterval = UndoStack<Flow>.typingWindow) {
        self.rawValue = rawValue
        self.window = window
    }

    /// Typing in one config field of one action.
    public static func field(_ action: ActionID, _ path: String) -> EditToken {
        EditToken("field:\(action.description):\(path)")
    }

    /// Typing an action's name (the slug follows).
    public static func name(_ action: ActionID) -> EditToken {
        EditToken("name:\(action.description)")
    }

    /// Typing an action's note.
    public static func notes(_ action: ActionID) -> EditToken {
        EditToken("notes:\(action.description)")
    }

    /// Typing the Flow's name in the toolbar.
    public static let flowName = EditToken("flow-name")
    /// One drag of one set of nodes: coalesces until the drag ends, whatever the pauses.
    public static func drag(_ slugs: Set<Slug>) -> EditToken {
        EditToken("drag:" + slugs.map(\.rawValue).sorted().joined(separator: ","), window: .infinity)
    }
}

/// Where autosave stands (the toolbar shows it next to the Flow name).
public enum SaveState: Sendable, Hashable {
    case saved
    case dirty
    case saving
    case failed(String)
}

/// A request to show the Add Action palette (DESIGN §5 "Add"; the full ⌘K palette is task 6.13).
public struct PaletteRequest: Sendable, Hashable {
    /// Where the new node goes; `nil` means "implicit" (D-10 cascade near the visible centre).
    public var anchor: CGPoint?
    /// Auto-connect the new node from this port (port drag dropped on empty canvas, ⌥-drag).
    public var source: CanvasPortRef?
    /// "Insert action…" on an edge: the new node is spliced into it.
    public var insertOn: Edge?

    public init(anchor: CGPoint? = nil, source: CanvasPortRef? = nil, insertOn: Edge? = nil) {
        self.anchor = anchor
        self.source = source
        self.insertOn = insertOn
    }
}

/// Commands the document cannot perform itself; `AppModel` handles them (runtime calls, navigation).
@MainActor
public protocol EditorCommandHandling: AnyObject {
    func runFlow(_ flowID: FlowID, from slug: Slug?)
    func testAction(_ flowID: FlowID, slug: Slug)
    func openDevice(_ flowID: FlowID, slug: Slug)
    func focusInspector()
    /// The other Flows in the library (a Flow's slug follows its name only while no other Flow references it and
    /// stays unique among them, D-128). Defaults to none.
    func otherFlows(than flowID: FlowID) -> [Flow]
    /// Whether a save of `snapshot` over `lastSaved` may go ahead (ADR 0038 §2 1(b): an enabled Flow that gained a
    /// sensitive write asks for Touch ID). Defaults to yes.
    func confirmSave(of snapshot: Flow, replacing lastSaved: Flow) async -> Bool
}

public extension EditorCommandHandling {
    func otherFlows(than _: FlowID) -> [Flow] {
        []
    }

    func confirmSave(of _: Flow, replacing _: Flow) async -> Bool {
        true
    }
}

/// The open Flow and everything that edits it (ADR 0027 §2).
@MainActor
@Observable
public final class EditorDocument {
    static let logger = Logger(subsystem: "sereno.ui", category: "editor")
    /// DESIGN/ADR 0027 §2: autosave debounces 1 s after the last edit.
    public static let defaultAutosaveDelay: Duration = .seconds(1)

    /// The Flow as drawn and edited; only this class writes it.
    public private(set) var flow: Flow
    /// The selected action slugs (always a subset of the Flow's slugs).
    public internal(set) var selection: Set<Slug> = []
    /// The selected edge (task 6.14e). One selection at a time: setting it clears `selection`, and any
    /// ``setSelection(_:)`` clears it; it clears when an edit removes the edge.
    public internal(set) var selectedEdge: Edge?
    /// `validator(flow)` after the latest edit (ADR 0022 §6); the banner and pills read it.
    public private(set) var issues: [FlowIssue] = []
    /// The canvas viewport, persisted per Flow under `ui.viewport.<flowID>`.
    public private(set) var viewport: CanvasViewport
    public private(set) var saveState: SaveState = .saved
    /// Set when the palette should show; the shell presents it and calls ``choosePaletteItem(_:)``.
    public var paletteRequest: PaletteRequest?
    /// The newest zoom request for the canvas (task 6.2) or the placeholder.
    public private(set) var zoomRequest: ZoomRequest?
    /// Bumped whenever the canvas options change; the canvas re-reads `canvasOptions` (task 7.6).
    public internal(set) var canvasOptionsVersion = 0
    /// The newest "select and centre" request from find; the canvas applies it once it can (task 7.6).
    public internal(set) var centerRequest: CenterRequest?
    /// Bumped by ↩ on the selection; the inspector (task 6.7) moves focus when it changes.
    public private(set) var inspectorFocusRequest = 0
    /// The canvas view's size in points, reported by whichever canvas is showing; implicit placement uses its
    /// centre.
    public var viewSize: CGSize = .zero
    /// The last canvas point under the pointer, for ⌘V from the keyboard (D-09 "pastes at the cursor").
    public var cursorCanvasPoint: CGPoint?
    var undoStack = UndoStack<Flow>()

    public var canUndo: Bool {
        undoStack.canUndo
    }

    public var canRedo: Bool {
        undoStack.canRedo
    }

    /// Validation for the issues list. Task 6.6 swaps it for `{ $0.validate(context: runtimeContext) }`.
    @ObservationIgnored public var validator: @MainActor (Flow) -> [FlowIssue] = { $0.validate() } {
        didSet { issues = validator(flow) }
    }

    /// Called with the stored Flow after every successful save (`AppModel` refreshes its list).
    @ObservationIgnored public var onSaved: (@MainActor (Flow) -> Void)?
    @ObservationIgnored public weak var commands: (any EditorCommandHandling)?
    /// The window's undo manager; registering makes the Edit menu's Undo/Redo and ⌘Z/⇧⌘Z drive this stack.
    @ObservationIgnored public weak var undoManager: UndoManager?
    @ObservationIgnored public var clipboard: any FlowClipboard
    /// The credential names, read when the document opens: the ⌘C copy keeps them as references through
    /// `SecretRedactor(referenceNames:)` (a webhook's `secret` names a credential).
    @ObservationIgnored public var credentialNames: Set<String> = []

    @ObservationIgnored let runtime: AppRuntime?
    /// The Webhook trigger's test listener for this Flow (ADR 0046, D-180): lives as long as the document, never
    /// saved; `AppModel` closes it when the Flow closes.
    @ObservationIgnored let webhookListen: WebhookListenModel
    @ObservationIgnored let defaults: UserDefaults
    @ObservationIgnored let now: @MainActor () -> Date
    @ObservationIgnored let autosaveDelay: Duration
    @ObservationIgnored private var autosaveTask: Task<Void, Never>?
    @ObservationIgnored private var saveChain: Task<Void, Never>?
    @ObservationIgnored private var nextZoomID = 0
    /// Saves that completed, for tests and diagnostics.
    public private(set) var saveCount = 0
    /// The Flow as last stored (opened, saved, or adopted from another path's save): the save gate compares against
    /// it (ADR 0038 §2 1(b)) and a refused save returns to it.
    @ObservationIgnored private(set) var lastSaved: Flow

    /// - Parameters:
    ///   - runtime: saves go to its `flowRepository` and are applied with `apply(flow:)`; `nil` never saves
    ///     (previews).
    ///   - autosaveDelay: the debounce after the last edit; `nil` turns autosave off (⌘S still saves).
    public init(
        flow: Flow,
        runtime: AppRuntime?,
        defaults: UserDefaults = .standard,
        clipboard: (any FlowClipboard)? = nil,
        autosaveDelay: Duration? = EditorDocument.defaultAutosaveDelay,
        now: @escaping @MainActor () -> Date = { Date() }
    ) {
        self.flow = flow
        lastSaved = flow
        self.runtime = runtime
        webhookListen = WebhookListenModel(service: runtime, now: now)
        self.defaults = defaults
        self.clipboard = clipboard ?? FlowClipboards.system()
        self.autosaveDelay = autosaveDelay ?? .zero
        autosaveEnabled = autosaveDelay != nil
        self.now = now
        viewport = Self.loadViewport(for: flow.id, from: defaults) ?? .identity
        issues = flow.validate()
    }

    @ObservationIgnored private let autosaveEnabled: Bool

    // MARK: - Editing

    /// Applies `body` to a copy of the Flow and commits it as one undoable edit; edits with the same `token`
    /// coalesce (DESIGN §5). A no-op edit records nothing.
    public func update(_ token: EditToken? = nil, _ body: (inout Flow) -> Void) {
        var next = flow
        body(&next)
        commit(next, token: token)
    }

    /// Commits `next` as one undoable edit (see ``update(_:_:)``).
    public func commit(_ next: Flow, token: EditToken? = nil) {
        guard next != flow else { return }
        let pushed = undoStack.record(
            flow,
            token: token?.rawValue,
            window: token?.window ?? UndoStack<Flow>.typingWindow,
            at: now()
        )
        if pushed {
            registerWithUndoManager { $0.performUndo() }
        }
        flow = next
        didChangeFlow()
    }

    /// Ends the current coalescing run (a drag ended, a field lost focus).
    public func endCoalescing() {
        undoStack.breakCoalescing()
    }

    /// The Flow's display name (toolbar inline edit, Flow settings); coalesces while typing. The slug follows the
    /// name in the same undo entry while it is still auto-derived and nothing references it (D-128).
    public func setFlowName(_ name: String) {
        let others = otherFlows
        update(.flowName) { $0 = FlowListing.renamed($0, to: name, among: others) }
    }

    /// The other Flows in the library, as the app model knows them (empty without one).
    var otherFlows: [Flow] {
        commands?.otherFlows(than: flow.id) ?? []
    }

    /// "Slug kept: referenced by <Flow>" for the Flow settings page; `nil` when the slug matches the name.
    public var slugNote: String? {
        FlowListing.slugNote(for: flow, among: otherFlows)
    }

    /// Replaces the Flow's tags.
    public func setTags(_ tags: [String]) {
        update { $0.tags = tags }
    }

    /// Capabilities the store rewrote from a legacy `custom(<UUID>)` while this document was open (ADR 0034 §7), by
    /// action: undo and redo apply them to the snapshots they bring back, so no step returns to the old slug.
    @ObservationIgnored private var capabilityRewrites: [ActionID: (from: String, to: String)] = [:]

    /// Takes the capabilities the store rewrote (the ADR 0034 §7 rewrite after a device's type became known) into
    /// the edited Flow, without an undo entry or a save: a step whose capability is still the legacy
    /// `custom(<UUID>)` the stored step replaced with the capability that characteristic became now names that
    /// capability. Every other edit, saved or not, stays as it is; nothing changes when the user already picked
    /// another capability.
    public func adoptRewrittenCapabilities(from stored: Flow) {
        guard stored.id == flow.id else { return }
        var found = false
        for action in stored.actions {
            guard let new = action.config["capability"]?.stringValue,
                  let old = flow.actions.first(where: { $0.id == action.id })?.config["capability"]?.stringValue,
                  Self.isLegacyRewrite(from: old, to: new)
            else { continue }
            capabilityRewrites[action.id] = (old, new)
            found = true
        }
        guard found else { return }
        flow = applyingCapabilityRewrites(to: flow)
        issues = validator(flow)
    }

    /// `new` is the capability the legacy `old` (`custom(<UUID>)`) became on some device type.
    static func isLegacyRewrite(from old: String, to new: String) -> Bool {
        guard old != new, case let .custom(id)? = Capability(string: old) else { return false }
        return Capability.legacyCustom[id.uppercased()]?.capability.stringValue == new
    }

    private func applyingCapabilityRewrites(to snapshot: Flow) -> Flow {
        guard !capabilityRewrites.isEmpty else { return snapshot }
        var result = snapshot
        for index in result.actions.indices {
            let action = result.actions[index]
            guard let rewrite = capabilityRewrites[action.id],
                  action.config["capability"]?.stringValue == rewrite.from else { continue }
            result.actions[index].config["capability"] = .string(rewrite.to)
        }
        return result
    }

    /// Adopts fields another path saved (the enabled toggle goes through `AppRuntime.setEnabled`): no undo entry,
    /// no autosave; the graph is left as edited.
    public func adoptSaved(_ saved: Flow) {
        guard saved.id == flow.id else { return }
        flow.slug = saved.slug
        flow.enabled = saved.enabled
        flow.version = saved.version
        flow.createdAt = saved.createdAt
        flow.updatedAt = saved.updatedAt
        lastSaved = saved
    }

    private func didChangeFlow() {
        let valid = Set(flow.usedSlugs)
        if !selection.isSubset(of: valid) {
            selection = selection.intersection(valid)
        }
        if let selectedEdge, !flow.edges.contains(selectedEdge) {
            self.selectedEdge = nil
        }
        issues = validator(flow)
        saveState = .dirty
        webhookListen.flowChanged(flow)
        scheduleAutosave()
    }

    // MARK: - Undo

    /// Undoes the newest edit — through the undo manager when one is attached, so both stacks stay in step.
    public func undo() {
        if let manager = undoManager, !manager.isUndoing, !manager.isRedoing, manager.canUndo {
            manager.undo()
        } else {
            performUndo()
        }
    }

    /// Redoes the newest undone edit (see ``undo()``).
    public func redo() {
        if let manager = undoManager, !manager.isUndoing, !manager.isRedoing, manager.canRedo {
            manager.redo()
        } else {
            performRedo()
        }
    }

    func performUndo() {
        guard let previous = undoStack.undo(current: flow) else { return }
        restore(previous)
        registerWithUndoManager { $0.performRedo() }
    }

    func performRedo() {
        guard let next = undoStack.redo(current: flow) else { return }
        restore(next)
        registerWithUndoManager { $0.performUndo() }
    }

    /// Restores a snapshot's graph and name while keeping the Flow-level toggle and the stored metadata current:
    /// undo never flips the enabled switch or rewinds the version.
    private func restore(_ snapshot: Flow) {
        var restored = applyingCapabilityRewrites(to: snapshot)
        restored.enabled = flow.enabled
        restored.version = flow.version
        restored.createdAt = flow.createdAt
        restored.updatedAt = flow.updatedAt
        flow = restored
        undoStack.breakCoalescing()
        didChangeFlow()
    }

    private func registerWithUndoManager(_ handler: @escaping @MainActor (EditorDocument) -> Void) {
        guard let manager = undoManager else { return }
        let wrap = !manager.groupsByEvent && manager.groupingLevel == 0
        if wrap {
            manager.beginUndoGrouping()
        }
        manager.registerUndo(withTarget: self, handler: handler)
        if wrap {
            manager.endUndoGrouping()
        }
    }

    /// Drops this document's registrations from the undo manager (the Flow closes).
    public func detachUndoManager() {
        undoManager?.removeAllActions(withTarget: self)
        undoManager = nil
    }

    /// Attaches the window's undo manager (`@Environment(\.undoManager)`), replacing any earlier one.
    public func attach(undoManager manager: UndoManager?) {
        guard manager !== undoManager else { return }
        undoManager?.removeAllActions(withTarget: self)
        undoManager = manager
    }

    // MARK: - Selection and viewport

    /// Whether Edit › Delete / ⌫ has something to remove (the selected edge or nodes).
    public var canDeleteSelection: Bool {
        CanvasSelectionRules.canDelete(selection: selection, selectedEdge: selectedEdge)
    }

    /// ⌫ (`reconnecting`, D-04) / ⇧⌫: deletes the selected edge when one is selected, else the selected nodes.
    /// One undo entry either way.
    public func deleteSelection(reconnecting: Bool) {
        switch CanvasSelectionRules.deletion(
            selection: selection, selectedEdge: selectedEdge, reconnecting: reconnecting
        ) {
        case let .edge(edge): deleteEdge(edge)
        case let .actions(slugs, reconnecting): deleteActions(slugs, reconnecting: reconnecting)
        case .nothing: break
        }
    }

    /// Selects every action (⌘A).
    public func selectAll() {
        setSelection(Set(flow.usedSlugs))
    }

    /// Records the viewport and persists it for this Flow.
    public func setViewport(_ viewport: CanvasViewport) {
        guard viewport != self.viewport else { return }
        self.viewport = viewport
        defaults.set(
            [Double(viewport.scale), Double(viewport.offset.x), Double(viewport.offset.y)],
            forKey: Self.viewportKey(for: flow.id)
        )
    }

    /// Asks the canvas to zoom (toolbar menu, ⌘0 / ⌘⇧0 / ⌘+ / ⌘−).
    public func requestZoom(_ command: ZoomCommand) {
        nextZoomID += 1
        zoomRequest = ZoomRequest(id: nextZoomID, command: command)
    }

    /// The canvas point at the centre of the visible canvas — where implicit placement starts (D-10).
    public var visibleCanvasCenter: CGPoint {
        viewport.canvasPoint(from: CGPoint(x: viewSize.width / 2, y: viewSize.height / 2))
    }

    static func viewportKey(for id: FlowID) -> String {
        "ui.viewport.\(id.description)"
    }

    static func loadViewport(for id: FlowID, from defaults: UserDefaults) -> CanvasViewport? {
        guard let values = defaults.array(forKey: viewportKey(for: id)) as? [Double], values.count == 3,
              values[0] > 0
        else { return nil }
        return CanvasViewport(scale: CGFloat(values[0]), offset: CGPoint(x: values[1], y: values[2]))
    }

    func bumpInspectorFocus() {
        inspectorFocusRequest += 1
    }

    // MARK: - Saving

    private func scheduleAutosave() {
        guard autosaveEnabled, runtime != nil else { return }
        autosaveTask?.cancel()
        let delay = autosaveDelay
        autosaveTask = Task { [weak self] in
            do {
                try await Task.sleep(for: delay)
            } catch {
                return
            }
            await self?.save()
        }
    }

    /// Saves now (⌘S; also the end of the autosave debounce): `FlowRepository.save` (version bump + snapshot),
    /// then `AppRuntime.apply(flow:)` so triggers follow the saved Flow (ADR 0027 §2). Saves run one at a time.
    public func save() async {
        autosaveTask?.cancel()
        autosaveTask = nil
        let previous = saveChain
        let task = Task { [weak self] in
            await previous?.value
            await self?.performSave()
        }
        saveChain = task
        await task.value
    }

    /// Saves if there are unsaved edits (closing the Flow, switching Flows).
    public func flush() async {
        guard saveState != .saved else { return }
        await save()
    }

    private func performSave() async {
        guard let runtime else { return }
        let snapshot = flow
        saveState = .saving
        if let commands, await !commands.confirmSave(of: snapshot, replacing: lastSaved) {
            revertToLastSaved()
            return
        }
        do {
            guard let repository = await runtime.flowRepository else { throw AppRuntimeError.notRunning }
            let saved = try await repository.save(snapshot, at: now())
            await runtime.apply(flow: saved)
            adoptSaved(saved)
            saveCount += 1
            saveState = Self.sameContent(flow, snapshot) ? .saved : .dirty
            onSaved?(flow)
        } catch {
            saveState = .failed(String(describing: error))
            Self.logger.error("save failed: \(String(describing: error), privacy: .public)")
        }
    }

    /// A refused save (ADR 0038 §2 1(b)): the Flow returns to its last saved version, and the dropped edits become
    /// one undo entry so ⌘Z brings them back for another attempt. Nothing is pending afterwards, so no autosave or
    /// flush retries until the next edit.
    private func revertToLastSaved() {
        var reverted = applyingCapabilityRewrites(to: lastSaved)
        reverted.enabled = flow.enabled
        reverted.version = flow.version
        reverted.createdAt = flow.createdAt
        reverted.updatedAt = flow.updatedAt
        undoStack.breakCoalescing()
        commit(reverted)
        undoStack.breakCoalescing()
        cancelAutosave()
        saveState = .saved
    }

    /// Equal apart from the metadata a save stamps.
    private static func sameContent(_ lhs: Flow, _ rhs: Flow) -> Bool {
        var left = lhs
        left.version = rhs.version
        left.createdAt = rhs.createdAt
        left.updatedAt = rhs.updatedAt
        left.enabled = rhs.enabled
        return left == rhs
    }

    /// Stops a pending autosave without saving (the Flow was deleted).
    public func cancelAutosave() {
        autosaveTask?.cancel()
        autosaveTask = nil
    }
}
