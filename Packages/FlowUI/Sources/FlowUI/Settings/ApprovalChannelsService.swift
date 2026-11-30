// ApprovalChannelsService — what Settings › Approval channels asks of the runtime (ADR 0040 §4 to §6, D-146), as a
// seam so the pane's model is tested over a stub. The app's implementation forwards to `AppRuntime` and saves a
// credential through `CredentialsModel.create`, the Credentials section's own path: the value is handed to the
// secret store and dropped, never kept, shown or logged (ADR 0019).

import FlowServices
import FlowStore
import Foundation

/// How saving a pasted secret as a credential went.
enum ApprovalCredentialSave: Sendable, Hashable {
    case saved
    /// Nothing was stored; the line to show (never the secret, never the store's error text).
    case refused(String)
}

@MainActor
protocol ApprovalChannelsService: AnyObject {
    func channels() async throws -> [ApprovalChannelRecord]
    func save(_ record: ApprovalChannelRecord) async throws -> ApprovalChannelRecord
    func delete(id: UUID) async throws
    func openCount(channelID: UUID) async -> Int
    func readiness(_ record: ApprovalChannelRecord) async -> ApprovalChannelReadiness
    func publicURL() async -> String?
    func setPublicURL(_ text: String) async throws -> String?
    func port() async -> UInt16
    func setPort(_ port: Int) async throws
    /// The one request the pane sends, on the user's click only (ADR 0040 §6).
    func checkReachability() async -> ReachabilityResult
    func credentialNames() async -> [String]
    func saveCredential(name: String, kind: CredentialKind, secret: String) async -> ApprovalCredentialSave
    /// The channel slugs the Flows' Approval steps name.
    func slugsInUse() -> Set<String>
}

enum ApprovalCredentialText {
    static let invalidName = "Use lowercase letters, digits and underscores, starting with a letter."
    static let empty = "Paste the value first."

    static func taken(_ name: String) -> String {
        "A credential named “\(name)” already exists. Choose another name, or replace its secret in Credentials."
    }
}

/// The app's service: `AppRuntime` for channels and the listener, the Credentials section's model for secrets.
@MainActor
final class RuntimeApprovalChannelsService: ApprovalChannelsService {
    private let runtime: AppRuntime
    private weak var app: AppModel?
    private var ownCredentials: CredentialsModel?

    init(app: AppModel) {
        runtime = app.runtime
        self.app = app
    }

    func channels() async throws -> [ApprovalChannelRecord] {
        try await runtime.approvalChannels()
    }

    func save(_ record: ApprovalChannelRecord) async throws -> ApprovalChannelRecord {
        try await runtime.saveApprovalChannel(record)
    }

    func delete(id: UUID) async throws {
        try await runtime.deleteApprovalChannel(id: id)
    }

    func openCount(channelID: UUID) async -> Int {
        await (try? runtime.openApprovalCount(channelID: channelID)) ?? 0
    }

    func readiness(_ record: ApprovalChannelRecord) async -> ApprovalChannelReadiness {
        await runtime.approvalChannelReadiness(record)
    }

    func publicURL() async -> String? {
        await runtime.approvalsPublicURL()
    }

    func setPublicURL(_ text: String) async throws -> String? {
        try await runtime.setApprovalsPublicURL(text)
    }

    func port() async -> UInt16 {
        await runtime.approvalsPort()
    }

    func setPort(_ port: Int) async throws {
        try await runtime.setApprovalsPort(port)
    }

    func checkReachability() async -> ReachabilityResult {
        await runtime.checkReachability()
    }

    func credentialNames() async -> [String] {
        await (try? runtime.secretStore?.names())?.sorted() ?? []
    }

    func saveCredential(name: String, kind: CredentialKind, secret: String) async -> ApprovalCredentialSave {
        guard let credentials = await credentialsModel() else {
            return .refused(CredentialsMessages.unavailable)
        }
        await credentials.refresh()
        switch credentials.nameIssue(for: name) {
        case .invalid: return .refused(ApprovalCredentialText.invalidName)
        case .taken: return .refused(ApprovalCredentialText.taken(name))
        case nil: break
        }
        guard !secret.isEmpty else { return .refused(ApprovalCredentialText.empty) }
        let saved = await credentials.create(name: name, kind: kind, secret: secret, note: nil)
        return saved ? .saved : .refused(credentials.errorMessage ?? CredentialsMessages.saveFailed)
    }

    func slugsInUse() -> Set<String> {
        ApprovalChannelSlug.used(in: app?.currentFlows ?? [])
    }

    /// The Credentials section's model when it exists (so its table updates), else one made the same way.
    private func credentialsModel() async -> CredentialsModel? {
        if let shared = app?.credentialsModel {
            return shared
        }
        if let ownCredentials {
            return ownCredentials
        }
        guard let store = await runtime.secretStore, let repository = await runtime.credentialRepository else {
            return nil
        }
        let made = CredentialsModel(
            secretStore: store, repository: repository,
            flowSource: { [weak app] in app?.currentFlows ?? [] },
            confirmSensitive: app?.sensitiveConfirmer
        )
        ownCredentials = made
        return made
    }
}
