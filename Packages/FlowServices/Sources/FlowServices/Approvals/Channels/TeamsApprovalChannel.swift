// TeamsApprovalChannel — the `teams` approval channel (ADR 0040 §4(d)): posts the question as an Adaptive Card to the
// conversation the bot was installed in (`POST <service_url>/v3/conversations/<id>/activities`, a proactive message
// with the Bot Framework access token) and replaces it once the question closed (`PUT …/activities/<activity id>`).
// The app password is read from the Keychain by the credential name in the config at use and kept for the call only.

import FlowEngine
import FlowStore
import Foundation

public struct TeamsApprovalChannel: ApprovalChannel {
    /// The credential the app password is saved as unless the config names another (D-146).
    public static let defaultPasswordCredential = "teams_approvals"

    public let kind: ApprovalChannelRecord.Kind = .teams
    private let transport: any HTTPTransport
    private let secrets: any SecretStore
    private let tokens: TeamsTokenService
    private let wording: ApprovalWording

    public init(
        transport: any HTTPTransport,
        secrets: any SecretStore,
        clock: any SchedulerClock,
        wording: ApprovalWording = ApprovalWording()
    ) {
        self.transport = transport
        self.secrets = secrets
        tokens = TeamsTokenService(transport: transport, clock: clock)
        self.wording = wording
    }

    public func post(_ question: ApprovalQuestion) async throws -> JSONValue {
        let setup = try await Setup(question.channel.config, secrets: secrets)
        let url = try Self.activitiesURL(
            serviceURL: setup.install.serviceURL,
            conversationID: setup.install.conversationID
        )
        let response = try await send("POST", url: url, body: TeamsCard.activity(TeamsCard.open(
            question, wording: wording
        )), setup: setup)
        guard let body = try? JSONDecoder().decode(JSONValue.self, from: response.body),
              let id = body["id"]?.stringValue, !id.isEmpty
        else { throw ApprovalChannelError("Teams did not return the message id.") }
        return ["conversation_id": .string(setup.install.conversationID), "activity_id": .string(id)]
    }

    public func update(_ message: ApprovalMessage, outcome: ApprovalMessageOutcome) async throws {
        guard let conversation = message.messageRef?["conversation_id"]?.stringValue,
              let activity = message.messageRef?["activity_id"]?.stringValue
        else { return }
        let setup = try await Setup(message.channel.config, secrets: secrets)
        let url = try Self.activitiesURL(
            serviceURL: setup.install.serviceURL, conversationID: conversation, activityID: activity
        )
        let card = TeamsCard.closed(
            title: message.title, body: message.body, outcome: outcome,
            timeout: message.expiresAt.timeIntervalSince(message.requestedAt), wording: wording
        )
        _ = try await send("PUT", url: url, body: TeamsCard.activity(card, id: activity), setup: setup)
    }

    // MARK: - Sending

    /// One authenticated Bot Connector call; a `401` renews the token once.
    private func send(_ method: String, url: URL, body: JSONValue, setup: Setup) async throws
        -> HTTPTransportResponse
    {
        var renewed = false
        while true {
            let token = try await tokens.token(
                appID: setup.appID, password: setup.password, tenantID: setup.tenantID
            )
            var request = URLRequest(url: url)
            request.httpMethod = method
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = HTTPResponseWriter.encode(body)
            let response: HTTPTransportResponse
            do {
                response = try await transport.perform(
                    request, options: HTTPTransportOptions(
                        timeout: 10,
                        followRedirects: false,
                        maxResponseBytes: 1 << 20
                    )
                )
            } catch {
                throw ApprovalChannelError("Teams could not be reached.")
            }
            if response.status == 401, !renewed {
                renewed = true
                await tokens.invalidate(appID: setup.appID, password: setup.password, tenantID: setup.tenantID)
                continue
            }
            guard (200 ..< 300).contains(response.status) else {
                throw ApprovalChannelError("Teams refused the message (HTTP \(response.status)).")
            }
            return response
        }
    }

    /// `<service_url>/v3/conversations/<id>/activities[/<activity id>]`, ids percent-encoded; only an https Bot
    /// Framework host (``TeamsInstall/isAllowedServiceURL(_:)``), because the bot's access token goes there.
    static func activitiesURL(serviceURL: String, conversationID: String, activityID: String? = nil) throws -> URL {
        guard TeamsInstall.isAllowedServiceURL(serviceURL) else {
            throw ApprovalChannelError("The Teams service address is not a Microsoft Bot Framework address.")
        }
        var text = serviceURL.hasSuffix("/") ? String(serviceURL.dropLast()) : serviceURL
        text += "/v3/conversations/\(TeamsTokenService.percentEncoded(conversationID))/activities"
        if let activityID {
            text += "/" + TeamsTokenService.percentEncoded(activityID)
        }
        guard let url = URL(string: text) else {
            throw ApprovalChannelError("The Teams service address is not valid.")
        }
        return url
    }

    /// What a post or update needs from the config and the Keychain.
    private struct Setup {
        var appID: String
        var password: String
        var tenantID: String?
        var install: TeamsInstall

        init(_ config: JSONValue, secrets: any SecretStore) async throws {
            guard let appID = config["app_id"]?.stringValue?.trimmingCharacters(in: .whitespaces), !appID.isEmpty else {
                throw ApprovalChannelError("The Teams channel has no app ID.")
            }
            guard let install = TeamsInstall(config: config) else {
                throw ApprovalChannelError("The Teams bot is not installed in a team yet.")
            }
            let name = config["app_secret"]?.stringValue ?? TeamsApprovalChannel.defaultPasswordCredential
            guard let password = try? await secrets.secret(named: name), !password.isEmpty else {
                throw ApprovalChannelError("The Teams app password credential is missing.")
            }
            self.appID = appID
            self.password = password
            tenantID = config["tenant_id"]?.stringValue
            self.install = install
        }
    }
}
