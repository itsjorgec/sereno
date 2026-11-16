// BuiltInDeviceEventAliasTests — the Device events table names a custom capability as the owner did (D-132): the
// Capability cell reads the alias name with the stored slug in its tooltip, a value reads as the alias writes it, and
// the SQL behind filters and value lists still matches the stored slug and raw value (ADR 0037 §4).

import DeviceKit
import FlowEngine
import FlowServices
import FlowStore
@testable import FlowUI
import Foundation
import Testing

@Suite("Device events: custom capability names (D-132)")
struct BuiltInDeviceEventAliasTests {
    private static let id = "E863F10D-079E-48FF-8F27-9C2605A29F52"
    private static let slug = "custom(\(id))"
    private static let aliases = CapabilityAliasTable([
        CapabilityAlias(
            characteristic: id,
            name: "Consumption",
            unit: "W",
            kind: .number(min: nil, max: nil, step: nil)
        ),
        CapabilityAlias(
            characteristic: "4C7F02B8-91D6-4E0A-B35F-8A1E6C9D2704", name: "Vibration level",
            kind: .list([.init(raw: "0", label: "Still"), .init(raw: "1", label: "Light")])
        ),
    ])

    @Test("the Capability cell shows the alias name; the tooltip names the stored slug")
    func capabilityCell() {
        let cell = BuiltInTable.capabilityDisplay(Self.slug, aliases: Self.aliases)
        #expect(cell?.text == "Consumption")
        #expect(cell?.tooltip == "\(Self.slug)\nstored as this slug; shown as \u{201C}Consumption\u{201D}")
        #expect(BuiltInTable.capabilityDisplay("on_off", aliases: Self.aliases) == nil, "standard: as stored")
        #expect(BuiltInTable.capabilityDisplay(DeviceLogCapability.reachable, aliases: Self.aliases) == nil)
        #expect(BuiltInTable.capabilityDisplay(
            "custom(E863F10C-079E-48FF-8F27-9C2605A29F52)", aliases: Self.aliases
        ) == nil, "no alias: the slug as stored")
        #expect(BuiltInTable.capabilityDisplay(Self.slug, aliases: .empty) == nil)
    }

    @Test("a value reads as the alias writes it: the unit, a List label; stored JSON text is parsed")
    func valueCell() {
        #expect(BuiltInTable.valueDisplay(.string("131.2"), capability: Self.slug, aliases: Self.aliases)?.text
            == "131.2 W")
        let list = "custom(4C7F02B8-91D6-4E0A-B35F-8A1E6C9D2704)"
        #expect(BuiltInTable.valueDisplay(.string("1"), capability: list, aliases: Self.aliases)?.text == "Light")
        #expect(BuiltInTable.valueDisplay(.null, capability: Self.slug, aliases: Self.aliases) == nil)
        #expect(BuiltInTable.valueDisplay(.string("null"), capability: Self.slug, aliases: Self.aliases) == nil)
        #expect(BuiltInTable.valueDisplay(.string("true"), capability: "on_off", aliases: Self.aliases) == nil)
    }

    @Test("filters and value lists still match the stored slug and the raw value")
    func sqlKeepsTheSlug() throws {
        let query = RowQuery(filters: [
            RowFilter(column: "capability", op: .equals, value: Self.slug),
            RowFilter(column: "value", op: .equals, value: "1"),
        ])
        let statement = try BuiltInTable.whereSQL(query, columns: BuiltInTable.deviceEventColumns, now: Date())
        #expect(statement.arguments.contains(.text(Self.slug)))
        #expect(statement.arguments.contains(.text("1")))
        #expect(!statement.arguments.contains(.text("Consumption")))
        let capability = BuiltInTable.deviceEventColumns.first { $0.name == "capability" }
        #expect(capability?.expression == "capability", "the column reads the stored slug")
    }
}
