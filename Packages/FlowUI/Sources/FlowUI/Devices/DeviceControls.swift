// DeviceControls — one capability row of the device page (D-85, mockup 05 "Chosen design" `.pg-row`): glyph, name,
// the value now (for the writable capabilities of D-109 the device can take, the manual control; one its HomeKit
// implementation marks read-only reads "Read only", D-113), the Changed cell (Writing… /
// Verifying… / the write's outcome, else "Changed … ago" when the model supplies it), the Used in cell and the row's
// menu. Controls never wait for the device (D-96): they show the value asked for at once and `DevicesModel` writes it
// latest-wins.

import DeviceKit
import FlowEngine
import SwiftUI

/// The card's column widths: full, or tightened below `Metrics.devicesNarrowWidth` (mockup 05 at 1 000 pt).
struct DevicePageColumns: Equatable {
    let name: CGFloat
    let changed: CGFloat
    let used: CGFloat
    let gap: CGFloat

    static let wide = DevicePageColumns(
        name: Tokens.nameColumn, changed: Tokens.changedColumn, used: Tokens.usedColumn, gap: DesignTokens.Spacing.sp3
    )
    static let mid = DevicePageColumns(
        name: Tokens.nameColumnMid, changed: Tokens.changedColumnMid, used: Tokens.usedColumnMid,
        gap: DesignTokens.Spacing.sp2
    )

    private typealias Tokens = DesignTokens.Metrics.DevicePage
}

struct CapabilityRow: View {
    @Bindable var devices: DevicesModel
    let device: Device
    let capability: Capability
    var columns: DevicePageColumns = .wide
    /// "Changed 2 min ago" or "No change recorded" from the device event log (`DevicesModel.changedText(of:on:)`);
    /// `nil` leaves the cell empty (the log is off or leaves the capability out). A write's state takes its place.
    var changedText: String?
    /// The device event log's state for the row menu's log items (D-85).
    var logMenu = DeviceLogMenuState()
    /// "2 Flows"; `nil` reads "—".
    var usedText: String?
    /// Opened from this capability's reading in the table (D-81): highlighted.
    var isTarget = false
    /// Why the control is off (unreachable device, HomeKit not connected); `nil` while it can be used.
    var offReason: String?
    var onMenu: (DeviceCapabilityMenuItem) -> Void = { _ in }
    @Environment(\.colorScheme) private var colorScheme

    private typealias Tokens = DesignTokens.Metrics.DevicePage

    private var current: JSONValue? {
        device.value(of: capability)
    }

    /// What a writable control shows: the value asked for until the device settles, then the device's (D-96).
    private var shown: JSONValue? {
        devices.displayedValue(of: capability, on: device.id)
    }

    private var verify: VerifyState {
        devices.state(of: capability, on: device.id)
    }

    private var name: String {
        DevicePageLayout.name(of: capability, on: device)
    }

    var body: some View {
        HStack(spacing: columns.gap) {
            glyph
                .frame(width: Tokens.glyphColumn)
            label
                .frame(width: columns.name, alignment: .leading)
            now
                .frame(maxWidth: .infinity, alignment: .leading)
            changed
                .frame(width: columns.changed, alignment: .leading)
            used
                .frame(width: columns.used, alignment: .leading)
            menu
                .frame(width: Tokens.menuColumn)
        }
        .padding(.horizontal, DesignTokens.Spacing.sp3)
        .padding(.vertical, DesignTokens.Spacing.sp1)
        .frame(minHeight: Tokens.rowMinHeight)
        .background(isTarget ? DesignTokens.Colors.accentSoft(for: colorScheme) : .clear)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(accessibilitySummary)
    }

    /// "Brightness, 75%, Verifying…, used in 1 Flow".
    private var accessibilitySummary: String {
        let value = current.map(statusValueText) ?? "no value"
        let readOnly = capability.isWritable && !hasControl ? Self.readOnlyWord : nil
        let parts = [name, value, readOnly, statusText ?? changedText, usedText.map { "used in \($0)" }, offReason]
        return parts.compactMap(\.self).joined(separator: ", ")
    }

    // MARK: Cells

    @ViewBuilder
    private var glyph: some View {
        if capability == .colorHSB, let color = HSBColor(current) {
            RoundedRectangle(cornerRadius: DesignTokens.Radius.pill)
                .fill(color.color)
                .overlay(RoundedRectangle(cornerRadius: DesignTokens.Radius.pill)
                    .strokeBorder(DesignTokens.Colors.border, lineWidth: DesignTokens.Metrics.hairline))
                .frame(width: Tokens.swatchSize, height: Tokens.swatchSize)
                .accessibilityHidden(true)
        } else {
            Image(systemName: DeviceLabels.symbol(for: capability, value: current) ?? "cube")
                .font(DesignTokens.Typography.body)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .accessibilityHidden(true)
        }
    }

    /// The capability's name; a named other characteristic adds the start of its id in monospace (D-83).
    private var label: some View {
        HStack(spacing: DesignTokens.Spacing.sp1) {
            Text(name)
                .font(DesignTokens.Typography.body)
                .foregroundStyle(DesignTokens.Colors.textPrimary)
                .lineLimit(1)
                .truncationMode(.tail)
            if let id = DevicePageLayout.shortID(of: capability, on: device) {
                Text(id)
                    .font(DesignTokens.Typography.ui(DesignTokens.Typography.fsSM).monospaced())
                    .foregroundStyle(DesignTokens.Colors.textTertiary)
                    .lineLimit(1)
            }
        }
        .help(name)
    }

    /// Whether this row gets a control: a writable capability the device's HomeKit implementation does not mark
    /// read-only (``Device/canWrite(_:)``, D-113).
    private var hasControl: Bool {
        device.canWrite(capability)
    }

    @ViewBuilder
    private var now: some View {
        if hasControl, let offReason {
            // The control stays where it was, off, with the reason (mockup 05 "Unreachable").
            control
                .disabled(true)
                .opacity(Tokens.disabledControlOpacity)
                .help(offReason)
        } else {
            control
        }
    }

    @ViewBuilder
    private var changed: some View {
        if let text = statusText {
            Text(text)
                .font(DesignTokens.Typography.subtitle)
                .foregroundStyle(statusColor)
                .lineLimit(2)
                .help(text)
        } else if let changedText {
            Text(changedText)
                .font(DesignTokens.Typography.subtitle)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .lineLimit(1)
                .help(changedText)
        } else {
            Color.clear.frame(height: 0)
        }
    }

    private var used: some View {
        Text(usedText ?? DeviceValueFormatter.placeholder)
            .font(DesignTokens.Typography.subtitle)
            .foregroundStyle(usedText == nil ? DesignTokens.Colors.textTertiary : DesignTokens.Colors.textSecondary)
            .lineLimit(1)
            .accessibilityLabel(usedText.map { "Used in \($0)" } ?? "Not used in a Flow")
    }

    private var menu: some View {
        Menu {
            ForEach(DeviceCapabilityMenuItem.shown(in: logMenu), id: \.self) { item in
                if item.startsGroup {
                    Divider()
                }
                Button(item.title(for: capability, on: device, log: logMenu)) { onMenu(item) }
            }
        } label: {
            Image(systemName: "ellipsis")
                .foregroundStyle(DesignTokens.Colors.textSecondary)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(DeviceCapabilityMenuItem.viewHistory.isAvailable(in: logMenu) ? "Create a Flow, history, copy"
            : "Create a Flow, copy")
        .accessibilityLabel("More for \(name)")
    }

    /// Other characteristics read as HomeKit sends them, in monospace (mockup 05).
    private var otherValue: some View {
        Text(current.map { DeviceValueFormatter.format($0, for: capability) } ?? DeviceValueFormatter.placeholder)
            .font(DesignTokens.Typography.ui(DesignTokens.Typography.fsSM).monospaced())
            .foregroundStyle(valueColor)
            .lineLimit(1)
            .truncationMode(.middle)
            .textSelection(.enabled)
    }

    /// An unreachable device's last known values step down to secondary text (D-82).
    private var valueColor: Color {
        device.reachable ? DesignTokens.Colors.textPrimary : DesignTokens.Colors.textSecondary
    }

    // MARK: Control by valueKind

    @ViewBuilder
    private var control: some View {
        switch capability.valueKind {
        case .boolean where hasControl:
            AccentSwitch(
                DeviceLabels.name(of: capability, on: device),
                isOn: Binding(
                    get: { shown?.boolValue ?? false },
                    set: { release(.bool($0)) }
                )
            )
        case let .number(unit, _, _) where hasControl:
            let scale = sliderScale(unit: unit)
            NumberSlider(
                value: shown?.doubleValue.map(scale.displayed),
                scale: scale,
                label: DeviceLabels.name(of: capability, on: device),
                change: { set(.number(scale.stored($0))) },
                release: { release(.number(scale.stored($0))) }
            )
        case let .enumeration(values) where hasControl:
            enumerationControl(Self.writableOptions(for: capability, values: values, on: device.type))
        case .object where hasControl:
            HSBAdjust(value: shown, label: name, change: { set($0) }, release: { release($0) })
        default:
            if capability.isVendor {
                otherValue
            } else if capability.isWritable {
                readOnlyControl
            } else {
                readOnly
            }
        }
    }

    /// Segments for two or three words, a popup for more (DESIGN §10 "segmented for enums of two or three words,
    /// popup for longer ones"); a switch or choice is its own release (D-96).
    @ViewBuilder
    private func enumerationControl(_ options: [String]) -> some View {
        let selection = Binding(get: { shown?.stringValue ?? "" }, set: { release(.string($0)) })
        let label = DeviceLabels.name(of: capability, on: device)
        if options.count <= Self.segmentLimit {
            SegmentedControl(
                selection: selection, options: options, accessibilityLabel: label, density: .dense
            ) { CapabilityValueFormatter.enumerationText($0) }
        } else {
            SelectControl(
                label,
                options: options
                    .map { FieldKind.Option(value: $0, title: CapabilityValueFormatter.enumerationText($0)) },
                selection: selection
            )
            .fixedSize()
        }
    }

    /// The most words a segmented control takes before the row uses a popup (DESIGN §10).
    nonisolated static let segmentLimit = 3

    private var readOnly: some View {
        Text(current.map { DeviceValueFormatter.format($0, for: capability) } ?? DeviceValueFormatter.placeholder)
            .font(DesignTokens.Typography.body)
            .foregroundStyle(valueColor)
            .lineLimit(1)
    }

    /// A writable capability this device cannot take (D-113): the value as a reading, then "Read only".
    private var readOnlyControl: some View {
        HStack(spacing: DesignTokens.Spacing.sp2) {
            readOnly
            Text(Self.readOnlyWord)
                .font(DesignTokens.Typography.subtitle)
                .foregroundStyle(DesignTokens.Colors.textTertiary)
                .lineLimit(1)
        }
        .help(Self.readOnlyHelp)
        .accessibilityElement(children: .combine)
    }

    /// The word a read-only control reads (DESIGN §10, D-113).
    nonisolated static let readOnlyWord = "Read only"
    /// Its tooltip.
    nonisolated static let readOnlyHelp = "This device's HomeKit implementation does not let it be set."

    private func set(_ value: JSONValue) {
        devices.set(capability, value, on: device.id)
    }

    private func release(_ value: JSONValue) {
        devices.release(capability, value, on: device.id)
    }

    // MARK: Status line

    private var statusText: String? {
        Self.statusText(verify, for: capability, format: statusValueText)
    }

    /// The scale of this row's slider: the device's own range (D-115).
    private func sliderScale(unit: String?) -> SliderScale {
        SliderScale(for: capability, unit: unit, range: device.range(of: capability))
    }

    /// A value as this row's status reads it: a number with a slider rounds as the slider's number does (D-115).
    private func statusValueText(_ value: JSONValue) -> String {
        Self.format(value, for: capability, range: hasControl ? device.range(of: capability) : nil)
    }

    /// A value as a row's status reads it: a number on a capability whose device reported a step rounds to the
    /// slider's display step ("69.5 °F"), anything else as ``DeviceValueFormatter/format(_:for:temperatureUnit:)``.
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

    /// What the Changed cell reads: a write's Writing… / Verifying… / outcome first, else the log's "Changed … ago"
    /// or "No change recorded", else nothing.
    static func changedCellText(_ verify: VerifyState, changed: String?, for capability: Capability) -> String? {
        statusText(verify, for: capability) ?? changed
    }

    /// The Changed cell's text for a write's state; `format` writes a value (the row passes its slider's rounding).
    static func statusText(
        _ verify: VerifyState,
        for capability: Capability,
        format: ((JSONValue) -> String)? = nil
    ) -> String? {
        let text = format ?? { DeviceValueFormatter.format($0, for: capability) }
        return switch verify {
        case .idle, .writing: verify.text
        case .verifying: "Verifying…"
        case let .verified(value): "Verified · " + text(value)
        case let .rounded(value): "Rounded to " + text(value) + " by the device"
        case let .notVerified(readBack): "Not verified" + (readBack.map { " · read back " + text($0) } ?? "")
        case let .failed(message): message
        }
    }

    private var statusColor: Color {
        switch Self.statusTone(verify) {
        case .success: DesignTokens.Colors.success
        case .danger: DesignTokens.Colors.danger
        case .warning: DesignTokens.Colors.warning
        case .neutral: DesignTokens.Colors.textTertiary
        }
    }

    /// The Changed cell's colour role for a write's state: a rounded write is not an error, so it reads in the
    /// normal tertiary text (D-114).
    enum StatusTone: Equatable { case success, danger, warning, neutral }

    nonisolated static func statusTone(_ verify: VerifyState) -> StatusTone {
        switch verify {
        case .verified: .success
        case .failed: .danger
        case .writing, .verifying, .notVerified: .warning
        case .idle, .rounded: .neutral
        }
    }

    /// The slider's track in the stored unit: 2000 to 6500 K for colour temperature, else the `valueKind`
    /// bounds (ADR 0034 §6: target temperature 10 to 38 °C, the thresholds 0 to 25 and 10 to 35 °C, the
    /// percentages 0 to 100), 0 to 100 when there are none.
    nonisolated static func sliderRange(for capability: Capability) -> ClosedRange<Double> {
        switch capability {
        case .colorTemperature: 2000 ... 6500
        default:
            if case let .number(_, min, max) = capability.valueKind {
                (min ?? 0) ... (max ?? 100)
            } else {
                0 ... 100
            }
        }
    }

    /// The words the control offers on a device of `type`: DeviceKit's settable subset (ADR 0034 §5,
    /// ``Capability/writableValues(on:)``), so a lock's Jammed, a security system's Triggered and a heater-cooler's
    /// Off are not offered (DESIGN §10).
    nonisolated static func writableOptions(
        for capability: Capability,
        values: [String],
        on type: DeviceType?
    ) -> [String] {
        capability.writableValues(on: type) ?? values
    }
}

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
        let value = shown(stored)
        guard let displayStep else { return value }
        return Self.round(value, to: displayStep, rule: .toNearestOrAwayFromZero)
    }

    /// A dragged slider value on the step, inside the track.
    func snap(_ shown: Double) -> Double {
        CapabilityRange(min: range.lowerBound, max: range.upperBound, step: step).snapped(shown)
    }

    /// A slider value as it is written: °C to one decimal for a temperature, as is otherwise; then on the device's
    /// own step and inside its range, so the value asked for is the value HomeKit will write.
    func stored(_ shown: Double) -> Double {
        var value = shown
        if let temperature {
            value = (temperature.toCelsius(shown) * 10).rounded() / 10
        }
        return device?.snapped(value) ?? value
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

/// A slider that follows the drag (D-96): every change onto a new step goes to `change`, the last one to `release`
/// when the drag ends; it never waits for the device. The value and unit sit at its right; ticks mark the steps when
/// there are few of them (D-115).
struct NumberSlider: View {
    let value: Double?
    let scale: SliderScale
    let label: String
    let change: (Double) -> Void
    let release: (Double) -> Void
    @State private var draft: Double?

    private typealias Ticks = DesignTokens.Metrics.SliderSteps

    private var range: ClosedRange<Double> {
        scale.range
    }

    var body: some View {
        HStack(spacing: DesignTokens.Spacing.sp2) {
            Slider(
                value: Binding(
                    get: { draft ?? value ?? range.lowerBound },
                    set: {
                        let next = scale.snap($0)
                        guard next != draft else { return }
                        draft = next
                        change(next)
                    }
                ),
                in: range
            ) { editing in
                if !editing, let draft {
                    release(draft)
                    self.draft = nil
                }
            }
            .tint(DesignTokens.Colors.accent)
            .overlay(alignment: .bottom) { ticks }
            .accessibilityLabel(label)
            Text(DeviceValueFormatter.numberText(draft ?? value ?? range.lowerBound) + suffix)
                .font(DesignTokens.Typography.subtitle)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .frame(width: 56, alignment: .trailing)
        }
    }

    /// One short mark per step under the track, inset so the ends sit under the knob's centre at either end.
    @ViewBuilder
    private var ticks: some View {
        let fractions = scale.tickFractions
        if !fractions.isEmpty {
            GeometryReader { proxy in
                let usable = Swift.max(0, proxy.size.width - 2 * Ticks.trackInset)
                ForEach(Array(fractions.enumerated()), id: \.offset) { _, fraction in
                    Capsule()
                        .fill(DesignTokens.Colors.textTertiary)
                        .frame(width: Ticks.tickWidth, height: Ticks.tickHeight)
                        .position(x: Ticks.trackInset + CGFloat(fraction) * usable, y: proxy.size.height / 2)
                }
            }
            .frame(height: Ticks.tickHeight)
            .offset(y: Ticks.tickOffset)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    private var suffix: String {
        guard let unit = scale.unit else { return "" }
        return unit == "%" ? "%" : " " + unit
    }
}

/// `{ h, s, b }` with h in degrees, s and b in percent.
struct HSBColor: Equatable {
    var hue: Double
    var saturation: Double
    var brightness: Double

    init(hue: Double, saturation: Double, brightness: Double) {
        self.hue = hue
        self.saturation = saturation
        self.brightness = brightness
    }

    init?(_ value: JSONValue?) {
        guard let object = value?.objectValue, let hue = object["h"]?.doubleValue,
              let saturation = object["s"]?.doubleValue, let brightness = object["b"]?.doubleValue
        else { return nil }
        self.init(hue: hue, saturation: saturation, brightness: brightness)
    }

    var json: JSONValue {
        .object(["h": .number(hue.rounded()), "s": .number(saturation.rounded()), "b": .number(brightness.rounded())])
    }

    var color: Color {
        Color(hue: hue / 360, saturation: saturation / 100, brightness: brightness / 100)
    }
}

struct Swatch: View {
    let color: HSBColor

    var body: some View {
        RoundedRectangle(cornerRadius: DesignTokens.Radius.control)
            .fill(color.color)
            .frame(width: 34, height: 34)
            .overlay(RoundedRectangle(cornerRadius: DesignTokens.Radius.control)
                .strokeBorder(DesignTokens.Colors.border, lineWidth: 1))
            .accessibilityLabel("Colour swatch")
    }
}

/// The HSB swatch with three sliders; follows the drag like `NumberSlider` (D-96).
struct HSBControl: View {
    let value: JSONValue?
    let change: (JSONValue) -> Void
    let release: (JSONValue) -> Void
    @State private var draft: HSBColor?

    private var color: HSBColor {
        draft ?? HSBColor(value) ?? HSBColor(hue: 0, saturation: 0, brightness: 100)
    }

    var body: some View {
        HStack(alignment: .top, spacing: DesignTokens.Spacing.sp2) {
            Swatch(color: color)
            VStack(spacing: DesignTokens.Spacing.sp1) {
                channel("H", \.hue, 0 ... 360)
                channel("S", \.saturation, 0 ... 100)
                channel("B", \.brightness, 0 ... 100)
            }
        }
    }

    private func channel(_ name: String, _ path: WritableKeyPath<HSBColor, Double>, _ range: ClosedRange<Double>)
        -> some View
    {
        HStack(spacing: DesignTokens.Spacing.sp1) {
            Text(name)
                .font(DesignTokens.Typography.ui(DesignTokens.Typography.fsXS))
                .foregroundStyle(DesignTokens.Colors.textTertiary)
                .frame(width: 14)
            Slider(
                value: Binding(
                    get: { color[keyPath: path] },
                    set: {
                        var next = color
                        next[keyPath: path] = $0.rounded()
                        guard next != draft else { return }
                        draft = next
                        change(next.json)
                    }
                ),
                in: range
            ) { editing in
                if !editing, let draft {
                    release(draft.json)
                    self.draft = nil
                }
            }
            .tint(DesignTokens.Colors.accent)
            .accessibilityLabel(name)
        }
    }
}

/// The Color row's control on the device page (mockup 05): the value and "Adjust…", which opens `HSBControl` in a
/// popover so the row stays one line. The same `change` / `release` path as every other control (D-96).
struct HSBAdjust: View {
    let value: JSONValue?
    let label: String
    let change: (JSONValue) -> Void
    let release: (JSONValue) -> Void
    @State private var adjusting = false

    var body: some View {
        HStack(spacing: DesignTokens.Spacing.sp2) {
            Text(value.map { DeviceValueFormatter.format($0, for: .colorHSB) } ?? DeviceValueFormatter.placeholder)
                .font(DesignTokens.Typography.body)
                .foregroundStyle(DesignTokens.Colors.textPrimary)
                .lineLimit(1)
            TextButton("Adjust…") { adjusting = true }
                .accessibilityLabel("Adjust \(label)")
                .popover(isPresented: $adjusting) {
                    HSBControl(value: value, change: change, release: release)
                        .padding(DesignTokens.Spacing.sp3)
                        .frame(width: DesignTokens.Metrics.detailPanelWidth)
                }
        }
    }
}
