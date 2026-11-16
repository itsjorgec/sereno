// DeviceReadingViews — the Controls and Readings cells of the Devices table (D-80, D-81, D-83): each reading is its
// glyph and its value, named in the tooltip and the spoken label; a cell shows whole readings only, as many as fit
// (`ViewThatFits`, D-79's approach), then "+N" whose tooltip lists every reading with its name. Read-only: nothing
// here writes to a device. In a selected row every text is `textOnAccent` (`\.sectionGridRowIsSelected`). The cell
// speaks every reading in full (not only those that fit), and each reading is a named accessibility action.

import DeviceKit
import SwiftUI

/// One Controls or Readings cell.
struct ReadingCellView: View {
    let cell: DeviceReadingCell
    /// An unreachable device's last known values step down to secondary text (D-82).
    var dimmed = false
    /// A click on one reading (D-81: opens the device page on that capability); `nil` leaves readings inert.
    var onSelect: ((Capability) -> Void)?
    @Environment(\.sectionGridRowIsSelected) private var isSelected

    var body: some View {
        Group {
            if cell.isEmpty {
                Text(DeviceValueFormatter.placeholder)
                    .font(DesignTokens.Typography.body)
                    .foregroundStyle(isSelected ? DesignTokens.Colors.textOnAccent : DesignTokens.Colors.textTertiary)
            } else {
                ViewThatFits(in: .horizontal) {
                    ForEach(ReadingFitPlan.candidates(for: cell), id: \.self) { visible in
                        line(ReadingFitPlan.plan(cell, visible: visible))
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(cell.isEmpty ? "None" : cell.tooltip.replacingOccurrences(of: "\n", with: ", "))
        .accessibilityActions {
            if let onSelect {
                ForEach(cell.readings) { reading in
                    Button("Open \(reading.name)") { onSelect(reading.capability) }
                }
            }
        }
    }

    private func line(_ plan: (shown: [DeviceReading], overflow: ReadingFitPlan.Overflow?)) -> some View {
        HStack(spacing: DesignTokens.Spacing.sp3) {
            ForEach(plan.shown) { reading in
                ReadingView(reading: reading, dimmed: dimmed, onSelect: onSelect)
            }
            if let overflow = plan.overflow {
                OverflowView(overflow: overflow, tooltip: cell.tooltip)
            }
        }
        .fixedSize()
    }
}

/// One reading: glyph (or swatch) and value; a named custom capability reads "Name value unit" in neutral text (D-83,
/// D-132).
struct ReadingView: View {
    let reading: DeviceReading
    var dimmed = false
    /// A click on the reading (D-81); `nil` leaves it inert.
    var onSelect: ((Capability) -> Void)?
    @Environment(\.sectionGridRowIsSelected) private var isSelected

    var body: some View {
        HStack(spacing: DesignTokens.Spacing.sp1) {
            if reading.isOther {
                Text(reading.name)
                    .foregroundStyle(secondary)
                Text(reading.text)
                    .foregroundStyle(dimmed ? secondary : primary)
            } else if reading.capability == .colorHSB {
                swatch
            } else {
                if let symbol = DeviceLabels.symbol(for: reading.capability, value: reading.value) {
                    Image(systemName: symbol)
                        .font(DesignTokens.Typography.subtitle)
                        .foregroundStyle(secondary)
                }
                Text(reading.text)
                    .fontWeight(isOn ? DesignTokens.Typography.weightMedium : DesignTokens.Typography.weightRegular)
                    .foregroundStyle(valueColor)
            }
        }
        .font(DesignTokens.Typography.body)
        .lineLimit(1)
        .fixedSize()
        .contentShape(Rectangle())
        .help(reading.tooltip)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(reading.label)
        .modifier(ReadingSelect(capability: reading.capability, onSelect: onSelect))
    }

    /// "On" reads in medium weight, "Off" in secondary text (mockup 05 "Rest").
    private var isOn: Bool {
        reading.capability == .onOff && reading.value?.boolValue == true && !dimmed
    }

    private var valueColor: Color {
        if dimmed || (reading.capability == .onOff && reading.value?.boolValue != true) {
            return secondary
        }
        return primary
    }

    /// Text on the accent in a selected row, else the D-102 colours.
    private var primary: Color {
        isSelected ? DesignTokens.Colors.textOnAccent : DesignTokens.Colors.textPrimary
    }

    private var secondary: Color {
        isSelected ? DesignTokens.Colors.textOnAccent : DesignTokens.Colors.textSecondary
    }

    @ViewBuilder
    private var swatch: some View {
        if let color = HSBColor(reading.value) {
            Circle()
                .fill(color.color)
                .overlay(Circle().strokeBorder(DesignTokens.Colors.border, lineWidth: DesignTokens.Metrics.hairline))
                .frame(width: DesignTokens.Metrics.readingSwatchSize, height: DesignTokens.Metrics.readingSwatchSize)
        } else {
            Text(reading.text).foregroundStyle(secondary)
        }
    }
}

/// Makes a reading clickable when the cell asks for it (D-81); the "+N" item never is (hover only).
private struct ReadingSelect: ViewModifier {
    let capability: Capability
    let onSelect: ((Capability) -> Void)?

    func body(content: Content) -> some View {
        if let onSelect {
            content
                .onTapGesture { onSelect(capability) }
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { onSelect(capability) }
        } else {
            content
        }
    }
}

/// The trailing "+N" (a neutral chip) or "+N other" (neutral text); its tooltip lists every reading of the cell.
private struct OverflowView: View {
    let overflow: ReadingFitPlan.Overflow
    let tooltip: String
    @Environment(\.sectionGridRowIsSelected) private var isSelected

    var body: some View {
        Group {
            if overflow.isOtherOnly {
                Text(overflow.label)
                    .font(DesignTokens.Typography.body)
                    .foregroundStyle(isSelected ? DesignTokens.Colors.textOnAccent : DesignTokens.Colors.textSecondary)
            } else {
                Chip(overflow.label)
            }
        }
        .fixedSize()
        .help(tooltip)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(tooltip.replacingOccurrences(of: "\n", with: ", "))
    }
}

#Preview("Readings") {
    let light = Device(
        id: DeviceID(backend: "homekit", accessory: "A", service: "S"), backend: "homekit", name: "Dining Lights",
        room: "Dining Room", type: .light, capabilities: [.onOff, .brightness, .colorTemperature, .colorHSB],
        reachable: true, lastSeen: nil,
        state: ["on_off": true, "brightness": 75, "color_temperature": 2700, "color_hsb": ["h": 30, "s": 20, "b": 100]]
    )
    let consumption = CapabilityAlias(
        characteristic: "1", name: "Consumption", unit: "W", kind: .number(min: nil, max: nil, step: nil)
    )
    let air = CapabilityAliasTable([consumption]).apply(to: Device(
        id: DeviceID(backend: "homekit", accessory: "B", service: "S"), backend: "homekit", name: "Office Air",
        room: "Office", type: .sensor,
        capabilities: [.temperature, .humidity, .airQuality, .co2, .battery, .custom("1"), .custom("2")],
        reachable: true, lastSeen: nil,
        state: [
            "temperature": 22.8,
            "humidity": 41,
            "air_quality": "good",
            "co2": 612,
            "battery": 58,
            "custom(1)": 42.6,
        ],
        capabilityNames: ["custom(2)": "Rotation Speed"]
    ))
    ControlPreviewPair {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp3) {
            ForEach([480, 300, 160], id: \.self) { width in
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp1) {
                    ReadingCellView(cell: DeviceReadings.controls(of: light))
                    ReadingCellView(cell: DeviceReadings.readings(of: air))
                    ReadingCellView(cell: DeviceReadings.readings(of: air), dimmed: true)
                }
                .frame(width: CGFloat(width), alignment: .leading)
            }
        }
    }
}
