// CanvasDeviceNames — what node text needs to know about the Home's devices (D-93, PRD §11.2): each device's
// name, room, type and HomeKit's own capability names, looked up by id in O(1). Live values are left out on
// purpose: the canvas shows what the Flow will do, not what the Home is doing, so a state change never touches
// node text. `CanvasDeviceDirectory` keeps one current copy by following the hub's add/remove events.

import DeviceKit
import Foundation
import Observation

/// The device lookup behind node subtitles (D-93). Value-typed and `Hashable`, so the controller redraws only
/// when a name, room, type or capability name actually changed.
public struct CanvasDeviceNames: Sendable, Hashable {
    public struct Entry: Sendable, Hashable {
        /// The name as shown: the device's name, plus its type in brackets when another device in the same room
        /// has the same name (D-87, "Back Door (Lock)").
        public var label: String
        public var room: String?
        public var type: DeviceType
        /// HomeKit's own names for capabilities it could not map (D-71).
        public var capabilityNames: [String: String]
    }

    private var entries: [String: Entry]

    /// Before the device list has arrived: nodes show the capability part only (D-93).
    public static let notLoaded = CanvasDeviceNames(entries: [:])

    /// Whether the list has arrived. An empty list counts as not loaded: HomeKit connects ~8 s after launch and
    /// the hub is empty until then, so nothing reads "Missing device" before it has (the 7c.7 rule).
    public var isLoaded: Bool {
        !entries.isEmpty
    }

    public init(devices: [Device]) {
        var counts: [NameKey: Int] = [:]
        for device in devices {
            counts[NameKey(device), default: 0] += 1
        }
        var entries: [String: Entry] = [:]
        entries.reserveCapacity(devices.count)
        for device in devices {
            let shared = (counts[NameKey(device)] ?? 0) > 1
            entries[device.id.rawValue] = Entry(
                label: shared ? "\(device.name) (\(DeviceLabels.typeName(device.type)))" : device.name,
                room: device.room,
                type: device.type,
                capabilityNames: device.capabilityNames
            )
        }
        self.init(entries: entries)
    }

    private init(entries: [String: Entry]) {
        self.entries = entries
    }

    public func entry(_ id: String) -> Entry? {
        entries[id]
    }

    private struct NameKey: Hashable {
        var name: String
        var room: String?

        init(_ device: Device) {
            name = device.name.lowercased()
            room = device.room
        }
    }
}

/// Follows the hub for the canvas: the list once, then only `deviceAdded` (also sent for a rename, a room or a
/// type change) and `deviceRemoved`. State and reachability events are ignored, so they cost one `switch`.
/// A burst of events (HomeKit's first connect) is published once, after `coalesce`.
@MainActor
@Observable
public final class CanvasDeviceDirectory {
    public private(set) var names: CanvasDeviceNames = .notLoaded
    @ObservationIgnored private var devices: [DeviceID: Device] = [:]
    @ObservationIgnored private var publishTask: Task<Void, Never>?
    @ObservationIgnored private let coalesce: Duration

    public init(coalesce: Duration = .milliseconds(100)) {
        self.coalesce = coalesce
    }

    /// Waits for the hub (polling every `pollInterval`), lists its devices and follows its events until the
    /// calling task is cancelled.
    public func follow(
        pollInterval: Duration = .seconds(1),
        hub provider: @escaping @Sendable () async -> DeviceHub?
    ) async {
        var found: DeviceHub?
        while !Task.isCancelled {
            if let hub = await provider() {
                found = hub
                break
            }
            try? await Task.sleep(for: pollInterval)
        }
        guard let hub = found, !Task.isCancelled else { return }
        // Subscribe before listing so no change between the two is lost.
        let stream = await hub.events()
        await replace(hub.devices())
        for await event in stream {
            guard !Task.isCancelled else { break }
            handle(event)
        }
        publishTask?.cancel()
    }

    /// Sets the whole list and publishes at once (the first load, tests).
    func replace(_ list: [Device]) {
        devices = Dictionary(list.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
        publishNow()
    }

    func handle(_ event: DeviceEvent) {
        switch event {
        case let .deviceAdded(device):
            devices[device.id] = device
        case let .deviceRemoved(id):
            guard devices.removeValue(forKey: id) != nil else { return }
        case .stateChanged, .reachabilityChanged, .backendStateChanged:
            return
        }
        schedulePublish()
    }

    private func schedulePublish() {
        guard publishTask == nil else { return }
        publishTask = Task { [weak self, coalesce] in
            try? await Task.sleep(for: coalesce)
            guard !Task.isCancelled else { return }
            self?.publishNow()
        }
    }

    private func publishNow() {
        publishTask?.cancel()
        publishTask = nil
        let next = CanvasDeviceNames(devices: Array(devices.values))
        if next != names {
            names = next
        }
    }
}
