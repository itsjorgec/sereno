// AppModel+Import — the Import entry points (D-39: File › Import… ⌘⇧I, drop on the Flows list or the canvas, the
// empty state) and reading the chosen file into an `ImportModel` (ADR 0029 §1, ADR 0018: files only through the
// panels or a drop, read with security-scoped access).

import DeviceKit
import FlowEngine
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

    /// Reads `url` (security-scoped) and builds the import sheet's model; an unreadable or undecodable file shows a
    /// message, clears `pendingImport` and returns `nil`.
    func makeImportModel(for url: URL) async -> ImportModel? {
        do {
            let data = try Self.readImportFile(url)
            let plan = try await importPlan(data: data)
            return ImportModel(plan: plan, app: self)
        } catch {
            Self.logger.error("import read failed: \(String(describing: error), privacy: .public)")
            message = "Could not import “\(url.lastPathComponent)”: \(error)"
            pendingImport = nil
            return nil
        }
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
