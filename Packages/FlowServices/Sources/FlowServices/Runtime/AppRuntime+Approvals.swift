// AppRuntime+Approvals — approvals in the running system (ADR 0040 §3 to §6, §9): building the coordinator and the
// listener, the listener's lifecycle (on only while an enabled Slack, Discord or Teams channel exists), answers from
// this Mac's notifications (queued while the runtime starts), the run a notification click opens, the runs drawer's
// Cancel, Settings › Approval channels (CRUD, public URL, port, readiness, "Check reachability") and the status
// counts. Nothing here is reachable from a Flow, a template, the HTTP Request
// action, `/hooks/*` or the MCP server.

import FlowEngine
import FlowStore
import Foundation

/// Why an approvals call could not proceed.
public enum ApprovalRuntimeError: Error, Sendable, Hashable, CustomStringConvertible {
    /// The channel has open questions; it cannot be deleted or turned off until they are answered or cancelled.
    case channelHasOpenQuestions(Int)
    /// A backup entry names a kind this build does not know.
    case unknownChannelKind(String)
    /// The port is outside 1…65535.
    case invalidPort(Int)

    public var description: String {
        switch self {
        case let .channelHasOpenQuestions(count):
            "Answer or cancel its \(count) open question\(count == 1 ? "" : "s") first."
        case let .unknownChannelKind(kind): "“\(kind)” is not an approval channel kind."
        case let .invalidPort(port): "\(port) is not a port number."
        }
    }
}

/// What a waiting run asked, for the runs drawer (D-145 "Asked on This Mac at 3:34 PM; waits until 3:44 PM"). No
/// token hash, no responder list.
public struct ApprovalSummary: Sendable, Hashable {
    public var approvalID: UUID
    public var runID: RunID
    public var executionID: ExecutionID
    public var channelID: UUID
    /// The channel's name ("This Mac"), or `nil` when the channel is gone.
    public var channelName: String?
    public var state: PendingApproval.State
    public var requestedAt: Date
    public var expiresAt: Date
    public var onTimeout: ApprovalConfig.OnTimeout
    public var title: String?
    public var decision: ApprovalDecision.Outcome?
    public var decidedBy: ApprovalDecision.Responder?
    public var decidedAt: Date?
}

/// Where a question was asked: its Flow and its waiting run (``AppRuntime/approvalRunTarget(approvalID:)``).
public struct ApprovalRunTarget: Sendable, Hashable {
    public var flowID: FlowID
    public var runID: RunID

    public init(flowID: FlowID, runID: RunID) {
        self.flowID = flowID
        self.runID = runID
    }
}

/// Answers from this Mac's notifications, and run lookups, that arrived before the runtime could take them (a click
/// that launched Sereno). Held by `AppRuntime`; ``AppRuntime/openMacAnswers(_:generation:)`` drains it.
struct MacAnswerInbox {
    struct Queued {
        var answer: MacApprovalAnswer
        var reply: CheckedContinuation<ApprovalAnswerResult, Never>
    }

    /// The start whose store took the queued answers; answers go straight to the coordinator only while it is the
    /// current start.
    var openGeneration: Int?
    var answers: [Queued] = []
    /// Lookups waiting for the store (``AppRuntime/approvalRunTarget(approvalID:)``).
    var waiters: [CheckedContinuation<Void, Never>] = []
}

/// Settings › Approval channels' status word for one channel (D-146).
public enum ApprovalChannelReadiness: Sendable, Hashable {
    case ready
    case off
    /// A credential named in the config (`bot_token`, `signing_secret`, `app_secret`) is not in the Keychain.
    case needsCredential(field: String)
    /// A config value is missing or malformed (`channel_id`, `public_key`, `app_id`).
    case needsConfig(field: String)
    case needsPublicURL
    /// Teams: the bot has not been installed in a team yet (`conversation_id` / `service_url` missing).
    case needsTeamsInstall
    /// This Mac: notifications are turned off for Sereno.
    case notificationsOff
}

public extension AppRuntime {
    // MARK: - Channels

    /// Every approval channel, the built-in `mac` first.
    func approvalChannels() async throws -> [ApprovalChannelRecord] {
        guard let system else { throw AppRuntimeError.notRunning }
        return try await ApprovalChannelRepository(database: system.database).list()
    }

    /// Saves a channel (new or changed) and starts or stops the listener to match. Turning a channel off is refused
    /// while it has open questions (D-146).
    /// - Throws: ``AppRuntimeError/notRunning``; ``ApprovalRuntimeError/channelHasOpenQuestions(_:)``;
    ///   `ApprovalChannelRepositoryError`.
    @discardableResult
    func saveApprovalChannel(_ record: ApprovalChannelRecord) async throws -> ApprovalChannelRecord {
        guard let system else { throw AppRuntimeError.notRunning }
        let repository = ApprovalChannelRepository(database: system.database)
        if let stored = try await repository.channel(id: record.id),
           stored.enabled && !record.enabled || stored.kind != record.kind
        {
            // Turning it off or changing its kind would strand its open questions (no handler could answer them).
            let open = try await system.approvals.openQuestionCount(channelID: record.id)
            guard open == 0 else { throw ApprovalRuntimeError.channelHasOpenQuestions(open) }
        }
        let saved = try await repository.save(record, at: clock.now)
        await refreshApprovalListener(system)
        bus.publish(.approvalsChanged)
        return saved
    }

    /// Saves what an inbound handler learned for a channel (Teams install capture, ADR 0040 §4(d)). `record` is the
    /// handler's copy from when the request arrived, which may be seconds old (the key fetch): only the install keys
    /// are written, onto the channel as it is stored now, and nothing is written when the channel was deleted, turned
    /// off or changed kind meanwhile (a whole-record save would bring it back or undo the user's edit).
    func recordApprovalInstall(_ record: ApprovalChannelRecord) async {
        guard let system, let install = TeamsInstall(config: record.config) else { return }
        let repository = ApprovalChannelRepository(database: system.database)
        guard var stored = try? await repository.channel(id: record.id), stored.enabled, stored.kind == record.kind
        else { return }
        let config = install.applied(to: stored.config)
        guard config != stored.config else { return }
        stored.config = config
        _ = try? await saveApprovalChannel(stored)
    }

    /// Deletes a channel; refused while it has open questions, and for the built-in `mac` channel.
    /// - Throws: ``AppRuntimeError/notRunning``; ``ApprovalRuntimeError/channelHasOpenQuestions(_:)``;
    ///   `ApprovalChannelRepositoryError.builtInChannel`.
    func deleteApprovalChannel(id: UUID) async throws {
        guard let system else { throw AppRuntimeError.notRunning }
        let open = try await system.approvals.openQuestionCount(channelID: id)
        guard open == 0 else { throw ApprovalRuntimeError.channelHasOpenQuestions(open) }
        try await ApprovalChannelRepository(database: system.database).delete(id: id)
        await refreshApprovalListener(system)
        bus.publish(.approvalsChanged)
    }

    /// Open questions in the channel `id` ("2 waiting" in the list).
    func openApprovalCount(channelID id: UUID) async throws -> Int {
        guard let system else { throw AppRuntimeError.notRunning }
        return try await system.approvals.openQuestionCount(channelID: id)
    }

    /// The channel's status word (D-146): off, a missing credential or config value, no public URL, or ready.
    func approvalChannelReadiness(_ record: ApprovalChannelRecord) async -> ApprovalChannelReadiness {
        guard record.enabled else { return .off }
        if record.kind == .mac {
            return await notificationAuthorization() == .denied ? .notificationsOff : .ready
        }
        let names = await Set((try? secretStore?.names()) ?? [])
        if let missing = Self.missingSetup(record, credentials: names) {
            return missing
        }
        return await approvalsPublicURL() == nil ? .needsPublicURL : .ready
    }

    // MARK: - Answers and cancels

    /// Approve or Deny clicked on this Mac's notification (ADR 0040 §4(a)): the App's notification delegate reads
    /// the response with `MacApprovalNotification.answer(categoryIdentifier:actionIdentifier:userInfo:)` and hands
    /// the result here. Only questions of the `mac` channel can be answered this way; the responder is "This Mac".
    ///
    /// A click that launched Sereno arrives before the store is open: it waits, and `start()` applies it once the
    /// store is open and before the launch re-post (which would otherwise replace its token), then returns its
    /// result. A runtime that fails to start closes it (`.closed(nil)`).
    @discardableResult
    func answerApproval(fromNotification answer: MacApprovalAnswer) async -> ApprovalAnswerResult {
        if let system, macAnswers.openGeneration == generation {
            return await system.approvals.answerFromMac(answer)
        }
        if case .failed = state {
            return .closed(nil)
        }
        configuration.approvalsLog("approvals: answer queued until start")
        return await withCheckedContinuation { reply in
            macAnswers.answers.append(MacAnswerInbox.Queued(answer: answer, reply: reply))
        }
    }

    /// The Flow and run that asked the question `approvalID` (a plain click on its notification opens that run,
    /// D-148); `nil` when there is no such question. Waits, like ``answerApproval(fromNotification:)``, while the
    /// runtime is starting; `nil` when it failed.
    func approvalRunTarget(approvalID: UUID) async -> ApprovalRunTarget? {
        if system == nil || macAnswers.openGeneration != generation {
            if case .failed = state {
                return nil
            }
            await withCheckedContinuation { waiter in
                macAnswers.waiters.append(waiter)
            }
        }
        guard let system,
              let row = try? await ApprovalRepository(database: system.database).approval(id: approvalID)
        else { return nil }
        return ApprovalRunTarget(flowID: row.flowID, runID: row.runID)
    }

    /// "Cancel run…" on a waiting run (D-145): its question is withdrawn ("Cancelled in Sereno") and the run ends
    /// `aborted` with `cancelled`. Stopping the app never does this.
    /// - Throws: ``AppRuntimeError/notRunning``; `ActionError` `run_not_waiting`.
    func cancelApproval(runID: RunID) async throws {
        guard let system else { throw AppRuntimeError.notRunning }
        try await system.approvals.cancel(runID: runID, reason: .cancelled)
    }

    /// The newest question `runID` asked, for the runs drawer; `nil` when it asked none.
    func approvalSummary(runID: RunID) async throws -> ApprovalSummary? {
        guard let system else { throw AppRuntimeError.notRunning }
        guard let row = try await ApprovalRepository(database: system.database).approvals(runID: runID).last else {
            return nil
        }
        let channel = try await ApprovalChannelRepository(database: system.database).channel(id: row.channelID)
        return ApprovalSummary(
            approvalID: row.id, runID: row.runID, executionID: row.executionID, channelID: row.channelID,
            channelName: channel?.name, state: row.state, requestedAt: row.requestedAt, expiresAt: row.expiresAt,
            onTimeout: row.onTimeout, title: row.renderedTitle, decision: row.decision, decidedBy: row.decidedBy,
            decidedAt: row.decidedAt
        )
    }

    // MARK: - Public URL, port, reachability

    /// The stored public URL (`https://host[:port]`), or `nil`.
    func approvalsPublicURL() async -> String? {
        guard let system else { return nil }
        return try? await system.database.approvalsPublicURL()
    }

    /// Stores what the user typed, normalised (`https://` assumed, any path dropped); blank clears it. Returns what
    /// was stored.
    @discardableResult
    func setApprovalsPublicURL(_ text: String) async throws -> String? {
        guard let system else { throw AppRuntimeError.notRunning }
        let stored = try await system.database.setApprovalsPublicURL(text)
        bus.publish(.approvalsChanged)
        return stored
    }

    /// The listener's configured port (8645 unless changed).
    func approvalsPort() async -> UInt16 {
        guard let system else { return configuration.approvals.port }
        return system.approvalServer.configuration.port
    }

    /// Stores `approvals.port` and rebinds the listener when it is up.
    /// - Throws: ``AppRuntimeError/notRunning``; ``ApprovalRuntimeError/invalidPort(_:)``.
    func setApprovalsPort(_ port: Int) async throws {
        guard let system else { throw AppRuntimeError.notRunning }
        guard let value = UInt16(exactly: port), value > 0 else { throw ApprovalRuntimeError.invalidPort(port) }
        try await system.database.setSetting(SettingsKey.approvalsPort, to: .number(Double(port)))
        var configuration = system.approvalServer.configuration
        configuration.port = value
        await system.approvalServer.reconfigure(configuration)
        bus.publish(.approvalsChanged)
    }

    /// `https://<host>/approvals/<kind>`, the string to paste into the vendor console (D-146); `nil` without a public
    /// URL or for `mac`.
    static func approvalsVendorURL(publicURL: String?, kind: ApprovalChannelRecord.Kind) -> String? {
        guard let publicURL, kind != .mac else { return nil }
        return publicURL + "/approvals/" + kind.rawValue
    }

    /// `http://127.0.0.1:<port>`, where the tunnel forwards `/approvals/` (D-146 "Forward to").
    static func approvalsForwardAddress(port: UInt16) -> String {
        "http://127.0.0.1:\(port)"
    }

    /// "Check reachability" (ADR 0040 §6): one GET to `<public URL>/approvals/health?check=<nonce>`, on the user's
    /// click only; passes only when this listener received that nonce.
    func checkReachability() async -> ReachabilityResult {
        guard let system else { return .listenerOff }
        guard let publicURL = await approvalsPublicURL() else { return .noPublicURL }
        guard await system.approvalServer.state.port != nil else { return .listenerOff }
        return await ReachabilityCheck(transport: transport, server: system.approvalServer, clock: clock)
            .run(publicURL: publicURL)
    }
}

// MARK: - Building and lifecycle

extension AppRuntime {
    /// The first thing a remote channel lacks (D-146 order: credentials, then ids and keys), or `nil`.
    static func missingSetup(_ record: ApprovalChannelRecord, credentials names: Set<String>)
        -> ApprovalChannelReadiness?
    {
        let config = record.config
        func lacks(_ key: String, default name: String) -> Bool {
            !names.contains(config[key]?.stringValue ?? name)
        }
        func blank(_ key: String) -> Bool {
            (config[key]?.stringValue ?? "").allSatisfy(\.isWhitespace)
        }
        let checks: [(missing: Bool, readiness: ApprovalChannelReadiness)] = switch record.kind {
        case .mac: []
        case .slack: [
                (lacks("bot_token", default: "slack_approvals"), .needsCredential(field: "bot_token")),
                (
                    lacks("signing_secret", default: "slack_approvals_signing"),
                    .needsCredential(field: "signing_secret")
                ),
                (blank("channel_id"), .needsConfig(field: "channel_id")),
            ]
        case .discord: [
                (lacks("bot_token", default: "discord_approvals"), .needsCredential(field: "bot_token")),
                (
                    !DiscordSignature.isValidPublicKey(config["public_key"]?.stringValue ?? ""),
                    .needsConfig(field: "public_key")
                ),
                (blank("channel_id"), .needsConfig(field: "channel_id")),
            ]
        case .teams: [
                (blank("app_id"), .needsConfig(field: "app_id")),
                (blank("tenant_id"), .needsConfig(field: "tenant_id")),
                (lacks("app_secret", default: "teams_approvals"), .needsCredential(field: "app_secret")),
                (blank("conversation_id") || blank("service_url"), .needsTeamsInstall),
            ]
        }
        return checks.first { $0.missing }?.readiness
    }

    func makeApprovalCoordinator(database: AppDatabase, secrets: any SecretStore) -> ApprovalCoordinator {
        let dependencies = ApprovalChannelDependencies(transport: transport, secrets: secrets, clock: clock)
        let channels = ApprovalChannelRegistry.merged(
            ApprovalChannelRegistry.channels(dependencies), approvalChannels, kind: { $0.kind }
        )
        let bus = bus
        return ApprovalCoordinator(
            database: database,
            clock: clock,
            channels: Array(channels.values),
            log: configuration.approvalsLog,
            onChange: { bus.publish(.approvalsChanged) }
        )
    }

    func makeApprovalServer(configuration server: ApprovalServerConfiguration, secrets: any SecretStore)
        -> ApprovalServer
    {
        let dependencies = ApprovalChannelDependencies(
            transport: transport, secrets: secrets, clock: clock,
            saveChannel: { [weak self] record in await self?.recordApprovalInstall(record) }
        )
        let handlers = ApprovalChannelRegistry.merged(
            ApprovalChannelRegistry.handlers(dependencies), approvalHandlers, kind: { $0.kind }
        )
        let bus = bus
        return ApprovalServer(
            configuration: server,
            clock: clock,
            handlers: Array(handlers.values),
            log: configuration.approvalsLog,
            onChange: { bus.publish(.approvalsChanged) },
            contextProvider: { [weak self] kind in await self?.approvalContext(kind) }
        )
    }

    /// `defaults` with the stored `approvals.port` when one is stored.
    static func approvalServerConfiguration(
        from database: AppDatabase,
        defaults: ApprovalServerConfiguration
    ) async -> ApprovalServerConfiguration {
        var configuration = defaults
        if await (try? database.setting(SettingsKey.approvalsPort)) != nil,
           let port = try? await database.approvalsPort(), let value = UInt16(exactly: port)
        {
            configuration.port = value
        }
        return configuration
    }

    /// At start, once the store is open and before `reconcile(repost:)`: applies every queued Mac answer in arrival
    /// order (so its token is still the one stored), then lets later answers through directly and wakes the lookups.
    func openMacAnswers(_ system: RuntimeSystem, generation: Int) async {
        while !macAnswers.answers.isEmpty {
            let queued = macAnswers.answers.removeFirst()
            let result = await system.approvals.answerFromMac(queued.answer)
            queued.reply.resume(returning: result)
        }
        macAnswers.openGeneration = generation
        let waiters = macAnswers.waiters
        macAnswers.waiters = []
        for waiter in waiters {
            waiter.resume()
        }
    }

    /// The runtime failed to start: every queued answer is closed and every lookup finds nothing.
    func failMacAnswers() {
        let answers = macAnswers.answers
        let waiters = macAnswers.waiters
        macAnswers.answers = []
        macAnswers.waiters = []
        for queued in answers {
            queued.reply.resume(returning: .closed(nil))
        }
        for waiter in waiters {
            waiter.resume()
        }
    }

    /// Starts the listener when an enabled Slack, Discord or Teams channel exists, stops it otherwise (the `mac`
    /// channel never opens a port, ADR 0040 §5).
    func refreshApprovalListener(_ system: RuntimeSystem) async {
        let wanted = await (try? ApprovalChannelRepository(database: system.database).hasEnabledRemoteChannel()) ??
            false
        if wanted {
            await system.approvalServer.start()
        } else {
            await system.approvalServer.stop()
        }
    }

    /// The handler context for `kind`: the enabled channels of that kind, or `nil` (`404`) when there is none.
    func approvalContext(_ kind: ApprovalChannelRecord.Kind) async -> ApprovalInboundContext? {
        guard let system else { return nil }
        let channels = await (try? ApprovalChannelRepository(database: system.database).list()) ?? []
        let enabled = channels.filter { $0.kind == kind && $0.enabled }
        guard !enabled.isEmpty else { return nil }
        let coordinator = system.approvals
        return await ApprovalInboundContext(
            channels: enabled,
            now: clock.now,
            secrets: system.secrets,
            // A handler may answer only for a channel it was handed: the enabled channels of its own kind. A token
            // carried under any other channel id (a Mac question, another kind's) is a closed question.
            answer: { answer in
                guard enabled.contains(where: { $0.id == answer.channelID }) else { return .closed(nil) }
                return await coordinator.answer(answer)
            },
            reply: { reply, replyRef in await coordinator.replyEphemerally(reply, replyRef: replyRef, kind: kind) }
        )
    }

    func approvalsStatus(_ system: RuntimeSystem) async -> ApprovalsStatus {
        let channels = await (try? ApprovalChannelRepository(database: system.database).list()) ?? []
        return await ApprovalsStatus(
            activity: system.approvals.activity(now: clock.now),
            listener: system.approvalServer.state,
            channels: channels.map { ApprovalsStatus.Channel(kind: $0.kind.rawValue, enabled: $0.enabled) }
        )
    }
}
