import FlowEngine
@testable import FlowStore
import Foundation
import GRDB
import Testing

/// `command_approvals` (ADR 0042 §7, §8; migration v014) through `AppDatabase: CommandApprovalStore`.
@Suite("Command approvals store (ADR 0042 §8)")
struct CommandApprovalRepositoryTests {
    static let hashA = String(repeating: "a", count: 64)
    static let hashB = String(repeating: "b", count: 64)

    static func record(
        _ slug: String = "hello",
        sha256: String = hashA,
        at seconds: Double = 0,
        content: String = "#!/bin/zsh\n# sereno: name = Hello\nexec /bin/date\n",
        mac: String = "mac-1"
    ) -> CommandApprovalRecord {
        CommandApprovalRecord(
            slug: slug, sha256: sha256, approvedAt: instant(seconds), content: Data(content.utf8), mac: mac
        )
    }

    // MARK: Migration

    @Test("a database migrated up to v013 still matches the frozen schema-v13.sql dump")
    func v13MatchesFrozenFixture() throws {
        let queue = try SchemaFixtureTests.database(upTo: "v013_homes")
        let dump = try queue.read { db in try SchemaMigrator.canonicalSchemaDump(db) }
        #expect(try dump == SchemaFixtureTests.fixture("schema-v13"))
    }

    @Test("v013 → v014 adds an empty command_approvals and keeps every row written before it")
    func upgradeFromV13() async throws {
        let queue = try SchemaFixtureTests.database(upTo: "v013_homes")
        #expect(try await queue.read(SchemaMigrator.appliedVersion) == 13)
        try await queue.write { db in try Fixtures.insertFlowWithOneAction(db) }

        try SchemaMigrator.migrator.migrate(queue)
        let database = AppDatabase(writer: queue)
        #expect(try await database.schemaVersion() == 15)
        let dump = try await queue.read { db in try SchemaMigrator.canonicalSchemaDump(db) }
        #expect(try dump == SchemaFixtureTests.fixture("schema-v15"))
        #expect(try await database.commandApprovals().isEmpty)
        #expect(try await database.commandApprovalCount() == 0)
        let flows = try await database.read { db in try String.fetchAll(db, sql: "SELECT slug FROM flows") }
        #expect(flows == ["morning"])
        try await database.saveCommandApproval(Self.record())
        #expect(try await database.commandApproval(slug: "hello") == Self.record())
    }

    // MARK: Repository

    @Test("save then read returns the record exactly, listed by slug")
    func roundTrip() async throws {
        let database = try AppDatabase.inMemory()
        let hello = Self.record()
        let speed = Self.record("ookla_speedtest", sha256: Self.hashB, at: 60, content: "#!/bin/zsh\n", mac: "mac-2")
        try await database.saveCommandApproval(speed)
        try await database.saveCommandApproval(hello)
        #expect(try await database.commandApprovals() == [hello, speed])
        #expect(try await database.commandApproval(slug: "ookla_speedtest") == speed)
        #expect(try await database.commandApproval(slug: "missing") == nil)
        #expect(try await database.commandApprovalCount() == 2)
    }

    @Test("approved_at is stored as the MAC's text: whole seconds, UTC, and the read-back MAC message is identical")
    func approvedAtWholeSeconds() async throws {
        let database = try AppDatabase.inMemory()
        let record = Self.record(at: 12.789)
        try await database.saveCommandApproval(record)
        let stored = try await database.read { db in
            try String.fetchOne(db, sql: "SELECT approved_at FROM command_approvals")
        }
        #expect(stored == "2026-09-30T00:00:12Z")
        #expect(stored == CommandApprovalRecord.timestampText(record.approvedAt))
        let read = try #require(try await database.commandApproval(slug: "hello"))
        #expect(read.approvedAt == CommandApprovalRecord.wholeSeconds(record.approvedAt))
        #expect(read.macMessage == record.macMessage)
    }

    @Test("saving the same slug replaces the old approval (one per command)")
    func upsertReplaces() async throws {
        let database = try AppDatabase.inMemory()
        try await database.saveCommandApproval(Self.record())
        let newer = Self.record(sha256: Self.hashB, at: 300, content: "#!/bin/zsh\nexec /bin/true\n", mac: "mac-9")
        try await database.saveCommandApproval(newer)
        #expect(try await database.commandApprovals() == [newer])
    }

    @Test("revoke removes only that slug, and revoking a missing slug is a no-op")
    func revoke() async throws {
        let database = try AppDatabase.inMemory()
        try await database.saveCommandApproval(Self.record())
        try await database.saveCommandApproval(Self.record("ookla_speedtest"))
        try await database.revokeCommandApproval(slug: "hello")
        try await database.revokeCommandApproval(slug: "missing")
        #expect(try await database.commandApprovals().map(\.slug) == ["ookla_speedtest"])
    }

    @Test("content up to 256 KiB is kept, empty included; one byte more is refused before SQLite")
    func contentCap() async throws {
        let database = try AppDatabase.inMemory()
        var full = Self.record()
        full.content = Data(repeating: 0x41, count: 262_144)
        try await database.saveCommandApproval(full)
        #expect(try await database.commandApproval(slug: "hello")?.content.count == 262_144)

        var empty = Self.record("empty")
        empty.content = Data()
        try await database.saveCommandApproval(empty)
        #expect(try await database.commandApproval(slug: "empty")?.content == Data())

        var tooLarge = Self.record("big")
        tooLarge.content = Data(repeating: 0x41, count: 262_145)
        await #expect(throws: CommandApprovalStoreError.contentTooLarge(bytes: 262_145)) {
            try await database.saveCommandApproval(tooLarge)
        }
        // The table's CHECK refuses it too, for a writer that bypasses the repository.
        await #expect(throws: DatabaseError.self) {
            try await database.write { db in
                try db.execute(
                    sql: """
                    INSERT INTO command_approvals VALUES ('raw', ?, '2026-09-30T00:00:00Z', zeroblob(262145), 'm')
                    """,
                    arguments: [Self.hashA]
                )
            }
        }
        #expect(try await database.commandApproval(slug: "big") == nil)
    }

    @Test("a row whose approved_at does not read back is skipped, never thrown (it could never verify)")
    func unreadableTimestampSkipped() async throws {
        let database = try AppDatabase.inMemory()
        try await database.saveCommandApproval(Self.record())
        try await database.write { db in
            try db.execute(
                sql: "INSERT INTO command_approvals VALUES ('forged', ?, 'yesterday', x'00', 'm')",
                arguments: [Self.hashA]
            )
        }
        #expect(try await database.commandApprovals().map(\.slug) == ["hello"])
        #expect(try await database.commandApproval(slug: "forged") == nil)
    }

    @Test("works as any CommandApprovalStore")
    func existential() async throws {
        let store: any CommandApprovalStore = try AppDatabase.inMemory()
        try await store.saveCommandApproval(Self.record())
        #expect(try await store.commandApproval(slug: "hello")?.mac == "mac-1")
        try await store.revokeCommandApproval(slug: "hello")
        #expect(try await store.commandApprovals().isEmpty)
    }

    // MARK: Never readable through query mode, a view or the Data tab

    @Test("query mode refuses command_approvals however it is named")
    func queryModeRefuses() async throws {
        let database = try AppDatabase.inMemory()
        try await database.saveCommandApproval(Self.record())
        let refused = [
            "SELECT * FROM command_approvals",
            "SELECT slug FROM COMMAND_APPROVALS",
            "WITH x AS (SELECT mac FROM command_approvals) SELECT * FROM x",
            "SELECT * FROM builtin_flows WHERE EXISTS (SELECT 1 FROM command_approvals)",
            "SELECT (SELECT content FROM main.command_approvals) AS c",
        ]
        for sql in refused {
            do {
                _ = try await database.userTables.query(sql: sql)
                Issue.record("expected \(sql) to be refused")
            } catch let error as QueryError {
                #expect(error.kind == .forbiddenTable("command_approvals"), "\(sql): \(error.kind)")
            }
        }
    }

    @Test("the built-in views and the Data tab's table list are unaffected by an approval")
    func viewsUnaffected() async throws {
        let database = try AppDatabase.inMemory()
        try await database.saveCommandApproval(Self.record())
        for view in UserTables.builtinViews {
            let result = try await database.userTables.query(sql: "SELECT * FROM \(view)")
            #expect(result.rows.isEmpty, "\(view)")
            #expect(result.columns.contains { $0.name.contains("approv") || $0.name == "mac" } == false, "\(view)")
            #expect(result.tablesRead.contains("command_approvals") == false, "\(view)")
        }
        #expect(UserTables.builtinViews.contains("command_approvals") == false)
        #expect(try await database.userTables.listTables().isEmpty)
    }
}
