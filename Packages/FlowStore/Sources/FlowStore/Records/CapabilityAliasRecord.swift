// CapabilityAliasRecord — one row of `capability_aliases` (ADR 0037 §5, migration v011).
import Foundation
import GRDB

/// One stored alias at the record level. FlowStore cannot import DeviceKit, so `kind` and `treatAs` are the
/// plain spellings of ADR 0037 §5 and the layers above map them to their own types.
public struct CapabilityAliasRecord: Sendable, Hashable, Identifiable, FetchableRecord {
    /// The Kind column: `toggle`, `number`, `text` or `list`.
    public enum Kind: String, Sendable, Hashable, CaseIterable {
        case toggle, number, text, list
    }

    /// The characteristic type UUID, upper-cased (the primary key). The repository upper-cases it on save.
    public var characteristic: String
    public var name: String
    /// Display unit, or `nil`.
    public var unit: String?
    public var kind: Kind
    /// Number kind only, each optional.
    public var numberMin: Double?
    public var numberMax: Double?
    public var numberStep: Double?
    /// List kind only: a JSON object, raw value to label, in display order. The store guarantees valid JSON;
    /// reading it in order is the job of the layer that owns the model.
    public var listValues: String?
    /// A standard capability slug, or `nil`.
    public var treatAs: String?
    /// Off by default (ADR 0037 §3).
    public var writable: Bool
    public var hidden: Bool
    public var createdAt: Date
    public var updatedAt: Date

    public var id: String {
        characteristic
    }

    public init(
        characteristic: String,
        name: String,
        unit: String? = nil,
        kind: Kind,
        numberMin: Double? = nil,
        numberMax: Double? = nil,
        numberStep: Double? = nil,
        listValues: String? = nil,
        treatAs: String? = nil,
        writable: Bool = false,
        hidden: Bool = false,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.characteristic = characteristic
        self.name = name
        self.unit = unit
        self.kind = kind
        self.numberMin = numberMin
        self.numberMax = numberMax
        self.numberStep = numberStep
        self.listValues = listValues
        self.treatAs = treatAs
        self.writable = writable
        self.hidden = hidden
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    public init(row: Row) throws {
        characteristic = row["characteristic"]
        name = row["name"]
        unit = row["unit"]
        let kindText: String = row["kind"]
        guard let kind = Kind(rawValue: kindText) else {
            throw FlowStoreError.invalidStoredValue(table: "capability_aliases", column: "kind", value: kindText)
        }
        self.kind = kind
        numberMin = row["number_min"]
        numberMax = row["number_max"]
        numberStep = row["number_step"]
        listValues = row["list_values"]
        treatAs = row["treat_as"]
        writable = (row["writable"] as Int) != 0
        hidden = (row["hidden"] as Int) != 0
        createdAt = try StoredValue.date(row["created_at"], "capability_aliases", "created_at")
        updatedAt = try StoredValue.date(row["updated_at"], "capability_aliases", "updated_at")
    }
}
