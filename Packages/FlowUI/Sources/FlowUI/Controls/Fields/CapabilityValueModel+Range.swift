// CapabilityValueModel+Range — "Set to" with the devices' own range (D-115, extended to the inspector 2026-11-09)
// and every temperature in the Mac's unit (D-111 note 2026-11-09): the range the step's devices report or share, the
// device page's `SliderScale` for the slider, what the slider and the number field beside it write (°C to one
// decimal for a temperature), and the lines under the row in the display unit. Pure, so `swift test` covers it.

import DeviceKit
import FlowEngine

extension CapabilityValueModel {
    /// The range "Set to"'s slider takes for `capability` on the step's `selection`: the one device's range, or
    /// the range several devices share (``SliderScale/sharedRange(_:on:)``: narrowest bounds, coarsest step).
    /// `nil`, so the slider keeps the static bounds and whole steps, for "Any device", for no selection, while a
    /// chosen device is not in `devices` (the Home has not loaded, or it left) and when any device reports none.
    static func deviceRange(
        of capability: Capability?, selection: [String], devices: [Device]
    ) -> CapabilityRange? {
        guard let capability, !selection.isEmpty, !AnyDeviceChoice.isAny(selection) else { return nil }
        let chosen = selection.compactMap { id in devices.first { $0.id.rawValue == id } }
        guard chosen.count == selection.count else { return nil }
        return SliderScale.sharedRange(capability, on: chosen)
    }

    /// The device page's scale for a number `editor` with a slider: when the devices reported a `range`, and for
    /// every temperature (D-111, note 2026-11-09: "Set to" shows the Mac's unit whether or not a range is known;
    /// without one it steps in whole display units over the static bounds, as the device page does). `nil`
    /// otherwise: today's slider (static bounds, whole steps) for any other number without a range.
    static func scale(
        for editor: Editor,
        capability: Capability?,
        range: CapabilityRange?,
        temperatureUnit: TemperatureUnit = CapabilityValueFormatter.displayTemperatureUnit
    ) -> SliderScale? {
        guard let capability, case let .number(unit, _, track) = editor, track != nil,
              range != nil || CapabilityValueFormatter.isTemperature(capability)
        else { return nil }
        return SliderScale(for: capability, unit: unit, range: range, temperatureUnit: temperatureUnit)
    }

    /// The number the field beside a scaled slider shows for the stored `value`: the number the person typed while
    /// it still stores as `value` (so typing is never rewritten), else the stored value in the display unit,
    /// rounded to the display step, or to one decimal for a temperature whose device reported no step.
    static func shownNumber(_ value: JSONValue?, typed: Double?, scale: SliderScale) -> Double? {
        guard let stored = number(value) else { return nil }
        if let typed, scale.inStoredUnit(typed) == stored {
            return typed
        }
        let shown = scale.displayed(stored)
        guard scale.displayStep == nil, scale.temperature != nil else { return shown }
        return (shown * 10).rounded() / 10
    }

    /// What a scaled slider writes for its value `shown`: on the device's step and inside its range, °C to one
    /// decimal for a temperature.
    static func storedValue(fromSlider shown: Double, scale: SliderScale) -> JSONValue {
        .number(scale.stored(scale.snap(shown)))
    }

    /// What a number typed beside a scaled slider writes: converted to the stored unit only.
    static func storedValue(typed: Double?, scale: SliderScale) -> JSONValue? {
        typed.map { .number(scale.inStoredUnit($0)) }
    }

    /// The help line under a scaled slider: the track in the display unit, and what the mark is.
    static func help(scale: SliderScale, capability: Capability?, hasMark: Bool) -> String {
        let span = NumberRange(minimum: scale.range.lowerBound, maximum: scale.range.upperBound)
            .text(unit: scale.unit).map { $0 + "." } ?? ""
        let lead = capability == .colorTemperature ? "Lower is warmer. " : ""
        let mark = hasMark ? " The mark on the track is where the device is now." : ""
        return lead + span + mark
    }

    /// What is wrong with a stored literal under a scaled slider: not a number, or outside the devices' range (in
    /// the stored unit), said in the display unit.
    static func problem(_ value: JSONValue?, scale: SliderScale, capability: Capability) -> String? {
        guard let value, !value.isNull else { return nil }
        guard let number = value.doubleValue else {
            return "\u{201C}\(InspectorFieldCoding.literalText(value))\u{201D} is not a number. Enter one."
        }
        let (low, high) = SliderScale.track(for: capability, device: scale.device)
        guard number < low - 1e-9 || number > high + 1e-9 else { return nil }
        let from = NumberRange.number(scale.range.lowerBound)
        let upTo = NumberRange.number(scale.range.upperBound)
        return "Enter a number from \(from) to \(upTo)\(NumberRange.suffix(scale.unit))."
    }
}
