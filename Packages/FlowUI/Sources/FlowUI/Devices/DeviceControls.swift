// DeviceControls — one capability row of the device page (D-85, mockup 05 "Chosen design" `.pg-row`): glyph, name,
// the value now (for the six writable capabilities of D-31, the manual control), the Changed cell (Writing… /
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
        let value = current.map { DeviceValueFormatter.format($0, for: capability) } ?? "no value"
        let parts = [name, value, statusText ?? changedText, usedText.map { "used in \($0)" }, offReason]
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

    @ViewBuilder
    private var now: some View {
        if capability.isWritable, let offReason {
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
        case .boolean where capability.isWritable:
            AccentSwitch(
                DeviceLabels.name(of: capability, on: device),
                isOn: Binding(
                    get: { shown?.boolValue ?? false },
                    set: { release(.bool($0)) }
                )
            )
        case let .number(unit, _, _) where capability.isWritable:
            NumberSlider(
                value: shown?.doubleValue,
                range: Self.sliderRange(for: capability),
                unit: unit,
                label: DeviceLabels.name(of: capability, on: device),
                change: { set(.number($0)) },
                release: { release(.number($0)) }
            )
        case let .enumeration(values) where capability.isWritable:
            SegmentedControl(
                selection: Binding(
                    get: { shown?.stringValue ?? "" },
                    set: { release(.string($0)) }
                ),
                options: Self.writableOptions(for: capability, values: values),
                accessibilityLabel: DeviceLabels.name(of: capability, on: device),
                density: .dense
            ) { $0.prefix(1).uppercased() + $0.dropFirst() }
        case .object where capability.isWritable:
            HSBAdjust(value: shown, label: name, change: { set($0) }, release: { release($0) })
        default:
            if capability.isVendor {
                otherValue
            } else {
                readOnly
            }
        }
    }

    private var readOnly: some View {
        Text(current.map { DeviceValueFormatter.format($0, for: capability) } ?? DeviceValueFormatter.placeholder)
            .font(DesignTokens.Typography.body)
            .foregroundStyle(valueColor)
            .lineLimit(1)
    }

    private func set(_ value: JSONValue) {
        devices.set(capability, value, on: device.id)
    }

    private func release(_ value: JSONValue) {
        devices.release(capability, value, on: device.id)
    }

    // MARK: Status line

    private var statusText: String? {
        Self.statusText(verify, for: capability)
    }

    /// What the Changed cell reads: a write's Writing… / Verifying… / outcome first, else the log's "Changed … ago"
    /// or "No change recorded", else nothing.
    static func changedCellText(_ verify: VerifyState, changed: String?, for capability: Capability) -> String? {
        statusText(verify, for: capability) ?? changed
    }

    static func statusText(_ verify: VerifyState, for capability: Capability) -> String? {
        switch verify {
        case .idle, .writing: verify.text
        case .verifying: "Verifying…"
        case let .verified(value): "Verified · " + DeviceValueFormatter.format(value, for: capability)
        case let .notVerified(readBack):
            "Not verified" + (readBack.map { " · read back " + DeviceValueFormatter.format($0, for: capability) } ?? "")
        case let .failed(message): message
        }
    }

    private var statusColor: Color {
        switch verify {
        case .verified: DesignTokens.Colors.success
        case .failed: DesignTokens.Colors.danger
        case .writing, .verifying, .notVerified: DesignTokens.Colors.warning
        case .idle: DesignTokens.Colors.textTertiary
        }
    }

    static func sliderRange(for capability: Capability) -> ClosedRange<Double> {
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

    /// Lock and target position accept two values; jammed/unknown are states, not commands.
    static func writableOptions(for capability: Capability, values: [String]) -> [String] {
        switch capability {
        case .lock: ["secured", "unsecured"]
        default: values
        }
    }
}

/// A slider that follows the drag (D-96): every whole-number change goes to `change`, the last one to `release`
/// when the drag ends; it never waits for the device. The value and unit sit at its right.
struct NumberSlider: View {
    let value: Double?
    let range: ClosedRange<Double>
    let unit: String?
    let label: String
    let change: (Double) -> Void
    let release: (Double) -> Void
    @State private var draft: Double?

    var body: some View {
        HStack(spacing: DesignTokens.Spacing.sp2) {
            Slider(
                value: Binding(
                    get: { draft ?? value ?? range.lowerBound },
                    set: {
                        let next = $0.rounded()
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
            .accessibilityLabel(label)
            Text(DeviceValueFormatter.numberText(draft ?? value ?? range.lowerBound) + suffix)
                .font(DesignTokens.Typography.subtitle)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .frame(width: 56, alignment: .trailing)
        }
    }

    private var suffix: String {
        guard let unit else { return "" }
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
