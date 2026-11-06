// HomeAnswer — the one rule for "has the Home answered yet?", shared by the Flow inspector (`InspectorData`,
// "Loading devices…" vs "No longer in this Home", D-94) and the canvas (`CanvasDeviceDirectory`, neutral line vs
// "Missing device", D-93), so the two cannot drift. An empty device list is not the signal: an empty Home and a
// Home whose access was refused both answer with no devices.

import DeviceKit
import Foundation

enum HomeAnswer {
    /// Whether a backend in `state` has answered for the Home: connected or reconnecting (its devices are known,
    /// possibly none), access refused, or a failed connect (`failed`, the hub's recorded error; the hub emits
    /// `disconnected` only for a connect that failed for a reason other than refused access, which leaves
    /// `notAuthorized`, `DeviceHub.state(afterFailedConnect:reported:)`). Connecting, or never asked, has not.
    static func hasAnswered(_ state: BackendState?, failed: Bool) -> Bool {
        switch state {
        case .connected?, .reconnecting?, .notAuthorized?: true
        case .disconnected?: failed
        case .connecting?, nil: false
        }
    }

    /// The same rule for a `backendStateChanged` event: the hub emits `disconnected` only for a connect that failed
    /// other than by refused access (a refusal emits `notAuthorized`, answered either way).
    static func hasAnswered(after state: BackendState) -> Bool {
        hasAnswered(state, failed: state == .disconnected)
    }

    /// The same rule read from the hub's HomeKit backend (its state and recorded connect error).
    static func hasAnswered(_ hub: DeviceHub) async -> Bool {
        let state = await hub.backendState(DeviceKit.homeKitBackendID)
        let failed = await hub.backendError(DeviceKit.homeKitBackendID) != nil
        return hasAnswered(state, failed: failed)
    }
}
