// CapabilityValueField — the Device Action's "Set to" row (D-91, `mockups/06-flow-device-config.html` `value`),
// chosen by the capability's kind of value (D-47): segments in the capability's words for on/off and two or three
// states, a slider with a number field, the unit and the device's current value marked for a number, a swatch with
// a hue strip and H/S/B fields for a colour, a popup for a longer list, a text field for anything else. The `{{ }}`
// button at the end of the row swaps the control for the template editor and back without losing the stored
// value; under a template the row says what it must produce and what it gives with the last event. The JSON
// written is what `DeviceActionConfig.value` and the executor expect (a bool, a number, a string or `{ h, s, b }`).
// The words a Flow can set come from DeviceKit's settable subsets (`Capability.writableValues(on:)`, ADR 0034 §5),
// for the chosen device's type when there is one. With the devices' own range, and for every temperature (shown in
// the Mac's unit, stored in °C, D-111), the slider takes the device page's scale (`CapabilityValueModel+Range.swift`).

import DeviceKit
import FlowEngine
import SwiftUI

/// The pure part of ``CapabilityValueField``: which control a value gets, what each writes, the lines under the
/// row and the checks in product words. UIKit-free.
public enum CapabilityValueModel {
    /// One segment or popup entry: the value it stores and the capability's word for it.
    public struct Choice: Sendable, Hashable, Identifiable {
        public var value: JSONValue
        public var title: String
        public var id: String {
            InspectorFieldCoding.literalText(value)
        }

        public init(value: JSONValue, title: String) {
            self.value = value
            self.title = title
        }
    }

    /// The control the value is edited with.
    public enum Editor: Sendable, Hashable {
        /// Two or three segments in the capability's words (On / Off, Secured / Unsecured, Open / Closed).
        case segments([Choice])
        /// A number field with the unit; with a `track`, a slider beside it. `range` is what is accepted.
        case number(unit: String?, range: NumberRange?, track: ClosedRange<Double>?)
        /// A popup over more than three values, titled by name.
        case choice([Choice])
        /// A swatch, a hue strip, and hue, saturation and brightness fields (`{ "h", "s", "b" }`).
        case color
        /// A typed-literal text field (events and vendor characteristics).
        case text
        /// The template editor.
        case template
    }

    /// The H/S/B components and their ranges.
    public static let hueRange = NumberRange(minimum: 0, maximum: 360)
    public static let percentRange = NumberRange(minimum: 0, maximum: 100)
    static let hueTrack: ClosedRange<Double> = 0 ... 360
    static let percentTrack: ClosedRange<Double> = 0 ... 100
    /// The colour-temperature slider's span: the model knows no limits (DeviceKit `valueKind` has none), so the
    /// slider runs as on the device page (`CapabilityRow.sliderRange`) and the number field accepts the rest.
    static let colorTemperatureTrack: ClosedRange<Double> = 2000 ... 6500

    /// The capability of a config's `capability` string, `nil` when absent or unknown.
    public static func capability(in config: [String: JSONValue]) -> Capability? {
        config["capability"]?.stringValue.flatMap(Capability.init(string:))
    }

    /// Whether `value` is a `{{ … }}` template string.
    public static func isTemplate(_ value: JSONValue?) -> Bool {
        value?.stringValue.map(Template.containsExpression) ?? false
    }

    /// The editor for `value` of `capability`: the template editor when the value is a template, the capability is
    /// unknown or `prefersTemplate` (the `{{ }}` button is on); otherwise by `valueKind`. `type` is the chosen
    /// device's type (`nil`: several devices or none), which narrows an enumeration to what that device can take.
    public static func editor(
        for capability: Capability?, value: JSONValue?, prefersTemplate: Bool = false, on type: DeviceType? = nil
    ) -> Editor {
        guard let capability, !prefersTemplate, !isTemplate(value) else { return .template }
        return valueEditor(for: capability, on: type)
    }

    /// The value control of `capability` on a device of `type` (`nil`: any device), ignoring the current value.
    public static func valueEditor(for capability: Capability, on type: DeviceType? = nil) -> Editor {
        switch capability.valueKind {
        case .boolean:
            .segments([true, false].map { Choice(value: .bool($0), title: word(.bool($0), capability)) })
        case let .number(unit, min, max):
            .number(
                unit: unit, range: range(for: capability, min: min, max: max),
                track: track(for: capability, unit: unit, min: min, max: max)
            )
        case let .enumeration(values):
            choices(writableValues(of: capability, values, on: type), capability)
        case .object:
            .color
        case .event, .any:
            .text
        }
    }

    private static func choices(_ values: [String], _ capability: Capability) -> Editor {
        let choices = values.map { Choice(value: .string($0), title: word(.string($0), capability)) }
        return choices.count <= 3 ? .segments(choices) : .choice(choices)
    }

    /// The capability's word for `value` ("On", "Secured", "Open").
    static func word(_ value: JSONValue, _ capability: Capability) -> String {
        DeviceValueFormatter.format(value, for: capability)
    }

    /// The range accepted: the `valueKind` bounds, at least 0 for Kelvin.
    static func range(for capability: Capability, min: Double?, max: Double?) -> NumberRange? {
        if min != nil || max != nil {
            return NumberRange(minimum: min, maximum: max)
        }
        if case .colorTemperature = capability {
            return NumberRange(minimum: 0)
        }
        return nil
    }

    /// The slider's span: the `valueKind` bounds; 2000 to 6500 K for colour temperature and 0 to 100 for a
    /// percentage the model gives no bounds (humidity, battery), as the mockup draws them; none otherwise
    /// (temperature, CO₂, light level have no sensible span, so they get the number field only).
    static func track(for capability: Capability, unit: String?, min: Double?, max: Double?) -> ClosedRange<Double>? {
        if let min, let max, min < max {
            return min ... max
        }
        if capability == .colorTemperature {
            return colorTemperatureTrack
        }
        return unit == "%" ? percentTrack : nil
    }

    /// The words a Flow can set on a device of `type`: DeviceKit's one table (ADR 0034 §5); every word for an
    /// enumeration that is not writable.
    static func writableValues(of capability: Capability, _ values: [String], on type: DeviceType?) -> [String] {
        capability.writableValues(on: type) ?? values
    }

    /// The states a capability reports but a Flow cannot set on a device of `type` (a lock's Jammed and Unknown, a
    /// security system's Triggered, a heater-cooler's Off).
    static func reportOnlyValues(of capability: Capability, on type: DeviceType?) -> [String] {
        capability.reportOnlyValues(on: type)
    }

    /// Whether `capability` on a device of `type` has no Off and is turned off through On / off instead (a
    /// heater-cooler's mode, ADR 0034 §5).
    static func offIsOnOff(_ capability: Capability, on type: DeviceType?) -> Bool {
        capability == .thermostatMode && reportOnlyValues(of: capability, on: type) == ["off"]
    }

    /// Whether the `{{ }}` button can bring a control back: only when the capability is known.
    public static func offersValueControl(for capability: Capability?) -> Bool {
        capability != nil
    }

    /// The value written when the template editor is left with nothing usable: on, the low end of the slider (or
    /// of the range when there is no slider, so colour temperature starts at 2000 K, not 0 K), the first option,
    /// white; `nil` (remove the key) for a number without a range and for text.
    public static func startingValue(for editor: Editor) -> JSONValue? {
        switch editor {
        case let .segments(choices), let .choice(choices): choices.first?.value
        case let .number(_, range, track): (track?.lowerBound ?? range?.minimum).map(JSONValue.number)
        case .color: color(hue: 0, saturation: 0, brightness: 100)
        case .text, .template: nil
        }
    }

    /// The value after the `{{ }}` button brings the control back: what is stored when it is a value the
    /// capability accepts, else the value the row held before the template, else the starting value. The stored
    /// value is never lost by switching to a template and straight back.
    public static func leavingTemplate(
        current: JSONValue?, remembered: JSONValue?, capability: Capability, on type: DeviceType? = nil
    ) -> JSONValue? {
        if let current, !isTemplate(current), capability.validate(current) {
            return current
        }
        if let remembered, !isTemplate(remembered), capability.validate(remembered) {
            return remembered
        }
        return startingValue(for: valueEditor(for: capability, on: type))
    }

    // MARK: - Lines under the row

    /// The help line under a control: the range with its unit (and what the mark is), the colour-temperature
    /// span, the HSB ranges, the states that cannot be set on a device of `type`, or what text accepts. `nil` for
    /// the template editor, whose line is ``templateLine(capability:text:samples:on:)``.
    public static func help(
        for editor: Editor, capability: Capability?, hasMark: Bool = false, on type: DeviceType? = nil
    ) -> String? {
        switch editor {
        case let .number(unit, range, track):
            if capability == .colorTemperature {
                return "Lower is warmer. The slider runs from 2000 to 6500 K, as on the device page; other "
                    + "numbers can be typed."
            }
            let text = (range ?? track.map { NumberRange(minimum: $0.lowerBound, maximum: $0.upperBound) })?
                .text(unit: unit).map { $0 + "." }
            guard hasMark, track != nil else { return text }
            return (text.map { $0 + " " } ?? "") + "The mark on the track is where the device is now."
        case .color:
            return "Hue 0 to 360°, saturation and brightness 0 to 100%."
        case .segments, .choice:
            return capability.flatMap { reportOnlyHelp($0, on: type) }
        case .text:
            return "A value such as true, 50 or \"pressed\"."
        case .template:
            return nil
        }
    }

    /// The line under segments or a popup: the states `capability` reports but a device of `type` cannot take
    /// ("Jammed and Unknown are things a lock reports. …"), or how a heater-cooler turns off; `nil` when none.
    static func reportOnlyHelp(_ capability: Capability, on type: DeviceType?) -> String? {
        if offIsOnOff(capability, on: type) {
            return "This device has no Off mode. To turn it off, use On / off."
        }
        let others = reportOnlyValues(of: capability, on: type).map { word(.string($0), capability) }
        guard !others.isEmpty else { return nil }
        let noun = capability.displayName.lowercased()
        if others.count == 1 {
            return others[0] + " is something a \(noun) reports. It cannot be set."
        }
        return list(others, joiner: "and") + " are things a \(noun) reports. They cannot be set."
    }

    /// "A or B", "A, B or C".
    static func list(_ words: [String], joiner: String) -> String {
        guard words.count > 1, let last = words.last else { return words.first ?? "" }
        return words.dropLast().joined(separator: ", ") + " \(joiner) " + last
    }

    /// The longest result the line under a template shows, in characters; a longer one (a whole HTTP body) is
    /// shortened in the middle (``MiddleElision``), so the line stays a line.
    public static let resultLimit = 80

    /// The line under a template: what it must produce, then what it gives with the last event when every
    /// reference it uses has a sample.
    public struct TemplateLine: Sendable, Hashable {
        /// "Must produce a number from 0 to 100."
        public var requirement: String
        /// The value with the last event, as it is written ("60", "true", "\"open\""), at most
        /// ``CapabilityValueModel/resultLimit`` characters.
        public var result: String?
        /// ", which is On", or why the value does not fit; `nil` when nothing needs adding.
        public var remark: String?
        /// The result whole, for VoiceOver; `nil` when it is ``result``.
        public var fullResult: String?

        public init(requirement: String, result: String? = nil, remark: String? = nil, fullResult: String? = nil) {
            self.requirement = requirement
            self.result = result
            self.remark = remark
            self.fullResult = fullResult
        }

        /// The line as shown, as one sentence (tests).
        public var text: String {
            sentence(result)
        }

        /// The line with the whole result (VoiceOver).
        public var spoken: String {
            sentence(fullResult ?? result)
        }

        private func sentence(_ result: String?) -> String {
            guard let result else { return requirement }
            return requirement + " With the last event it gives " + result + (remark ?? "") + "."
        }
    }

    /// The line under the template editor for `capability`; `text` is the template as typed, `samples` the
    /// last run's values (``TemplateContext/samples``), `type` the chosen device's type.
    public static func templateLine(
        capability: Capability?, text: String, samples: [String: JSONValue], on type: DeviceType? = nil
    ) -> TemplateLine {
        let requirement = requirement(for: capability, on: type)
        guard let rendered = lastEventResult(text, samples: samples) else {
            return TemplateLine(requirement: requirement)
        }
        let whole = InspectorFieldCoding.literalText(rendered)
        let shown = MiddleElision.text(whole, limit: resultLimit)
        let full = shown == whole ? nil : whole
        guard let capability else { return TemplateLine(requirement: requirement, result: shown, fullResult: full) }
        let fits = capability.isWritable ? capability.validateWrite(rendered, on: type) : capability.validate(rendered)
        guard fits else {
            return TemplateLine(
                requirement: requirement, result: shown,
                remark: ", which \(capability.displayName) does not accept", fullResult: full
            )
        }
        switch capability.valueKind {
        case .boolean, .enumeration:
            return TemplateLine(
                requirement: requirement, result: shown, remark: ", which is " + word(rendered, capability),
                fullResult: full
            )
        default:
            return TemplateLine(requirement: requirement, result: shown, fullResult: full)
        }
    }

    /// What the template has to produce for the executor to accept it (`Capability.validateWrite(_:on:)`).
    static func requirement(for capability: Capability?, on type: DeviceType? = nil) -> String {
        guard let capability else { return "A {{ reference }}, or a value such as true, 50 or \"open\"." }
        switch capability.valueKind {
        case .boolean:
            return "Must produce true or false."
        case let .number(_, min, max):
            switch (
                range(for: capability, min: min, max: max)?.minimum,
                range(for: capability, min: min, max: max)?
                    .maximum
            ) {
            case let (low?, high?):
                return "Must produce a number from \(NumberRange.number(low)) to \(NumberRange.number(high))."
            case let (low?, nil): return "Must produce a number of \(NumberRange.number(low)) or more."
            case let (nil, high?): return "Must produce a number of \(NumberRange.number(high)) or less."
            case (nil, nil): return "Must produce a number."
            }
        case let .enumeration(values):
            let quoted = writableValues(of: capability, values, on: type).map { "\"\($0)\"" }
            return "Must produce " + (quoted.count > 2 ? "one of " : "") + list(quoted, joiner: "or") + "."
        case .object:
            return "Must produce a color such as {\"h\": 210, \"s\": 60, \"b\": 100}."
        case .event, .any:
            return "A {{ reference }}, or a value such as true, 50 or \"open\"."
        }
    }

    /// The template rendered with the last run's values; `nil` when it is not a template, refers to a value the
    /// last run does not have (the engine would render it as `null`), or names a credential (never shown, ADR 0019).
    static func lastEventResult(_ text: String, samples: [String: JSONValue]) -> JSONValue? {
        guard Template.containsExpression(text), let program = try? Template.parse(text) else { return nil }
        for reference in Template.references(in: program) {
            guard reference.root != "credentials", let sample = samples[reference.root], !sample.isNull,
                  TemplateContext.walk(sample, reference.path) != nil
            else { return nil }
        }
        // Rendered without the credentials root as well, so a reference the walk above did not see can never
        // put a credential on screen.
        var context = samples
        context["credentials"] = nil
        guard let rendered = try? Template.render(program, context: context), !rendered.isNull else { return nil }
        return rendered
    }

    // MARK: - Checks in product words

    /// What is wrong with a stored literal for `editor`, `nil` when it fits (a missing value is the engine's
    /// "Set to is required."). A number outside its range says so here, once, under the whole row. `type` is the
    /// chosen device's type, for the states it cannot take.
    public static func problem(
        _ value: JSONValue?, editor: Editor, capability: Capability?, on type: DeviceType? = nil
    ) -> String? {
        guard let value, !value.isNull else { return nil }
        switch editor {
        case let .segments(choices):
            guard !choices.contains(where: { $0.value == value }) else { return nil }
            let options = list(choices.map(\.title), joiner: "or")
            if let capability, let state = value.stringValue,
               reportOnlyValues(of: capability, on: type).contains(state)
            {
                let onOff = offIsOnOff(capability, on: type) ? ", or use On / off" : ""
                return "\(word(value, capability)) cannot be set. Choose \(options)\(onOff)."
            }
            return "\u{201C}\(InspectorFieldCoding.literalText(value))\u{201D} is not \(options). Choose one."
        case let .number(unit, range, _):
            guard let number = value.doubleValue else {
                return "\u{201C}\(InspectorFieldCoding.literalText(value))\u{201D} is not a number. Enter one."
            }
            return range?.problem(for: number, unit: unit)
        case .color:
            return colorProblem(value)
        case let .choice(choices):
            // The popup words a value that is not an option itself; a state the device cannot take says so.
            guard let capability, let state = value.stringValue, !choices.contains(where: { $0.value == value }),
                  reportOnlyValues(of: capability, on: type).contains(state)
            else { return nil }
            return "\(word(value, capability)) cannot be set. Choose " + list(choices.map(\.title), joiner: "or") + "."
        case .text, .template:
            // Text and templates take anything.
            return nil
        }
    }

    /// Whether `capability` accepts the literal `value` as a "Set to" value: its own type check
    /// (`Capability.validate`) and the row's check (``problem(_:editor:capability:)``, which also refuses a state
    /// that cannot be set on a device of `type` and a number outside the range).
    public static func accepts(_ value: JSONValue, for capability: Capability, on type: DeviceType? = nil) -> Bool {
        capability.validate(value)
            && problem(value, editor: valueEditor(for: capability, on: type), capability: capability, on: type) == nil
    }

    /// A colour that is not `{ h, s, b }`, or a component outside its range.
    static func colorProblem(_ value: JSONValue) -> String? {
        guard value.objectValue != nil else {
            return "\u{201C}\(InspectorFieldCoding.literalText(value))\u{201D} is not a color. Choose one."
        }
        for component in components {
            if let number = Self.component(component.key, of: value), !component.range.contains(number) {
                let low = NumberRange.number(component.range.minimum ?? 0)
                let high = NumberRange.number(component.range.maximum ?? 0)
                return "Enter a \(component.name) from \(low) to \(high)\(NumberRange.suffix(component.unit))."
            }
        }
        return nil
    }

    // MARK: - The device's value now

    /// The value `device` reports now for `capability`, for the slider's mark: `nil` when there is no single
    /// device, it is unreachable (its value is only the last known one), or it has not reported this capability.
    public static func liveValue(of capability: Capability?, on device: Device?) -> JSONValue? {
        guard let capability, let device, device.reachable else { return nil }
        return device.value(of: capability)
    }

    /// Where the mark sits for `editor`: the number itself, a colour's hue; `nil` for the other controls.
    static func mark(_ live: JSONValue?, editor: Editor) -> Double? {
        switch editor {
        case .number(_, _, .some): live?.doubleValue
        case .color: component("h", of: live)
        default: nil
        }
    }

    // MARK: - Coding

    /// The number of `value`, `nil` when it is not a number.
    public static func number(_ value: JSONValue?) -> Double? {
        value?.doubleValue
    }

    /// The selected option of `value`, `""` when it is not a string.
    public static func choice(_ value: JSONValue?) -> String {
        value?.stringValue ?? ""
    }

    /// The segment of `value` among `choices`, `nil` when it is none of them.
    public static func segment(_ value: JSONValue?, in choices: [Choice]) -> String? {
        choices.first { $0.value == value }?.id
    }

    /// One of the three colour fields.
    public struct Component: Sendable, Hashable, Identifiable {
        /// The member of `{ h, s, b }`.
        public var key: String
        /// The one-letter caption beside the field.
        public var short: String
        public var name: String
        public var unit: String
        public var range: NumberRange
        /// The value assumed when the member is missing.
        public var fallback: Double
        public var id: String {
            key
        }
    }

    /// Hue, saturation, brightness, in that order.
    public static let components: [Component] = [
        Component(key: "h", short: "H", name: "hue", unit: "°", range: hueRange, fallback: 0),
        Component(key: "s", short: "S", name: "saturation", unit: "%", range: percentRange, fallback: 0),
        Component(key: "b", short: "B", name: "brightness", unit: "%", range: percentRange, fallback: 100),
    ]

    /// The member `key` of a colour `value`, `nil` when missing.
    public static func component(_ key: String, of value: JSONValue?) -> Double? {
        value?.objectValue?[key]?.doubleValue
    }

    /// `{ "h", "s", "b" }`, the shape `color_hsb` writes (DESIGN §10 Devices panel).
    public static func color(hue: Double, saturation: Double, brightness: Double) -> JSONValue {
        .object(["h": .number(hue), "s": .number(saturation), "b": .number(brightness)])
    }

    /// `value` with one component replaced (`key` is `h`, `s` or `b`); the others default to 0, 0, 100.
    public static func replacing(_ key: String, with number: Double?, in value: JSONValue?) -> JSONValue {
        var members = value?.objectValue ?? [:]
        for component in components where members[component.key] == nil {
            members[component.key] = .number(component.fallback)
        }
        members[key] = number.map(JSONValue.number) ?? .number(0)
        return .object(members)
    }

    /// A number with its unit as VoiceOver says it ("40%", "4000 K").
    static func spoken(_ number: Double, unit: String?) -> String {
        NumberRange.number(number) + NumberRange.suffix(unit)
    }
}

/// The Device Action's "Set to" control (see ``CapabilityValueModel``). `template` renders the template editor;
/// its text is the value's literal text and writes a typed literal (D-17). `now` is the chosen device's value
/// now, for the slider's mark; `samples` are the last run's values, for the line under a template.
struct CapabilityValueField<TemplateContent: View>: View {
    let label: String
    let capability: Capability?
    @Binding var value: JSONValue?
    /// The chosen device's type, `nil` for several devices or none: narrows the words offered (ADR 0034 §5).
    var deviceType: DeviceType?
    /// The range the chosen devices report (``CapabilityValueModel/deviceRange(of:selection:devices:)``): with
    /// one, a number's slider takes the device page's scale (D-115); a temperature takes it without one too.
    var deviceRange: CapabilityRange?
    var now: JSONValue?
    var samples: [String: JSONValue] = [:]
    @ViewBuilder var template: () -> TemplateContent
    @State private var prefersTemplate = false
    /// The literal the row held when the `{{ }}` button was pressed, restored if the template is left unusable.
    @State private var remembered: JSONValue?
    /// The value under a dragging slider (a number, or a colour's hue), written once on release.
    @State private var draft: Double?
    /// The number last typed beside a scaled slider, in the display unit (see ``CapabilityValueModel/shownNumber``).
    @State private var typed: Double?

    private typealias Model = CapabilityValueModel
    private typealias Tokens = DesignTokens.Metrics.ValueControls

    private var editor: Model.Editor {
        Model.editor(for: capability, value: value, prefersTemplate: prefersTemplate, on: deviceType)
    }

    var body: some View {
        let editor = editor
        let scale = Model.scale(for: editor, capability: capability, range: deviceRange)
        let mark = Model.mark(now, editor: editor)
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp1) {
            if let scale, let capability {
                scaledNumber(scale, mark: mark)
                if let problem = Model.problem(value, scale: scale, capability: capability) {
                    FieldMessageView(message: .warning(problem))
                }
                helpText(Model.help(scale: scale, capability: capability, hasMark: mark != nil))
            } else {
                control(editor, mark: mark)
                if let problem = Model.problem(value, editor: editor, capability: capability, on: deviceType) {
                    FieldMessageView(message: .warning(problem))
                }
                line(editor, hasMark: mark != nil)
            }
        }
        // A template stays in the template editor while it is edited into a literal, until `{{ }}` is pressed.
        .onAppear { prefersTemplate = Model.isTemplate(value) }
    }

    // MARK: Controls

    @ViewBuilder
    private func control(_ editor: Model.Editor, mark: Double?) -> some View {
        switch editor {
        case let .segments(choices):
            HStack(spacing: DesignTokens.Spacing.sp2) {
                ValueSegments(label: label, choices: choices, selection: Model.segment(value, in: choices)) {
                    value = $0.value
                }
                Spacer(minLength: 0)
                toggle
            }
        case let .number(unit, _, track):
            HStack(spacing: DesignTokens.Spacing.sp2) {
                if let track {
                    ValueSlider(
                        label: label, value: draft ?? Model.number(value) ?? track.lowerBound, track: track,
                        mark: mark, spoken: { Model.spoken($0, unit: unit) },
                        change: { draft = $0 }, commit: commit
                    )
                }
                NumberFieldControl(
                    label,
                    value: Binding(get: { draft ?? Model.number(value) }, set: { value = $0.map(JSONValue.number) }),
                    unit: unit
                )
                if track == nil {
                    Spacer(minLength: 0)
                }
                toggle
            }
        case let .choice(choices):
            HStack(spacing: DesignTokens.Spacing.sp2) {
                SelectControl(
                    label, options: choices.map { FieldKind.Option(value: $0.id, title: $0.title) },
                    selection: Binding(
                        get: { Model.segment(value, in: choices) ?? Model.choice(value) },
                        set: { id in value = choices.first { $0.id == id }?.value ?? (id.isEmpty ? nil : .string(id)) }
                    )
                )
                Spacer(minLength: 0)
                toggle
            }
        case .color:
            colorControl(mark: mark)
        case .text:
            HStack(spacing: DesignTokens.Spacing.sp2) {
                TextFieldControl(
                    label,
                    text: Binding(
                        get: { InspectorFieldCoding.literalText(value) },
                        set: { value = $0.isEmpty ? nil : InspectorFieldCoding.typedValue($0) }
                    ),
                    placeholder: "pressed", monospaced: true
                )
                toggle
            }
        case .template:
            HStack(alignment: .top, spacing: DesignTokens.Spacing.sp2) {
                template()
                if Model.offersValueControl(for: capability) {
                    toggle
                }
            }
        }
    }

    private func commit(_ number: Double) {
        draft = nil
        value = .number(number)
    }

    /// A number with the devices' own range (D-115): slider and field in the display unit; `mark` is stored.
    private func scaledNumber(_ scale: SliderScale, mark: Double?) -> some View {
        HStack(spacing: DesignTokens.Spacing.sp2) {
            ValueSlider(
                label: label, value: draft ?? Model.number(value).map(scale.shown) ?? scale.range.lowerBound,
                track: scale.range, mark: mark.map(scale.shown), scale: scale,
                spoken: { Model.spoken(scale.roundedForDisplay($0), unit: scale.unit) }, change: { draft = $0 },
                commit: { shown in
                    (draft, typed) = (nil, nil)
                    value = Model.storedValue(fromSlider: shown, scale: scale)
                }
            )
            NumberFieldControl(label, value: Binding(
                get: { draft ?? Model.shownNumber(value, typed: typed, scale: scale) },
                set: { typed = $0
                    value = Model.storedValue(typed: $0, scale: scale)
                }
            ), unit: scale.unit)
            toggle
        }
    }

    private func helpText(_ text: String) -> some View {
        Text(text)
            .font(DesignTokens.Typography.subtitle)
            .foregroundStyle(DesignTokens.Colors.textTertiary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var toggle: some View {
        TemplateToggleButton(isOn: editor == .template) {
            if editor == .template {
                guard let capability else { return }
                prefersTemplate = false
                value = Model.leavingTemplate(
                    current: value, remembered: remembered, capability: capability, on: deviceType
                )
            } else {
                remembered = value
                prefersTemplate = true
            }
        }
    }

    private func colorControl(mark: Double?) -> some View {
        func part(_ key: String) -> Double {
            Model.component(key, of: value) ?? Model.components.first { $0.key == key }?.fallback ?? 0
        }
        let hue = draft ?? part("h")
        return VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp2) {
            HStack(spacing: DesignTokens.Spacing.sp2) {
                ColorSwatch(color: HueStrip.color(hue: hue, saturation: part("s"), brightness: part("b")))
                ValueSlider(
                    label: "\(label) hue", value: hue, track: Model.hueTrack, mark: mark, style: .hue,
                    spoken: { Model.spoken($0, unit: "°") }, change: { draft = $0 },
                    commit: { number in
                        draft = nil
                        value = Model.replacing("h", with: number, in: value)
                    }
                )
                toggle
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: DesignTokens.Spacing.sp2) { componentFields }
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp1) { componentFields }
            }
        }
    }

    private var componentFields: some View {
        ForEach(Model.components) { component in
            HStack(spacing: DesignTokens.Spacing.sp1) {
                Text(component.short)
                    .font(DesignTokens.Typography.subtitle)
                    .foregroundStyle(DesignTokens.Colors.textTertiary)
                    .accessibilityHidden(true)
                NumberFieldControl(
                    "\(label) \(component.name)",
                    value: Binding(
                        get: { component.key == "h" ? draft ?? Model.component("h", of: value) : Model
                            .component(component.key, of: value)
                        },
                        set: { value = Model.replacing(component.key, with: $0, in: value) }
                    ),
                    unit: component.unit
                )
            }
        }
    }

    // MARK: The line under the row

    @ViewBuilder
    private func line(_ editor: Model.Editor, hasMark: Bool) -> some View {
        if editor == .template {
            // Equatable: the template is parsed and rendered again only when the text or the samples change, not
            // on every render of the row (a live reading moves the slider's mark).
            TemplateLineView(
                capability: capability, text: InspectorFieldCoding.literalText(value), samples: samples,
                deviceType: deviceType
            )
            .equatable()
        } else if let help = Model.help(for: editor, capability: capability, hasMark: hasMark, on: deviceType) {
            helpText(help)
        }
    }
}

/// The line under the template editor (``CapabilityValueModel/templateLine(capability:text:samples:)``): the
/// requirement in secondary text, the result in primary text at medium weight (mockup `.sub.sum`).
private struct TemplateLineView: View, Equatable {
    let capability: Capability?
    let text: String
    let samples: [String: JSONValue]
    let deviceType: DeviceType?

    var body: some View {
        let line = CapabilityValueModel.templateLine(
            capability: capability, text: text, samples: samples, on: deviceType
        )
        Self.styled(line)
            .font(DesignTokens.Typography.subtitle)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityLabel(line.spoken)
    }

    private static func styled(_ line: CapabilityValueModel.TemplateLine) -> Text {
        let secondary = Text(line.requirement).foregroundStyle(DesignTokens.Colors.textSecondary)
        guard let result = line.result else { return secondary }
        let lead = Text(" With the last event it gives ").foregroundStyle(DesignTokens.Colors.textSecondary)
        let value = Text(result)
            .foregroundStyle(DesignTokens.Colors.textPrimary)
            .fontWeight(DesignTokens.Typography.weightMedium)
        let tail = Text((line.remark ?? "") + ".").foregroundStyle(DesignTokens.Colors.textSecondary)
        return Text("\(secondary)\(lead)\(value)\(tail)")
    }
}

#Preview("Set to, by kind") {
    struct Demo: View {
        @State private var power: JSONValue? = false
        @State private var level: JSONValue? = 40
        @State private var kelvin: JSONValue? = 4000
        @State private var lock: JSONValue? = "secured"
        @State private var position: JSONValue? = "closed"
        @State private var color: JSONValue? = ["h": 210, "s": 60, "b": 100]
        @State private var templated: JSONValue? = "{{ trigger.value }}"
        @State private var text = "{{ trigger.value }}"
        var body: some View {
            ScrollView {
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp3) {
                    row(.onOff, $power, now: true)
                    row(.brightness, $level, now: 75)
                    row(.colorTemperature, $kelvin, now: 2700)
                    row(.colorHSB, $color, now: ["h": 30, "s": 20, "b": 100])
                    row(.lock, $lock, now: "secured")
                    row(.targetPosition, $position, now: "open")
                    row(.brightness, $templated, now: 75)
                }
                .frame(width: 348)
            }
        }

        func row(_ capability: Capability, _ value: Binding<JSONValue?>, now: JSONValue) -> some View {
            StackedRow("Set to") {
                CapabilityValueField(
                    label: "Set to", capability: capability, value: value, now: now,
                    samples: ["trigger": ["value": 60]]
                ) {
                    TemplateFieldPlaceholder("Set to", text: $text)
                }
            }
        }
    }
    return ControlPreviewPair { Demo() }
}
