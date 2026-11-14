// AppModel+Import — the Import entry points (D-39: File › Import… ⌘⇧I, drop on the Flows list or the canvas, the
// empty state; D-122: ⌘V on the Flows list with a whole document on the clipboard) and reading the chosen file or
// the pasted text into an `ImportModel` (ADR 0029 §1, ADR 0018: files only through the panels or a drop, read with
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

    /// Drops whatever import is pending (a chosen file or a pasted document), which dismisses the sheet.
    func clearPendingImport() {
        pendingImport = nil
        pendingPaste = nil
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

    /// Builds the import sheet's model for a pasted document (D-122); one that will not decode or needs a newer
    /// Sereno shows a message, clears `pendingPaste` and returns `nil`.
    func makeImportModel(pasted data: Data) async -> ImportModel? {
        do {
            return try await makeImportModel(data: data)
        } catch {
            Self.logger.error("paste import failed: \(String(describing: error), privacy: .public)")
            message = "Could not import the pasted Flow: \(error)"
            pendingPaste = nil
            return nil
        }
    }

    private func makeImportModel(data: Data) async throws -> ImportModel {
        let plan = try await importPlan(data: data)
        return ImportModel(plan: plan, app: self)
    }

    /// The plan for `data` against the hub's devices, the credential names and the stored Flows (the open Flow's
    /// pending edits are saved first so the diff compares against what the canvas shows).
    func importPlan(data: Data) async throws -> ImportPlan {
        await document?.flush()
        let devices = await runtime.deviceHub?.devices() ?? []
        let names = await (try? runtime.secretStore?.names()) ?? []
        let stored = await (try? runtime.flowRepository?.allFlows()) ?? []
        let bySlug = Dictionary(stored.map { ($0.slug, $0) }, uniquingKeysWith: { first, _ in first })
        return try ImportPlan.make(data: data, devices: devices, credentialNames: names) { bySlug[$0] }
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
