// CustomCapabilitySheetParts — small parts of the custom capability sheet (D-131): the switch with "On" / "Off" beside
// it that Writable and Hidden share (its text gives the row a baseline, so the label sits on the switch's line; note
// 2026-11-16), the footer's tooltip text, and the DEBUG probe through which hosted tests read where a row's label and
// control land (`CustomCapabilityDevicesHostedTests`; an offscreen host exposes no accessibility tree).

import SwiftUI

extension CustomCapabilitySheetText {
    /// The footer's tooltip: the whole Used-by line, then "· N Flows: <names>" when Flows rely on the alias.
    static func usedByTooltip(_ names: [String], flowNames: [String]) -> String {
        let line = usedBy(names)
        guard !flowNames.isEmpty else { return line }
        return line + " " + flows(flowNames.count) + ": " + flowNames.joined(separator: ", ")
    }

    /// The text beside a sheet switch: "On" / "Off".
    static func switchState(_ isOn: Bool) -> String {
        isOn ? "On" : "Off"
    }
}

/// A sheet switch with "On" / "Off" beside it (or `text`, "HomeKit marks it read only"): the text gives the row a
/// baseline, so its label sits level with the switch (D-131; Writable and Hidden).
struct SheetSwitch: View {
    let label: String
    @Binding var isOn: Bool
    var text: String?
    @Environment(\.isEnabled) private var isEnabled

    init(_ label: String, isOn: Binding<Bool>, text: String? = nil) {
        self.label = label
        _isOn = isOn
        self.text = text
    }

    var body: some View {
        HStack(spacing: DesignTokens.Spacing.sp2) {
            AccentSwitch(label, isOn: $isOn)
            Text(text ?? CustomCapabilitySheetText.switchState(isOn))
                .font(DesignTokens.Typography.body)
                .foregroundStyle(isEnabled ? DesignTokens.Colors.textSecondary : DesignTokens.Colors.textTertiary)
        }
    }
}

/// The two parts of a sheet row the probe records.
enum SheetRowPart: Hashable {
    case label
    case control
}

/// Records a sheet row part's frame in `SheetRowProbe` (DEBUG builds only).
struct SheetRowProbeFrame: ViewModifier {
    let row: String
    let part: SheetRowPart

    func body(content: Content) -> some View {
        #if DEBUG
            content.onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
                SheetRowProbe.frames[row, default: [:]][part] = frame
            }
        #else
            content
        #endif
    }
}

#if DEBUG
    @MainActor
    enum SheetRowProbe {
        /// The last frame of each sheet row's label and control, by the row's label, in window coordinates.
        static var frames: [String: [SheetRowPart: CGRect]] = [:]
    }
#endif

#Preview("Sheet switches") {
    ControlPreviewPair {
        VStack(alignment: .leading) {
            SheetSwitch("Hidden", isOn: .constant(true))
            SheetSwitch("Writable", isOn: .constant(false), text: "HomeKit marks it read only")
                .disabled(true)
        }
    }
}
