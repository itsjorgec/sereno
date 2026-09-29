import DeviceKit
import FlowEngine
import Foundation

/// Builds a `Device` for tests without going through the fixture, defaulting most fields.
func makeDevice(
    id: DeviceID,
    name: String = "Test Device",
    room: String? = nil,
    type: DeviceType = .light,
    capabilities: [Capability],
    reachable: Bool = true,
    state: [String: JSONValue] = [:]
) -> Device {
    Device(
        id: id,
        backend: id.backend,
        name: name,
        room: room,
        type: type,
        capabilities: capabilities,
        reachable: reachable,
        lastSeen: nil,
        state: state
    )
}

/// Awaits the first event in `stream` matching `predicate`, or `nil` after `timeout` — a
/// timeout-guarded alternative to an open-ended `for await` loop for stream tests (never longer
/// than 100 ms, per the harness's test-writing rules).
func firstEvent(
    in stream: AsyncStream<DeviceEvent>,
    timeout: Duration = .milliseconds(100),
    where predicate: @escaping @Sendable (DeviceEvent) -> Bool
) async -> DeviceEvent? {
    await withTaskGroup(of: DeviceEvent?.self) { group in
        group.addTask {
            for await event in stream where predicate(event) {
                return event
            }
            return nil
        }
        group.addTask {
            try? await Task.sleep(for: timeout)
            return nil
        }
        let result = await group.next()
        group.cancelAll()
        return result.flatMap(\.self)
    }
}
