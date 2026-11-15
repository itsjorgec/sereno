// DataImportCapTests — Data › Import… refuses a file over 10 MB with the wording "Add table from CSV" uses
// (review 2026-11-15, finding 8).

import FlowStore
@testable import FlowUI
import Foundation
import Testing

@Suite("Data import cap")
@MainActor
struct DataImportCapTests {
    private func makeModel() throws -> DataModel {
        let database = try AppDatabase.inMemory()
        let defaults = try #require(UserDefaults(suiteName: "data-import-cap-\(UUID().uuidString)"))
        return DataModel(runtime: nil, tables: database.userTables, defaults: defaults)
    }

    @Test("a CSV one byte over the cap is refused, with the 'The file is … MB' message, and no preview is kept")
    func oversizeCSV() throws {
        let model = try makeModel()
        let cap = ImportPreview.maxFileBytes
        let data = Data("a\n".utf8) + Data(repeating: UInt8(ascii: "x"), count: cap - 1)
        #expect(data.count == cap + 1)
        do {
            try model.prepareImport(data: data, filename: "big.csv")
            Issue.record("expected a refusal")
        } catch let error as CSVFormat.ParseError {
            #expect(error == .tooLarge(bytes: cap + 1, limit: cap))
            #expect(error.description == "The file is 10 MB; the limit is 10 MB.")
        }
        #expect(model.importPreview == nil)
    }

    @Test("a small CSV still previews")
    func smallCSV() throws {
        let model = try makeModel()
        try model.prepareImport(data: Data("a,b\n1,2\n".utf8), filename: "ok.csv")
        #expect(model.importPreview?.sourceRows.count == 1)
    }
}
