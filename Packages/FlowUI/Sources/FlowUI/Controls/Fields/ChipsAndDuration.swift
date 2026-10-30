// list → chips, duration → validated text field (DESIGN §8).

import SwiftUI

/// Editing rules for `ChipsControl`: trimmed, non-empty, no duplicates.
public enum ChipsEditing {
    /// `items` with `entry` appended, or `nil` when the entry is blank or already present.
    public static func adding(_ entry: String, to items: [String]) -> [String]? {
        let trimmed = entry.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !items.contains(trimmed) else { return nil }
        return items + [trimmed]
    }
}

/// list → chips; type and press return to add, the × removes.
public struct ChipsControl: View {
    @Binding private var items: [String]
    private let label: String
    private let placeholder: String
    @State private var draft = ""

    public init(_ label: String, items: Binding<[String]>, placeholder: String = "Add…") {
        self.label = label
        _items = items
        self.placeholder = placeholder
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp1) {
            if !items.isEmpty {
                ChipRow {
                    ForEach(items, id: \.self) { item in
                        Chip(MiddleElision.chip(item)) {
                            items.removeAll { $0 == item }
                        }
                        .help(item)
                    }
                }
            }
            FieldTextInput(text: $draft, prompt: placeholder, accessibilityName: "Add to \(label)", onSubmit: commit)
                .frame(maxWidth: 160)
        }
    }

    private func commit() {
        if let updated = ChipsEditing.adding(draft, to: items) {
            items = updated
        }
        draft = ""
    }
}

/// duration → accepts `30s`, `5m`, `2h`, `1d`, bare seconds or a `{{ … }}` template; shows the normalised form and an
/// inline error.
public struct DurationControl: View {
    @Binding private var text: String
    private let label: String
    private let placeholder: String

    public init(_ label: String, text: Binding<String>, placeholder: String = "30s") {
        self.label = label
        _text = text
        self.placeholder = placeholder
    }

    private var evaluation: DurationInput.Result {
        DurationInput.evaluate(text)
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp1) {
            HStack(spacing: DesignTokens.Spacing.sp2) {
                FieldTextInput(
                    text: $text, prompt: placeholder, accessibilityName: label, monospaced: true,
                    severity: evaluation.error == nil ? nil : .error
                )
                .frame(width: evaluation.isTemplate ? nil : 96)
                if evaluation.isTemplate {
                    Text("template")
                        .font(DesignTokens.Typography.subtitle)
                        .foregroundStyle(DesignTokens.Colors.textTertiary)
                        .accessibilityLabel("Template, resolved when the Flow runs")
                } else if let normalized = evaluation.normalized,
                          normalized != text.trimmingCharacters(in: .whitespaces)
                {
                    Text("= \(normalized)")
                        .font(DesignTokens.Typography.mono(DesignTokens.Typography.fsSM))
                        .foregroundStyle(DesignTokens.Colors.textTertiary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .accessibilityLabel("Normalised to \(normalized)")
                }
            }
            if let error = evaluation.error {
                FieldMessageView(message: .error(error))
            }
        }
    }
}

#Preview("Chips and duration") {
    struct Demo: View {
        @State private var items = ["kitchen", "night"]
        @State private var good = "90"
        @State private var bad = "5 minutes"
        var body: some View {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp2) {
                StackedRow("Tags") { ChipsControl("Tags", items: $items) }
                LabeledRow("Wait") { DurationControl("Wait", text: $good) }
                LabeledRow("Wait") { DurationControl("Wait", text: $bad) }
            }
            .frame(width: 340)
        }
    }
    return ControlPreviewPair { Demo() }
}
