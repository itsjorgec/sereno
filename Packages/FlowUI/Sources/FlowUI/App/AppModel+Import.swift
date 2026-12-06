// AppModel+Import — the Import entry points (D-39: File › Import… ⌘⇧I, drop on the Flows list or the canvas, the
// empty state; D-122: ⌘V on the Flows list with a whole document on the clipboard; D-127: the same for a dashboard
// document on the Dashboards list page, and File › Import… reads either kind) and reading the chosen file or the
// pasted text into an `ImportModel` (ADR 0029 §1, ADR 0018: files only through the panels or a drop, read with
// security-scoped access; ADR 0036).

import DeviceKit
import FlowEngine
import FlowFormat
import FlowServices
import Foundation

public extension AppModel {
    /// File › Import… and the empty state: shows the open panel (`ImportSlot`'s `.fileImporter`).
    func requestImport() {
        showsImportPicker = true
    }

    /// A picked or dropped file: `ImportSlot` reads it and presents the sheet.
    func importFile(_ url: URL) {
        pendingImport = url
    }

    /// A drop on the Flows list or the canvas: imports the first `.json` URL; `false` when there is none.
    @discardableResult
    func importDropped(_ urls: [URL]) -> Bool {
        guard let url = urls.first(where: ImportPlan.accepts) else { return false }
        importFile(url)
        return true
    }

    /// ⌘V on the Flows list with no Flow open (D-122): a whole `sereno.flow` document on the clipboard goes to the
    /// import sheet (`pendingPaste`), where it is validated, mapped and saved as a new Flow like a dropped file. A
    /// canvas fragment (`{ format, format_version, actions, edges }` without a `flow` header), another format or
    /// non-JSON text does nothing, as pasting non-JSON on the canvas does (D-09). Returns whether a sheet will open.
    /// A document that is a Flow but will not decode still opens the path, so its problem is reported by the sheet's
    /// message rather than by silence.
    @discardableResult
    func pasteFlow() -> Bool {
        guard let text = (clipboard ?? FlowClipboards.system()).string else { return false }
        let data = Data(text.utf8)
        guard ImportPlan.isFlowDocument(data) else { return false }
        pendingPaste = data
        return true
    }

    /// ⌘V on the Dashboards list page (D-127, D-122's rules): a whole `sereno.dashboard` document on the clipboard
    /// goes to the import sheet (`pendingPaste`); anything else does nothing. A dashboard document that will not
    /// decode still opens the path, so the sheet's toast reports it. Returns whether a sheet will open.
    @discardableResult
    func pasteDashboard() -> Bool {
        guard let text = (clipboard ?? FlowClipboards.system()).string else { return false }
        let data = Data(text.utf8)
        guard ImportPlan.isDashboardDocument(data) else { return false }
        pendingPaste = data
        return true
    }

    /// Drops whatever import is pending (a chosen file or a pasted document), which dismisses the sheet.
    func clearPendingImport() {
        pendingImport = nil
        pendingPaste = nil
        pendingDuplicate = nil
        importFromDocs = false
    }

    /// Reads `url` (security-scoped) and builds the import sheet's model; an unreadable or undecodable file shows a
    /// message, clears `pendingImport` and returns `nil`.
    func makeImportModel(for url: URL) async -> ImportModel? {
        do {
            let data = try Self.readImportFile(url)
            return try await makeImportModel(data: data)
        } catch {
            Self.logger.error("import read failed: \(String(describing: error), privacy: .public)")
            message = "Could not import “\(url.lastPathComponent)”: \(error)"
            pendingImport = nil
            return nil
        }
    }

    /// Builds the import sheet's model for a pasted document (D-122, D-127); one that will not decode or needs a
    /// newer Sereno shows a message ("the pasted Flow" or "the pasted dashboard"), clears `pendingPaste` and returns
    /// `nil`.
    func makeImportModel(pasted data: Data) async -> ImportModel? {
        do {
            return try await makeImportModel(data: data)
        } catch {
            Self.logger.error("paste import failed: \(String(describing: error), privacy: .public)")
            let kind = ImportPlan.isDashboardDocument(data) ? "dashboard" : "Flow"
            message = "Could not import the pasted \(kind): \(error)"
            pendingPaste = nil
            return nil
        }
    }

    /// "Duplicate to home…" step 2 (D-159): the import sheet's model for copying `request.flowID` into
    /// `request.home`; a Flow that cannot be read shows a message, clears the request and returns `nil`.
    func makeDuplicateModel(for request: DuplicateRequest) async -> ImportModel? {
        if request.flowID == openFlowID {
            await document?.flush()
        }
        do {
            guard let source = flow(request.flowID) else { throw AppRuntimeError.flowNotFound(request.flowID) }
            let devices = await runtime.deviceHub?.devices() ?? []
            let library = await (try? runtime.flowRepository?.allFlows()) ?? flows
            let names = await (try? runtime.secretStore?.names()) ?? []
            let plan = try FlowImportPlan.duplicate(
                source, to: HomeRef(id: request.home, name: homeName(request.home) ?? "the other home"),
                hubDevices: devices, library: library, credentialNames: names
            )
            return ImportModel(plan: .flow(plan), app: self)
        } catch {
            Self.logger.error("duplicate to home failed: \(String(describing: error), privacy: .public)")
            message = "Could not duplicate the Flow: \(error)"
            pendingDuplicate = nil
            return nil
        }
    }

    private func makeImportModel(data: Data) async throws -> ImportModel {
        let plan = try await importPlan(data: data)
        return ImportModel(plan: plan, app: self)
    }

    /// The plan for `data` against the hub's devices, the credential names and the stored Flows (the open Flow's
    /// pending edits are saved first so the diff compares against what the canvas shows); a dashboard document
    /// against the stored dashboards and user tables instead (D-127).
    func importPlan(data: Data) async throws -> ImportPlan {
        if ImportPlan.format(of: data) == DashboardExportDocument.formatIdentifier {
            return try await ImportPlan.make(
                data: data, devices: [], credentialNames: [], dashboards: dashboardImportContext(for: data)
            ) { _ in nil }
        }
        await document?.flush()
        // A pasted or imported Flow goes to the selected home (ADR 0041 §4): its devices are mapped among that home's
        // devices and its slug is checked against that home's Flows.
        let home = homeForNewFlow
        let devices = await (runtime.deviceHub?.devices() ?? []).filter {
            HomeScope.contains($0.home?.id, scope: home)
        }
        let names = await (try? runtime.secretStore?.names()) ?? []
        let stored = await ((try? runtime.flowRepository?.allFlows()) ?? []).filter { $0.homeID == home }
        let bySlug = Dictionary(stored.map { ($0.slug, $0) }, uniquingKeysWith: { first, _ in first })
        // The live catalog, so the plan's Run Command findings match the scripts folder now (ADR 0042 §10).
        let commands = await commandsService.commandCatalog()
        return try ImportPlan.make(
            data: data, devices: devices, credentialNames: names, commands: commands
        ) { bySlug[$0] }
    }

    /// The stored dashboards' slugs, the one with the document's slug (its pending edits saved first, so the
    /// conflict compares against what the page shows) and the user tables' names.
    private func dashboardImportContext(for data: Data) async throws -> DashboardImportContext {
        let list = dashboardListModel()
        await dashboards?.flush()
        let slugs = try await list.store.list().map(\.slug)
        let existing: Dashboard? = if let slug = ImportPlan.dashboardSlug(in: data), slugs.contains(slug) {
            try await list.store.load(slug: slug)
        } else {
            nil
        }
        let tables = await (try? runtime.userTables?.listTables()) ?? []
        return DashboardImportContext(slugs: slugs, existing: existing, userTables: Set(tables.map(\.name)))
    }

    /// The file's bytes, read inside its security scope; refuses files over ``ImportPlan/maxFileBytes`` before
    /// reading them.
    internal static func readImportFile(_ url: URL) throws -> Data {
        let scoped = url.startAccessingSecurityScopedResource()
        defer {
            if scoped {
                url.stopAccessingSecurityScopedResource()
            }
        }
        if let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > ImportPlan.maxFileBytes {
            throw ImportFileError.tooLarge
        }
        return try Data(contentsOf: url)
    }
}
