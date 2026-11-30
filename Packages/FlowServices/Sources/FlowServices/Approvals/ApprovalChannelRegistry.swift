// ApprovalChannelRegistry — the channel kinds and inbound handlers this build ships (ADR 0040 §4, work items 6, 7, 10).
// Each kind adds one line to `channels` and `handlers`.

import FlowEngine
import FlowStore
import Foundation

/// What a channel or handler may be built from: the runtime's HTTP transport, secret store and clock, and a way to
/// save a channel whose config a handler learned something for (Teams install capture, ADR 0040 §4(d)).
public struct ApprovalChannelDependencies: Sendable {
    public var transport: any HTTPTransport
    public var secrets: any SecretStore
    public var clock: any SchedulerClock
    /// Saves a changed channel through `AppRuntime.saveApprovalChannel(_:)`; `nil` where nothing may be saved.
    public var saveChannel: (@Sendable (ApprovalChannelRecord) async -> Void)?

    public init(
        transport: any HTTPTransport,
        secrets: any SecretStore,
        clock: any SchedulerClock,
        saveChannel: (@Sendable (ApprovalChannelRecord) async -> Void)? = nil
    ) {
        self.transport = transport
        self.secrets = secrets
        self.clock = clock
        self.saveChannel = saveChannel
    }
}

/// The built-in remote channel kinds. `mac` is not here: the App injects `MacApprovalChannel` (it needs an app bundle)
/// through `AppRuntime.init(approvalChannels:)`; tests inject `RecordingApprovalChannel`. An injected channel or
/// handler replaces the built-in one of the same kind.
enum ApprovalChannelRegistry {
    /// Slack, Discord and Teams.
    static func channels(_ dependencies: ApprovalChannelDependencies) -> [any ApprovalChannel] {
        [
            SlackApprovalChannel(transport: dependencies.transport, secrets: dependencies.secrets),
            DiscordApprovalChannel(dependencies),
            TeamsApprovalChannel(
                transport: dependencies.transport, secrets: dependencies.secrets, clock: dependencies.clock
            ),
        ]
    }

    /// The inbound handlers for `/approvals/slack`, `/approvals/discord` and `/approvals/teams`.
    static func handlers(_ dependencies: ApprovalChannelDependencies) -> [any ApprovalInboundHandler] {
        [
            SlackInboundHandler(),
            DiscordInboundHandler(),
            TeamsInboundHandler(
                transport: dependencies.transport, clock: dependencies.clock, recordInstall: dependencies.saveChannel
            ),
        ]
    }

    /// The built-ins overlaid with `injected` by kind.
    static func merged<T>(_ builtIn: [T], _ injected: [T], kind: (T) -> ApprovalChannelRecord.Kind) -> [
        ApprovalChannelRecord.Kind: T
    ] {
        var byKind: [ApprovalChannelRecord.Kind: T] = [:]
        for item in builtIn + injected {
            byKind[kind(item)] = item
        }
        return byKind
    }
}
