import DeviceKit
import FlowEngine
@testable import FlowUI
import Foundation
import Testing

/// A switch or a choice is one user action with one final value (D-96): the controls send it through `release`, so
/// leaving Devices never drops it. Gates, no wall-clock assertions.
@MainActor
struct DiscreteControlWriteTests {
    private let lamp = DeviceFixtures.lamp.id

    private func model(_ backend: GatedBackend) async -> DevicesModel {
        let hub = DeviceHub()
        await hub.register(backend)
        await hub.connectAll()
        let model = DevicesModel(
            hubProvider: { hub },
            defaults: UserDefaults(suiteName: "discrete-\(UUID().uuidString)") ?? UserDefaults(),
            pollInterval: .milliseconds(5),
            verifyDelay: .zero,
            writeInterval: .zero
        )
        model.start()
        await model.waitUntilLoaded()
        return model
    }

    private func held(
        _ backend: GatedBackend,
        _ values: [JSONValue],
        sourceLocation: SourceLocation = #_sourceLocation
    ) async {
        await until("writes \(values) started, last held", sourceLocation: sourceLocation) {
            let started = await backend.started
            let held = await backend.held
            return started == values && held == 1
        }
    }

    private func drain(_ model: DevicesModel, _ backend: GatedBackend) async {
        await until("writes idle (pending: \(model.pending))") {
            await backend.open()
            return model.writesAreIdle
        }
    }

    @Test func aToggleWaitingBehindAWriteSurvivesLeavingDevices() async {
        let backend = GatedBackend(devices: DeviceFixtures.all)
        let model = await model(backend)
        // A (off) is in flight at the gate; the user flips the switch back on, then leaves the section.
        model.release(.onOff, false, on: lamp)
        await held(backend, [false])
        model.release(.onOff, true, on: lamp)
        #expect(model.displayedValue(of: .onOff, on: lamp) == true)
        model.stop()
        await backend.open()
        await held(backend, [false, true])
        await drain(model, backend)
        #expect(await backend.started == [false, true])
        #expect(await backend.written == [false, true])
        #expect(await backend.maxInFlight == 1)
        #expect(model.value(of: .onOff, on: lamp) == true)
    }

    @Test func aChoiceWaitingBehindAWriteSurvivesLeavingDevices() async {
        let backend = GatedBackend(devices: DeviceFixtures.all)
        let model = await model(backend)
        model.release(.brightness, 30, on: lamp)
        await held(backend, [30])
        model.release(.brightness, 70, on: lamp)
        model.stop()
        await backend.open()
        await held(backend, [30, 70])
        await drain(model, backend)
        #expect(await backend.written == [30, 70])
    }

    @Test func twoRapidTogglesEndWithTheDeviceOffAndNothingSentTwice() async {
        let backend = GatedBackend(devices: DeviceFixtures.all)
        let model = await model(backend)
        // The lamp starts on: on → off in quick succession; the first write is still in flight at the gate.
        model.release(.onOff, true, on: lamp)
        await held(backend, [true])
        model.release(.onOff, false, on: lamp)
        #expect(model.displayedValue(of: .onOff, on: lamp) == false)
        await backend.open()
        await held(backend, [true, false])
        await drain(model, backend)
        #expect(await backend.started == [true, false])
        #expect(await backend.maxInFlight == 1)
        #expect(model.value(of: .onOff, on: lamp) == false)
        #expect(model.displayedValue(of: .onOff, on: lamp) == false)
        #expect(model.pending.isEmpty)
    }

    // MARK: - Capability set v2 (ADR 0034)

    private static let thermostat = Device(
        id: DeviceID(backend: "homekit", accessory: "T", service: "1"), backend: "homekit", name: "Hall Thermostat",
        room: "Hall", type: .thermostat, capabilities: [.thermostatMode, .targetTemperature, .temperature],
        reachable: true, lastSeen: nil, state: ["thermostat_mode": "off", "target_temperature": 20, "temperature": 19]
    )

    @Test func aModeFromThePopupIsOneReleaseEachAndKeepsItsOrder() async {
        let backend = GatedBackend(devices: [Self.thermostat])
        let model = await model(backend)
        let id = Self.thermostat.id
        model.release(.thermostatMode, "heat", on: id)
        await held(backend, ["heat"])
        model.release(.thermostatMode, "cool", on: id)
        #expect(model.displayedValue(of: .thermostatMode, on: id) == "cool")
        await backend.open()
        await held(backend, ["heat", "cool"])
        await drain(model, backend)
        #expect(await backend.written == ["heat", "cool"])
        #expect(await backend.maxInFlight == 1)
    }

    @Test func aFahrenheitSliderWritesCelsius() async {
        let backend = GatedBackend(devices: [Self.thermostat])
        let model = await model(backend)
        let id = Self.thermostat.id
        let scale = SliderScale(for: .targetTemperature, unit: "°C", temperatureUnit: .fahrenheit)
        // The user drags to 70 °F and lets go: the device is asked for 21.1 °C, never 70.
        model.release(.targetTemperature, .number(scale.stored(70)), on: id)
        await held(backend, [21.1])
        await drain(model, backend)
        #expect(await backend.written == [21.1])
        #expect(model.value(of: .targetTemperature, on: id).flatMap(\.doubleValue).map(scale.shown)
            .map { ($0 * 10).rounded() / 10 } == 70)
    }

    @Test func theModelRefusesAReadOnlyControlAndAReportOnlyWord() {
        var fan = Self.thermostat
        fan.type = .fan
        fan.capabilities = [.fanDirection, .onOff]
        fan.readOnlyCapabilities = [.fanDirection]
        #expect(DevicesModel.writeProblem(.fanDirection, "clockwise", on: fan) == "Read only on this device.")
        #expect(DevicesModel.writeProblem(.onOff, true, on: fan) == nil)
        var heater = Self.thermostat
        heater.type = .heaterCooler
        #expect(DevicesModel.writeProblem(.thermostatMode, "off", on: heater) == "Invalid value.")
        #expect(DevicesModel.writeProblem(.thermostatMode, "off", on: Self.thermostat) == nil)
        var lock = Self.thermostat
        lock.type = .lock
        lock.capabilities = [.lock]
        #expect(DevicesModel.writeProblem(.lock, "jammed", on: lock) == "Invalid value.")
        #expect(DevicesModel.writeProblem(.temperature, 20, on: Self.thermostat) == "Not writable.")
        var away = Self.thermostat
        away.reachable = false
        #expect(DevicesModel.writeProblem(.thermostatMode, "heat", on: away) == "Device is unreachable.")
    }

    @Test func aReadOnlyReleaseIsNeverSent() async {
        var thermostat = Self.thermostat
        thermostat.readOnlyCapabilities = [.thermostatMode]
        let backend = GatedBackend(devices: [thermostat])
        let model = await model(backend)
        model.release(.thermostatMode, "heat", on: thermostat.id)
        #expect(model.state(of: .thermostatMode, on: thermostat.id) == .failed("Read only on this device."))
        await drain(model, backend)
        #expect(await backend.started.isEmpty)
    }
}
