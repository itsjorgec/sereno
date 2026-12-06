// DashboardRecord — one row of `dashboards` (ADR 0031 §1, migration v006).
import FlowEngine
import Foundation
import GRDB

/// One stored dashboard at the record level: identity, name and the definition as JSON text.
///
/// The typed `Dashboard` model (FlowEngine) is decoded from and encoded into ``definition`` one layer up; the
/// store only guarantees the text is valid JSON (`CHECK (json_valid(definition))`).
public struct DashboardRecord: Sendable, Hashable, Identifiable, FetchableRecord {
    /// Primary key, normally a UUID string.
    public var id: String
    /// Unique across dashboards; the stable handle for load and delete.
    public var slug: String
    public var name: String
    public var description: String?
    /// `{ grid, time_range, panels }` as JSON text.
    public var definition: String
    public var createdAt: Date
    public var updatedAt: Date
    /// The home the dashboard shows (v013, ADR 0041 §7); `nil` is All homes.
    public var homeID: HomeID?
    /// An assistant saved this row over MCP and nobody has saved it since (v015, ADR 0044 §4): `mcp_saved_at` equals
    /// `updated_at`. Read from the row; never written from this value (only
    /// ``DashboardRepository/saveFromAssistant(_:replacing:at:)`` sets the column).
    public var isAssistantDraft: Bool

    public init(
        id: String,
        slug: String,
        name: String,
        description: String? = nil,
        definition: String,
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        homeID: HomeID? = nil,
        isAssistantDraft: Bool = false
    ) {
        self.id = id
        self.slug = slug
        self.name = name
        self.description = description
        self.definition = definition
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.homeID = homeID
        self.isAssistantDraft = isAssistantDraft
    }

    public init(row: Row) throws {
        id = row["id"]
        slug = row["slug"]
        name = row["name"]
        description = row["description"]
        definition = row["definition"]
        createdAt = try StoredValue.date(row["created_at"], "dashboards", "created_at")
        updatedAt = try StoredValue.date(row["updated_at"], "dashboards", "updated_at")
        homeID = (row["home_id"] as String?).map(HomeID.init)
        let assistantSave: String? = row["mcp_saved_at"]
        isAssistantDraft = assistantSave != nil && assistantSave == (row["updated_at"] as String?)
    }
}
