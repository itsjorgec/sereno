// FlowRepository — saving, loading and versioning Flows (PRD §6, §9.1 flows/actions/edges/flow_versions).
import FlowEngine
import Foundation
import GRDB

/// Reads and writes Flows: the `flows`, `actions` and `edges` rows plus the `flow_versions` history
/// (PRD §6, §9.1).
///
/// A value type holding an ``AppDatabase``, so it is `Sendable` without escape hatches and can be handed to
/// any actor (ADR 0017).
public struct FlowRepository: Sendable {
    /// The database the Flows live in.
    public let database: AppDatabase

    /// How many snapshots `flow_versions` keeps per Flow (PRD §9.1 "keep last 50").
    public static let keptVersions = 50

    public init(database: AppDatabase) {
        self.database = database
    }
}

// MARK: - Writing

public extension FlowRepository {
    /// Saves `flow` in one transaction and returns it as stored (PRD §6 "version bumps on save", §9.1).
    ///
    /// - The version: a Flow already in the store gets its **stored** version + 1, whatever `flow.version`
    ///   says, so two editors saving the same stale value cannot produce one version twice. A Flow saved for
    ///   the first time keeps `flow.version` (1 for a new Flow, the file's value for an import).
    /// - `created_at` is kept from the stored row (else `flow.createdAt`, else `now`); `updated_at` is `now`.
    /// - Actions and edges are replaced wholesale, in declaration order. Actions keep their ``ActionID``s,
    ///   so run history recorded against an action still finds it after a re-slug (PRD §9.1).
    /// - The returned Flow is snapshotted into `flow_versions`, and snapshots beyond the newest
    ///   ``keptVersions`` for this Flow are deleted.
    ///
    /// - Returns: `flow` with the new `version`, `createdAt` and `updatedAt` (millisecond precision, so it
    ///   compares equal to what ``flow(id:)`` loads).
    @discardableResult
    func save(_ flow: Flow, at now: Date = Date()) async throws -> Flow {
        try await database.write { db in
            try Self.save(flow, now: now, db: db)
        }
    }

    /// Deletes the Flow and, by cascade, its actions, edges, versions and runs (PRD §9.1).
    ///
    /// - Returns: whether a Flow was deleted.
    @discardableResult
    func delete(id: FlowID) async throws -> Bool {
        try await database.write { db in
            try FlowRecord.deleteOne(db, key: id.description)
        }
    }
}

// MARK: - Reading

public extension FlowRepository {
    /// The Flow with `id`, or `nil`.
    func flow(id: FlowID) async throws -> Flow? {
        try await database.read { db in
            try FlowRecord.fetchOne(db, key: id.description).map { try Self.assemble($0, db: db) }
        }
    }

    /// The Flow whose slug is `slug`, or `nil` (PRD §9.1 `flows.slug UNIQUE`).
    func flow(slug: Slug) async throws -> Flow? {
        try await database.read { db in
            try FlowRecord.filter(Column("slug") == slug.rawValue).fetchOne(db).map { try Self.assemble($0, db: db) }
        }
    }

    /// Every Flow, ordered by name (case-insensitively) then slug — the sidebar order (DESIGN §10).
    func allFlows() async throws -> [Flow] {
        try await database.read { db in
            let records = try FlowRecord.order(sql: "name COLLATE NOCASE, slug").fetchAll(db)
            return try records.map { try Self.assemble($0, db: db) }
        }
    }

    /// The stored snapshots of a Flow, newest first (PRD §9.1 history).
    func versions(of id: FlowID) async throws -> [FlowVersionRecord] {
        try await database.read { db in
            try FlowVersionRecord
                .filter(Column("flow_id") == id.description)
                .order(Column("version").desc)
                .fetchAll(db)
        }
    }

    /// The Flow as it was saved at `version`, or `nil` when that snapshot does not exist (or was pruned).
    func flow(id: FlowID, atVersion version: Int) async throws -> Flow? {
        let record = try await database.read { db in
            try FlowVersionRecord
                .filter(Column("flow_id") == id.description && Column("version") == version)
                .fetchOne(db)
        }
        return try record?.toFlow()
    }

    /// ``FlowEngine/FlowProvider/flow(id:version:)``: the Flow as saved at `version`, what a resumed run continues
    /// with (ADR 0040 §3); `nil` when that snapshot is gone. Snapshots a `waiting` run references are never pruned
    /// (``snapshot(_:savedAt:db:)``).
    func flow(id: FlowID, version: Int) async throws -> Flow? {
        try await flow(id: id, atVersion: version)
    }
}

// MARK: - Transaction-scoped primitives

extension FlowRepository {
    /// ``save(_:at:)`` inside a caller-owned transaction.
    static func save(_ flow: Flow, now: Date, db: Database) throws -> Flow {
        let stored = try FlowRecord.fetchOne(db, key: flow.id.description)
        let stamp = StoreTimestamp.normalized(now)
        var saved = flow
        saved.version = stored.map { $0.version + 1 } ?? flow.version
        saved.createdAt = try stored.map { try StoredValue.date($0.createdAt, "flows", "created_at") }
            ?? flow.createdAt.map(StoreTimestamp.normalized) ?? stamp
        saved.updatedAt = stamp
        try FlowRecord(saved, createdAt: saved.createdAt ?? stamp, updatedAt: stamp).save(db)
        try replaceGraph(of: saved, db: db)
        try snapshot(saved, savedAt: stamp, db: db)
        return saved
    }

    /// Deletes the Flow's actions (edges cascade) and inserts the current ones in declaration order.
    ///
    /// Delete-and-insert rather than a per-row diff: a swap of two slugs, or a slug freed by one action and
    /// taken by another in the same edit, would otherwise trip `UNIQUE(flow_id, slug)` mid-update. Insertion
    /// order is the rowid order ``assemble(_:db:)`` reads back, which preserves declaration order.
    static func replaceGraph(of flow: Flow, db: Database) throws {
        try ActionRecord.filter(Column("flow_id") == flow.id.description).deleteAll(db)
        var actionIDs: [Slug: ActionID] = [:]
        for action in flow.actions {
            try ActionRecord(action, flowID: flow.id).insert(db)
            actionIDs[action.slug] = action.id
        }
        for edge in flow.edges {
            try EdgeRecord(edge, flowID: flow.id, actionIDs: actionIDs).insert(db)
        }
    }

    /// Inserts the snapshot of `flow` and prunes this Flow's history to the newest ``keptVersions``, keeping
    /// every older version a `waiting` run of this Flow references (ADR 0040 §3), so it resumes against the
    /// Flow it started with.
    static func snapshot(_ flow: Flow, savedAt: Date, db: Database) throws {
        try FlowVersionRecord(
            flowID: flow.id.description,
            version: flow.version,
            snapshot: FlowSnapshot.encode(flow),
            savedAt: StoreTimestamp.string(from: savedAt)
        ).insert(db)
        try db.execute(
            sql: """
            DELETE FROM flow_versions WHERE flow_id = ? AND id NOT IN (
                SELECT id FROM flow_versions WHERE flow_id = ? ORDER BY version DESC LIMIT ?
            ) AND version NOT IN (
                SELECT flow_version FROM runs WHERE flow_id = ? AND status = ?
            )
            """,
            arguments: [
                flow.id.description, flow.id.description, keptVersions, flow.id.description,
                RunStatus.waiting.rawValue,
            ]
        )
    }

    /// Builds the model Flow from its row plus its actions and edges, in insertion (declaration) order.
    static func assemble(_ record: FlowRecord, db: Database) throws -> Flow {
        let actionRecords = try ActionRecord.filter(Column("flow_id") == record.id).order(sql: "rowid").fetchAll(db)
        let actions = try actionRecords.map { try $0.toAction() }
        let slugs = Dictionary(uniqueKeysWithValues: actions.map { ($0.id.description, $0.slug) })
        let edges = try EdgeRecord.filter(Column("flow_id") == record.id).order(Column("id")).fetchAll(db)
            .map { try $0.toEdge(slugs: slugs) }
        let table = FlowRecord.databaseTableName
        return try Flow(
            id: FlowID(uuid: StoredValue.uuid(record.id, table, "id")),
            slug: StoredValue.slug(record.slug, table, "slug"),
            name: record.name,
            description: record.description ?? "",
            enabled: record.enabled,
            version: record.version,
            tags: record.tags.arrayValue?.compactMap(\.stringValue) ?? [],
            actions: actions,
            edges: edges,
            returnAction: record.returnAction.map { try StoredValue.slug($0, table, "return_action") },
            createdAt: StoredValue.date(record.createdAt, table, "created_at"),
            updatedAt: StoredValue.date(record.updatedAt, table, "updated_at")
        )
    }
}
