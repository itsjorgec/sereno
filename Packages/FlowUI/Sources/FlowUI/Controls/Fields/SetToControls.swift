// SetToControls — the pieces of the Device Action's "Set to" row (D-91, `mockups/06-flow-device-config.html`
// `value`): segments in the capability's words, a slider with the device's current value marked on the track (or a
// hue strip for a colour), and the `{{ }}` button that swaps the control for a template and back. None of them
// writes to a device: they edit the Flow's stored value, so the slider commits once, on release (D-96 applies only
// to controls that write to a device). With the devices' own range the slider takes the device page's scale
// (`SliderScale`, D-115): snapping, ticks and a temperature in the display unit.

import FlowEngine
import SwiftUI

private typealias Tokens = DesignTokens.Metrics.ValueControls
private typealias Ticks = DesignTokens.Metrics.SliderSteps

// MARK: - Segments

/// Two or three choices side by side at their natural width, the chosen one filled (`accentSoft`, `accent` text).
/// VoiceOver reads the group as `label` and each segment by the capability's word, with the selected trait.
struct ValueSegments: View {
    let label: String
    let choices: [CapabilityValueModel.Choice]
    /// The chosen ``CapabilityValueModel/Choice/id``; `nil` when the stored value is none of them.
    let selection: String?
    let choose: (CapabilityValueModel.Choice) -> Void

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(choices.enumerated()), id: \.element.id) { index, choice in
                if index > 0 {
                    DesignTokens.Colors.border.frame(width: DesignTokens.Metrics.hairline)
                }
                ValueSegment(title: choice.title, isSelected: choice.id == selection) { choose(choice) }
            }
        }
        .frame(height: Tokens.controlHeight)
        .clipShape(RoundedRectangle(cornerRadius: DesignTokens.Radius.control))
        .overlay(RoundedRectangle(cornerRadius: DesignTokens.Radius.control)
            .strokeBorder(DesignTokens.Colors.border, lineWidth: DesignTokens.Metrics.hairline))
        .fixedSize()
        .accessibilityElement(children: .contain)
        .accessibilityLabel(label)
    }
}

private struct ValueSegment: View {
    let title: String
    let isSelected: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(DesignTokens.Typography.ui(
                    DesignTokens.Typography.fsMD,
                    weight: isSelected ? DesignTokens.Typography.weightMedium : DesignTokens.Typography.weightRegular
                ))
                .foregroundStyle(isSelected ? DesignTokens.Colors.accent : DesignTokens.Colors.textSecondary)
                .lineLimit(1)
                .padding(.horizontal, Tokens.segmentPadding)
                .frame(maxHeight: .infinity)
                .background {
                    if isSelected {
                        AccentSoftFill()
                    } else if hovering {
                        DesignTokens.Colors.surfaceHover
                    } else {
                        DesignTokens.Colors.surfaceRaised
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel(title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

// MARK: - The {{ }} button

/// `{{ }}` at the end of the row: filled while the template is in use; pressing it again brings the control back.
/// Shared by "Set to" (D-91) and the trigger's Threshold and Value (D-92). VoiceOver reads what it does and whether
/// the template is on ("Use a value, template on").
struct TemplateToggleButton: View {
    let isOn: Bool
    let action: () -> Void
    @State private var hovering = false
    @Environment(\.colorScheme) private var colorScheme

    /// What the button does, for its tooltip and for VoiceOver.
    nonisolated static func title(isOn: Bool) -> String {
        isOn ? "Use a value" : "Use a template"
    }

    /// Whether the template is in use, for VoiceOver.
    nonisolated static func spokenState(isOn: Bool) -> String {
        isOn ? "template on" : "template off"
    }

    var body: some View {
        Button(action: action) {
            Text("{{ }}")
                .font(DesignTokens.Typography.template)
                .foregroundStyle(foreground)
                .padding(.horizontal, Tokens.templateButtonPadding)
                .frame(height: Tokens.controlHeight)
                .background(background, in: RoundedRectangle(cornerRadius: DesignTokens.Radius.control))
                .overlay {
                    if !isOn {
                        RoundedRectangle(cornerRadius: DesignTokens.Radius.control)
                            .strokeBorder(DesignTokens.Colors.border, lineWidth: DesignTokens.Metrics.hairline)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .fixedSize()
        .onHover { hovering = $0 }
        .help(Self.title(isOn: isOn))
        .accessibilityLabel(Self.title(isOn: isOn))
        .accessibilityValue(Self.spokenState(isOn: isOn))
    }

    private var foreground: Color {
        if isOn {
            return DesignTokens.Colors.accent
        }
        return hovering ? DesignTokens.Colors.textPrimary : DesignTokens.Colors.textSecondary
    }

    private var background: Color {
        if isOn {
            return DesignTokens.Colors.accentSoft(for: colorScheme)
        }
        return hovering ? DesignTokens.Colors.surfaceHover : DesignTokens.Colors.surfaceRaised
    }
}

// MARK: - Slider

/// Where things sit on a slider, as fractions and points. UIKit-free so the mapping is tested.
enum SliderGeometry {
    /// `value`'s place on `track`, clamped to 0…1.
    static func fraction(of value: Double, in track: ClosedRange<Double>) -> Double {
        let span = track.upperBound - track.lowerBound
        guard span > 0 else { return 0 }
        return min(1, max(0, (value - track.lowerBound) / span))
    }

    /// The whole-`step` value at `fraction` of `track`.
    static func value(atFraction fraction: Double, in track: ClosedRange<Double>, step: Double = 1) -> Double {
        let raw = track.lowerBound + min(1, max(0, fraction)) * (track.upperBound - track.lowerBound)
        guard step > 0 else { return raw }
        return min(track.upperBound, max(track.lowerBound, (raw / step).rounded() * step))
    }

    /// The knob's centre for `fraction` on a slider `width` wide: the knob stays inside the frame.
    static func position(of fraction: Double, width: CGFloat, knob: CGFloat) -> CGFloat {
        knob / 2 + CGFloat(fraction) * max(0, width - knob)
    }

    /// The fraction under the pointer at `x`.
    static func fraction(atX x: CGFloat, width: CGFloat, knob: CGFloat) -> Double {
        let usable = width - knob
        guard usable > 0 else { return 0 }
        return Double((x - knob / 2) / usable)
    }

    /// One VoiceOver increment: a hundredth of the track, at least one whole step.
    static func increment(for track: ClosedRange<Double>) -> Double {
        max(1, ((track.upperBound - track.lowerBound) / 100).rounded())
    }
}

/// A slider over `track` that shows the value being dragged at once and reports it through `change`; the final
/// value goes to `commit` on release. `mark` draws the device's current value as a thin bar with a dot; a `hue`
/// slider's track is the hue strip and has no filled part. With a `scale` (the device's range, D-115) a drag snaps
/// to its step, VoiceOver moves one step at a time and a tick marks each step when there are at most 20; `value`,
/// `track` and `mark` are then in the scale's display unit (``SliderScale/range``).
struct ValueSlider: View {
    enum Style { case fill, hue }

    let label: String
    let value: Double
    let track: ClosedRange<Double>
    var mark: Double?
    var style: Style = .fill
    var scale: SliderScale?
    /// The value with its unit, for VoiceOver ("40%").
    let spoken: (Double) -> String
    let change: (Double) -> Void
    let commit: (Double) -> Void

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let knobX = SliderGeometry.position(
                of: SliderGeometry.fraction(of: value, in: track), width: width, knob: Tokens.knobSize
            )
            ZStack(alignment: .leading) {
                trackView
                if style == .fill {
                    Capsule().fill(DesignTokens.Colors.accent)
                        .frame(width: knobX, height: Tokens.trackHeight)
                }
                if let mark {
                    markView
                        .position(
                            x: SliderGeometry.position(
                                of: SliderGeometry.fraction(of: mark, in: track), width: width, knob: Tokens.knobSize
                            ),
                            y: proxy.size.height / 2
                        )
                }
                Circle()
                    .fill(DesignTokens.Colors.surfaceRaised)
                    .overlay(Circle().strokeBorder(
                        DesignTokens.Colors.borderStrong, lineWidth: DesignTokens.Metrics.hairline
                    ))
                    .tokenShadow(.node)
                    .frame(width: Tokens.knobSize, height: Tokens.knobSize)
                    .position(x: knobX, y: proxy.size.height / 2)
            }
            .frame(maxHeight: .infinity)
            .overlay(alignment: .topLeading) { ticks(width: width, height: proxy.size.height) }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                change(valueAt(drag.location.x, width: width))
            }.onEnded { drag in
                commit(valueAt(drag.location.x, width: width))
            })
        }
        .frame(minWidth: Tokens.sliderMinWidth, maxWidth: .infinity)
        .frame(height: Tokens.controlHeight)
        .accessibilityElement()
        .accessibilityLabel(label)
        .accessibilityValue(spokenValue)
        .accessibilityAdjustableAction { direction in
            let step = scale?.step ?? SliderGeometry.increment(for: track)
            let snap: (Double) -> Double = { scale?.snap($0) ?? $0 }
            switch direction {
            case .increment: commit(snap(min(track.upperBound, value + step)))
            case .decrement: commit(snap(max(track.lowerBound, value - step)))
            @unknown default: break
            }
        }
    }

    /// "40%", then where the device is now ("40%, now 75%").
    private var spokenValue: String {
        spoken(value) + (mark.map { ", now " + spoken($0) } ?? "")
    }

    private func valueAt(_ x: CGFloat, width: CGFloat) -> Double {
        let fraction = SliderGeometry.fraction(atX: x, width: width, knob: Tokens.knobSize)
        guard let scale else { return SliderGeometry.value(atFraction: fraction, in: track) }
        return scale.snap(SliderGeometry.value(atFraction: fraction, in: track, step: 0))
    }

    /// One short mark per step under the track (D-115), centred under the knob at either end.
    @ViewBuilder
    private func ticks(width: CGFloat, height: CGFloat) -> some View {
        let fractions = scale?.tickFractions ?? []
        if !fractions.isEmpty {
            let top = height / 2 + Tokens.trackHeight / 2 + Ticks.tickOffset + Ticks.tickHeight / 2
            ZStack(alignment: .topLeading) {
                ForEach(Array(fractions.enumerated()), id: \.offset) { _, fraction in
                    Capsule()
                        .fill(DesignTokens.Colors.textTertiary)
                        .frame(width: Ticks.tickWidth, height: Ticks.tickHeight)
                        .position(
                            x: SliderGeometry.position(of: fraction, width: width, knob: Tokens.knobSize), y: top
                        )
                }
            }
            .frame(width: width, height: height)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    @ViewBuilder
    private var trackView: some View {
        switch style {
        case .fill:
            Capsule().fill(DesignTokens.Colors.surfaceActive)
                .frame(height: Tokens.trackHeight)
        case .hue:
            Capsule().fill(HueStrip.gradient)
                .overlay(Capsule().strokeBorder(DesignTokens.Colors.border, lineWidth: DesignTokens.Metrics.hairline))
                .frame(height: Tokens.hueTrackHeight)
        }
    }

    private var markView: some View {
        VStack(spacing: 0) {
            Circle().fill(DesignTokens.Colors.textSecondary)
                .frame(width: Tokens.markDot, height: Tokens.markDot)
            Capsule().fill(DesignTokens.Colors.textSecondary)
                .frame(width: Tokens.markWidth, height: Tokens.markHeight - Tokens.markDot)
        }
        .accessibilityHidden(true)
    }
}

/// The hue strip and the colour swatch: with the swatch, the only computed colours on the form (mockup `value`).
enum HueStrip {
    static let gradient = LinearGradient(
        colors: stride(from: 0, through: 6, by: 1).map { Color(hue: Double($0) / 6, saturation: 1, brightness: 1) },
        startPoint: .leading, endPoint: .trailing
    )

    /// The colour of an `{ h, s, b }` value (hue in degrees, saturation and brightness in percent).
    static func color(hue: Double, saturation: Double, brightness: Double) -> Color {
        Color(
            hue: SliderGeometry.fraction(of: hue, in: CapabilityValueModel.hueTrack),
            saturation: SliderGeometry.fraction(of: saturation, in: CapabilityValueModel.percentTrack),
            brightness: SliderGeometry.fraction(of: brightness, in: CapabilityValueModel.percentTrack)
        )
    }
}

/// A 24 pt colour sample with a hairline border.
struct ColorSwatch: View {
    let color: Color

    var body: some View {
        RoundedRectangle(cornerRadius: DesignTokens.Radius.control)
            .fill(color)
            .frame(width: Tokens.controlHeight, height: Tokens.controlHeight)
            .overlay(RoundedRectangle(cornerRadius: DesignTokens.Radius.control)
                .strokeBorder(DesignTokens.Colors.border, lineWidth: DesignTokens.Metrics.hairline))
            .accessibilityHidden(true)
    }
}

#Preview("Set to pieces") {
    struct Demo: View {
        @State private var level: Double = 40
        @State private var hue: Double = 210
        @State private var on = "false"
        @State private var template = false
        var body: some View {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp3) {
                HStack {
                    ValueSegments(
                        label: "Set to",
                        choices: [.init(value: true, title: "On"), .init(value: false, title: "Off")],
                        selection: on
                    ) { on = $0.id }
                    Spacer(minLength: 0)
                    TemplateToggleButton(isOn: template) { template.toggle() }
                }
                ValueSlider(
                    label: "Set to", value: level, track: 0 ... 100, mark: 75,
                    spoken: { "\(Int($0))%" }, change: { level = $0 }, commit: { level = $0 }
                )
                HStack {
                    ColorSwatch(color: HueStrip.color(hue: hue, saturation: 60, brightness: 100))
                    ValueSlider(
                        label: "Set to hue", value: hue, track: 0 ... 360, mark: 30, style: .hue,
                        spoken: { "\(Int($0))°" }, change: { hue = $0 }, commit: { hue = $0 }
                    )
                }
            }
            .frame(width: 340)
        }
    }
    return ControlPreviewPair { Demo() }
}
