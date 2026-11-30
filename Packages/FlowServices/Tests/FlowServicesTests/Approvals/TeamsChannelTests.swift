// TeamsChannelTests — the Teams channel's outbound side (ADR 0040 §4(d)) over a scripted transport: the signing-key
// cache (24 h, unknown kid at most hourly), the client-credentials token (endpoint per tenant, cached, renewed on 401),
// the card post and the update, the install config helpers. Invented data only; nothing contacts Microsoft.

import FlowEngine
@testable import FlowServices
import FlowStore
import Foundation
import Testing

enum TeamsScript {
    static let jwksURL = "https://login.example.test/v1/.well-known/keys"
    static let openID = TeamsSigningKeys.openIDConfigurationURL.absoluteString
    static let multiTenantToken = "https://login.microsoftonline.com/botframework.com/oauth2/v2.0/token"
    static let tenantToken = "https://login.microsoftonline.com/tenant-1/oauth2/v2.0/token"
    static let conversation = "19:abc123@thread.tacv2"

    static func json(_ value: JSONValue, status: Int = 200) -> ScriptedTransport.Answer {
        .response(HTTPTransportResponse(
            status: status,
            headers: [:],
            body: HTTPResponseWriter.encode(value),
            duration: 0
        ))
    }

    /// A transport that serves the OpenID metadata and a key set holding `keys`.
    static func keys(_ keys: [JSONValue]) -> ScriptedTransport {
        ScriptedTransport([
            .init(method: "GET", url: openID): json(["jwks_uri": .string(jwksURL)]),
            .init(method: "GET", url: jwksURL): json(["keys": .array(keys)]),
        ])
    }

    static func channel(_ extra: [String: JSONValue] = [:], installed: Bool = true) -> ApprovalChannelRecord {
        var config: [String: JSONValue] = [
            "app_id": .string(TeamsFixture.appID), "app_secret": "teams_approvals", "responders": ["user-1"],
            "tenant_id": "tenant-1",
        ]
        if installed {
            config["conversation_id"] = .string(conversation)
            config["service_url"] = .string(TeamsFixture.serviceURL)
        }
        config.merge(extra) { _, new in new }
        return ApprovalChannelRecord(slug: "teams-home", kind: .teams, name: "Home", config: .object(config))
    }

    static func question(channel: ApprovalChannelRecord = channel()) -> ApprovalQuestion {
        ApprovalQuestion(
            approvalID: UUID(), token: "tok_" + String(repeating: "a", count: 39), title: "Porch light",
            body: "Was that you?", labels: PendingApproval.Labels(approve: "Yes", deny: "No"), flowName: "Porch",
            channel: channel, requestedAt: TeamsFixture.now, expiresAt: TeamsFixture.now.addingTimeInterval(600),
            onTimeout: .denied, responders: ["user-1"]
        )
    }
}

@Suite("Teams channel (ADR 0040 §4(d))")
struct TeamsChannelTests {
    // MARK: - Signing keys

    @Test("Keys are fetched once and cached; refreshed after 24 hours")
    func keysCache() async {
        let transport = TeamsScript.keys([TeamsFixture.shared.jwk()])
        let clock = ManualClock(now: TeamsFixture.now)
        let keys = TeamsSigningKeys(transport: transport, clock: clock)
        #expect(await (try? keys.key(id: TeamsFixture.kid).get())?.keyID == TeamsFixture.kid)
        #expect(await (try? keys.key(id: TeamsFixture.kid).get()) != nil)
        #expect(await transport.requests.count == 2)
        await clock.advance(to: TeamsFixture.now.addingTimeInterval(24 * 3600))
        _ = await keys.key(id: TeamsFixture.kid)
        #expect(await transport.requests.count == 4)
    }

    @Test("An unknown kid refetches at most once an hour")
    func unknownKid() async {
        let transport = TeamsScript.keys([TeamsFixture.shared.jwk()])
        let clock = ManualClock(now: TeamsFixture.now)
        let keys = TeamsSigningKeys(transport: transport, clock: clock)
        #expect(await keys.key(id: "nope") == .failure(.unknownKey))
        #expect(await keys.key(id: "nope") == .failure(.unknownKey))
        #expect(await transport.requests.count == 2)
        await clock.advance(to: TeamsFixture.now.addingTimeInterval(3600))
        await transport.answer(
            .init(method: "GET", url: TeamsScript.jwksURL),
            with: TeamsScript.json(["keys": [TeamsFixture.shared.jwk(), TeamsFixture.other.jwk(kid: "nope")]])
        )
        #expect(await (try? keys.key(id: "nope").get())?.keyID == "nope")
        #expect(await transport.requests.count == 4)
    }

    @Test("Keys unavailable: no metadata, a non-https jwks_uri; a failed refresh keeps the cached set")
    func keysUnavailable() async {
        let none = TeamsSigningKeys(transport: ScriptedTransport(), clock: ManualClock(now: TeamsFixture.now))
        #expect(await none.key(id: TeamsFixture.kid) == .failure(.keysUnavailable))
        let insecure = ScriptedTransport([
            .init(method: "GET", url: TeamsScript.openID): TeamsScript.json(["jwks_uri": "http://keys.example.test/"]),
        ])
        let plain = TeamsSigningKeys(transport: insecure, clock: ManualClock(now: TeamsFixture.now))
        #expect(await plain.key(id: TeamsFixture.kid) == .failure(.keysUnavailable))

        let transport = TeamsScript.keys([TeamsFixture.shared.jwk()])
        let clock = ManualClock(now: TeamsFixture.now)
        let keys = TeamsSigningKeys(transport: transport, clock: clock)
        _ = await keys.key(id: TeamsFixture.kid)
        await transport.answer(.init(method: "GET", url: TeamsScript.jwksURL), with: .failure(.timeout))
        await clock.advance(to: TeamsFixture.now.addingTimeInterval(25 * 3600))
        #expect(await (try? keys.key(id: TeamsFixture.kid).get()) != nil)
    }

    // MARK: - Token

    @Test("Token: client credentials to botframework.com or the tenant, cached, never echoing the password")
    func token() async throws {
        let transport = ScriptedTransport([
            .init(method: "POST", url: TeamsScript.multiTenantToken):
                TeamsScript.json(["access_token": "at-1", "expires_in": 3600]),
        ])
        let clock = ManualClock(now: TeamsFixture.now)
        let service = TeamsTokenService(transport: transport, clock: clock)
        #expect(try await service.token(appID: "app", password: "p&ss w=rd", tenantID: nil) == "at-1")
        #expect(try await service.token(appID: "app", password: "p&ss w=rd", tenantID: "") == "at-1")
        let requests = await transport.requests
        #expect(requests.count == 1)
        let body = String(bytes: requests[0].httpBody ?? Data(), encoding: .utf8) ?? ""
        #expect(body == "grant_type=client_credentials&client_id=app&client_secret=p%26ss%20w%3Drd" +
            "&scope=https%3A%2F%2Fapi.botframework.com%2F.default")
        #expect(requests[0].value(forHTTPHeaderField: "Content-Type") == "application/x-www-form-urlencoded")

        await clock.advance(to: TeamsFixture.now.addingTimeInterval(3300))
        #expect(try await service.token(appID: "app", password: "p&ss w=rd", tenantID: nil) == "at-1")
        #expect(await transport.requests.count == 2)
        _ = try await service.token(appID: "app", password: "changed", tenantID: nil)
        #expect(await transport.requests.count == 3)

        #expect(TeamsTokenService.tokenURL(tenantID: "contoso.example")?.absoluteString ==
            "https://login.microsoftonline.com/contoso.example/oauth2/v2.0/token")
        #expect(TeamsTokenService.tokenURL(tenantID: "a/b?c") == nil)
    }

    @Test("Token refusal says the status, never the body or the password")
    func tokenRefused() async {
        let transport = ScriptedTransport([
            .init(method: "POST", url: TeamsScript.multiTenantToken):
                TeamsScript.json(["error": "invalid_client", "error_description": "secret-xyz wrong"], status: 401),
        ])
        let service = TeamsTokenService(transport: transport, clock: ManualClock(now: TeamsFixture.now))
        do {
            _ = try await service.token(appID: "app", password: "secret-xyz", tenantID: nil)
            Issue.record("expected a throw")
        } catch {
            #expect(error.message.contains("401"))
            #expect(!error.message.contains("secret-xyz"))
        }
    }

    // MARK: - Post and update

    func channelHarness() async -> (TeamsApprovalChannel, ScriptedTransport) {
        let activities = "https://smba.trafficmanager.net/amer/v3/conversations/19%3Aabc123%40thread.tacv2/activities"
        let transport = ScriptedTransport([
            .init(method: "POST", url: TeamsScript.tenantToken):
                TeamsScript.json(["access_token": "at-1", "expires_in": 3600]),
            .init(method: "POST", url: activities): TeamsScript.json(["id": "1700000000001"]),
            .init(method: "PUT", url: activities + "/1700000000001"): TeamsScript.json(["id": "1700000000001"]),
        ])
        let channel = TeamsApprovalChannel(
            transport: transport, secrets: InMemorySecretStore(["teams_approvals": "pw"]),
            clock: ManualClock(now: TeamsFixture.now), wording: ApprovalWording(timeZone: .gmt, locale: .init(
                identifier: "en_US"
            ))
        )
        return (channel, transport)
    }

    @Test("Post: an Adaptive Card with two Action.Execute buttons carrying the token; message_ref is returned")
    func post() async throws {
        let (channel, transport) = await channelHarness()
        let question = TeamsScript.question()
        let ref = try await channel.post(question)
        #expect(ref == ["conversation_id": .string(TeamsScript.conversation), "activity_id": "1700000000001"])
        let request = await transport.requests[1]
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer at-1")
        let body = try JSONDecoder().decode(JSONValue.self, from: request.httpBody ?? Data())
        #expect(body["type"] == "message")
        let attachment = body["attachments"]?[0]
        #expect(attachment?["contentType"] == .string(TeamsCard.contentType))
        let card = attachment?["content"]
        #expect(card?["version"] == "1.5")
        #expect(card?["body"]?[0]?["text"] == "Porch light")
        #expect(card?["body"]?[1]?["text"] == "Was that you?")
        #expect(card?["body"]?[2]?["text"] == "Sereno · Porch · answer within 10 minutes")
        let approve = card?["actions"]?[0]
        #expect(approve?["type"] == "Action.Execute")
        #expect(approve?["title"] == "Yes")
        #expect(approve?["data"] == ["token": .string(question.token), "decision": "approved"])
        #expect(approve?["fallback"]?["type"] == "Action.Submit")
        #expect(card?["actions"]?[1]?["data"]?["decision"] == "denied")
        let text = String(bytes: request.httpBody ?? Data(), encoding: .utf8) ?? ""
        #expect(!text.contains("teams_approvals") && !text.contains("pw\""))
    }

    @Test("Update: PUT the closed card without buttons")
    func update() async throws {
        let (channel, transport) = await channelHarness()
        let question = TeamsScript.question()
        let message = ApprovalMessage(
            approvalID: question.approvalID,
            messageRef: ["conversation_id": .string(TeamsScript.conversation), "activity_id": "1700000000001"],
            title: question.title, body: question.body, labels: question.labels, flowName: "Porch",
            channel: question.channel, requestedAt: question.requestedAt, expiresAt: question.expiresAt
        )
        try await channel.update(message, outcome: .timedOut(onTimeout: .denied))
        let request = try await #require(transport.requests.last)
        #expect(request.httpMethod == "PUT")
        let body = try JSONDecoder().decode(JSONValue.self, from: request.httpBody ?? Data())
        #expect(body["id"] == "1700000000001")
        let card = body["attachments"]?[0]?["content"]
        #expect(card?["actions"] == nil)
        #expect(card?["body"]?[2]?["text"] == "No answer in 10 minutes · treated as denied")
    }

    @Test("A 401 from the Bot Connector renews the token once")
    func renewOn401() async throws {
        let (channel, transport) = await channelHarness()
        let activities = "https://smba.trafficmanager.net/amer/v3/conversations/19%3Aabc123%40thread.tacv2/activities"
        await transport.answer(.init(method: "POST", url: activities), with: TeamsScript.json([:], status: 401))
        await #expect(throws: ApprovalChannelError.self) { _ = try await channel.post(TeamsScript.question()) }
        let methods = await transport.requests.map { $0.url?.host() ?? "" }
        #expect(methods == [
            "login.microsoftonline.com",
            "smba.trafficmanager.net",
            "login.microsoftonline.com",
            "smba.trafficmanager.net",
        ])
    }

    @Test("Post refuses without an install, an app id, a password, or an https service URL")
    func postRefusals() async {
        let (channel, _) = await channelHarness()
        for record in [
            TeamsScript.channel(installed: false),
            TeamsScript.channel(["app_id": ""]),
            TeamsScript.channel(["app_secret": "missing"]),
            TeamsScript.channel(["service_url": "http://smba.trafficmanager.net/"]),
        ] {
            await #expect(throws: ApprovalChannelError.self) {
                _ = try await channel.post(TeamsScript.question(channel: record))
            }
        }
    }

    // MARK: - Install config

    @Test("Install: read from config, written into it, and the editor's sentence")
    func install() {
        #expect(TeamsInstall(config: TeamsScript.channel(installed: false).config) == nil)
        #expect(TeamsInstall.connectionSentence(config: TeamsScript.channel(installed: false).config) == nil)
        let install = TeamsInstall(
            conversationID: "19:x@thread.tacv2", serviceURL: "https://smba.trafficmanager.net/",
            conversationName: "Family",
            tenantID: "tenant-1"
        )
        let config = install.applied(to: TeamsScript.channel(installed: false).config)
        #expect(TeamsInstall(config: config) == install)
        #expect(config["app_id"] == .string(TeamsFixture.appID))
        #expect(config["tenant_id"] == "tenant-1", "the install never changes the configured tenant ID")
        #expect(TeamsInstall.connectionSentence(config: config) == "Connected to Family")
        #expect(TeamsInstall.connectionSentence(config: TeamsScript.channel().config) ==
            "Connected to a Teams conversation")
    }
}

private extension Error {
    var message: String {
        (self as? ApprovalChannelError)?.message ?? "\(self)"
    }
}
