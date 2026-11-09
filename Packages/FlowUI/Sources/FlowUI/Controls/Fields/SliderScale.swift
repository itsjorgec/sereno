// SliderScale — the scale of a number slider, shared by the device page's slider (`NumberSlider`) and the Flow
// editor's "Set to" slider (`ValueSlider`): the device's own min / max / step (D-115), the display unit of a
// temperature (D-111) and the ticks. Pure, so `swift test` covers it.

import DeviceKit
import FlowEngine

/// A number slider's scale on the device page (D-111, D-115): temperatures are shown in the Mac's unit and written in
/// °C; every other number is shown as stored. The track is the device's own range (`Device.capabilityRanges`) where it
/// reported one, else the capability's bounds (`CapabilityRow.sliderRange`). A dragged value snaps to the step, counted
/// from the track's start, and within half a step of the end it is the end (`CapabilityRange.snapped`, the rule
/// HomeKit writes with). The step is the device's when it reported one, else 1 (whole numbers, as before).
///
/// Temperatures step in a display step derived from the device's °C step (``fahrenheitStep(forCelsiusStep:)``):
/// in °F it is the smallest of 0.5, 1, 2, 5, 10 °F not finer than the °C step converted (0.1 °C → 0.5 °F,
/// 0.25 °C → 0.5 °F, 0.5 °C → 1 °F, 1 °C → 2 °F); in °C it is the device's step itself. The track's ends round inward
/// to that step, so they always write a value inside the device's range, and the number beside the slider rounds to
/// it: a set-point HomeKit holds as 20.8 °C reads 69.5 °F, not 69.4 °F. With no device step a temperature steps in
/// whole display units and its number keeps one decimal.
///
/// The Flow editor's "Set to" slider uses the same scale when its Device Action names devices whose range is known
/// (``sharedRange(_:on:)``, 2026-11-09), and for every temperature with or without one (D-111 note 2026-11-09): the
/// slider and its number field then read in the display unit, and the value stored in the Flow stays in the stored
/// unit (°C to one decimal, percent).
///
/// Pure, so a later swap of the control view (stepper, segments) keeps the same numbers.
struct SliderScale: Equatable {
    /// The track in the unit shown.
    let range: ClosedRange<Double>
    /// The unit printed after the value ("°F", "%").
    let unit: String?
    /// The display unit of a temperature; `nil` for any other number.
    let temperature: TemperatureUnit?
    /// The step the slider moves in, in the unit shown.
    let step: Double
    /// The step the shown number rounds to; `nil` when the device reported no step (the number keeps one decimal).
    let displayStep: Double?
    /// The device's own range in the stored unit, which a written value is snapped into; `nil` when it reported none.
    let device: CapabilityRange?

    /// The most steps a slider marks with ticks (D-115); a finer step draws none.
    static let maxMarkedSteps = 20
    /// The display steps a °F slider may use, finest first.
    static let fahrenheitSteps: [Double] = [0.5, 1, 2, 5, 10]

    init(
        for capability: Capability,
        unit: String?,
        range device: CapabilityRange? = nil,
        temperatureUnit: TemperatureUnit = CapabilityValueFormatter.displayTemperatureUnit
    ) {
        let (low, high) = Self.track(for: capability, device: device)
        let deviceStep = device?.usableStep
        self.device = device
        guard CapabilityValueFormatter.isTemperature(capability) else {
            range = low ... high
            self.unit = unit
            temperature = nil
            step = deviceStep ?? 1
            displayStep = deviceStep
            return
        }
        let shownStep: Double = switch (deviceStep, temperatureUnit) {
        case (nil, _): 1
        case let (celsius?, .fahrenheit): Self.fahrenheitStep(forCelsiusStep: celsius)
        case let (celsius?, .celsius): celsius
        }
        let shownLow = Self.round(temperatureUnit.fromCelsius(low), to: shownStep, rule: .up)
        let shownHigh = Self.round(temperatureUnit.fromCelsius(high), to: shownStep, rule: .down)
        range = shownLow ... Swift.max(shownLow, shownHigh)
        self.unit = temperatureUnit.symbol
        temperature = temperatureUnit
        step = shownStep
        displayStep = deviceStep == nil ? nil : shownStep
    }

    /// The track in the stored unit: the device's own bounds where it reported them, else the capability's slider
    /// bounds, never past `Capability.valueKind`'s bounds (a write outside them is refused, `validateWrite`); a device
    /// range that leaves no track inside them falls back to the slider bounds.
    static func track(for capability: Capability, device: CapabilityRange?) -> (Double, Double) {
        let bounds = CapabilityRow.sliderRange(for: capability)
        var kindLow = -Double.infinity
        var kindHigh = Double.infinity
        if case let .number(_, min, max) = capability.valueKind {
            kindLow = min ?? kindLow
            kindHigh = max ?? kindHigh
        }
        let low = Swift.max(device?.min ?? bounds.lowerBound, kindLow)
        let high = Swift.min(device?.max ?? bounds.upperBound, kindHigh)
        return low <= high ? (low, high) : (bounds.lowerBound, bounds.upperBound)
    }

    /// The °F step a slider uses for a device whose set-point moves in `celsius` steps: the smallest of
    /// ``fahrenheitSteps`` at least as coarse as the step converted (`celsius` × 1.8), else the coarsest.
    static func fahrenheitStep(forCelsiusStep celsius: Double) -> Double {
        let converted = celsius * 9 / 5
        return fahrenheitSteps.first { $0 >= converted - 1e-9 } ?? fahrenheitSteps[fahrenheitSteps.count - 1]
    }

    /// A stored value as the slider shows it.
    func shown(_ stored: Double) -> Double {
        temperature?.fromCelsius(stored) ?? stored
    }

    /// A stored value as the number beside the slider reads it: rounded to the display step when there is one.
    func displayed(_ stored: Double) -> Double {
        roundedForDisplay(shown(stored))
    }

    /// A value in the unit shown, rounded to the display step when there is one (the "now" beside a slider).
    func roundedForDisplay(_ shown: Double) -> Double {
        guard let displayStep else { return shown }
        return Self.round(shown, to: displayStep, rule: .toNearestOrAwayFromZero)
    }

    /// A dragged slider value on the step, inside the track.
    func snap(_ shown: Double) -> Double {
        CapabilityRange(min: range.lowerBound, max: range.upperBound, step: step).snapped(shown)
    }

    /// A slider value as it is written: °C to one decimal for a temperature, as is otherwise; then on the device's
    /// own step and inside its range, so the value asked for is the value HomeKit will write.
    func stored(_ shown: Double) -> Double {
        let value = inStoredUnit(shown)
        return device?.snapped(value) ?? value
    }

    /// A value in the unit shown, converted to the stored unit only (°C to one decimal for a temperature), not
    /// snapped: what a number typed beside the slider stores, so typing is never rewritten under the cursor (the
    /// device rounds the number itself when it is written).
    func inStoredUnit(_ shown: Double) -> Double {
        guard let temperature else { return shown }
        return (temperature.toCelsius(shown) * 10).rounded() / 10
    }

    /// A value as the number beside a slider reads it: a number on a capability whose device reported a step rounds
    /// to the slider's display step ("69.5 °F"), anything else as
    /// ``DeviceValueFormatter/format(_:for:temperatureUnit:)``. The device page's Changed cell and the inspector's
    /// "Now" line for one device use it, so they agree with the slider.
    static func format(
        _ value: JSONValue,
        for capability: Capability,
        range: CapabilityRange?,
        temperatureUnit: TemperatureUnit = CapabilityValueFormatter.displayTemperatureUnit
    ) -> String {
        guard let range, let number = value.doubleValue, case let .number(unit, _, _) = capability.valueKind else {
            return DeviceValueFormatter.format(value, for: capability, temperatureUnit: temperatureUnit)
        }
        let scale = SliderScale(for: capability, unit: unit, range: range, temperatureUnit: temperatureUnit)
        guard scale.displayStep != nil else {
            return DeviceValueFormatter.format(value, for: capability, temperatureUnit: temperatureUnit)
        }
        let text = DeviceValueFormatter.numberText(scale.displayed(number))
        guard let shownUnit = scale.unit else { return text }
        return text + (shownUnit == "%" ? "%" : " " + shownUnit)
    }

    /// The range several devices share for `capability`, so one slider fits them all (the "Set to" of a Device
    /// Action that names several devices): the narrowest bounds (the highest minimum, the lowest maximum) and the
    /// coarsest step (a device with a finer step takes every value of the coarser one, rounding it itself if its
    /// steps do not line up). `nil` when `devices` is empty, when any of them reports no range for `capability`,
    /// or when the bounds leave nothing between them; the slider then keeps the capability's static bounds.
    static func sharedRange(_ capability: Capability, on devices: [Device]) -> CapabilityRange? {
        guard !devices.isEmpty else { return nil }
        let ranges = devices.compactMap { $0.range(of: capability) }
        guard ranges.count == devices.count else { return nil }
        let mins = ranges.compactMap(\.min)
        let maxes = ranges.compactMap(\.max)
        let shared = CapabilityRange(
            min: mins.max(), max: maxes.min(), step: ranges.compactMap(\.usableStep).max()
        )
        if let low = shared.min, let high = shared.max, low > high {
            return nil
        }
        return shared.isEmpty ? nil : shared
    }

    /// Where the ticks sit, as fractions of the track (0 the start, 1 the end): one at each step when the device
    /// reported a step and the track holds at most ``maxMarkedSteps`` of them; else none. The last tick is the end
    /// even when the span is not a whole number of steps (a 33.3 step ends at 100).
    var tickFractions: [Double] {
        let span = range.upperBound - range.lowerBound
        guard displayStep != nil, span > 0, step > 0, (span / step).rounded(.up) <= Double(Self.maxMarkedSteps)
        else { return [] }
        var fractions: [Double] = []
        var index = 0.0
        while index * step < span - step / 2 {
            fractions.append(index * step / span)
            index += 1
        }
        return fractions + [1]
    }

    private static func round(_ value: Double, to step: Double, rule: FloatingPointRoundingRule) -> Double {
        // Rounded to 1e-9 first so 69.5 / 0.5 does not land a hair under 139.
        ((((value / step) * 1e9).rounded() / 1e9).rounded(rule) * step * 1e9).rounded() / 1e9
    }
}
