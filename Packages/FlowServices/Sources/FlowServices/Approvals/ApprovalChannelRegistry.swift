// ApprovalChannelRegistry — the channel kinds and inbound handlers this build ships (ADR 0040 §4, work items 6, 7, 10).
// The Slack and Discord work items add one line each to `channels` and `handlers`; Teams later.

import FlowEngine
import FlowStore
import Foundation

/// What a channel or handler may be built from: the runtime's HTTP transport, secret store and clock.
public struct ApprovalChannelDependencies: Sendable {
    public var transport: any HTTPTransport
    public var secrets: any SecretStore
    public var clock: any SchedulerClock

    public init(transport: any HTTPTransport, secrets: any SecretStore, clock: any SchedulerClock) {
        self.transport = transport
        self.secrets = secrets
        self.clock = clock
    }
}

/// The built-in remote channel kinds. `mac` is not here: the App injects `MacApprovalChannel` (it needs an app bundle)
/// through `AppRuntime.init(approvalChannels:)`; tests inject `RecordingApprovalChannel`. An injected channel or
/// handler replaces the built-in one of the same kind.
enum ApprovalChannelRegistry {
    /// Slack (`SlackApprovalChannel`) and Discord (`DiscordApprovalChannel`) join here when they are built.
    static func channels(_ dependencies: ApprovalChannelDependencies) -> [any ApprovalChannel] {
        [
            TeamsApprovalChannel(
                transport: dependencies.transport, secrets: dependencies.secrets, clock: dependencies.clock
            ),
        ]
    }

    /// The inbound handlers for `/approvals/slack` and `/approvals/discord` join here when they are built.
    static func handlers(_ dependencies: ApprovalChannelDependencies) -> [any ApprovalInboundHandler] {
        [
            TeamsInboundHandler(transport: dependencies.transport, clock: dependencies.clock),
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
