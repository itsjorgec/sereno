// DeviceControls — one capability row of the detail panel: the current value rendered by `valueKind` and, for the
// six writable capabilities (D-31), the manual control with its Verifying… status (PRD §7.2 A2). Controls never wait
// for the device (D-96): they show the value asked for at once and `DevicesModel` writes it latest-wins.

import DeviceKit
import FlowEngine
import SwiftUI

struct CapabilityRow: View {
    @Bindable var devices: DevicesModel
    let device: Device
    let capability: Capability

    private var editable: Bool {
        capability.isWritable && device.reachable
    }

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

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp1) {
            HStack(alignment: .center, spacing: DesignTokens.Spacing.sp2) {
                label
                control
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if let text = statusText {
                Text(text)
                    .font(DesignTokens.Typography.ui(DesignTokens.Typography.fsXS))
                    .foregroundStyle(statusColor)
                    .padding(.leading, 118 + DesignTokens.Spacing.sp2)
                    .accessibilityLabel("\(DeviceLabels.name(of: capability, on: device)): \(text)")
            }
        }
        .padding(.vertical, DesignTokens.Spacing.sp1)
        .frame(minHeight: DesignTokens.Metrics.rowHeight + 2)
    }

    /// HomeKit's own name for an unmapped characteristic, when the accessory gives one (D-71).
    private var homeKitName: String? {
        capability.isVendor ? device.capabilityNames[capability.stringValue] : nil
    }

    /// Unmapped characteristics read HomeKit's name for them, or "Unmapped" when there is none, with their id
    /// underneath in monospace.
    private var label: some View {
        VStack(alignment: .leading, spacing: 0) {
            if case let .custom(id) = capability {
                Group {
                    if let homeKitName {
                        Text(homeKitName)
                            .foregroundStyle(DesignTokens.Colors.textSecondary)
                    } else {
                        Text("Unmapped")
                            .foregroundStyle(DesignTokens.Colors.warning)
                    }
                }
                .font(DesignTokens.Typography.subtitle)
                .lineLimit(1)
                .help(homeKitName.map { "\($0) · unmapped" } ?? "Unmapped")
                Text(id)
                    .font(DesignTokens.Typography.ui(DesignTokens.Typography.fsXS).monospaced())
                    .foregroundStyle(DesignTokens.Colors.textTertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            } else {
                Text(DeviceLabels.name(of: capability, on: device))
                    .font(DesignTokens.Typography.subtitle)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
            }
        }
        .frame(width: 118, alignment: .leading)
    }

    // MARK: Control by valueKind

    @ViewBuilder
    private var control: some View {
        switch capability.valueKind {
        case .boolean where editable:
            AccentSwitch(
                DeviceLabels.name(of: capability, on: device),
                isOn: Binding(
                    get: { shown?.boolValue ?? false },
                    set: { set(.bool($0)) }
                )
            )
        case let .number(unit, _, _) where editable:
            NumberSlider(
                value: shown?.doubleValue,
                range: Self.sliderRange(for: capability),
                unit: unit,
                label: DeviceLabels.name(of: capability, on: device),
                change: { set(.number($0)) },
                release: { release(.number($0)) }
            )
        case let .enumeration(values) where editable:
            SegmentedControl(
                selection: Binding(
                    get: { shown?.stringValue ?? "" },
                    set: { set(.string($0)) }
                ),
                options: Self.writableOptions(for: capability, values: values),
                accessibilityLabel: DeviceLabels.name(of: capability, on: device),
                density: .dense
            ) { $0.prefix(1).uppercased() + $0.dropFirst() }
        case .object where editable:
            HSBControl(value: shown, change: { set($0) }, release: { release($0) })
        default:
            readOnly
        }
    }

    private var readOnly: some View {
        HStack(spacing: DesignTokens.Spacing.sp2) {
            if capability.valueKind == .object, let color = HSBColor(current) {
                Swatch(color: color)
            }
            Text(current.map { DeviceValueFormatter.format($0, for: capability) } ?? DeviceValueFormatter.placeholder)
                .font(DesignTokens.Typography.body)
                .foregroundStyle(DesignTokens.Colors.textPrimary)
        }
    }

    private func set(_ value: JSONValue) {
        devices.set(capability, value, on: device.id)
    }

    private func release(_ value: JSONValue) {
        devices.release(capability, value, on: device.id)
    }

    // MARK: Status line

    private var statusText: String? {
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
