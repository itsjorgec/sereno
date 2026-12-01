// DashboardDocument — the open dashboard's editor (ADR 0031 §5, modelled on `EditorDocument`, ADR 0027 §2): it owns
// one `Dashboard` value and is its only writer. Every mutation goes through `commit`, which records a snapshot on
// `UndoStack<Dashboard>` (one entry per add, drop, resize, delete or keyboard step; typing coalesced by token) and
// schedules the 1 s autosave through the injected `save` closure. Grid math is `GridLayout` (FlowEngine); the grid
// view (task 8.6), the panels (8.7) and the panel editor (8.8) call the mutations here, never edit the value.

import FlowEngine
import Foundation
import Observation
import os

public extension EditToken {
    /// Typing into one field of one panel (title, SQL, options) coalesces into one undo entry.
    static func panel(_ id: Panel.ID, _ field: String) -> EditToken {
        EditToken("panel:\(id.uuidString):\(field)")
    }
}

@MainActor
@Observable
public final class DashboardDocument {
    static let logger = Logger(subsystem: "sereno.ui", category: "dashboard")
    public static let defaultAutosaveDelay: Duration = .seconds(1)
    /// The title a new panel gets from "Add panel…" (D-65).
    public static let untitledPanel = "Untitled panel"

    public private(set) var dashboard: Dashboard
    /// The selected panel (keyboard move and resize, ↩ edit, ⌫ delete; D-64).
    public var selectedPanelID: Panel.ID?
    public private(set) var saveState: SaveState = .saved
    public private(set) var saveCount = 0
    var undoStack = UndoStack<Dashboard>()

    public var canUndo: Bool {
        undoStack.canUndo
    }

    public var canRedo: Bool {
        undoStack.canRedo
    }

    public var columns: Int {
        dashboard.grid.columns
    }

    public var selectedPanel: Panel? {
        selectedPanelID.flatMap(dashboard.panel)
    }

    @ObservationIgnored public weak var undoManager: UndoManager?
    /// Called with the panels after every commit, undo and redo whose panels differ from before; the section model
    /// hands them to its `PanelRunner` (new panels run, SQL edits re-run, option edits reshape; ADR 0031 §6).
    @ObservationIgnored public var onPanelsChange: (@MainActor ([Panel]) -> Void)?
    @ObservationIgnored let persist: (@Sendable (Dashboard) async throws -> Void)?
    @ObservationIgnored let now: @MainActor () -> Date
    @ObservationIgnored let autosaveDelay: Duration
    @ObservationIgnored private let autosaveEnabled: Bool
    @ObservationIgnored private var autosaveTask: Task<Void, Never>?
    @ObservationIgnored private var saveChain: Task<Void, Never>?

    /// `save` persists a snapshot (the section wires the store's `save`); `nil` never saves. `autosaveDelay`
    /// `nil` turns autosave off (⌘S-style `save()` still works).
    public init(
        dashboard: Dashboard,
        save: (@Sendable (Dashboard) async throws -> Void)?,
        autosaveDelay: Duration? = DashboardDocument.defaultAutosaveDelay,
        now: @escaping @MainActor () -> Date = { Date() }
    ) {
        self.dashboard = dashboard
        persist = save
        self.autosaveDelay = autosaveDelay ?? .zero
        autosaveEnabled = autosaveDelay != nil
        self.now = now
    }

    // MARK: Commit

    /// Applies `body` to a copy and commits it (one undo entry unless `token` coalesces).
    public func update(_ token: EditToken? = nil, _ body: (inout Dashboard) -> Void) {
        var next = dashboard
        body(&next)
        commit(next, token: token)
    }

    public func commit(_ next: Dashboard, token: EditToken? = nil) {
        guard next != dashboard else { return }
        let pushed = undoStack.record(
            dashboard,
            token: token?.rawValue,
            window: token?.window ?? UndoStack<Dashboard>.typingWindow,
            at: now()
        )
        if pushed {
            registerWithUndoManager { $0.performUndo() }
        }
        let previous = dashboard.panels
        dashboard = next
        didChange(from: previous)
    }

    public func endCoalescing() {
        undoStack.breakCoalescing()
    }

    private func didChange(from previousPanels: [Panel]) {
        if let selectedPanelID, dashboard.panel(selectedPanelID) == nil {
            self.selectedPanelID = nil
        }
        saveState = .dirty
        scheduleAutosave()
        if dashboard.panels != previousPanels {
            onPanelsChange?(dashboard.panels)
        }
    }

    // MARK: Panels

    /// A new panel at the first free 6×4 spot (D-64): "Untitled panel", stat, no SQL yet.
    public func makeNewPanel() -> Panel {
        Panel(
            title: Self.untitledPanel,
            frame: GridLayout.defaultFrame(existing: dashboard.panels, columns: columns),
            visualization: .stat,
            sql: ""
        )
    }

    /// Adds `panel` at its frame (panels it covers move out of the way) and selects it. A known id is ignored.
    public func addPanel(_ panel: Panel) {
        guard dashboard.panel(panel.id) == nil else { return }
        let columns = columns
        update { dashboard in
            dashboard.panels = GridLayout.place(
                panel.id, at: panel.frame, in: dashboard.panels + [panel], columns: columns
            )
        }
        selectedPanelID = panel.id
    }

    /// Adds `makeNewPanel()` and returns its id.
    @discardableResult
    public func addNewPanel() -> Panel.ID {
        let panel = makeNewPanel()
        addPanel(panel)
        return panel.id
    }

    /// Adds a group laid out among itself (the humidity panels, D-63) below the existing panels, as one undo
    /// entry. Panels whose id is already present are skipped.
    public func addPanels(_ group: [Panel]) {
        let known = Set(dashboard.panels.map(\.id))
        let fresh = group.filter { !known.contains($0.id) }
        guard !fresh.isEmpty else { return }
        let columns = columns
        update { dashboard in
            dashboard.panels = GridLayout.appending(fresh, to: dashboard.panels, columns: columns)
        }
    }

    /// Replaces the panel with `panel.id` (the editor's Save, D-66). A changed frame is placed through
    /// `GridLayout.place`. Typing passes a `.panel(id, field)` token to coalesce.
    public func updatePanel(_ panel: Panel, token: EditToken? = nil) {
        guard let index = dashboard.panels.firstIndex(where: { $0.id == panel.id }) else { return }
        let frameChanged = dashboard.panels[index].frame != panel.frame
        let columns = columns
        update(token) { dashboard in
            dashboard.panels[index] = panel
            if frameChanged {
                dashboard.panels = GridLayout.place(panel.id, at: panel.frame, in: dashboard.panels, columns: columns)
            }
        }
    }

    /// The panel menu's Duplicate (D-65): a copy of `id` with a new id and the title "<title> copy", the same size
    /// at the first free spot (`GridLayout.defaultFrame`), selected; one undo entry. Returns the copy's id.
    @discardableResult
    public func duplicatePanel(_ id: Panel.ID) -> Panel.ID? {
        guard let original = dashboard.panel(id) else { return nil }
        var copy = original
        copy.id = UUID()
        let title = original.title.trimmingCharacters(in: .whitespacesAndNewlines)
        copy.title = "\(title.isEmpty ? Self.untitledPanel : title) copy"
        copy.frame = GridLayout.defaultFrame(
            existing: dashboard.panels, columns: columns, width: original.frame.width, height: original.frame.height
        )
        addPanel(copy)
        return copy.id
    }

    /// Removes the panel and floats the rest up (D-64 ⌫ after the confirm sheet).
    public func deletePanel(_ id: Panel.ID) {
        guard dashboard.panel(id) != nil else { return }
        update { dashboard in
            dashboard.panels = GridLayout.floatUp(dashboard.panels.filter { $0.id != id })
        }
    }

    /// A drop at `frame` (D-64 drag): one undo entry.
    public func movePanel(_ id: Panel.ID, to frame: GridFrame) {
        let columns = columns
        update { dashboard in
            dashboard.panels = GridLayout.place(id, at: frame, in: dashboard.panels, columns: columns)
        }
    }

    /// A resize to `width` × `height` cells (D-64 handle): one undo entry.
    public func resizePanel(_ id: Panel.ID, width: Int, height: Int) {
        let columns = columns
        update { dashboard in
            dashboard.panels = GridLayout.resize(
                id,
                width: width,
                height: height,
                in: dashboard.panels,
                columns: columns
            )
        }
    }

    /// Arrows: moves the selected panel one cell (D-64). One undo entry per press.
    public func nudge(dx: Int, dy: Int) {
        guard let id = selectedPanelID else { return }
        let columns = columns
        update { dashboard in
            dashboard.panels = GridLayout.move(id, dx: dx, dy: dy, in: dashboard.panels, columns: columns)
        }
    }

    /// ⇧-arrows: resizes the selected panel one cell (D-64). One undo entry per press.
    public func grow(dw: Int, dh: Int) {
        guard let id = selectedPanelID else { return }
        let columns = columns
        update { dashboard in
            dashboard.panels = GridLayout.resize(id, dw: dw, dh: dh, in: dashboard.panels, columns: columns)
        }
    }

    // MARK: Time range

    /// The toolbar picker (D-119): stores `range` (the `time_range` JSON) and saves at once. It is state, not a
    /// layout edit: no undo entry.
    public func setTimeRange(_ range: JSONValue?) {
        guard range != dashboard.timeRange else { return }
        dashboard.timeRange = range
        saveState = .dirty
        autosaveTask?.cancel()
        autosaveTask = Task { [weak self] in await self?.save() }
    }

    /// The Home setting (D-160): binds the dashboard to `home` (`nil` = All homes) and saves at once. Like the
    /// range it is state, not a layout edit: no undo entry, and undo keeps it.
    public func setHome(_ home: HomeID?) {
        guard home != dashboard.homeID else { return }
        dashboard.homeID = home
        saveState = .dirty
        autosaveTask?.cancel()
        autosaveTask = Task { [weak self] in await self?.save() }
    }

    // MARK: Undo

    public func undo() {
        if let manager = undoManager, !manager.isUndoing, !manager.isRedoing, manager.canUndo {
            manager.undo()
        } else {
            performUndo()
        }
    }

    public func redo() {
        if let manager = undoManager, !manager.isUndoing, !manager.isRedoing, manager.canRedo {
            manager.redo()
        } else {
            performRedo()
        }
    }

    func performUndo() {
        guard let previous = undoStack.undo(current: dashboard) else { return }
        restore(previous)
        registerWithUndoManager { $0.performRedo() }
    }

    func performRedo() {
        guard let next = undoStack.redo(current: dashboard) else { return }
        restore(next)
        registerWithUndoManager { $0.performUndo() }
    }

    /// Undo and redo restore panels and layout, never the time range: the picker is state, not an edit (D-119).
    private func restore(_ snapshot: Dashboard) {
        let previous = dashboard.panels
        var snapshot = snapshot
        snapshot.timeRange = dashboard.timeRange
        snapshot.homeID = dashboard.homeID
        dashboard = snapshot
        undoStack.breakCoalescing()
        didChange(from: previous)
    }

    private func registerWithUndoManager(_ handler: @escaping @MainActor (DashboardDocument) -> Void) {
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

    public func attach(undoManager manager: UndoManager?) {
        guard manager !== undoManager else { return }
        undoManager?.removeAllActions(withTarget: self)
        undoManager = manager
    }

    public func detachUndoManager() {
        undoManager?.removeAllActions(withTarget: self)
        undoManager = nil
    }

    // MARK: Save

    private func scheduleAutosave() {
        guard autosaveEnabled, persist != nil else { return }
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

    /// Saves now (cancels a pending autosave); saves run one after another.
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

    /// Saves when there are unsaved edits (the section disappearing).
    public func flush() async {
        guard saveState != .saved else { return }
        await save()
    }

    public func cancelAutosave() {
        autosaveTask?.cancel()
        autosaveTask = nil
    }

    private func performSave() async {
        guard let persist else { return }
        let snapshot = dashboard
        saveState = .saving
        do {
            try await persist(snapshot)
            saveCount += 1
            saveState = dashboard == snapshot ? .saved : .dirty
        } catch {
            saveState = .failed(String(describing: error))
            Self.logger.error("dashboard save failed: \(String(describing: error), privacy: .public)")
        }
    }
}
