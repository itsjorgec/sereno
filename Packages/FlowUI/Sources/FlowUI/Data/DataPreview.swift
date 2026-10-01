// DataPreview — #Preview fixtures for the Data tab: an in-memory database seeded with two tables.

import FlowEngine
import FlowStore
import Foundation
import SwiftUI

@MainActor
enum DataPreview {
    /// The autocomplete schema for the two seeded tables.
    static let schema: [SQLSchemaTable] = [
        SQLSchemaTable(name: "readings", rowCount: 48, columns: [
            GridColumn(name: "id", type: .number), GridColumn(name: "data", type: .json),
            GridColumn(name: "created_at", type: .datetime), GridColumn(name: "updated_at", type: .datetime),
            GridColumn(name: "room", type: .text, isGenerated: true),
            GridColumn(name: "temperature_c", type: .number, isGenerated: true),
            GridColumn(name: "motion", type: .boolean, isGenerated: true),
        ]),
        SQLSchemaTable(name: "door_events", rowCount: 12, columns: [
            GridColumn(name: "id", type: .number), GridColumn(name: "data", type: .json),
            GridColumn(name: "created_at", type: .datetime), GridColumn(name: "updated_at", type: .datetime),
            GridColumn(name: "door", type: .text, isGenerated: true),
        ]),
    ]

    /// `readings` (48 rows, three declared columns, a nested `battery`) and `door_events` (12 rows).
    static func seed(_ tables: UserTables) async throws {
        try await tables.createTable("readings", columns: [
            DeclaredColumn(name: "room", type: .text),
            DeclaredColumn(name: "temperature_c", type: .number),
            DeclaredColumn(name: "motion", type: .boolean),
        ])
        let rooms = ["attic", "garage", "kitchen", "porch"]
        for index in 0 ..< 48 {
            try await tables.insert([
                "room": .string(rooms[index % rooms.count]),
                "temperature_c": .number(Double(150 + (index * 37) % 140) / 10),
                "motion": .bool(index % 3 == 0),
                "battery": ["level": .number(Double(100 - index)), "charging": .bool(index % 5 == 0)],
                "sensor": .string("sensor-\(index % 6)"),
            ], into: "readings")
        }
        try await tables.createTable("door_events", columns: [DeclaredColumn(name: "door", type: .text)])
        for index in 0 ..< 12 {
            try await tables.insert(
                [
                    "door": .string(index % 2 == 0 ? "front" : "garage"),
                    "state": .string(index % 3 == 0 ? "open" : "closed"),
                ],
                into: "door_events"
            )
        }
    }

    static let flows = [
        Flow(slug: "log_climate", name: "Log climate", actions: [
            Action(slug: "save_reading", type: .store, name: "Save reading", config: ["table": "readings"]),
        ]),
    ]
}

/// Seeds an in-memory database, then shows the Data tab — optionally a table, optionally in query mode.
struct DataPreviewHost: View {
    var openTable: String?
    var queryMode = false
    @State private var model: DataModel?

    var body: some View {
        Group {
            if let model {
                DataView(model: model, flows: DataPreview.flows)
            } else {
                ProgressView()
            }
        }
        .frame(width: DesignTokens.Metrics.minimumWindow.width, height: DesignTokens.Metrics.minimumWindow.height)
        .task {
            guard model == nil, let database = try? AppDatabase.inMemory() else { return }
            try? await DataPreview.seed(database.userTables)
            let model = DataModel(runtime: nil, tables: database.userTables, defaults: UserDefaults())
            await model.start()
            await model.open(openTable)
            if queryMode {
                model.setQueryMode(true)
                await model.runQuery()
            }
            self.model = model
        }
    }
}

#Preview("Data — overview") {
    DataPreviewHost()
}

#Preview("Data — table") {
    DataPreviewHost(openTable: "readings")
        .preferredColorScheme(.dark)
}

#Preview("Data — query mode") {
    DataPreviewHost(openTable: "readings", queryMode: true)
}
