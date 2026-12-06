// HomesUpgradeTests — ADR 0041 item 6: the owner's upgrade, end to end. `Fixtures/databases/pre-homes-v012.sql` is a
// database written at schema v012 by a runtime with no homes (six Flows, versions, a finished run, a run waiting on a
// Mac approval, a dashboard, Settings › General's location). The runtime opens it with the two-home simulator: v013
// runs, the assignment pass places every Flow, and everything keeps running. Invented data only.

import DeviceKit
import FlowEngine
@testable import FlowServices
import FlowStore
import Foundation
import SimulatedBackend
import SQLite3
import Testing

@Suite("Upgrade from a pre-homes database (ADR 0041 item 6)")
struct HomesUpgradeTests {
    static let homeA = HomesRuntimeTests.homeA
    static let beach = HomesRuntimeTests.beach
    /// The seed runtime's clock was 1_795_000_000, plus a minute; the waiting question expires a day later.
    static let now = Date(timeIntervalSince1970: 1_795_000_120)

    /// Loads the fixture SQL into a new database file and returns its URL.
    static func preHomesDatabase() throws -> URL {
        let sql = try String(contentsOf: RuntimeHarness.fixture("databases/pre-homes-v012.sql"), encoding: .utf8)
        let url = HomesFinalQATests.temporaryDatabase()
        var handle: OpaquePointer?
        guard sqlite3_open(url.path(percentEncoded: false), &handle) == SQLITE_OK else {
            throw CocoaError(.fileWriteUnknown)
        }
        defer { sqlite3_close(handle) }
        guard sqlite3_exec(handle, sql, nil, nil, nil) == SQLITE_OK else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return url
    }

    /// The plain Webhook secret names the owner's two webhooks generated before homes.
    static let plain = [
        WebhookEvent.credentialName(flowSlug: "porch", slug: "start"),
        WebhookEvent.credentialName(flowSlug: "notify_all", slug: "start"),
    ]

    struct Upgraded {
        let runtime: AppRuntime
        let backend: SimulatedBackend
        let secrets: InMemorySecretStore
        let mac: RecordingApprovalChannel
        let directory: URL
    }

    /// A runtime started over a fresh copy of the fixture, with the owner's webhook secrets in its store.
    static func upgraded(_ backend: SimulatedBackend) async throws -> Upgraded {
        let url = try preHomesDatabase()
        let secrets = InMemorySecretStore(Dictionary(uniqueKeysWithValues: plain.map { ($0, "kept-\($0)") }))
        let mac = RecordingApprovalChannel(kind: .mac)
        let runtime = AppRuntime(
            configuration: AppRuntimeConfiguration(
                databaseURL: url, webhook: WebhookServerConfiguration(port: 0),
                approvals: ApprovalServerConfiguration(port: 0)
            ),
            backends: [backend],
            clock: ManualClock(now: now),
            notificationChannels: [RecordingNotificationChannel()],
            transport: ScriptedTransport(),
            secrets: { _ in secrets },
            approvalChannels: [mac]
        )
        await runtime.start()
        return Upgraded(
            runtime: runtime, backend: backend, secrets: secrets, mac: mac, directory: url.deletingLastPathComponent()
        )
    }

    @Test("v012 → v013 → assignment: every Flow lands in its home and keeps running; nothing the owner had breaks")
    func upgrade() async throws {
        let backend = try SimulatedBackend(
            id: "homekit", snapshotData: Data(contentsOf: RuntimeHarness.fixture("devices.json"))
        )
        let upgraded = try await Self.upgraded(backend)
        defer { try? FileManager.default.removeItem(at: upgraded.directory) }
        let (runtime, secrets, mac, plain) = (upgraded.runtime, upgraded.secrets, upgraded.mac, Self.plain)
        let database = try #require(await runtime.database)
        #expect(try await database.schemaVersion() == FlowStore.schemaVersion)
        let repository = try #require(await runtime.flowRepository)
        try await poll("every Flow assigned") {
            try await repository.allFlows().allSatisfy { $0.homeID != nil }
        }
        let flows = try await Dictionary(uniqueKeysWithValues: repository.allFlows().map { ($0.slug.rawValue, $0) })
        func flow(_ slug: String) throws -> Flow {
            try #require(flows[slug])
        }

        // §10: by devices (rules 1–2), a callee follows its caller (rule 4), device-less Flows go to the primary.
        #expect(try flow("evening_lamp").homeID == Self.homeA)
        #expect(try flow("deck_light").homeID == Self.beach)
        #expect(try flow("notify_all").homeID == Self.beach, "follows its only caller")
        #expect(try flow("porch").homeID == Self.homeA)
        #expect(try flow("anywhere").homeID == Self.homeA)
        #expect(try flow("assistant_draft").homeID == Self.homeA)
        // Nothing the owner chose changed: on/off and versions are as stored.
        #expect(try flows.values.filter(\.enabled).map(\.slug.rawValue).sorted() == [
            "anywhere", "deck_light", "evening_lamp", "notify_all", "porch",
        ])
        #expect(try flow("assistant_draft").enabled == false)
        #expect(try flow("evening_lamp").version == 1)
        let notice = try #require(await runtime.homeAssignmentNotice())
        #expect(try notice.narrowed == [flow("anywhere").id])
        #expect(notice.mixed.isEmpty && notice.crossHomeCalls.isEmpty && notice.slugClashes.isEmpty)

        // The waiting approval is asked again on this Mac and its answer resumes the run.
        try await poll("question re-posted") { await !mac.posted.isEmpty }
        let question = try #require(await mac.posted.last)
        _ = await runtime.answerApproval(fromNotification: MacApprovalAnswer(
            token: question.token,
            decision: .approved
        ))
        let runs = try #require(await runtime.runRepository)
        let porchRuns = try await runs.runs(flowID: flow("porch").id)
        let waiting = try #require(porchRuns.first)
        try await poll("approval resumed") { try await runs.run(id: waiting.id)?.status == .succeeded }
        #expect(try await runs.executions(of: waiting.id)
            .contains { $0.actionSlug == "yes" && $0.status == .succeeded })

        // Webhook secrets made before homes keep their names: no new secret, each owned by its Flow's home.
        #expect(try await secrets.names().sorted() == plain.sorted())
        let owner = try await database.setting(AppRuntime.webhookSecretOwnerPrefix + plain[0])
        #expect(owner == .string(AppRuntime.homeKey(Self.homeA)))

        // The solar schedule (Settings › General's location) and both webhooks are armed; no trigger issue.
        let status = await runtime.status
        #expect(status.triggerIssues.isEmpty)
        #expect(status.registeredTriggers["schedule"] == 1)
        #expect(status.registeredTriggers["webhook"] == 2)
        #expect(status.homes.first { $0.id == Self.beach }?.flowCount == 2)

        // Beach House motion runs the Beach House Flow and its Send to Flow callee; the narrowed "any" stays quiet.
        try await backend.simulate(.stateChanged(
            device: #require(DeviceID(rawValue: HomesRuntimeTests.deckB)), capability: .motion, value: true,
            previous: false, at: Self.now
        ))
        try await poll("deck_light ran") {
            try await runs.runs(flowID: flow("deck_light").id).first?.status == .succeeded
        }
        #expect(try await runs.runs(flowID: flow("notify_all").id).count == 1)
        #expect(try await runs.runs(flowID: flow("anywhere").id).isEmpty)

        // History and dashboards: the old run shows under its Flow's home; the dashboard is All homes.
        let history = try await database.userTables.query(
            sql: "SELECT flow_slug, home FROM builtin_flow_runs WHERE flow_slug = 'evening_lamp'"
        )
        #expect(history.rows == [["evening_lamp", "Home A"]])
        #expect(try await runtime.loadDashboard(slug: "climate")?.homeID == nil)
        #expect(try await runtime.dashboards(home: Self.beach).map(\.slug) == ["climate"])
        await runtime.stop()
    }

    @Test("with one home (the owner today) the upgrade changes nothing he can see: any is all devices, no notice")
    func upgradeWithOneHome() async throws {
        let home = HomeInfo(id: Self.homeA, name: "Home A", isPrimary: true, isAdministrator: true)
        let fixture = try SimulatedBackend(
            id: "homekit", snapshotData: Data(contentsOf: RuntimeHarness.fixture("devices.json"))
        )
        let devices = try await fixture.devices().map { device in
            var device = device
            device.home = home.ref
            return device
        }
        let upgraded = try await Self.upgraded(SimulatedBackend(id: "homekit", devices: devices, homes: [home]))
        defer { try? FileManager.default.removeItem(at: upgraded.directory) }
        let runtime = upgraded.runtime
        let repository = try #require(await runtime.flowRepository)
        try await poll("every Flow assigned") {
            try await repository.allFlows().allSatisfy { $0.homeID == Self.homeA }
        }
        let flows = try await Dictionary(uniqueKeysWithValues: repository.allFlows().map { ($0.slug.rawValue, $0) })
        #expect(await runtime.homeAssignmentNotice() == nil, "one home: nothing to tell")
        #expect(await runtime.status.homes.map(\.id) == [Self.homeA])
        #expect(await runtime.selectedHome() == Self.homeA)
        try await poll("question re-posted") { await !upgraded.mac.posted.isEmpty }
        #expect(await upgraded.mac.posted.last?.homeName == nil, "no home in the Mac subtitle with one home")
        let database = try #require(await runtime.database)
        #expect(await AppRuntime.homeSubtitle(in: database)(Self.homeA) == nil)
        #expect(try await upgraded.secrets.names().sorted() == Self.plain.sorted(), "no suffixed secret")
        #expect(await runtime.status.triggerIssues.isEmpty)

        // "any" still means every device: the former Beach House sensor is just another device of the one home.
        try await upgraded.backend.simulate(.stateChanged(
            device: #require(DeviceID(rawValue: HomesRuntimeTests.deckB)), capability: .motion, value: true,
            previous: false, at: Self.now
        ))
        let runs = try #require(await runtime.runRepository)
        let anywhere = try #require(flows["anywhere"])
        try await poll("the any Flow ran") { try await runs.runs(flowID: anywhere.id).first?.status == .succeeded }
        #expect(try await runs.runs(flowID: #require(flows["deck_light"]).id).count == 1)
        await runtime.stop()
    }
}
