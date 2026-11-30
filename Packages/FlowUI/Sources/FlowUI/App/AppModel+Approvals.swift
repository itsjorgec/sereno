// AppModel+Approvals — what the Flow surfaces need of approvals (ADR 0040, D-142 to D-145): the channel list the
// Approval node and inspector read, the count of a Flow's waiting runs, the "Turn off …?" confirm before a Flow
// with waiting runs is disabled, and the deep link to Settings › Approval channels.

import FlowEngine
import FlowServices
import FlowStore
import Foundation

/// The D-145 confirm before turning off a Flow whose runs wait at an Approval.
public struct PendingWaitingRunsConfirm: Sendable, Hashable, Identifiable {
    public var flowID: FlowID
    public var flowName: String
    public var waitingRuns: Int

    public var id: FlowID {
        flowID
    }

    /// "Turn off “Porch light guard”?"
    public var title: String {
        "Turn off \u{201C}\(flowName)\u{201D}?"
    }

    /// "Its 2 open questions are withdrawn and those runs stop."
    public var message: String {
        WaitingRunsText.disableMessage(waitingRuns)
    }
}

/// The D-145 sentences about a Flow's waiting runs.
public enum WaitingRunsText {
    /// The disable confirm's message.
    public static func disableMessage(_ count: Int) -> String {
        count == 1 ? "Its open question is withdrawn and that run stops."
            : "Its \(count) open questions are withdrawn and those runs stop."
    }

    /// The line the Delete Flow confirm gains; `nil` with no waiting runs.
    public static func deleteLine(_ count: Int) -> String? {
        switch count {
        case ..<1: nil
        case 1: "Its open question is withdrawn."
        default: "Its \(count) open questions are withdrawn."
        }
    }

    public static let turnOff = "Turn off"
}

public extension AppModel {
    /// The Settings deep link of Approval channels (D-146).
    static let approvalChannelsLink = "approval-channels"

    /// Rereads the channel list (launch and every `approvalsChanged`). A failure keeps the last list.
    func reloadApprovalChannels() async {
        do {
            approvalChannels = try await runtime.approvalChannels()
            approvalsRevision += 1
        } catch {
            Self.logger.info("approval channels not read: \(String(describing: error), privacy: .public)")
        }
    }

    /// Slug to name for the Approval node's line (D-142); `notLoaded` until the list is read.
    var approvalChannelNames: ApprovalChannelNames {
        guard let approvalChannels else { return .notLoaded }
        return ApprovalChannelNames(approvalChannels.map { ($0.slug, $0.name) })
    }

    /// "Set up channels…" and the inspector's "Set it up ›" (D-143): opens Settings › Approval channels.
    func showApprovalChannelsSettings() {
        showSettings(pane: Self.approvalChannelsLink)
    }

    /// How many of the Flow's runs wait at an Approval (0 when the store cannot say).
    func waitingRunCount(for id: FlowID) async -> Int {
        await (try? runtime.runRepository?.waitingRunCount(flowID: id)) ?? 0
    }

    /// The red "Turn off" of the D-145 confirm: turns the Flow off; its questions are withdrawn by the runtime.
    func confirmDisable() async {
        guard let pending = pendingDisable else { return }
        pendingDisable = nil
        await setEnabled(false, for: pending.flowID, confirmedWaiting: true)
    }

    /// "Cancel" on the D-145 confirm: nothing changes.
    func cancelDisable() {
        pendingDisable = nil
    }
}
