// CSVImportModel — "From CSV file…" in the Add table sheet (D-74): reads a file, decodes it and infers its columns
// off the main actor, keeps the types the user picks, lists the rows that would not convert, and creates the table
// with every row in one transaction through `DataModel` (PRD §9.3, DESIGN §10).

import FlowEngine
import FlowStore
import Foundation
import Observation

@MainActor
@Observable
final class CSVImportModel {
    nonisolated static let previewLimit = 20
    nonisolated static let problemLimit = 20

    enum Phase: Equatable {
        case idle
        case loading
        case loaded
        /// The file could not be read or decoded (ragged row, too large, …).
        case failed(String)
    }

    struct ReadError: Error, CustomStringConvertible {
        let description: String
    }

    /// What the off-main parse hands back.
    struct Parsed: Sendable {
        let table: CSVTable
        let columns: [InferredColumn]
        let conversion: CSVConversion
    }

    private(set) var phase: Phase = .idle
    private(set) var fileName: String?
    /// The inferred columns; the sheet edits names and types in place (call ``revalidate()`` after a type change).
    var columns: [InferredColumn] = []
    private(set) var rowCount = 0
    /// The first ``previewLimit`` rows as written in the file.
    private(set) var previewRows: [[String]] = []
    private(set) var problems: [CSVRowProblem] = []
    private(set) var problemCount = 0
    private(set) var isValidating = false

    @ObservationIgnored private var table: CSVTable?
    @ObservationIgnored private var loadTask: Task<Void, Never>?
    @ObservationIgnored private var validationTask: Task<Void, Never>?

    var isLoaded: Bool {
        phase == .loaded
    }

    var isLoading: Bool {
        phase == .loading
    }

    /// The table name the file suggests: `Humidity Log.csv` → `humidity_log`.
    var suggestedTableName: String? {
        fileName.map(DataFormat.tableName(fromFilename:))
    }

    /// `1,240 rows · 6 columns`.
    var summary: String {
        let rows = rowCount == 1 ? "1 row" : "\(DataFormat.count(rowCount)) rows"
        let count = columns.count == 1 ? "1 column" : "\(columns.count) columns"
        return "\(rows) · \(count)"
    }

    /// A column name the sheet must flag: invalid, reserved or repeated.
    func nameProblem(of column: InferredColumn) -> String? {
        if !SQLIdentifier.isValid(column.name) {
            return "“\(column.name)” is not a valid column name."
        }
        if UserTables.reservedColumnNames.contains(column.name) {
            return "“\(column.name)” is reserved."
        }
        if columns.count(where: { $0.name == column.name }) > 1 {
            return "“\(column.name)” is used twice."
        }
        return nil
    }

    /// Loaded, checked, every name valid and no cell that fails its type.
    var canCreate: Bool {
        isLoaded && !isValidating && problemCount == 0 && columns.allSatisfy { nameProblem(of: $0) == nil }
    }

    // MARK: - Load

    /// Reads `url` under its security scope (ADR 0018), then decodes and infers, all off the main actor.
    func load(url: URL) {
        start(fileName: url.lastPathComponent) { try Self.read(url) }
    }

    /// The same path from text already in memory (tests, previews).
    func load(text: String, fileName: String) {
        start(fileName: fileName) { text }
    }

    /// Waits for the current load or check to finish (tests).
    func settle() async {
        await loadTask?.value
        await validationTask?.value
    }

    func cancel() {
        loadTask?.cancel()
        loadTask = nil
        validationTask?.cancel()
        validationTask = nil
        isValidating = false
        if phase == .loading {
            reset()
        }
    }

    /// Back to an empty Add table sheet.
    func reset() {
        loadTask?.cancel()
        validationTask?.cancel()
        phase = .idle
        fileName = nil
        table = nil
        columns = []
        rowCount = 0
        previewRows = []
        problems = []
        problemCount = 0
        isValidating = false
    }

    private func start(fileName: String, read: @escaping @Sendable () throws -> String) {
        reset()
        self.fileName = fileName
        phase = .loading
        loadTask = Task { [weak self] in
            do {
                let parsed = try await Self.parse(read: read)
                guard !Task.isCancelled else { return }
                self?.apply(parsed)
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                self?.phase = .failed(String(describing: error))
            }
        }
    }

    private func apply(_ parsed: Parsed) {
        table = parsed.table
        columns = parsed.columns
        rowCount = parsed.table.rows.count
        previewRows = Array(parsed.table.rows.prefix(Self.previewLimit))
        problems = parsed.conversion.problems
        problemCount = parsed.conversion.problemCount
        phase = .loaded
    }

    @concurrent
    nonisolated static func parse(read: @Sendable () throws -> String) async throws -> Parsed {
        let text = try read()
        try Task.checkCancellation()
        let table = try CSVFormat.decode(text)
        let columns = CSVColumnInference.infer(header: table.header, rows: table.rows)
        try Task.checkCancellation()
        let conversion = CSVColumnInference.convert(table, columns: columns, problemLimit: problemLimit)
        return Parsed(table: table, columns: columns, conversion: conversion)
    }

    nonisolated static func read(_ url: URL) throws -> String {
        let scoped = url.startAccessingSecurityScopedResource()
        defer {
            if scoped {
                url.stopAccessingSecurityScopedResource()
            }
        }
        let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard size <= CSVFormat.maxDecodeBytes else {
            throw CSVFormat.ParseError.tooLarge(bytes: size, limit: CSVFormat.maxDecodeBytes)
        }
        let data = try Data(contentsOf: url)
        guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .windowsCP1252) else {
            throw ReadError(description: "The file is not text.")
        }
        return text
    }

    // MARK: - Types

    func setType(_ type: ColumnType, for id: InferredColumn.ID) {
        guard let index = columns.firstIndex(where: { $0.id == id }), columns[index].type != type else { return }
        columns[index].type = type
        revalidate()
    }

    /// Re-converts every row with the current types, off the main actor, and lists the cells that fail.
    func revalidate() {
        guard let table else { return }
        validationTask?.cancel()
        isValidating = true
        let columns = columns
        validationTask = Task { [weak self] in
            let conversion = await Self.convert(table, columns: columns)
            guard !Task.isCancelled, let self else { return }
            problems = conversion.problems
            problemCount = conversion.problemCount
            isValidating = false
        }
    }

    @concurrent
    nonisolated static func convert(_ table: CSVTable, columns: [InferredColumn]) async -> CSVConversion {
        CSVColumnInference.convert(table, columns: columns, problemLimit: problemLimit)
    }

    // MARK: - Create

    /// Creates `name` with the columns and inserts every row in one transaction; returns the row count.
    func create(named name: String, in model: DataModel) async throws -> Int {
        guard let table, canCreate else { throw ReadError(description: "The file is not ready.") }
        let columns = columns
        let conversion = await Self.convert(table, columns: columns)
        guard conversion.problemCount == 0 else {
            problems = conversion.problems
            problemCount = conversion.problemCount
            throw ReadError(description: "Some cells do not match their column type.")
        }
        return try await model.createTable(name, columns: columns.map(\.declared), rows: conversion.rows)
    }
}

extension DataModel {
    /// Add table from CSV (D-74): the table and every row in one transaction, then the new table opens.
    @discardableResult
    func createTable(_ name: String, columns: [DeclaredColumn], rows: [JSONValue]) async throws -> Int {
        guard let tables else { return 0 }
        let count = try await tables.createTable(name, columns: columns, rows: rows)
        await reloadOverview()
        await open(name)
        return count
    }
}
