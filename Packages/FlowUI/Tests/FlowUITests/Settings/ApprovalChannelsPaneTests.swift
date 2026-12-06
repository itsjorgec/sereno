// ApprovalChannelsPaneTests — Settings › Approval channels (D-146) and its guides (D-147) over a stub service: the
// copy strings come from the Public URL, "Check reachability" is never sent on appear and speaks D-146's sentences,
// the status words, the editor's config keys and slug, the Public URL checks, the switch and Delete refusals, and a
// guide's "Save as credential" (ticks the step, names the credential in the editor, never keeps the value). Invented
// data only.

import FlowEngine
import FlowServices
import FlowStore
@testable import FlowUI
import Foundation
import Testing

@MainActor
final class StubApprovalService: ApprovalChannelsService {
    var records: [ApprovalChannelRecord]
    var readinessByID: [UUID: ApprovalChannelReadiness] = [:]
    var openCounts: [UUID: Int] = [:]
    var storedPublicURL: String?
    var storedPort: UInt16 = 8645
    var reachabilityResult: ReachabilityResult = .listenerOff
    var names: [String] = []
    var inUse: Set<String> = []
    var credentialRefusal: String?

    private(set) var reachabilityChecks = 0
    private(set) var savedRecords: [ApprovalChannelRecord] = []
    private(set) var deleted: [UUID] = []
    private(set) var savedCredentials: [(name: String, kind: CredentialKind)] = []
    private(set) var publicURLWrites: [String] = []

    init(records: [ApprovalChannelRecord]) {
        self.records = records
    }

    func channels() async throws -> [ApprovalChannelRecord] {
        records
    }

    func save(_ record: ApprovalChannelRecord) async throws -> ApprovalChannelRecord {
        if !record.enabled, records.first(where: { $0.id == record.id })?.enabled == true,
           let open = openCounts[record.id], open > 0
        {
            throw ApprovalRuntimeError.channelHasOpenQuestions(open)
        }
        savedRecords.append(record)
        if let index = records.firstIndex(where: { $0.id == record.id }) {
            records[index] = record
        } else {
            records.append(record)
        }
        return record
    }

    func delete(id: UUID) async throws {
        deleted.append(id)
        records.removeAll { $0.id == id }
    }

    func openCount(channelID: UUID) async -> Int {
        openCounts[channelID] ?? 0
    }

    func readiness(_ record: ApprovalChannelRecord) async -> ApprovalChannelReadiness {
        record.enabled ? readinessByID[record.id] ?? .ready : .off
    }

    func publicURL() async -> String? {
        storedPublicURL
    }

    /// Like the store: `https://host[:port]`, the path dropped; blank clears.
    func setPublicURL(_ text: String) async throws -> String? {
        publicURLWrites.append(text)
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else {
            storedPublicURL = nil
            return nil
        }
        let components = URLComponents(string: trimmed.contains("://") ? trimmed : "https://" + trimmed)
        storedPublicURL = components?.host.map { "https://" + $0 + (components?.port.map { ":\($0)" } ?? "") }
        return storedPublicURL
    }

    func port() async -> UInt16 {
        storedPort
    }

    func setPort(_ port: Int) async throws {
        storedPort = UInt16(port)
    }

    func checkReachability() async -> ReachabilityResult {
        reachabilityChecks += 1
        return reachabilityResult
    }

    func credentialNames() async -> [String] {
        names
    }

    func saveCredential(name: String, kind: CredentialKind, secret: String) async -> ApprovalCredentialSave {
        if let credentialRefusal {
            return .refused(credentialRefusal)
        }
        #expect(!secret.isEmpty)
        savedCredentials.append((name, kind))
        names.append(name)
        names.sort()
        return .saved
    }

    func slugsInUse() -> Set<String> {
        inUse
    }
}

@MainActor
struct ApprovalChannelsPaneTests {
    static let mac = ApprovalChannelRecord(
        id: ApprovalChannelRecord.macChannelID, slug: "mac", kind: .mac, name: "This Mac"
    )
    static let slack = ApprovalChannelRecord(
        slug: "home-alerts", kind: .slack, name: "Home alerts",
        config: ["channel_id": "C0TEST01", "responders": ["U0TEST01"]]
    )
    static let teams = ApprovalChannelRecord(
        slug: "teams", kind: .teams, name: "Teams", enabled: false,
        config: ["conversation_id": "conv-test", "service_url": "https://smba.example.test/"]
    )

    func defaults() throws -> UserDefaults {
        try #require(UserDefaults(suiteName: "sereno.tests.approvals.\(UUID().uuidString)"))
    }

    func loaded(_ service: StubApprovalService) async throws -> ApprovalChannelsModel {
        let model = try ApprovalChannelsModel(service: service, defaults: defaults(), wording: ApprovalWording(
            timeZone: #require(TimeZone(identifier: "UTC")), locale: Locale(identifier: "en_US_POSIX")
        ))
        await model.load()
        return model
    }

    // MARK: Copy strings

    @Test func copyStringsComeFromThePublicURL() async throws {
        let service = StubApprovalService(records: [Self.mac, Self.slack])
        service.storedPublicURL = "https://studio.example-tailnet.ts.net"
        let model = try await loaded(service)
        #expect(model.vendorURL(.slack) == "https://studio.example-tailnet.ts.net/approvals/slack")
        #expect(model.vendorURL(.discord) == "https://studio.example-tailnet.ts.net/approvals/discord")
        #expect(model.vendorURL(.teams) == "https://studio.example-tailnet.ts.net/approvals/teams")
        #expect(model.vendorURL(.mac) == nil)
        #expect(model.forwardAddress == "http://127.0.0.1:8645")
        #expect(model.consentLine == "This sends one request to studio.example-tailnet.ts.net from your Mac.")
        #expect(model.publicURLText == "https://studio.example-tailnet.ts.net")
    }

    @Test func withoutAPublicURLTheVendorRowsWait() async throws {
        let model = try await loaded(StubApprovalService(records: [Self.mac, Self.slack]))
        #expect(model.vendorURL(.slack) == nil)
        #expect(ApprovalChannelsText.vendorURLMissing == "Set a public URL below first.")
        #expect(model.consentLine == nil)
        #expect(model.guideValues.host == nil)
    }

    @Test func theForwardAddressFollowsThePort() async throws {
        let service = StubApprovalService(records: [Self.mac])
        service.storedPort = 9123
        let model = try await loaded(service)
        #expect(model.forwardAddress == "http://127.0.0.1:9123")
        #expect(model.portText == "9123")
        model.portText = "70000"
        #expect(model.portMessage == "Port must be a whole number from 1 to 65535.")
        model.portText = "8700"
        await model.applyPort()
        #expect(service.storedPort == 8700)
        #expect(model.forwardAddress == "http://127.0.0.1:8700")
        #expect(model.portNote == "Applied.")
    }

    // MARK: Reachability

    @Test func noRequestOnAppear() async throws {
        let service = StubApprovalService(records: [Self.mac, Self.slack])
        service.storedPublicURL = "https://studio.example-tailnet.ts.net"
        let model = try await loaded(service)
        await model.reloadChannels()
        #expect(service.reachabilityChecks == 0)
        #expect(model.reachabilityLine == nil)
    }

    @Test func checkSendsOneRequestAndSpeaksD146() async throws {
        let service = StubApprovalService(records: [Self.mac, Self.slack])
        service.storedPublicURL = "https://studio.example-tailnet.ts.net"
        service.reachabilityResult = .notReachable(host: "studio.example-tailnet.ts.net", cause: .notForwarded)
        let model = try await loaded(service)
        #expect(model.reachabilityBlocker == nil)
        await model.checkReachability()
        #expect(service.reachabilityChecks == 1)
        #expect(model.reachabilityLine == "Not reachable: studio.example-tailnet.ts.net answered, but the request "
            + "never arrived at Sereno. Check that the tunnel forwards /approvals/ to 127.0.0.1:8645.")
        #expect(!model.reachabilityPassed)

        service.reachabilityResult = .reachable(host: "studio.example-tailnet.ts.net", at: UITest.t0)
        await model.checkReachability()
        #expect(service.reachabilityChecks == 2)
        #expect(model.reachabilityPassed)
        let line = try #require(model.reachabilityLine)
        #expect(line.hasPrefix("Reachable through studio.example-tailnet.ts.net. Checked at "))
        #expect(line.contains("12:00"))
    }

    @Test func dnsAndTimeoutSentences() {
        let host = "studio.example-tailnet.ts.net"
        #expect(ReachabilityResult.notReachable(host: host, cause: .dns).sentence(port: 8645)
            == "Not reachable: \(host) was not found. Check the spelling, or that the tunnel is running.")
        #expect(ReachabilityResult.notReachable(host: host, cause: .timeout).sentence(port: 8645)
            == "Not reachable: no answer within 10 seconds. Is the tunnel running on this Mac?")
        #expect(ReachabilityResult.notReachable(host: host, cause: .tls).sentence(port: 8645)
            == "Not reachable: the secure connection to \(host) failed.")
    }

    @Test func theButtonWaitsForAPublicURLAndARemoteChannel() async throws {
        var off = Self.slack
        off.enabled = false
        let service = StubApprovalService(records: [Self.mac, off])
        let model = try await loaded(service)
        #expect(model.reachabilityBlocker == "Set a public URL first.")
        await model.checkReachability()
        #expect(service.reachabilityChecks == 0)

        model.publicURLText = "studio.example-tailnet.ts.net"
        await model.commitPublicURL()
        #expect(model.reachabilityBlocker == "Turn on a Slack, Discord or Teams channel first.")
        await model.setEnabled(true, for: off.id)
        #expect(model.reachabilityBlocker == nil)
    }

    // MARK: Public URL

    @Test func publicURLChecks() {
        #expect(PublicURLCheck.evaluate("") == .clear)
        #expect(PublicURLCheck.evaluate("http://studio.example.test") == .refuse("Use an https address."))
        for local in ["localhost", "https://127.0.0.1", "192.168.1.20", "10.0.0.4", "studio.local", "172.20.1.1"] {
            #expect(
                PublicURLCheck.evaluate(local)
                    == .refuse("Use the tunnel's public name, not this Mac's own address."),
                "\(local)"
            )
        }
        #expect(PublicURLCheck.evaluate("studio.example-tailnet.ts.net")
            == .save(text: "studio.example-tailnet.ts.net", droppedPath: false))
        #expect(PublicURLCheck.evaluate("https://studio.example-tailnet.ts.net/approvals")
            == .save(text: "https://studio.example-tailnet.ts.net/approvals", droppedPath: true))
        #expect(PublicURLCheck.evaluate("172.40.1.1") == .save(text: "172.40.1.1", droppedPath: false))
    }

    @Test func aPathIsDroppedWithANote() async throws {
        let service = StubApprovalService(records: [Self.mac])
        let model = try await loaded(service)
        model.publicURLText = "https://studio.example-tailnet.ts.net/approvals"
        await model.commitPublicURL()
        #expect(model.publicURL == "https://studio.example-tailnet.ts.net")
        #expect(model.publicURLLine
            == .note("Saved as https://studio.example-tailnet.ts.net. The path is not needed."))
    }

    @Test func anHTTPAddressIsNotStored() async throws {
        let service = StubApprovalService(records: [Self.mac])
        let model = try await loaded(service)
        model.publicURLText = "http://studio.example-tailnet.ts.net"
        await model.commitPublicURL()
        #expect(service.publicURLWrites.isEmpty)
        #expect(model.publicURLLine == .error("Use an https address."))
    }

    // MARK: Status words

    @Test func statusWords() {
        let cases: [(ApprovalChannelReadiness, String)] = [
            (.ready, "Ready"), (.off, "Off"),
            (.needsCredential(field: "bot_token"), "Needs a token"),
            (.needsCredential(field: "signing_secret"), "Needs a signing secret"),
            (.needsConfig(field: "public_key"), "Needs a public key"),
            (.needsConfig(field: "channel_id"), "Needs a channel ID"),
            (.needsConfig(field: "app_id"), "Needs an app ID"),
            (.needsConfig(field: "tenant_id"), "Needs a tenant ID"),
            (.needsPublicURL, "Needs a public URL"),
            (.needsTeamsInstall, "Install the bot in a team to finish"),
            (.notificationsOff, "Notifications are off for Sereno"),
        ]
        for (readiness, text) in cases {
            #expect(ApprovalChannelStatus(readiness).text == text)
        }
        #expect(ApprovalChannelStatus(.ready).tone == .ready)
        #expect(ApprovalChannelStatus(.off).tone == .off)
        #expect(ApprovalChannelStatus(.needsPublicURL).tone == .warning)
        #expect(ApprovalChannelStatus(.notificationsOff).opensNotificationSettings)
        #expect(ApprovalChannelStatus.waiting(2) == "2 waiting")
        #expect(ApprovalChannelStatus.waiting(0) == nil)
    }

    @Test func listenerAndActivityLines() {
        #expect(ApprovalChannelsText.listener(.off) == "Off: no Slack, Discord or Teams channel is on")
        #expect(ApprovalChannelsText.listener(.listening(port: 8645)) == "Listening on 127.0.0.1:8645")
        #expect(ApprovalChannelsText.listener(.failed("address in use")) == "Failed: address in use")
        #expect(ApprovalChannelsText.activity(ApprovalsActivity()) == ["No questions yet"])
        #expect(ApprovalChannelsText.activity(ApprovalsActivity(
            pending: 2, answered24h: 5, timedOut24h: 1, refused24h: 3
        )) == [
            "2 waiting · 5 answered and 1 timed out in the last 24 h",
            "3 clicks refused from people not on the list (24 h)",
        ])
    }

    // MARK: Channels

    @Test func teamsIsANormalKind() {
        #expect(ApprovalChannelRecord.Kind.addable == [.slack, .discord, .teams])
    }

    @Test func listsWithStatusAndSelectsTheFirst() async throws {
        let service = StubApprovalService(records: [Self.mac, Self.slack])
        service.readinessByID[Self.slack.id] = .needsPublicURL
        service.openCounts[Self.slack.id] = 2
        let model = try await loaded(service)
        #expect(model.rows.map(\.record.name) == ["This Mac", "Home alerts"])
        #expect(model.rows[1].status.text == "Needs a public URL")
        #expect(model.rows[1].openCount == 2)
        #expect(model.selectedID == Self.mac.id)
    }

    @Test func turningOffIsRefusedWhileQuestionsAreOpen() async throws {
        let service = StubApprovalService(records: [Self.mac, Self.slack])
        service.openCounts[Self.slack.id] = 2
        let model = try await loaded(service)
        await model.setEnabled(false, for: Self.slack.id)
        #expect(service.savedRecords.isEmpty)
        #expect(model.errorMessage == "Answer or cancel its 2 open questions first.")
        model.requestDelete(Self.slack.id)
        #expect(model.pendingDelete == nil)
    }

    @Test func thisMacCannotBeDeleted() async throws {
        let model = try await loaded(StubApprovalService(records: [Self.mac]))
        model.requestDelete(Self.mac.id)
        #expect(model.pendingDelete == nil)
    }

    @Test func deleteAsksThenDeletes() async throws {
        let service = StubApprovalService(records: [Self.mac, Self.slack])
        let model = try await loaded(service)
        model.requestDelete(Self.slack.id)
        #expect(model.pendingDelete?.id == Self.slack.id)
        await model.confirmDelete()
        #expect(service.deleted == [Self.slack.id])
        #expect(model.rows.map(\.id) == [Self.mac.id])
        #expect(DeleteApprovalChannelSheet.message == "Flows that ask in it fail with “unknown channel” until you "
            + "choose another. Its credentials stay in Credentials.")
    }

    @Test func addingAChannelStartsOffWithItsPresets() async throws {
        let service = StubApprovalService(records: [Self.mac])
        let model = try await loaded(service)
        await model.add(.discord)
        let saved = try #require(service.savedRecords.last)
        #expect(saved.kind == .discord)
        #expect(!saved.enabled)
        #expect(saved.slug == "discord")
        #expect(saved.config["bot_token"]?.stringValue == "discord_approvals")
        #expect(model.selectedID == saved.id)
        #expect(model.focusRequest == .name)
    }

    @Test func editorWritesTheADRKeysAndKeepsTheRest() async throws {
        let service = StubApprovalService(records: [Self.mac, Self.teams])
        let model = try await loaded(service)
        model.select(Self.teams.id)
        model.draft?.appID = "00000000-test-app"
        model.draft?.tenantID = "00000000-test-tenant"
        model.responderText = "id-one, id-two"
        await model.commitDraft()
        let saved = try #require(service.savedRecords.last)
        #expect(saved.config["app_id"]?.stringValue == "00000000-test-app")
        #expect(saved.config["tenant_id"]?.stringValue == "00000000-test-tenant")
        #expect(saved.config["app_secret"]?.stringValue == "teams_approvals")
        #expect(saved.config["responders"] == ["id-one", "id-two"])
        #expect(saved.config["conversation_id"]?.stringValue == "conv-test", "Teams' install values are kept")
        #expect(model.responderText.isEmpty)
    }

    @Test func publicKeyError() {
        var draft = ApprovalChannelDraft(ApprovalChannelRecord(slug: "d", kind: .discord, name: "D"))
        draft.publicKey = "abc"
        #expect(draft.publicKeyMessage == "A public key is 64 characters, 0–9 and a–f.")
        draft.publicKey = String(repeating: "a1", count: 32)
        #expect(draft.publicKeyMessage == nil)
    }

    @Test func theSlugFollowsTheNameUntilAFlowUsesIt() async throws {
        let service = StubApprovalService(records: [Self.mac, Self.slack])
        let model = try await loaded(service)
        model.select(Self.slack.id)
        model.draft?.name = "Front door"
        #expect(model.draftSlug == "front-door")
        service.inUse = ["home-alerts"]
        #expect(model.draftSlug == "home-alerts")
        await model.commitDraft()
        #expect(service.savedRecords.last?.slug == "home-alerts")
        #expect(service.savedRecords.last?.name == "Front door")
    }

    @Test func slugs() {
        #expect(ApprovalChannelSlug.derive(from: "Home alerts", kind: .slack, taken: []) == "home-alerts")
        #expect(ApprovalChannelSlug.derive(from: "  Ünïcode!! ", kind: .slack, taken: []) == "n-code")
        #expect(ApprovalChannelSlug.derive(from: "???", kind: .discord, taken: []) == "discord")
        #expect(ApprovalChannelSlug.derive(from: "Slack", kind: .slack, taken: ["slack"]) == "slack-2")
        #expect(ApprovalChannelSlug.derive(from: "Mac", kind: .slack, taken: []) == "mac-2", "never the built-in")
        let flow = Flow(slug: "guard", name: "Guard", actions: [
            Action(slug: "ask", type: .approval, name: "Ask", config: ["channel": "home-alerts"]),
            Action(slug: "ask_mac", type: .approval, name: "Ask Mac", config: [:]),
        ])
        #expect(ApprovalChannelSlug.used(in: [flow]) == ["home-alerts", "mac"])
    }

    // MARK: Guides

    @Test func aGuideStepSavesTheCredentialAndTicks() async throws {
        let service = StubApprovalService(records: [Self.mac, Self.slack])
        let model = try await loaded(service)
        model.select(Self.slack.id)
        model.showGuide(ApprovalGuides.slackApprovals, from: Self.slack.id)
        for index in 0 ..< 3 {
            model.toggleStep(index)
        }
        let secret = "xoxb-not-a-real-token"
        let result = await model.saveCredential(step: 3, name: "slack_home", kind: .bearer, secret: secret)
        #expect(result == .saved)
        #expect(service.savedCredentials.map(\.name) == ["slack_home"])
        #expect(service.savedCredentials.map(\.kind) == [.bearer])
        #expect(model.guideProgress.isDone(3))
        #expect(model.draft?.token == "slack_home")
        #expect(service.savedRecords.last?.config["bot_token"]?.stringValue == "slack_home")
        #expect(model.credentialNames.contains("slack_home"))
        #expect(!String(reflecting: model).contains(secret))
        #expect(!Mirror(reflecting: model).children.contains { "\($0.value)".contains(secret) })
    }

    @Test func aRefusedSaveDoesNotTick() async throws {
        let service = StubApprovalService(records: [Self.mac, Self.slack])
        service.credentialRefusal = ApprovalCredentialText.taken("slack_approvals")
        let model = try await loaded(service)
        model.showGuide(ApprovalGuides.slackApprovals, from: Self.slack.id)
        let result = await model.saveCredential(step: 3, name: "slack_approvals", kind: .bearer, secret: "x")
        #expect(result == .refused("A credential named “slack_approvals” already exists. Choose another name, or "
                + "replace its secret in Credentials."))
        #expect(!model.guideProgress.isDone(3))
    }

    @Test func fillInReturnsToTheEditorAndFocusesTheField() async throws {
        let service = StubApprovalService(records: [Self.mac, Self.slack])
        let model = try await loaded(service)
        model.showGuide(ApprovalGuides.slackApprovals)
        await model.fill(.channelID)
        #expect(model.openGuide == nil)
        #expect(model.selectedID == Self.slack.id)
        #expect(model.focusRequest == .field(.channelID))

        model.showGuide(ApprovalGuides.tailscaleFunnel)
        await model.fill(.publicURL)
        #expect(model.focusRequest == .field(.publicURL))
    }

    @Test func ticksSurviveClosingTheGuide() async throws {
        let defaults = try defaults()
        let service = StubApprovalService(records: [Self.mac])
        let model = ApprovalChannelsModel(service: service, defaults: defaults)
        await model.load()
        model.showGuide(ApprovalGuides.tailscaleFunnel)
        model.toggleStep(0)
        model.closeGuide()
        let again = ApprovalChannelsModel(service: service, defaults: defaults)
        again.showGuide(ApprovalGuides.tailscaleFunnel)
        #expect(again.guideProgress.isDone(0))
    }

    // MARK: Place in Settings

    @Test func paneAndDeepLinks() throws {
        #expect(SettingsPane(deepLink: "approval-channels") == .approvals)
        #expect(SettingsPane(deepLink: "approvals") == .approvals)
        #expect(SettingsPane(deepLink: "Approval-Channels") == .approvals)
        #expect(SettingsPane.approvals.title == "Approval channels")
        #expect(SettingsPane.approvals.symbol == "hand.raised")
        let all = SettingsPane.allCases
        let index = try #require(all.firstIndex(of: .approvals))
        #expect(all[index - 1] == .webhook)
        #expect(all[index + 1] == .commands, "Commands follows (D-163)")
    }

    @Test func introAndNotes() {
        #expect(ApprovalChannelsText.intro == "An Approval asks a person before a Flow goes on. This Mac's "
            + "notifications work now. Slack, Discord and Teams need a public URL that reaches this Mac through a "
            + "tunnel you run.")
        #expect(ApprovalChannelsText.macNote == "Questions appear as notifications with the Approve and Deny "
            + "buttons. Answering needs this Mac unlocked.")
    }
}
