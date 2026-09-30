// FlowExportFile — a `.flow.json` for the save panel (`.fileExporter`, "Export…" ⌘⇧E and Share; PRD §10).

import SwiftUI
import UniformTypeIdentifiers

struct FlowExportFile: FileDocument {
    static var readableContentTypes: [UTType] {
        [.json]
    }

    var data: Data

    init(data: Data) {
        self.data = data
    }

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        self.data = data
    }

    func fileWrapper(configuration _: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}
