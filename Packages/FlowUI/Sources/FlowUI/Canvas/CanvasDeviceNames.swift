// CanvasDeviceNames — what node text needs to know about the Home's devices (D-93, PRD §11.2): each device's
// name, room, type and HomeKit's own capability names, looked up by id in O(1). Live values are left out on
// purpose: the canvas shows what the Flow will do, not what the Home is doing, so a state change never touches
// node text. `CanvasDeviceDirectory` keeps one current copy by following the hub's add/remove events and
// whether the Home has answered (`HomeAnswer`, the inspector's rule).

import DeviceKit
import FlowEngine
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

    /// Whether the Home has answered, so an absent device reads "Missing device" (D-93). Set explicitly, never
    /// from the list's size: HomeKit connects ~8 s after launch and the hub is empty until then (the 7c.7 rule),
    /// but an empty Home, or one whose access was refused, has answered with no devices.
    public let isLoaded: Bool

    /// The owner's custom capability aliases the devices carry (ADR 0037, D-132), one per characteristic: node text
    /// names a custom capability by its alias. Part of `Hashable`, so a renamed alias redraws the nodes.
    public let aliases: CapabilityAliasTable

    /// The approval channels on this Mac by slug, for the Approval node's line (D-142). Not a device fact, but node
    /// text reads it the same way and redraws when it changes, so it travels with the device lookup.
    public var approvalChannels = ApprovalChannelNames.notLoaded

    /// This lookup with `channels` for the Approval node's line.
    public func with(approvalChannels channels: ApprovalChannelNames) -> CanvasDeviceNames {
        var copy = self
        copy.approvalChannels = channels
        return copy
    }

    /// Before the Home has answered: nodes show the capability part only (D-93).
    /// The scripts folder's commands (ADR 0042 §7) for the Run Command node's line and warning (D-168, D-169);
    /// `nil` until read.
    public var commands: CommandCatalogSnapshot?

    public func with(commands catalog: CommandCatalogSnapshot?) -> CanvasDeviceNames {
        var copy = self
        copy.commands = catalog
        return copy
    }

    /// The Webhook trigger's footer while its test listener runs (D-180, "Listening · 6 min left · 4 requests"), by
    /// slug. Not a device fact either; it travels here so a change redraws only that node.
    public var listenFooters: [Slug: String] = [:]

    public func with(listenFooters footers: [Slug: String]) -> CanvasDeviceNames {
        var copy = self
        copy.listenFooters = footers
        return copy
    }

    public static let notLoaded = CanvasDeviceNames(entries: [:], isLoaded: false, aliases: .empty)

    /// The lookup over `devices`; `isLoaded` says whether the Home has answered (a list in hand usually has).
    public init(devices: [Device], isLoaded: Bool = true) {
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
        let aliases = CapabilityAliasTable(devices.flatMap { Array($0.capabilityAliases.values) })
        self.init(entries: entries, isLoaded: isLoaded, aliases: aliases)
    }

    private init(entries: [String: Entry], isLoaded: Bool, aliases: CapabilityAliasTable) {
        self.entries = entries
        self.isLoaded = isLoaded
        self.aliases = aliases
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

/// Follows the hub for the canvas: the list and whether the Home has answered once, then only `deviceAdded` (also
/// sent for a rename, a room or a type change), `deviceRemoved` and the backend state change that first answers
/// (`HomeAnswer`). State and reachability events are ignored, so they cost one `switch`. A burst of events
/// (HomeKit's first connect) is published once, after `coalesce`.
@MainActor
@Observable
public final class CanvasDeviceDirectory {
    public private(set) var names: CanvasDeviceNames = .notLoaded
    @ObservationIgnored private var devices: [DeviceID: Device] = [:]
    @ObservationIgnored private var homeAnswered = false
    /// How many times `names` has changed (tests: a flip of the loaded flag republishes once).
    @ObservationIgnored private(set) var publishCount = 0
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
        if await HomeAnswer.hasAnswered(hub) {
            homeAnswered = true
        }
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
        flush()
    }

    func handle(_ event: DeviceEvent) {
        switch event {
        case let .deviceAdded(device):
            devices[device.id] = device
        case let .deviceRemoved(id):
            guard devices.removeValue(forKey: id) != nil else { return }
        case let .backendStateChanged(_, state):
            guard !homeAnswered, HomeAnswer.hasAnswered(after: state) else { return }
            homeAnswered = true
        case .stateChanged, .reachabilityChanged:
            return
        }
        schedulePublish()
    }

    private func schedulePublish() {
        guard publishTask == nil else { return }
        publishTask = Task { [weak self, coalesce] in
            try? await Task.sleep(for: coalesce)
            guard !Task.isCancelled else { return }
            self?.flush()
        }
    }

    /// Whether a coalesced publish is waiting (tests: a reading schedules none).
    var isPublishPending: Bool {
        publishTask != nil
    }

    /// Publishes whatever is pending now (the end of a coalescing window, the first load, tests).
    func flush() {
        publishTask?.cancel()
        publishTask = nil
        // A list in hand counts as an answer too (as the inspector's field does), so nothing regresses when a
        // backend lists devices before it reports its state.
        let next = CanvasDeviceNames(devices: Array(devices.values), isLoaded: homeAnswered || !devices.isEmpty)
        if next != names {
            names = next
            publishCount += 1
        }
    }
}
