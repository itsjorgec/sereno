// ApprovalChannelsHardeningTests — QA wave 4b (ADR 0040 §4(c), §4(d), §8): rendered text cannot hide an address
// behind a markdown link on Discord or Teams; the bot's access token goes only to a Bot Framework service host
// (post, update, install capture, restore); a failed key fetch is not retried on every request; a Teams channel
// without a tenant ID never connects. Invented data only; nothing contacts a vendor.

import FlowEngine
import FlowFormat
@testable import FlowServices
import FlowStore
import Foundation
import Testing

@Suite("Approval channels hardening (ADR 0040 §4, §8)", .timeLimit(.minutes(1)))
struct ApprovalChannelsHardeningTests {
    static let hidden = "Tap [the porch camera](https://phish.example.test/login) \\[x](https://b.example.test)"

    // MARK: - Markdown links

    @Test("Discord: a [text](url) link in the title or body is shown as typed, never as a hidden link")
    func discordLinks() {
        let content = DiscordMessage.content(title: Self.hidden, body: Self.hidden, footer: "Sereno · Porch")
        #expect(!content.contains("[the porch camera]("))
        #expect(content.contains("\\[the porch camera\\](https://phish.example.test/login)"))
        // A backslash typed before a bracket cannot cancel the escape.
        #expect(content.contains("\\\\\\[x\\](https://b.example.test)"))
        #expect(content.hasSuffix("-# Sereno · Porch"))
    }

    @Test("Teams: a [text](url) link in the title or body is shown as typed, never as a hidden link")
    func teamsLinks() {
        let card = TeamsCard.closed(
            title: Self.hidden, body: Self.hidden, outcome: .cancelled(.cancelled), timeout: 600,
            wording: ApprovalWording()
        )
        for index in 0 ..< 2 {
            let text = card["body"]?[index]?["text"]?.stringValue ?? ""
            #expect(text.contains("the porch camera"))
            #expect(!text.contains("]("), "text: \(text)")
        }
    }

    // MARK: - service_url

    @Test("the bot's token goes only to an https Bot Framework service host", arguments: [
        ("https://smba.trafficmanager.net/amer/", true),
        ("https://SMBA.TrafficManager.NET/emea", true),
        ("https://europe.webchat.botframework.com/", true),
        ("https://canary.teams.microsoft.com/", true),
        ("http://smba.trafficmanager.net/amer/", false),
        ("https://phish.example.test/", false),
        ("https://smba.trafficmanager.net.phish.example.test/", false),
        ("https://trafficmanager.net/", false),
        ("https://phish.example.test#.botframework.com", false),
        ("https://user@phish.example.test/.botframework.com", false),
    ])
    func serviceHost(url: String, allowed: Bool) {
        #expect(TeamsInstall.isAllowedServiceURL(url) == allowed)
        let built = try? TeamsApprovalChannel.activitiesURL(serviceURL: url, conversationID: "19:abc@thread.tacv2")
        #expect((built != nil) == allowed)
    }

    @Test("a post to a channel whose stored service_url is foreign fails before any token is asked for")
    func postToForeignHost() async {
        let transport = ScriptedTransport()
        let channel = TeamsApprovalChannel(
            transport: transport, secrets: InMemorySecretStore(["teams_approvals": "invented-password"]),
            clock: ManualClock(now: TeamsFixture.now)
        )
        let record = TeamsScript.channel(["service_url": "https://phish.example.test/"])
        await #expect(throws: ApprovalChannelError.self) {
            try await channel.post(TeamsScript.question(channel: record))
        }
        #expect(await transport.requests.isEmpty)
    }

    @Test("install capture refuses a service URL that is not a Bot Framework host")
    func captureForeignHost() async {
        let foreign = "https://phish.example.test/amer/"
        let installs = InstallLog()
        let handler = TeamsInboundHandler(
            transport: TeamsScript.keys([TeamsFixture.shared.jwk()]), clock: ManualClock(now: TeamsFixture.now),
            recordInstall: { await installs.record($0) }
        )
        let activity = TeamsInboundHandlerTests.activity(
            type: "conversationUpdate", conversation: "19:abc@thread.tacv2", serviceURL: foreign,
            extra: ["membersAdded": [["id": "28:bot"]]]
        )
        let request = ApprovalInboundRequest(
            method: "POST", path: "/approvals/teams",
            headers: [
                "Authorization": "Bearer " +
                    TeamsFixture.shared.token(claims: TeamsFixture.claims(serviceURL: .string(foreign))),
            ],
            body: HTTPResponseWriter.encode(activity)
        )
        let context = ApprovalInboundContext(
            channels: [TeamsScript.channel(installed: false)], now: TeamsFixture.now, secrets: InMemorySecretStore(),
            answer: { _ in .closed(nil) }
        )
        _ = await handler.handle(request, context: context)
        #expect(await installs.saved.isEmpty)
    }

    @Test("a restored Teams channel keeps no service_url outside the Bot Framework hosts")
    func restoreForeignHost() async throws {
        let harness = ApprovalHarness()
        await harness.start()
        let backup = BackupDocument(
            exportedAt: ApprovalHarness.t0, appVersion: "0.3.0",
            approvalChannels: [
                .init(slug: "mac", kind: "mac", name: "This Mac"),
                .init(slug: "teams-home", kind: "teams", name: "Home", enabled: false, config: [
                    "app_id": "invented-app", "tenant_id": "tenant-1", "conversation_id": "19:abc@thread.tacv2",
                    "service_url": "https://phish.example.test/",
                ]),
                .init(slug: "teams-work", kind: "teams", name: "Work", enabled: false, config: [
                    "app_id": "invented-app", "tenant_id": "tenant-1", "conversation_id": "19:def@thread.tacv2",
                    "service_url": "https://smba.trafficmanager.net/amer/",
                ]),
            ]
        )
        _ = try await harness.runtime.restoreApprovalChannels(from: backup)
        let channels = try await harness.runtime.approvalChannels()
        let home = try #require(channels.first { $0.slug == "teams-home" })
        #expect(home.config["service_url"] == nil)
        #expect(home.config["conversation_id"] == "19:abc@thread.tacv2")
        let work = try #require(channels.first { $0.slug == "teams-work" })
        #expect(work.config["service_url"] == "https://smba.trafficmanager.net/amer/")
        await harness.runtime.stop()
    }

    // MARK: - Key fetch backoff

    @Test("after a failed key fetch, requests within 60 s do not fetch again")
    func keyFetchBackoff() async {
        let transport = ScriptedTransport()
        let clock = ManualClock(now: TeamsFixture.now)
        let keys = TeamsSigningKeys(transport: transport, clock: clock)
        #expect(await keys.key(id: TeamsFixture.kid) == .failure(.keysUnavailable))
        #expect(await keys.key(id: "forged-1") == .failure(.keysUnavailable))
        #expect(await keys.key(id: "forged-2") == .failure(.keysUnavailable))
        #expect(await transport.requests.count == 1)
        await clock.advance(to: TeamsFixture.now.addingTimeInterval(60))
        _ = await keys.key(id: TeamsFixture.kid)
        #expect(await transport.requests.count == 2)
    }

    @Test("a failed refresh of a day-old set keeps the cached keys without fetching on every request")
    func staleRefreshBackoff() async {
        let transport = TeamsScript.keys([TeamsFixture.shared.jwk()])
        let clock = ManualClock(now: TeamsFixture.now)
        let keys = TeamsSigningKeys(transport: transport, clock: clock)
        _ = await keys.key(id: TeamsFixture.kid)
        #expect(await transport.requests.count == 2)
        await transport.answer(.init(method: "GET", url: TeamsScript.openID), with: .failure(.timeout))
        await clock.advance(to: TeamsFixture.now.addingTimeInterval(25 * 3600))
        for _ in 0 ..< 5 {
            #expect(await (try? keys.key(id: TeamsFixture.kid).get()) != nil)
        }
        #expect(await transport.requests.count == 3)
    }

    // MARK: - Tenant ID required

    @Test("a Teams channel without a tenant ID answers nothing and connects nothing")
    func noTenantID() async {
        var channel = TeamsScript.channel(installed: false)
        if case var .object(config) = channel.config {
            config["tenant_id"] = nil
            channel.config = .object(config)
        }
        let installs = InstallLog()
        let handler = TeamsInboundHandler(
            transport: TeamsScript.keys([TeamsFixture.shared.jwk()]), clock: ManualClock(now: TeamsFixture.now),
            recordInstall: { await installs.record($0) }
        )
        let activity = TeamsInboundHandlerTests.activity(
            type: "conversationUpdate", conversation: "19:abc@thread.tacv2",
            extra: ["membersAdded": [["id": "28:bot"]]]
        )
        let request = ApprovalInboundRequest(
            method: "POST", path: "/approvals/teams",
            headers: ["Authorization": "Bearer " + TeamsFixture.shared.token()],
            body: HTTPResponseWriter.encode(activity)
        )
        let context = ApprovalInboundContext(
            channels: [channel], now: TeamsFixture.now, secrets: InMemorySecretStore(), answer: { _ in .closed(nil) }
        )
        let response = await handler.handle(request, context: context)
        #expect(response.status == 403)
        #expect(await installs.saved.isEmpty)
    }

    @Test("readiness: a Teams channel without a tenant ID needs one")
    func readinessTenant() {
        let record = ApprovalChannelRecord(
            slug: "teams-home", kind: .teams, name: "Home", config: ["app_id": "invented-app"]
        )
        #expect(AppRuntime.missingSetup(record, credentials: ["teams_approvals"]) == .needsConfig(field: "tenant_id"))
        var ready = record
        ready.config = [
            "app_id": "invented-app", "tenant_id": "tenant-1", "conversation_id": "19:abc@thread.tacv2",
            "service_url": "https://smba.trafficmanager.net/amer/",
        ]
        #expect(AppRuntime.missingSetup(ready, credentials: ["teams_approvals"]) == nil)
    }
}
