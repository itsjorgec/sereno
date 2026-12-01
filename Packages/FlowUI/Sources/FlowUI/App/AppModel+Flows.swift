// AppModel+Flows — new / duplicate / delete / rename / enable / export for the sidebar and toolbar (DESIGN §6
// "Sidebar Flow", §10). Creation saves through FlowRepository and AppRuntime.apply; deletion goes through
// AppRuntime.deleteFlow, which withdraws the Flow's open approval questions first (ADR 0040 §3).

import DeviceKit
import FlowEngine
import FlowFormat
import FlowServices
import FlowStore
import Foundation

public extension AppModel {
    /// The name a new Flow starts with (`mockups/04` `createNewFlow`).
    static let newFlowName = "Untitled Flow"

    /// ⌘N / "+": saves an empty Flow, opens it and starts its inline rename.
    @discardableResult
    func createFlow() async -> Flow? {
        // The selected home (ADR 0041 §3); the slug is unique among that home's Flows only.
        let home = homeForNewFlow
        var flow = Flow(
            slug: FlowListing.uniqueSlug(for: Self.newFlowName, among: flows.filter { $0.homeID == home }),
            name: Self.newFlowName
        )
        flow.homeID = home
        guard let saved = await persist(flow, doing: "create the Flow") else { return nil }
        replace(saved)
        runSummaries[saved.id] = .never
        selectedSection = .flows
        open(saved.id)
        renamingFlowID = saved.id
        return saved
    }

    /// "Duplicate": a copy named "<name> copy" with a `_copy` slug and fresh action ids. The copy starts
    /// **disabled** so its triggers do not double-fire (and a Webhook path does not collide) before it is edited.
    @discardableResult
    func duplicateFlow(_ id: FlowID) async -> Flow? {
        guard let source = flow(id) else { return nil }
        let base = Slug(rawValue: source.slug.rawValue + "_copy")
        // The copy stays in the source's home; its slug is unique there (ADR 0041 §3).
        var copy = Flow(
            slug: FlowListing.uniqueSlug(
                for: source.name,
                base: base,
                among: flows.filter { $0.homeID == source.homeID }
            ),
            name: source.name + " copy",
            description: source.description,
            enabled: false,
            tags: source.tags,
            actions: source.actions.map { action in
                var fresh = action
                fresh.id = ActionID()
                return fresh
            },
            edges: source.edges,
            returnAction: source.returnAction
        )
        copy.homeID = source.homeID
        guard let saved = await persist(copy, doing: "duplicate the Flow") else { return nil }
        replace(saved)
        runSummaries[saved.id] = .never
        open(saved.id)
        return saved
    }

    /// "Delete": removes the Flow (its versions and runs cascade) and unregisters its triggers, withdrawing its open
    /// approval questions first (`AppRuntime.deleteFlow`); opens the next Flow in the list.
    func deleteFlow(_ id: FlowID) async {
        let visible = visibleFlows
        if openFlowID == id, let document {
            document.cancelAutosave()
            document.detachUndoManager()
            open(nil)
        }
        do {
            // The runtime withdraws the Flow's open questions and ends its waiting runs `flow_deleted` first
            // (ADR 0040 §3), then deletes it and unregisters its triggers.
            try await runtime.deleteFlow(id: id)
        } catch {
            report(error, doing: "delete the Flow")
            return
        }
        flows.removeAll { $0.id == id }
        runSummaries[id] = nil
        if renamingFlowID == id {
            renamingFlowID = nil
        }
        if openFlowID == nil {
            let index = visible.firstIndex { $0.id == id } ?? 0
            let remaining = visible.filter { $0.id != id }
            open(remaining.isEmpty ? nil : remaining[min(index, remaining.count - 1)].id)
        }
    }

    /// Inline rename (sidebar double-click, "Rename", the toolbar name). The slug follows the name while it is
    /// still auto-derived and nothing references it (D-128): ``FlowListing/renamed(_:to:among:)``. The open Flow
    /// renames through its document (undoable, autosaved).
    func renameFlow(_ id: FlowID, to name: String) async {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        renamingFlowID = nil
        guard !trimmed.isEmpty, var flow = flow(id), flow.name != trimmed else { return }
        if id == openFlowID, let document {
            document.setFlowName(trimmed)
            document.endCoalescing()
            return
        }
        flow = FlowListing.renamed(flow, to: trimmed, among: flows.filter { $0.id != id && $0.homeID == flow.homeID })
        if let saved = await persist(flow, doing: "rename the Flow") {
            replace(saved)
        }
    }

    /// The other Flows of `flowID`'s home (the editor document asks, D-128): slugs are unique, and Send to Flow
    /// resolves, within a home (ADR 0041 §3).
    func otherFlows(than flowID: FlowID) -> [Flow] {
        let home = flow(flowID)?.homeID
        return currentFlows.filter { $0.id != flowID && $0.homeID == home }
    }

    /// One-time repair (D-128): a Flow whose slug is still `untitled_flow` (or `untitled_flow_N`) although it was
    /// renamed gets the slug its name derives to, unless a Send to Flow action targets the old one. Saves each
    /// repaired Flow and logs the count, never the names. Returns how many it changed.
    @discardableResult
    func repairUntitledSlugs() async -> Int {
        var count = 0
        // Slugs are unique per home (ADR 0041 §3), so each home is repaired on its own.
        let byHome = Dictionary(grouping: flows, by: \.homeID)
        let repaired = byHome.keys.sorted { ($0?.rawValue ?? "") < ($1?.rawValue ?? "") }
            .flatMap { FlowListing.repairedFlows(byHome[$0] ?? []) }
        for fixed in repaired {
            if fixed.id == openFlowID {
                await document?.flush()
            }
            guard var current = flows.first(where: { $0.id == fixed.id }) else { continue }
            current.slug = fixed.slug
            if let saved = await persist(current, doing: "repair the Flow's slug") {
                replace(saved)
                if saved.id == openFlowID {
                    document?.adoptSaved(saved)
                }
                count += 1
            }
        }
        if count > 0 {
            Self.logger.info("repaired \(count, privacy: .public) Flow slugs")
        }
        return count
    }

    /// The enabled switch and "Enable/Disable": `AppRuntime.setEnabled` saves and re-registers; pending edits of
    /// the open Flow are saved first so the toggle does not overwrite them. Turning on a Flow with a lock,
    /// security-system or garage-door write asks for Touch ID first (ADR 0038 §2 1(a)); a refusal leaves it off.
    /// Turning off a Flow whose runs wait at an Approval first shows the D-145 confirm (``pendingDisable``) unless
    /// `confirmedWaiting`; its red "Turn off" calls back here with it set.
    func setEnabled(_ enabled: Bool, for id: FlowID, confirmedWaiting: Bool = false) async {
        if !enabled, !confirmedWaiting {
            let waiting = await waitingRunCount(for: id)
            if waiting > 0 {
                let name = flow(id)?.name ?? "this Flow"
                pendingDisable = PendingWaitingRunsConfirm(flowID: id, flowName: name, waitingRuns: waiting)
                return
            }
        }
        if enabled {
            // A Flow the list does not hold yet is read from the store, so the check is never skipped.
            let known = flow(id)
            let current = if let known {
                known
            } else {
                try? await runtime.flowRepository?.flow(id: id)
            }
            if let current, !current.enabled, await !confirmEnabling(current) {
                return
            }
        }
        if id == openFlowID {
            await document?.flush()
        }
        do {
            let saved = try await runtime.setEnabled(flowID: id, enabled: enabled)
            replace(saved)
            if id == openFlowID {
                document?.adoptSaved(saved)
            }
        } catch {
            report(error, doing: enabled ? "enable the Flow" : "disable the Flow")
        }
    }

    /// "Export…" / Share: the Flow as `.flow.json` (PRD §10), device ids replaced by symbolic refs built from the
    /// hub's devices, and `SecretRedactor` run over it like every other export (ADR 0019). Throws
    /// `FlowFormatError.unmappedDevice` for a device the hub does not know.
    func exportDocument(for id: FlowID) async throws -> (data: Data, filename: String) {
        guard let flow = flow(id) else { throw AppRuntimeError.flowNotFound(id) }
        let devices = await runtime.deviceHub?.devices() ?? []
        let refs = Self.deviceRefs(for: devices)
        let names = await (try? runtime.secretStore?.names()) ?? []
        let document = try SecretRedactor(referenceNames: Set(names))
            .redact(FlowExporter.document(from: flow) { refs[$0] })
        return try (FlowFormat.encode(document), "\(flow.slug.rawValue).flow.json")
    }

    /// "Export…" (⌘⇧E) and Share: builds the document and hands it to the shell's save panel; a Flow that cannot
    /// be exported (an unknown device) shows a message instead.
    func requestExport(_ id: FlowID) async {
        if id == openFlowID {
            await document?.flush()
        }
        do {
            let (data, filename) = try await exportDocument(for: id)
            pendingExport = FlowExport(data: data, filename: filename)
        } catch {
            report(error, doing: "export the Flow")
        }
    }

    /// Symbolic refs by raw device id: the slug of the device name (unique), its type, capabilities and a hint.
    internal static func deviceRefs(for devices: [Device]) -> [String: (ref: Slug, device: FlowDocument.DeviceRef)] {
        var taken: Set<Slug> = []
        var result: [String: (ref: Slug, device: FlowDocument.DeviceRef)] = [:]
        for device in devices.sorted(by: { $0.id.rawValue < $1.id.rawValue }) {
            let ref = Slug.derive(from: device.name).uniqued(against: taken)
            taken.insert(ref)
            let hint = [device.room, device.name].compactMap(\.self).joined(separator: " · ")
            result[device.id.rawValue] = (ref, FlowDocument.DeviceRef(
                type: device.type.rawValue,
                capabilities: device.capabilities.map(\.stringValue),
                hint: hint
            ))
        }
        return result
    }

    /// Saves `flow` through the repository and applies it; `nil` (with a message) on failure.
    internal func persist(_ flow: Flow, doing what: String) async -> Flow? {
        do {
            guard let repository = await runtime.flowRepository else { throw AppRuntimeError.notRunning }
            let saved = try await repository.save(flow, at: now())
            await runtime.apply(flow: saved)
            return saved
        } catch {
            report(error, doing: what)
            return nil
        }
    }
}
