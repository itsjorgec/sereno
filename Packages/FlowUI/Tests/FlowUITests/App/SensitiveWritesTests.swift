// SensitiveWritesTests — the pure check behind the Touch ID prompt (ADR 0038 §2 rule 1, §4): which Device Actions
// count, and the product words the prompt names them with.

import DeviceKit
import FlowEngine
@testable import FlowUI
import Foundation
import Testing

@Suite("Sensitive writes (ADR 0038)")
struct SensitiveWritesTests {
    static let frontDoor = "homekit:A1:S1"
    static let backDoor = "homekit:A2:S2"
    static let garage = "homekit:A3:S3"
    static let blinds = "homekit:A4:S4"
    static let alarm = "homekit:A5:S5"

    static let types: [String: DeviceType] = [
        frontDoor: .lock, backDoor: .lock, garage: .garageDoor, blinds: .windowCovering, alarm: .securitySystem,
    ]
    static let names = [
        frontDoor: "Front Door", backDoor: "Back Door Lock", garage: "Garage Door", blinds: "Blinds", alarm: "Alarm",
    ]

    static func action(
        _ slug: Slug, _ config: [String: JSONValue], type: ActionType = .deviceAction, enabled: Bool = true
    ) -> Action {
        Action(slug: slug, type: type, name: slug.rawValue, config: config, enabled: enabled)
    }

    static func flow(_ actions: [Action]) -> Flow {
        Flow(slug: "night_lock", name: "Night lock", actions: actions)
    }

    static func find(_ actions: [Action]) -> [SensitiveWrite] {
        SensitiveWrites.find(in: flow(actions)) { types[$0] }
    }

    static func phrase(_ writes: [SensitiveWrite]) -> String? {
        SensitiveWrites.devicePhrase(writes) { names[$0] }
    }

    @Test("lock and security_system sets are found; the mode defaults to set")
    func locksAndAlarms() {
        let writes = Self.find([
            Self.action("lock", ["device_id": .string(Self.frontDoor), "capability": "lock", "value": "secured"]),
            Self.action("arm", [
                "mode": "set", "device_id": .string(Self.alarm), "capability": "security_system", "value": "away",
            ]),
        ])
        #expect(writes.map(\.capability) == ["lock", "security_system"])
        #expect(writes.map(\.target) == [.device(Self.frontDoor), .device(Self.alarm)])
    }

    @Test("a get is not a write")
    func getIsNotAWrite() {
        let writes = Self.find([
            Self.action("read", ["mode": "get", "device_id": .string(Self.frontDoor), "capability": "lock"]),
            Self.action("any", ["mode": "get", "device_id": "any", "capability": "lock"]),
        ])
        #expect(writes.isEmpty)
    }

    @Test("target_position counts only for a garage door or any device")
    func targetPosition() {
        let writes = Self.find([
            Self.action(
                "blinds",
                ["device_id": .string(Self.blinds), "capability": "target_position", "value": "open"]
            ),
            Self.action(
                "garage",
                ["device_id": .string(Self.garage), "capability": "target_position", "value": "open"]
            ),
            Self.action("unknown", ["device_id": "homekit:Z:Z", "capability": "target_position", "value": "open"]),
            Self.action("every", ["device_id": "any", "capability": "target_position", "value": "open"]),
        ])
        #expect(writes.map(\.target) == [.device(Self.garage), .anyDevice])
    }

    @Test("a custom characteristic write counts on a lock, alarm, garage door or any device, not on a light")
    func customCharacteristic() {
        let slug = "custom(E863F10A-079E-48FF-8F27-9C2605A29F52)"
        let writes = Self.find([
            Self.action("lock", ["device_id": .string(Self.frontDoor), "capability": .string(slug), "value": 1]),
            Self.action("alarm", ["device_id": .string(Self.alarm), "capability": .string(slug), "value": 1]),
            Self.action("garage", ["device_id": .string(Self.garage), "capability": .string(slug), "value": 1]),
            Self.action("blinds", ["device_id": .string(Self.blinds), "capability": .string(slug), "value": 1]),
            Self.action("unknown", ["device_id": "homekit:Z:Z", "capability": .string(slug), "value": 1]),
            Self.action("every", ["device_id": "any", "capability": .string(slug), "value": 1]),
            Self.action("read", ["mode": "get", "device_id": .string(Self.frontDoor), "capability": .string(slug)]),
        ])
        #expect(writes.map(\.target) == [
            .device(Self.frontDoor), .device(Self.alarm), .device(Self.garage), .anyDevice,
        ])
        #expect(Self.phrase([writes[0]]) == "a custom characteristic on Front Door (lock)")
        #expect(Self.phrase([writes[1]]) == "a custom characteristic on Alarm (security system)")
        #expect(Self.phrase([writes[3]]) == "a custom characteristic on any device")
    }

    @Test("a disabled node still counts; other capabilities and action types do not")
    func disabledNodeCounts() {
        let writes = Self.find([
            Self.action("off", ["device_id": .string(Self.frontDoor), "capability": "lock"], enabled: false),
            Self.action("lamp", ["device_id": .string(Self.blinds), "capability": "on_off", "value": true]),
            Self.action("http", ["url": "https://example.com", "capability": "lock"], type: .httpRequest),
        ])
        #expect(writes.count == 1)
        #expect(writes.first?.capability == "lock")
    }

    @Test("a Flow without a Device Action is empty")
    func noDeviceAction() {
        #expect(SensitiveWrites.find(in: UITest.chain()) { _ in nil }.isEmpty)
    }

    @Test("device_ids[] names every listed device once")
    func deviceList() {
        let writes = Self.find([
            Self.action("both", [
                "device_ids": [.string(Self.frontDoor), .string(Self.backDoor), .string(Self.frontDoor)],
                "capability": "lock", "value": "secured",
            ]),
        ])
        #expect(writes.map(\.target) == [.device(Self.frontDoor), .device(Self.backDoor)])
    }

    @Test("the reason names devices in product words, never an id")
    func productWords() {
        let lock = Self.find([Self.action("a", ["device_id": .string(Self.frontDoor), "capability": "lock"])])
        #expect(Self.phrase(lock) == "the Front Door lock")
        let named = Self.find([Self.action("a", ["device_id": .string(Self.backDoor), "capability": "lock"])])
        #expect(Self.phrase(named) == "the Back Door Lock", "a name that ends in its noun is not repeated")
        let garage = Self.find([
            Self.action("g", ["device_id": .string(Self.garage), "capability": "target_position"]),
        ])
        #expect(Self.phrase(garage) == "the Garage Door")
        let alarm = Self.find([Self.action("s", ["device_id": .string(Self.alarm), "capability": "security_system"])])
        #expect(Self.phrase(alarm) == "the Alarm security system")
        let three = Self.find([
            Self.action("a", ["device_ids": [.string(Self.frontDoor), .string(Self.backDoor)], "capability": "lock"]),
            Self.action("g", ["device_id": .string(Self.garage), "capability": "target_position"]),
        ])
        #expect(Self.phrase(three) == "the Front Door lock and 2 more")
        let unknown = Self.find([Self.action("u", ["device_id": "homekit:Z:Z", "capability": "lock"])])
        #expect(Self.phrase(unknown) == "a lock")
        let every = Self.find([Self.action("e", ["device_id": "any", "capability": "target_position"])])
        #expect(Self.phrase(every) == "every garage door")
        #expect(Self.phrase([]) == nil)
        #expect(SensitiveWrites.enableReason(flowName: "Night lock", devices: "the Front Door lock")
            == "enable “Night lock”, which controls the Front Door lock")
        #expect(SensitiveWrites.saveReason(flowName: "Night lock", devices: "the Front Door lock")
            == "save “Night lock” while it is enabled; it now controls the Front Door lock")
    }

    @Test("gained keeps only the writes the previous version did not have")
    func gained() {
        let lock = Self.action("a", ["device_id": .string(Self.frontDoor), "capability": "lock"])
        let garage = Self.action("g", ["device_id": .string(Self.garage), "capability": "target_position"])
        let before = Self.find([lock])
        let after = Self.find([lock, garage])
        #expect(SensitiveWrites.gained(in: after, over: before).map(\.capability) == ["target_position"])
        #expect(SensitiveWrites.gained(in: before, over: after).isEmpty)
        #expect(SensitiveWrites.gained(in: before, over: before).isEmpty)
    }
}
