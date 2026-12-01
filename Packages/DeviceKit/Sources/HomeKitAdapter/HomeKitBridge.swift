// HomeKitBridge — the one main-actor object that touches HomeKit (ADR 0016, ADR 0017, ADR 0025 §1).
//
// `HMHomeManager` and its delegates are main-thread APIs. The bridge owns the manager, is the delegate of the
// manager, every home and every accessory, and turns each callback into a value-typed `BridgeEvent` on an
// ordered `AsyncStream` that `HomeKitAdapter` consumes. Everything the adapter asks of it (snapshot, subscribe,
// read, write) goes in and comes out as values: `HAPCharacteristicRef`, `JSONValue`, snapshots, error codes.
// No HomeKit object leaves this file.

#if canImport(HomeKit)
    import DeviceKit
    import FlowEngine
    import Foundation
    import HomeKit

    /// A HomeKit callback, as values.
    enum BridgeEvent: Sendable {
        case authorization(HomeKitSession.Authorization)
        /// Homes, rooms, accessories or services changed (or loaded for the first time): re-enumerate.
        case homesChanged
        case valueUpdated(HAPCharacteristicRef, JSONValue, at: Date)
        case reachability(accessory: String, reachable: Bool, at: Date)
    }

    /// A failed HomeKit call: its `NSError` domain and code, never the accessory's name.
    struct HomeKitFailure: Error, Sendable, Hashable {
        var domain: String
        var code: Int

        init(_ error: any Error) {
            let error = error as NSError
            domain = error.domain
            code = error.code
        }

        init(domain: String, code: Int) {
            self.domain = domain
            self.code = code
        }

        /// `HMErrorDomain` 4 / 54 / 88 / 101: the accessory (or the hub's link to it) is unreachable.
        var isUnreachable: Bool {
            let unreachable: [HMError.Code] = [
                .accessoryNotReachable, .communicationFailure,
                .bridgedAccessoryNotReachable, .accessoryCommunicationFailure,
            ]
            return domain == HMErrorDomain && unreachable.map(\.rawValue).contains(code)
        }

        /// "Not found in the current Home" (the characteristic vanished between snapshot and call).
        static let missing = HomeKitFailure(domain: "sereno.homekit", code: 404)

        /// A value that cannot be expressed as a HomeKit value.
        static let unencodable = HomeKitFailure(domain: "sereno.homekit", code: 422)
    }

    @MainActor
    final class HomeKitBridge: NSObject {
        /// Every HomeKit callback, in delivery order.
        nonisolated let events: AsyncStream<BridgeEvent>
        private nonisolated let sink: AsyncStream<BridgeEvent>.Continuation
        private var manager: HMHomeManager?
        private var accessories: [String: HMAccessory] = [:]

        override nonisolated init() {
            (events, sink) = AsyncStream.makeStream(of: BridgeEvent.self, bufferingPolicy: .unbounded)
            super.init()
        }

        /// Creates the `HMHomeManager` (which asks for Home access the first time) and becomes its delegate.
        func start() {
            guard manager == nil else { return }
            let manager = HMHomeManager()
            manager.delegate = self
            self.manager = manager
        }

        /// Snapshots every accessory of every home (ADR 0025 §2: all homes), each stamped with the home it was
        /// walked from (ADR 0041 §1), and every home, also an empty one; becomes each home's and accessory's
        /// delegate. An accessory listed by two homes keeps the first (de-duplication by accessory UUID).
        func snapshot() -> (accessories: [HAPAccessorySnapshot], homes: [HomeInfo]) {
            let homes = manager?.homes ?? []
            var byID: [String: HMAccessory] = [:]
            var snapshots: [HAPAccessorySnapshot] = []
            for home in homes {
                home.delegate = self
                let homeID = HomeID(home.uniqueIdentifier.uuidString)
                for accessory in home.accessories {
                    let uuid = accessory.uniqueIdentifier.uuidString
                    guard byID[uuid] == nil else { continue }
                    accessory.delegate = self
                    byID[uuid] = accessory
                    var snapshot = HomeKitValueCoding.snapshot(of: accessory)
                    snapshot.homeID = homeID
                    snapshot.homeName = home.name
                    snapshots.append(snapshot)
                }
            }
            accessories = byID
            return (snapshots, homes.map(HomeKitValueCoding.home(_:)))
        }

        /// Enables notifications on each characteristic, concurrently. The result has one entry per ref.
        func enableNotifications(_ refs: [HAPCharacteristicRef]) async
            -> [HAPCharacteristicRef: Result<JSONValue, HomeKitFailure>]
        {
            await perform(.subscribe, on: refs)
        }

        /// Reads each characteristic from the accessory (`readValue`), concurrently.
        func read(_ refs: [HAPCharacteristicRef]) async -> [HAPCharacteristicRef: Result<JSONValue, HomeKitFailure>] {
            await perform(.read, on: refs)
        }

        /// Writes one characteristic. Never called by the read-only probe (checkpoint (d)).
        func write(_ value: JSONValue, to ref: HAPCharacteristicRef) async throws(HomeKitFailure) {
            guard let characteristic = characteristic(ref) else { throw .missing }
            guard let encoded = HomeKitValueCoding.object(value) else { throw .unencodable }
            do {
                try await characteristic.writeValue(encoded)
            } catch {
                throw HomeKitFailure(error)
            }
        }

        private func characteristic(_ ref: HAPCharacteristicRef) -> HMCharacteristic? {
            let service = accessories[ref.accessory]?.services.first { $0.uniqueIdentifier.uuidString == ref.service }
            return service?.characteristics.first { $0.characteristicType.uppercased() == ref.characteristic }
        }

        private enum Operation {
            case subscribe
            case read
        }

        private func perform(
            _ operation: Operation,
            on refs: [HAPCharacteristicRef]
        ) async -> [HAPCharacteristicRef: Result<JSONValue, HomeKitFailure>] {
            let targets = refs.map { ($0, characteristic($0)) }
            return await withTaskGroup(of: (HAPCharacteristicRef, Result<JSONValue, HomeKitFailure>).self) { group in
                for target in targets {
                    group.addTask { await (target.0, Self.run(operation, on: target.1)) }
                }
                var results: [HAPCharacteristicRef: Result<JSONValue, HomeKitFailure>] = [:]
                for await (ref, result) in group {
                    results[ref] = result
                }
                return results
            }
        }

        private static func run(
            _ operation: Operation,
            on characteristic: HMCharacteristic?
        ) async -> Result<JSONValue, HomeKitFailure> {
            guard let characteristic else { return .failure(.missing) }
            do {
                switch operation {
                case .subscribe:
                    try await characteristic.enableNotification(true)
                    return .success(.null)
                case .read:
                    try await characteristic.readValue()
                    return .success(HomeKitValueCoding.json(characteristic.value))
                }
            } catch {
                return .failure(HomeKitFailure(error))
            }
        }
    }

    // MARK: - Delegates (HomeKit calls these on the main thread; they only read values and yield)

    extension HomeKitBridge: HMHomeManagerDelegate {
        /// `didUpdate status` fires only when the status changes; an already-authorized launch learns it here.
        nonisolated func homeManagerDidUpdateHomes(_ manager: HMHomeManager) {
            sink.yield(.authorization(HomeKitValueCoding.authorization(manager.authorizationStatus)))
            sink.yield(.homesChanged)
        }

        nonisolated func homeManager(_: HMHomeManager, didUpdate status: HMHomeManagerAuthorizationStatus) {
            sink.yield(.authorization(HomeKitValueCoding.authorization(status)))
        }

        nonisolated func homeManager(_: HMHomeManager, didAdd _: HMHome) {
            sink.yield(.homesChanged)
        }

        nonisolated func homeManager(_: HMHomeManager, didRemove _: HMHome) {
            sink.yield(.homesChanged)
        }

        nonisolated func homeManagerDidUpdatePrimaryHome(_: HMHomeManager) {
            sink.yield(.homesChanged)
        }
    }

    extension HomeKitBridge: HMHomeDelegate {
        nonisolated func homeDidUpdateName(_: HMHome) {
            sink.yield(.homesChanged)
        }

        /// The user became (or stopped being) an administrator of a shared home (ADR 0041 open question 2).
        nonisolated func homeDidUpdateAccessControl(forCurrentUser _: HMHome) {
            sink.yield(.homesChanged)
        }

        nonisolated func home(_: HMHome, didAdd _: HMAccessory) {
            sink.yield(.homesChanged)
        }

        nonisolated func home(_: HMHome, didRemove _: HMAccessory) {
            sink.yield(.homesChanged)
        }

        nonisolated func home(_: HMHome, didUpdate _: HMRoom, for _: HMAccessory) {
            sink.yield(.homesChanged)
        }

        nonisolated func home(_: HMHome, didUpdateNameFor _: HMRoom) {
            sink.yield(.homesChanged)
        }
    }

    extension HomeKitBridge: HMAccessoryDelegate {
        nonisolated func accessory(
            _ accessory: HMAccessory,
            service: HMService,
            didUpdateValueFor characteristic: HMCharacteristic
        ) {
            let ref = HAPCharacteristicRef(
                accessory: accessory.uniqueIdentifier.uuidString,
                service: service.uniqueIdentifier.uuidString,
                characteristic: characteristic.characteristicType
            )
            sink.yield(.valueUpdated(ref, HomeKitValueCoding.json(characteristic.value), at: Date()))
        }

        nonisolated func accessoryDidUpdateReachability(_ accessory: HMAccessory) {
            let uuid = accessory.uniqueIdentifier.uuidString
            sink.yield(.reachability(accessory: uuid, reachable: accessory.isReachable, at: Date()))
        }

        nonisolated func accessoryDidUpdateName(_: HMAccessory) {
            sink.yield(.homesChanged)
        }

        nonisolated func accessory(_: HMAccessory, didUpdateNameFor _: HMService) {
            sink.yield(.homesChanged)
        }

        nonisolated func accessoryDidUpdateServices(_: HMAccessory) {
            sink.yield(.homesChanged)
        }

        /// A firmware update: re-enumerate, so the device's `hardware` carries the new version.
        nonisolated func accessory(_: HMAccessory, didUpdateFirmwareVersion _: String) {
            sink.yield(.homesChanged)
        }
    }
#endif
