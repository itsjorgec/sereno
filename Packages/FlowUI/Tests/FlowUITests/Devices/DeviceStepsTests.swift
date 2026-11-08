import DeviceKit
import FlowEngine
@testable import FlowUI
import Foundation
import Testing

/// D-114 (a device that rounds is not an error) and D-115 (controls take the device's min / max / step).
@MainActor
struct SliderStepsTests {
    private let fanRange = CapabilityRange(min: 0, max: 100, step: 25)

    @Test func aFanSliderStepsInTheDevicesStepAndMarksEachOne() {
        let scale = SliderScale(for: .fanSpeed, unit: "%", range: fanRange, temperatureUnit: .celsius)
        #expect(scale.range == 0 ... 100 && scale.step == 25)
        #expect(scale.snap(30) == 25)
        #expect(scale.snap(40) == 50)
        #expect(scale.snap(90) == 100, "within half a step of the end is the end")
        #expect(scale.stored(30) == 25, "what is asked for is what HomeKit will write")
        #expect(scale.tickFractions == [0, 0.25, 0.5, 0.75, 1])
    }

    @Test func aThreeSpeedFanReachesTheTop() {
        let scale = SliderScale(
            for: .fanSpeed, unit: "%", range: CapabilityRange(min: 0, max: 100, step: 33.3), temperatureUnit: .celsius
        )
        #expect(scale.snap(98) == 100)
        #expect(scale.snap(70) == 66.6)
        #expect(scale.tickFractions.count == 4)
        #expect(scale.tickFractions.last == 1)
    }

    @Test func theDevicesBoundsReplaceTheDefaults() {
        let scale = SliderScale(
            for: .colorTemperature, unit: "K", range: CapabilityRange(min: 2000, max: 6536), temperatureUnit: .celsius
        )
        #expect(scale.range == 2000 ... 6536)
        #expect(scale.step == 1 && scale.displayStep == nil && scale.tickFractions.isEmpty)
        let plain = SliderScale(for: .fanSpeed, unit: "%", temperatureUnit: .celsius)
        #expect(plain.range == 0 ... 100 && plain.step == 1 && plain.snap(33.4) == 33)
        #expect(plain.tickFractions.isEmpty, "no device step, no ticks")
    }

    @Test func aWiderDeviceRangeStopsAtTheCapabilityBounds() {
        // A write past 10 to 38 °C is refused (`validateWrite`), so the track never offers it.
        let scale = SliderScale(
            for: .targetTemperature, unit: "°C", range: CapabilityRange(min: 7, max: 40, step: 0.5),
            temperatureUnit: .celsius
        )
        #expect(scale.range == 10 ... 38)
        let narrower = SliderScale(
            for: .targetTemperature, unit: "°C", range: CapabilityRange(min: 16, max: 30), temperatureUnit: .celsius
        )
        #expect(narrower.range == 16 ... 30)
    }

    @Test func manyStepsDrawNoTicks() {
        let fine = SliderScale(for: .position, unit: "%", range: CapabilityRange(min: 0, max: 100, step: 1))
        #expect(fine.tickFractions.isEmpty)
        let twenty = SliderScale(for: .position, unit: "%", range: CapabilityRange(min: 0, max: 100, step: 5))
        #expect(twenty.tickFractions.count == 21, "twenty steps is the most that is marked")
    }

    @Test("the °F display step follows the device's °C step", arguments: [
        (0.1, 0.5), (0.25, 0.5), (0.5, 1.0), (1.0, 2.0), (2.5, 5.0), (10.0, 10.0),
    ])
    func fahrenheitStep(celsius: Double, fahrenheit: Double) {
        #expect(SliderScale.fahrenheitStep(forCelsiusStep: celsius) == fahrenheit)
    }

    @Test func anEcobeeSetPointReadsToTheDisplayStep() {
        // HomeKit holds 69.5 °F as 20.8 °C; converted back that is 69.44 °F.
        let range = CapabilityRange(min: 10, max: 38, step: 0.1)
        let scale = SliderScale(for: .targetTemperature, unit: "°C", range: range, temperatureUnit: .fahrenheit)
        #expect(scale.step == 0.5 && scale.displayStep == 0.5)
        #expect(scale.displayed(20.8) == 69.5)
        #expect(scale.range == 50 ... 100)
        #expect(scale.snap(69.7) == 69.5)
        #expect(scale.stored(69.5) == 20.8)
        #expect(scale.stored(70) == 21.1)
        let text = CapabilityRow.format(
            .number(20.8),
            for: .targetTemperature,
            range: range,
            temperatureUnit: .fahrenheit
        )
        #expect(text == "69.5 °F")
    }

    @Test func aHalfDegreeDeviceStepsInWholeFahrenheitAndWritesItsOwnStep() {
        let range = CapabilityRange(min: 10, max: 38, step: 0.5)
        let scale = SliderScale(for: .targetTemperature, unit: "°C", range: range, temperatureUnit: .fahrenheit)
        #expect(scale.step == 1)
        #expect(scale.stored(70) == 21, "21.1 °C snaps to the device's 0.5 °C step")
        #expect(scale.displayed(21) == 70)
        let celsius = SliderScale(for: .targetTemperature, unit: "°C", range: range, temperatureUnit: .celsius)
        #expect(celsius.step == 0.5 && celsius.snap(21.3) == 21.5 && celsius.displayed(21.5) == 21.5)
        #expect(celsius.tickFractions.isEmpty, "56 steps is too many to mark")
    }

    @Test func aTemperatureWithNoDeviceStepKeepsOneDecimal() {
        let scale = SliderScale(for: .targetTemperature, unit: "°C", temperatureUnit: .fahrenheit)
        #expect(scale.step == 1 && scale.displayStep == nil)
        #expect(abs(scale.displayed(20.8) - 69.44) < 1e-9)
        let text = CapabilityRow.format(
            .number(20.8), for: .targetTemperature, range: CapabilityRange(min: 10), temperatureUnit: .fahrenheit
        )
        #expect(text == "69.4 °F")
    }
}

@MainActor
struct RoundedVerificationTests {
    @Test func aNumberReadBackOtherThanWrittenIsRoundedNotAnError() {
        let state = VerifyState.verifying(expected: .number(30))
        #expect(VerifyTracker.finish(state, readBack: .number(25)) == .rounded(to: .number(25)))
        #expect(VerifyTracker.finish(state, readBack: .number(31)) == .verified(value: .number(31)), "±1 still matches")
        #expect(VerifyTracker.finish(state, readBack: nil) == .notVerified(readBack: nil))
        #expect(VerifyTracker.finish(state, readBack: .string("x")) == .notVerified(readBack: .string("x")))
        #expect(!VerifyState.rounded(to: .number(25)).isBusy)
    }

    @Test func roundedOnlyWhenTheValueMoved() {
        let state = VerifyState.verifying(expected: .number(30))
        #expect(VerifyTracker.finish(state, readBack: .number(25), previous: .number(0)) == .rounded(to: .number(25)))
        #expect(
            VerifyTracker.finish(state, readBack: .number(20), previous: .number(20)) == .notVerified(readBack: 20),
            "the device ignored the write"
        )
        #expect(
            VerifyTracker.finish(state, readBack: .number(21), previous: .number(20)) == .notVerified(readBack: 21),
            "within the tolerance of the old value is still the old value"
        )
        #expect(VerifyTracker.finish(state, readBack: .number(25), previous: nil) == .rounded(to: .number(25)))
        #expect(VerifyTracker.finish(state, readBack: .number(25)) == .rounded(to: .number(25)), "no previous: rounded")
        #expect(CapabilityRow.statusText(.notVerified(readBack: 20), for: .fanSpeed) == "Not verified · read back 20%")
    }

    @Test func theChangedCellSaysTheDeviceRoundedItInNeutralText() {
        let rounded = VerifyState.rounded(to: .number(25))
        #expect(CapabilityRow.statusText(rounded, for: .fanSpeed) == "Rounded to 25% by the device")
        #expect(CapabilityRow.statusTone(rounded) == .neutral)
        #expect(CapabilityRow.statusTone(.notVerified(readBack: nil)) == .warning)
        #expect(CapabilityRow.statusTone(.verified(value: .number(25))) == .success)
    }
}

@MainActor
struct WrittenValueVerificationTests {
    private func model(_ backend: SilentBackend) async -> DevicesModel {
        let hub = DeviceHub()
        await hub.register(backend)
        await hub.connectAll()
        let model = DevicesModel(
            hubProvider: { hub },
            defaults: UserDefaults(suiteName: "steps-tests-\(UUID().uuidString)") ?? UserDefaults(),
            pollInterval: .milliseconds(5),
            verifyDelay: .milliseconds(20)
        )
        model.start()
        await model.waitUntilLoaded()
        return model
    }

    /// The owner's fan (2026-11-07): asked for 30, HomeKit snaps to the 25 step and writes 25; the read-back is 25.
    @Test func aSnappedWriteVerifiesAgainstTheWrittenValue() async {
        let backend = SilentBackend(devices: [DeviceFixtures.fan])
        await backend.configure(writeStep: 25)
        let model = await model(backend)
        let id = DeviceFixtures.fan.id
        await model.write(.fanSpeed, 30, to: id)
        #expect(model.state(of: .fanSpeed, on: id) == .verified(value: .number(25)))
        #expect(model.displayedValue(of: .fanSpeed, on: id) == .number(25), "the knob shows what was written")
        #expect(await (try? backend.read(id, .fanSpeed)) == .number(25))
    }

    /// A device that reports no step but rounds on its own: written 30, read back 25.
    @Test func aDeviceThatRoundsOnItsOwnIsRounded() async {
        let backend = SilentBackend(devices: [DeviceFixtures.fan])
        await backend.configure(deviceStep: 25)
        let model = await model(backend)
        let id = DeviceFixtures.fan.id
        await model.write(.fanSpeed, 30, to: id)
        #expect(model.state(of: .fanSpeed, on: id) == .rounded(to: .number(25)))
        #expect(model.displayedValue(of: .fanSpeed, on: id) == .number(25), "the knob moves to the read-back")
    }

    /// A device that ignores the write: the read-back is the value it had before, so the write is not verified.
    @Test func aDeviceThatIgnoresTheWriteIsNotVerified() async {
        let backend = SilentBackend(devices: [DeviceFixtures.fan])
        await backend.configure(applyWrites: false)
        let model = await model(backend)
        let id = DeviceFixtures.fan.id
        await model.write(.fanSpeed, 30, to: id)
        #expect(model.state(of: .fanSpeed, on: id) == .notVerified(readBack: .number(50)))
        #expect(model.displayedValue(of: .fanSpeed, on: id) == .number(50))
    }

    @Test func aReleaseOfTheSameValueAfterASnappedWriteShowsTheWrittenValue() async {
        let backend = SilentBackend(devices: [DeviceFixtures.fan])
        await backend.configure(writeStep: 25)
        let model = await model(backend)
        let id = DeviceFixtures.fan.id
        model.set(.fanSpeed, 30, on: id)
        await model.settle(.fanSpeed, on: id)
        model.release(.fanSpeed, 30, on: id)
        let shown = model.displayedValue(of: .fanSpeed, on: id)
        #expect(shown == .number(25), "never the asked-for 30 once 25 was written")
        await model.settle(.fanSpeed, on: id)
        #expect(model.state(of: .fanSpeed, on: id) == .verified(value: .number(25)))
    }
}
