// DeviceConditionWording — the one source of the Device Event trigger's condition words (D-92, D-93): the
// canvas node text ("Humidity rises above 60%") and the inspector's "Fires when" choices ("It rises above") both
// read their phrases here, and the inspector's form model (`DeviceConditionForm`) offers only the conditions that
// fit the capability's kind of value (`mockups/06-flow-device-config.html` `condition`). UIKit- and SwiftUI-free.
// What is stored is unchanged: one of `DeviceEventConfig.Condition`'s seven raw values and `value`.

import DeviceKit
import FlowEngine
import Foundation

/// The words for one stored condition, shared by the canvas and the inspector.
public enum DeviceConditionWording {
    public typealias Condition = DeviceEventConfig.Condition

    /// The verb phrase after the capability's name on the canvas and after "It" in the form: "changes",
    /// "becomes", "is above", "is below", "is between", "rises above", "drops below".
    public static func phrase(_ condition: Condition) -> String {
        switch condition {
        case .changed: "changes"
        case .equals: "becomes"
        case .greaterThan: "is above"
        case .lessThan: "is below"
        case .between: "is between"
        case .crossesAbove: "rises above"
        case .crossesBelow: "drops below"
        }
    }

    /// "is between 40% and 60%" (canvas) for two formatted bounds.
    public static func between(_ low: String, _ high: String) -> String {
        phrase(.between) + " " + low + " and " + high
    }

    /// The choice's title in the form for a capability of `kind` (D-92: in the capability's words).
    public static func title(_ condition: Condition, kind: DeviceConditionKind) -> String {
        switch (kind, condition) {
        case (.button, .changed): "It is pressed"
        case (.button, .equals): "It sends exactly"
        case (.number, .equals), (.other, .equals): "It " + phrase(.equals) + " exactly"
        default: "It " + phrase(condition)
        }
    }

    /// How often a number condition fires, shown beside its title in the list (mockup `numMenu`).
    public static func detail(_ condition: Condition) -> String {
        switch condition {
        case .changed: "any new value"
        case .crossesAbove: "once, on the way up"
        case .crossesBelow: "once, on the way down"
        case .greaterThan: "every change while above"
        case .lessThan: "every change while below"
        case .between: "every change while inside"
        case .equals: "one value"
        }
    }

    /// A value as the Devices section and the canvas write it ("60%", "21 °C", "Secured"); a template as written.
    public static func valueText(_ value: JSONValue, capability: Capability?) -> String {
        if let text = value.stringValue, Template.containsExpression(text) {
            return text
        }
        guard let capability else { return InspectorFieldCoding.literalText(value) }
        return DeviceValueFormatter.format(value, for: capability)
    }
}

/// What kind of value a capability has, as the trigger form groups them (mockup `condMap`).
public enum DeviceConditionKind: Sendable, Hashable {
    /// No capability chosen yet.
    case unchosen
    /// Motion, On / off, Occupancy, Leak, Smoke: the "on" and "off" words.
    case onOff(on: String, off: String)
    /// Lock, Contact, positions, Air quality, Power state: the raw states.
    case states([String])
    /// Brightness, Temperature, Humidity, …: the unit and the accepted range.
    case number(unit: String?, range: NumberRange?)
    /// A colour (an object value).
    case color
    /// A button: an event, not a state.
    case button
    /// An Other characteristic, or a capability Sereno does not know: every condition, the value as typed.
    case other

    public init(_ capability: Capability?) {
        guard let capability else {
            self = .unchosen
            return
        }
        switch capability.valueKind {
        case .boolean:
            self = .onOff(
                on: DeviceValueFormatter.format(.bool(true), for: capability),
                off: DeviceValueFormatter.format(.bool(false), for: capability)
            )
        case let .enumeration(values): self = .states(values)
        case let .number(unit, min, max): self = .number(unit: unit, range: Self.range(unit: unit, min: min, max: max))
        case .object: self = .color
        case .event: self = .button
        case .any: self = .other
        }
    }

    /// The bounds a threshold is checked against: the capability's own, else 0 to 100 for a percentage.
    static func range(unit: String?, min: Double?, max: Double?) -> NumberRange? {
        if min != nil || max != nil {
            return NumberRange(minimum: min, maximum: max)
        }
        return unit == "%" ? NumberRange(minimum: 0, maximum: 100) : nil
    }

    /// The stored conditions offered, in the mockup's order.
    public var conditions: [DeviceEventConfig.Condition] {
        switch self {
        case .unchosen, .color: [.changed]
        case .onOff, .states: [.changed, .equals]
        case .button: [.changed, .equals]
        case .number, .other: [.changed, .crossesAbove, .crossesBelow, .greaterThan, .lessThan, .between, .equals]
        }
    }

    /// The values folded into an "equals" choice (D-92: on/off, named states and press types need no second
    /// field).
    public var foldedValues: [JSONValue]? {
        switch self {
        case .onOff: [.bool(true), .bool(false)]
        case let .states(values): values.map(JSONValue.string)
        case .button: Self.pressTypes.map { .object(["press": .string($0)]) }
        default: nil
        }
    }

    /// What HomeKit's adapter sends for a button press (`HomeKitValues.swift` `pressLabels`, internal to
    /// DeviceKit): `{ "press": "single" | "double" | "long" }`.
    public static let pressTypes = ["single", "double", "long"]

    /// The press type of a folded button value (`{ "press": "double" }` → `double`).
    static func pressType(_ value: JSONValue) -> String? {
        value.objectValue?["press"]?.stringValue.flatMap { pressTypes.contains($0) ? $0 : nil }
    }

    /// Two or three choices read as segments (on/off and two named states); longer lists are a popup.
    public var usesSegments: Bool {
        switch self {
        case .onOff: true
        case let .states(values): values.count == 2
        default: false
        }
    }

    /// The unit a threshold carries, if any.
    public var unit: String? {
        if case let .number(unit, _) = self {
            return unit
        }
        return nil
    }

    /// The range a threshold is checked against, if any.
    public var range: NumberRange? {
        if case let .number(_, range) = self {
            return range
        }
        return nil
    }

    /// "which is on or off", for the line under a stored condition that does not fit.
    var description: String {
        switch self {
        case .unchosen: "which is not chosen yet"
        case .onOff: "which is on or off"
        case .states: "which has named states"
        case .number: "which is a number"
        case .color: "which is a color"
        case .button: "which is a button press"
        case .other: "whose kind of value Sereno does not know"
        }
    }
}

/// One entry of the "Fires when" list: a stored condition, with its value when the value is folded in.
public struct DeviceConditionChoice: Sendable, Hashable, Identifiable {
    /// The condition's raw value, or `equals <literal>` for a folded value (`equals true`, `equals secured`).
    public var id: String
    public var title: String
    /// How often it fires (numbers only).
    public var detail: String?
    /// The stored condition, as written (an unknown raw value stays as it is).
    public var condition: String
    /// The folded value, for an on/off or named-state choice.
    public var value: JSONValue?
    /// `false` for a stored condition the capability's kind does not offer (shown, marked, never rewritten).
    public var fits: Bool

    public static func id(condition: String, value: JSONValue?) -> String {
        guard let value else { return condition }
        return condition + " " + InspectorFieldCoding.literalText(value)
    }
}

/// The trigger's "Fires when" group for one config: the offered choices, the stored one, its value input, the
/// line under it and the edits a choice makes (D-92). Built from the config alone: a capability's kind does not
/// depend on the device, so "Any device" gets the same list as one device.
public struct DeviceConditionForm: Sendable, Hashable {
    /// The value control beside the condition.
    public enum ValueInput: Sendable, Hashable {
        /// No value: "It changes", or the value is folded into the choice.
        case none
        /// One number with the unit ("Threshold").
        case threshold
        /// Two numbers, low and high ("Range").
        case range
        /// One number for "becomes exactly".
        case exactly
        /// A value typed as it is (a button's text, an Other characteristic, a stored condition that does not
        /// fit).
        case text
    }

    /// Who the summary speaks of.
    public enum Subject: Sendable, Hashable {
        case device(String)
        case anyDevice
        case unnamed
    }

    public var capability: Capability?
    public var capabilityName: String
    public var kind: DeviceConditionKind
    public var choices: [DeviceConditionChoice]
    public var selected: DeviceConditionChoice
    /// The stored value (`nil` when absent or `null`).
    public var value: JSONValue?

    public init(config: [String: JSONValue], capabilityNames: [String: String] = [:]) {
        let raw = config["capability"]?.stringValue?.trimmingCharacters(in: .whitespaces) ?? ""
        let capability = Capability(string: raw)
        let kind: DeviceConditionKind = raw.isEmpty ? .unchosen : capability.map { DeviceConditionKind($0) } ?? .other
        let value = config["value"].flatMap { $0.isNull ? nil : $0 }
        var choices = Self.offered(kind: kind, capability: capability)
        let condition = config["condition"]?.stringValue ?? DeviceEventConfig.Condition.changed.rawValue
        let folded = condition == DeviceEventConfig.Condition.equals.rawValue && kind.foldedValues != nil
        let id = DeviceConditionChoice.id(condition: condition, value: folded ? value : nil)
        // A button's "It sends exactly" holds any value that is not one of the press types.
        let unfolded = kind == .button ? choices.first { $0.id == condition && $0.value == nil } : nil
        let selected: DeviceConditionChoice
        if let match = choices.first(where: { $0.id == id }) ?? unfolded {
            selected = match
        } else {
            selected = Self.storedChoice(
                condition: condition, id: id, kind: kind, folded: folded ? value : nil, capability: capability
            )
            choices.append(selected)
        }
        self.capability = capability
        capabilityName = capability?.displayName(in: capabilityNames) ?? raw
        self.kind = kind
        self.value = value
        self.choices = choices
        self.selected = selected
    }

    static func offered(kind: DeviceConditionKind, capability: Capability?) -> [DeviceConditionChoice] {
        kind.conditions.flatMap { condition -> [DeviceConditionChoice] in
            if condition == .equals, let values = kind.foldedValues {
                let folded = values.map { value in
                    DeviceConditionChoice(
                        id: DeviceConditionChoice.id(condition: condition.rawValue, value: value),
                        title: foldedTitle(value, kind: kind, capability: capability),
                        condition: condition.rawValue, value: value, fits: true
                    )
                }
                guard kind == .button else { return folded }
                // A button may send something else on another backend: "It sends exactly" keeps a typed value.
                return folded + [DeviceConditionChoice(
                    id: condition.rawValue, title: DeviceConditionWording.title(condition, kind: kind),
                    condition: condition.rawValue, fits: true
                )]
            }
            let isNumber = if case .number = kind {
                true
            } else {
                kind == .other
            }
            let title = condition == .changed && kind.usesSegments
                ? "Any change" : DeviceConditionWording.title(condition, kind: kind)
            return [DeviceConditionChoice(
                id: condition.rawValue, title: title,
                detail: isNumber ? DeviceConditionWording.detail(condition) : nil,
                condition: condition.rawValue, fits: true
            )]
        }
    }

    /// "Motion" and "Open" as segments, "It becomes Secured" in a list, "Single press" for a button.
    static func foldedTitle(_ value: JSONValue, kind: DeviceConditionKind, capability: Capability?) -> String {
        if kind == .button, let press = DeviceConditionKind.pressType(value) {
            return press.prefix(1).uppercased() + press.dropFirst() + " press"
        }
        let word = DeviceConditionWording.valueText(value, capability: capability)
        return kind.usesSegments ? word : "It becomes " + word
    }

    /// The stored condition the kind does not offer, titled in plain words and marked. Before a capability is
    /// chosen nothing can be judged, so it is listed without the mark.
    static func storedChoice(
        condition: String, id: String, kind: DeviceConditionKind, folded: JSONValue?, capability: Capability?
    ) -> DeviceConditionChoice {
        var title = DeviceEventConfig.Condition(rawValue: condition).map {
            DeviceConditionWording.title($0, kind: .number(unit: nil, range: nil))
        } ?? "\u{201C}" + condition + "\u{201D}"
        if let folded {
            title = "It becomes " + DeviceConditionWording.valueText(folded, capability: capability)
        }
        let fits = kind == .unchosen
        return DeviceConditionChoice(
            id: id, title: fits ? title : title + " (does not fit)", condition: condition, value: folded, fits: fits
        )
    }

    // MARK: - Reading

    /// The stored condition, `nil` when it is not one of the seven.
    public var condition: DeviceEventConfig.Condition? {
        DeviceEventConfig.Condition(rawValue: selected.condition)
    }

    /// The value control for the stored choice.
    public var valueInput: ValueInput {
        guard let condition, condition != .changed else {
            return selected.condition == DeviceEventConfig.Condition.changed.rawValue ? .none : .text
        }
        guard selected.fits, kind != .unchosen else { return .text }
        if selected.value != nil {
            return .none
        }
        return Self.input(for: condition, kind: kind)
    }

    static func input(for condition: DeviceEventConfig.Condition, kind: DeviceConditionKind) -> ValueInput {
        switch (kind, condition) {
        case (_, .changed): .none
        case (.button, _): .text
        case (.other, .equals): .text
        case (_, .between): .range
        case (_, .equals): .exactly
        default: .threshold
        }
    }

    /// The line under a stored condition that does not fit the capability; the stored condition is never
    /// rewritten, so the Flow keeps running as saved until another condition is chosen.
    public var warning: String? {
        guard !selected.fits else { return nil }
        let title = selected.title.replacingOccurrences(of: " (does not fit)", with: "")
        return "\u{201C}\(title)\u{201D} does not fit \(capabilityName), \(kind.description). The Flow still uses it "
            + "as saved; choosing another condition replaces it."
    }

    /// "Only if changed" does not apply to a button: every press starts the Flow (DeviceKit `fires`).
    public var onlyIfChangedApplies: Bool {
        kind != .button
    }

    // MARK: - Writing

    /// The config edits for choosing `id`: the condition, the folded value, and the value kept only when it
    /// still fits the new choice's input (a number for a threshold, a pair for a range); "changes" clears it.
    public func edits(choosing id: String) -> [String: JSONValue?] {
        guard let choice = choices.first(where: { $0.id == id }) else {
            return ["condition": .string(id)]
        }
        if choice.id == selected.id {
            return ["condition": .string(choice.condition)]
        }
        var edits: [String: JSONValue?] = ["condition": .string(choice.condition)]
        if let folded = choice.value {
            edits["value"] = .some(folded)
            return edits
        }
        guard let condition = DeviceEventConfig.Condition(rawValue: choice.condition) else { return edits }
        if !Self.keeps(value, for: Self.input(for: condition, kind: kind)) {
            edits["value"] = .some(InspectorFieldCoding.removal)
        }
        return edits
    }

    /// The edits for every choice, by id (for ``FieldSchema/optionEdits``).
    public var choiceEdits: [String: [String: JSONValue?]] {
        Dictionary(uniqueKeysWithValues: choices.map { ($0.id, edits(choosing: $0.id)) })
    }

    static func keeps(_ value: JSONValue?, for input: ValueInput) -> Bool {
        guard let value else { return true }
        if CapabilityValueModel.isTemplate(value) {
            return input != .none
        }
        switch input {
        case .none: return false
        case .threshold, .exactly: return value.doubleValue != nil
        case .range: return value.arrayValue?.count == 2
        case .text: return value.arrayValue == nil && value.objectValue == nil
        }
    }

    // MARK: - Summary

    /// One sentence saying when the Flow starts (D-92), in the capability's words; `nil` while a value is
    /// missing or not usable, for a stored condition that does not fit, and before a capability is chosen.
    /// `now` adds where the reading is now, when the caller knows it.
    public func summary(subject: Subject, now: JSONValue? = nil) -> String? {
        guard selected.fits, kind != .unchosen, let condition else { return nil }
        let device = switch subject {
        case let .device(name): name
        case .anyDevice: "any device"
        case .unnamed: "the device"
        }
        if kind == .button {
            return buttonSummary(condition, subject: subject, device: device)
        }
        if let folded = selected.value {
            return stateSummary(folded, device: device)
        }
        if condition == .changed {
            return capability == .onOff
                ? "Starts the Flow each time \(device) turns on or off."
                : "Starts the Flow each time \(reading) of \(device) changes."
        }
        let noun = subject == .anyDevice ? reading + " of any device" : reading
        if condition == .between {
            return rangeSummary(noun: noun, now: now)
        }
        return numberSummary(condition, noun: noun, now: now)
    }

    /// "turns on", "reports motion", "becomes unsecured".
    private func stateSummary(_ folded: JSONValue, device: String) -> String {
        let word = DeviceConditionWording.valueText(folded, capability: capability).lowercased()
        if capability == .onOff {
            return "Starts the Flow when \(device) turns \(word)."
        }
        let verb = if case .onOff = kind {
            "reports"
        } else {
            "becomes"
        }
        return "Starts the Flow when \(device) \(verb) \(word)."
    }

    private func buttonSummary(_ condition: DeviceEventConfig.Condition, subject: Subject, device: String) -> String? {
        let button = subject == .anyDevice ? "any button" : device
        if let folded = selected.value, let press = DeviceConditionKind.pressType(folded) {
            return "Starts the Flow on every \(press) press of \(button)."
        }
        if condition == .changed {
            return "Starts the Flow on any press of \(button)."
        }
        guard let value, !CapabilityValueModel.isTemplate(value) else { return nil }
        let sent = value.stringValue ?? InspectorFieldCoding.literalText(value)
        return "Starts the Flow each time \(button) sends exactly \u{201C}\(sent)\u{201D}."
    }

    /// "the humidity", "the CO₂", or an Other characteristic's own name ("Rotation Speed").
    var reading: String {
        guard let capability, !capability.isVendor, kind != .other else { return capabilityName }
        let name = capabilityName
        let lowered = name.count > 1 && name.dropFirst().first?.isUppercase == true ? name : name.lowercased()
        return "the " + lowered
    }

    private func rangeSummary(noun: String, now: JSONValue?) -> String? {
        guard let pair = value?.arrayValue, pair.count == 2, let low = pair[0].doubleValue,
              let high = pair[1].doubleValue, low <= high
        else { return nil }
        let sentence = "Starts the Flow on every change that leaves \(noun) from \(text(pair[0])) to "
            + "\(text(pair[1])), ends included."
        guard let now = now?.doubleValue else { return sentence }
        return sentence +
            ((low ... high).contains(now) ? " It is in that range now." : " It is outside that range now.")
    }

    /// A template threshold reads as written, without the "now" clause: comparing it needs it rendered, and the
    /// form never renders a trigger's value (see ``templateLine``).
    private func numberSummary(_ condition: DeviceEventConfig.Condition, noun: String, now: JSONValue?) -> String? {
        guard let value else { return nil }
        let bound = value.doubleValue
        guard bound != nil || CapabilityValueModel.isTemplate(value) else { return nil }
        let amount = text(value)
        let sentence = switch condition {
        case .crossesAbove: "Starts the Flow once each time \(noun) goes from \(amount) or less to more than \(amount)."
        case .crossesBelow: "Starts the Flow once each time \(noun) goes from \(amount) or more to less than \(amount)."
        case .greaterThan: "Starts the Flow on every change that leaves \(noun) above \(amount)."
        case .lessThan: "Starts the Flow on every change that leaves \(noun) below \(amount)."
        default: "Starts the Flow each time \(noun) becomes exactly \(amount)."
        }
        guard let bound, let now = now?.doubleValue else { return sentence }
        let place = now > bound ? "above that" : now < bound ? "below that" : "at that"
        return sentence + " It is \(place) now."
    }

    private func text(_ value: JSONValue) -> String {
        DeviceConditionWording.valueText(value, capability: capability)
    }

    // MARK: - The {{ }} button (Threshold and Value)

    /// Whether the value row has the `{{ }}` button, as on "Set to" (D-91): a single number, the Threshold of
    /// "rises above", "drops below", "is above", "is below", or the Value of "becomes exactly". "Is between" has
    /// none: `DeviceEventConfig` reads a `[low, high]` pair of numbers or one template string for the whole pair,
    /// so a bound cannot hold a template of its own, and a template cannot produce a pair (there are no array
    /// literals and nothing to refer to). Text values (a button's "sends exactly", an Other characteristic's
    /// "becomes exactly") are typed as they are and can already hold a template.
    public var offersTemplate: Bool {
        valueInput == .threshold || valueInput == .exactly
    }

    /// Whether the value row shows the template field: the `{{ }}` button is on, or the stored value is one the
    /// number field cannot show (a template, or text from an older Flow), so nothing stored is hidden.
    public static func showsTemplate(_ value: JSONValue?, prefersTemplate: Bool) -> Bool {
        prefersTemplate || value.map { $0.doubleValue == nil } ?? false
    }

    /// The value after the `{{ }}` button brings the number field back, by the rule of "Set to"
    /// (``CapabilityValueModel/leavingTemplate(current:remembered:capability:)``): what is stored when it is a
    /// number the capability accepts, else the number the row held when the button was pressed, else nothing. A
    /// threshold has no natural starting value, so where "Set to" would start a slider at its low end the field
    /// starts empty and the engine's "Threshold is required." shows.
    public func leavingTemplate(current: JSONValue?, remembered: JSONValue?) -> JSONValue? {
        [current, remembered].compactMap(\.self).first(where: acceptsNumber)
    }

    /// Whether `value` is a number the capability accepts as a threshold: its own check
    /// (``CapabilityValueModel/accepts(_:for:)``) and the bounds the row states (0 to 100 for a percentage).
    func acceptsNumber(_ value: JSONValue) -> Bool {
        guard let number = value.doubleValue else { return false }
        if let range = kind.range, !range.contains(number) {
            return false
        }
        guard let capability, kind != .other else { return true }
        return CapabilityValueModel.accepts(value, for: capability)
    }

    /// The line under the template field: what it must produce, and when it is worked out. Unlike "Set to" there
    /// is no result "with the last event": a trigger's value is rendered once, when Sereno starts watching the
    /// device, with no event and no run (DeviceKit `DeviceTriggerRegistration`, an empty context), so the form
    /// never renders it, and nothing under `credentials` or anything else can be shown.
    public var templateLine: String {
        let range = kind.range
        let produce = switch (range?.minimum, range?.maximum) {
        case let (low?, high?): "Must produce a number from \(NumberRange.number(low)) to \(NumberRange.number(high))."
        case let (low?, nil): "Must produce a number of \(NumberRange.number(low)) or more."
        case let (nil, high?): "Must produce a number of \(NumberRange.number(high)) or less."
        case (nil, nil): "Must produce a number."
        }
        return produce + " It is worked out once, when Sereno starts watching the device, before any event: a "
            + "reference such as {{ trigger.value }} is empty there, and the Flow would not start."
    }
}

public extension DeviceConditionForm.Subject {
    /// The subject of a config without device names: "any device" for `"any"`, else "the device".
    init(config: [String: JSONValue]) {
        self = config["device_id"]?.stringValue == DeviceEventConfig.anyDevice ? .anyDevice : .unnamed
    }
}
