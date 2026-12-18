// AppModel+SensitiveActions — the one place the sensitive gestures ask for Touch ID (ADR 0038 §2, §4; D-133):
// enabling a Flow with a lock / security-system / garage-door write, saving an enabled Flow that gained one, binding
// the webhook server to the network, the two exports, deleting a credential, turning the setting off, and the four
// Settings › Claude gestures (turning access on, Reveal, Copy connect line, Rotate; ADR 0038 note 2026-11-17). It
// returns
// `true` at once unless the host's setting is `on`; otherwise it asks the host once. While a prompt is up a second
// gesture is refused without asking, and Back / Forward stand down (the prompt holds a token in
// `navigationBlocker`, which `isNavigationBlocked` reads). The runtime never comes here: scheduled and triggered
// runs never prompt.

import DeviceKit
import FlowEngine
import FlowServices
import Foundation

extension AppModel {
    /// The token the open prompt holds in `navigationBlocker` (one prompt per window at a time).
    static let sensitivePromptToken = UUID()

    /// A Touch ID prompt from this window is up.
    var isConfirmingSensitive: Bool {
        navigationBlocker.presenters.contains(Self.sensitivePromptToken)
    }

    /// Asks the host to confirm `reason` (the words after "Sereno is trying to") and returns whether the gesture may
    /// proceed: `true` at once while the setting is `off` or `unavailable`; `false` without asking while another
    /// prompt is up; otherwise the host's answer, where every failure is `false`.
    func confirmSensitive(_ reason: String) async -> Bool {
        guard hostServices.status.sensitiveConfirmation == .on else { return true }
        guard !isConfirmingSensitive else { return false }
        navigationBlocker.set(Self.sensitivePromptToken, presenting: true)
        defer { navigationBlocker.set(Self.sensitivePromptToken, presenting: false) }
        return await hostServices.confirmSensitiveAction(reason: reason)
    }

    /// Asks the owner **every time**, whatever "Confirm sensitive actions with Touch ID" says (ADR 0047: Copy and
    /// Rotate of a generated webhook secret; the same host prompt as `confirmSensitive(_:)`, through
    /// `HostServices.authenticateOwner`). `false` without asking while another prompt is up or when the Mac cannot
    /// evaluate the policy; every failure (cancel, fallback declined, lockout) is `false`.
    func authenticateOwnerEveryTime(_ reason: String) async -> Bool {
        guard hostServices.status.sensitiveConfirmation != .unavailable else { return false }
        guard !isConfirmingSensitive else { return false }
        navigationBlocker.set(Self.sensitivePromptToken, presenting: true)
        defer { navigationBlocker.set(Self.sensitivePromptToken, presenting: false) }
        return await hostServices.authenticateOwner(reason: reason)
    }

    /// `confirmSensitive(_:)` as a closure for the models that do not know the app model (Settings › Webhook and
    /// Claude, Credentials). A model that is gone refuses.
    var sensitiveConfirmer: @MainActor (String) async -> Bool {
        { [weak self] reason in await self?.confirmSensitive(reason) ?? false }
    }

    /// Gesture 1(a): turning on `flow` (as currently edited) asks when it has a sensitive write.
    func confirmEnabling(_ flow: Flow) async -> Bool {
        guard hostServices.status.sensitiveConfirmation == .on else { return true }
        let devices = await deviceLookup()
        let writes = SensitiveWrites.find(in: flow) { devices[$0]?.type }
        guard let phrase = SensitiveWrites.devicePhrase(writes, deviceName: { devices[$0]?.name }) else {
            return true
        }
        return await confirmSensitive(SensitiveWrites.enableReason(flowName: flow.name, devices: phrase))
    }

    /// The Home's devices by raw id, for the sensitive-write check and the reason's device names.
    private func deviceLookup() async -> [String: Device] {
        let devices = await runtime.deviceHub?.devices() ?? []
        return Dictionary(devices.map { ($0.id.rawValue, $0) }, uniquingKeysWith: { first, _ in first })
    }

    // MARK: - EditorCommandHandling

    /// Gesture 1(b): a save of an enabled Flow whose version has a sensitive write `lastSaved` did not.
    public func confirmSave(of snapshot: Flow, replacing lastSaved: Flow) async -> Bool {
        guard snapshot.enabled, hostServices.status.sensitiveConfirmation == .on else { return true }
        let devices = await deviceLookup()
        let type: (String) -> DeviceType? = { devices[$0]?.type }
        let gained = SensitiveWrites.gained(
            in: SensitiveWrites.find(in: snapshot, deviceType: type),
            over: SensitiveWrites.find(in: lastSaved, deviceType: type)
        )
        guard let phrase = SensitiveWrites.devicePhrase(gained, deviceName: { devices[$0]?.name }) else {
            return true
        }
        return await confirmSensitive(SensitiveWrites.saveReason(flowName: snapshot.name, devices: phrase))
    }
}
