// DataModel+Import — Import…: parse a CSV/JSON file into a preview, then commit it to a user table.

import FlowStore
import Foundation

extension DataModel {
    func prepareImport(data: Data, filename: String) throws {
        let text = String(bytes: data, encoding: .utf8) ?? ""
        let trimmed = text.drop { $0.isWhitespace || $0 == "\u{FEFF}" }
        let isJSON = filename.lowercased().hasSuffix(".json") || trimmed.first == "[" || trimmed.first == "{"
        importPreview = try isJSON ? ImportPreview.json(text) : ImportPreview.csv(text)
        importTableName = DataFormat.tableName(fromFilename: filename)
    }

    /// The import target already exists: rows are appended and no columns are added.
    var importAppends: Bool {
        summaries.contains { $0.name == importTableName }
    }

    func commitImport() async throws -> ImportResult? {
        guard let tables, let preview = importPreview else { return nil }
        let result = try await tables.importRows(into: importTableName, preview: preview)
        importPreview = nil
        await reloadOverview()
        if openTable == importTableName {
            await reloadPage()
        }
        return result
    }

    // MARK: - Query mode
}
