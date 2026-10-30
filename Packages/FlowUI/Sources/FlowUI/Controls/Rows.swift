// SectionHeader, LabeledRow, StackedRow, StatusDot (DESIGN §2.5, §3 badges, §8 "Rows", D-15).

import SwiftUI

/// Inline validation under a field: `danger` for errors, `warning` for unresolved references (DESIGN §8).
public struct FieldMessage: Sendable, Hashable {
    public enum Severity: Sendable, Hashable {
        case error
        case warning
    }

    public var severity: Severity
    public var text: String

    public init(_ severity: Severity, _ text: String) {
        self.severity = severity
        self.text = text
    }

    public static func error(_ text: String) -> FieldMessage {
        FieldMessage(.error, text)
    }

    public static func warning(_ text: String) -> FieldMessage {
        FieldMessage(.warning, text)
    }
}

struct FieldMessageView: View {
    let message: FieldMessage

    var body: some View {
        Text(message.text)
            .font(DesignTokens.Typography.subtitle)
            .foregroundStyle(message.severity == .error ? DesignTokens.Colors.danger : DesignTokens.Colors.warning)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityLabel("\(message.severity == .error ? "Error" : "Warning"): \(message.text)")
    }
}

/// 11 pt semibold secondary uppercase, with an optional trailing accessory (count, button).
public struct SectionHeader<Trailing: View>: View {
    private let title: String
    private let trailing: Trailing

    public init(_ title: String, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.trailing = trailing()
    }

    public var body: some View {
        HStack {
            Text(title.uppercased())
                .font(DesignTokens.Typography.ui(
                    DesignTokens.Typography.fsSM,
                    weight: DesignTokens.Typography.weightSemibold
                ))
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .accessibilityLabel(title)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            trailing
        }
        .frame(minHeight: DesignTokens.Metrics.rowHeight)
    }
}

public extension SectionHeader where Trailing == EmptyView {
    init(_ title: String) {
        self.init(title) { EmptyView() }
    }
}

/// Label left (11 pt secondary, leading-aligned in a 96 pt column; D-60), control right, 28 pt tall (DESIGN §8 "Rows").
/// The label names the row's container (`.contain`), never each child, so buttons inside a composite control
/// keep their own names.
public struct LabeledRow<Control: View>: View {
    public static var labelWidth: CGFloat {
        96
    }

    /// Leading edge of the label column, like every inline label in the app (D-60).
    public static var labelAlignment: Alignment {
        .leading
    }

    private let label: String
    private let message: FieldMessage?
    private let control: Control

    public init(_ label: String, message: FieldMessage? = nil, @ViewBuilder control: () -> Control) {
        self.label = label
        self.message = message
        self.control = control()
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp1) {
            HStack(alignment: .center, spacing: DesignTokens.Spacing.sp2) {
                Text(label)
                    .font(DesignTokens.Typography.subtitle)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .multilineTextAlignment(.leading)
                    .frame(width: Self.labelWidth, alignment: Self.labelAlignment)
                    .accessibilityHidden(true)
                control
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel(label)
            }
            .frame(minHeight: DesignTokens.Metrics.rowHeight)
            if let message {
                FieldMessageView(message: message)
                    .padding(.leading, Self.labelWidth + DesignTokens.Spacing.sp2)
            }
        }
    }
}

/// Label above the control, for multi-line controls (JSON, rules, multi-line templates; D-15).
public struct StackedRow<Control: View>: View {
    private let label: String
    private let message: FieldMessage?
    private let control: Control

    public init(_ label: String, message: FieldMessage? = nil, @ViewBuilder control: () -> Control) {
        self.label = label
        self.message = message
        self.control = control()
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp1) {
            Text(label)
                .font(DesignTokens.Typography.subtitle)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .padding(.top, DesignTokens.Spacing.sp1)
                .accessibilityHidden(true)
            control
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .contain)
                .accessibilityLabel(label)
            if let message {
                FieldMessageView(message: message)
            }
        }
    }
}

/// A status dot using the DESIGN §3 badge colours: never = hollow `borderStrong` ring, ok = `success`,
/// error = `danger`, running = `accent` with a 1 s pulse.
public struct StatusDot: View {
    public enum Kind: Sendable, Hashable, CaseIterable {
        case ok
        case error
        case running
        case never

        public var accessibilityName: String {
            switch self {
            case .ok: "OK"
            case .error: "Error"
            case .running: "Running"
            case .never: "Never run"
            }
        }
    }

    private let kind: Kind
    private let size: CGFloat
    @State private var pulsing = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(_ kind: Kind, size: CGFloat = 8) {
        self.kind = kind
        self.size = size
    }

    public var body: some View {
        Group {
            switch kind {
            case .ok: Circle().fill(DesignTokens.Colors.success)
            case .error: Circle().fill(DesignTokens.Colors.danger)
            case .running:
                Circle().fill(DesignTokens.Colors.accent)
                    .opacity(pulsing ? 0.35 : 1)
                    .onAppear {
                        guard !reduceMotion else { return }
                        withAnimation(.easeInOut(duration: 1).repeatForever(autoreverses: true)) { pulsing = true }
                    }
            case .never: Circle().strokeBorder(DesignTokens.Colors.borderStrong, lineWidth: 1.5)
            }
        }
        .frame(width: size, height: size)
        .accessibilityElement()
        .accessibilityLabel(kind.accessibilityName)
    }
}

#Preview("Rows") {
    ControlPreviewPair {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp1) {
            SectionHeader("Configuration") { Text("3").font(DesignTokens.Typography.subtitle) }
            LabeledRow("Name") { Text("Kitchen lamp").font(DesignTokens.Typography.body) }
            LabeledRow("Timeout", message: .error("Must be greater than zero.")) {
                Text("0").font(DesignTokens.Typography.body)
            }
            StackedRow("Body", message: .warning("1 unresolved reference")) {
                Text("{{ trigger.x }}").font(DesignTokens.Typography.template)
            }
            HStack { ForEach(StatusDot.Kind.allCases, id: \.self) { StatusDot($0) } }
        }
        .frame(width: 300)
    }
}
