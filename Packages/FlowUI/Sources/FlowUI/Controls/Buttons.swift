// Buttons — primary, secondary, text and icon buttons (DESIGN §2.5, D-29). Never the platform's push-button
// chrome: each is a `ButtonStyle` over a plain button.

import FlowEngine
import Observation
import SwiftUI
#if canImport(UIKit)
    import UIKit
#endif

/// Height class of a shared control: 28 pt in toolbars and footers, 22 pt inside dense panels (DESIGN §2.5).
public enum ControlDensity: Sendable, Hashable {
    case regular
    case dense

    public var height: CGFloat {
        switch self {
        case .regular: DesignTokens.Metrics.rowHeight
        case .dense: DesignTokens.Metrics.denseControlHeight
        }
    }
}

/// `accentSoft` as a view, so it can follow the environment's colour scheme.
struct AccentSoftFill: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        DesignTokens.Colors.accentSoft(for: colorScheme)
    }
}

/// Shared chrome of the text-bearing button styles: hover and pressed overlays, disabled dimming.
private struct ButtonChrome<Background: View>: View {
    let configuration: ButtonStyleConfiguration
    let density: ControlDensity
    let foreground: Color
    let background: Background
    let hoverFill: Color
    let border: Color?
    @Environment(\.isEnabled) private var isEnabled
    @State private var hovering = false

    var body: some View {
        configuration.label
            .font(DesignTokens.Typography.ui(
                DesignTokens.Typography.fsMD,
                weight: DesignTokens.Typography.weightMedium
            ))
            .foregroundStyle(foreground)
            .padding(.horizontal, DesignTokens.Spacing.sp3)
            .frame(minHeight: density.height)
            .background(background)
            .background(hovering && isEnabled ? hoverFill : .clear)
            .overlay {
                if let border {
                    RoundedRectangle(cornerRadius: DesignTokens.Radius.control).strokeBorder(border, lineWidth: 1)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: DesignTokens.Radius.control))
            .contentShape(RoundedRectangle(cornerRadius: DesignTokens.Radius.control))
            .opacity(isEnabled ? (configuration.isPressed ? 0.85 : 1) : 0.45)
            .onHover { hovering = $0 }
            .tokenAnimation(DesignTokens.Motion.fast, value: hovering)
    }
}

/// `accent` fill, `textOnAccent` label.
public struct PrimaryButtonStyle: ButtonStyle {
    public var density: ControlDensity
    public init(density: ControlDensity = .regular) {
        self.density = density
    }

    public func makeBody(configuration: Configuration) -> some View {
        ButtonChrome(
            configuration: configuration, density: density, foreground: DesignTokens.Colors.textOnAccent,
            background: DesignTokens.Colors.accent, hoverFill: DesignTokens.Colors.textPrimary.opacity(0.12),
            border: nil
        )
    }
}

/// `surfaceRaised` with a `border` hairline.
/// The confirming button of a confirmation that deletes or discards something that cannot be undone (D-105):
/// `danger` fill, `textOnAccent` label; hover, pressed and disabled as `PrimaryButtonStyle`.
public struct DangerButtonStyle: ButtonStyle {
    public var density: ControlDensity
    public init(density: ControlDensity = .regular) {
        self.density = density
    }

    public func makeBody(configuration: Configuration) -> some View {
        ButtonChrome(
            configuration: configuration, density: density, foreground: DesignTokens.Colors.textOnAccent,
            background: DesignTokens.Colors.danger, hoverFill: DesignTokens.Colors.textPrimary.opacity(0.12),
            border: nil
        )
    }
}

public struct SecondaryButtonStyle: ButtonStyle {
    public var density: ControlDensity
    public init(density: ControlDensity = .regular) {
        self.density = density
    }

    public func makeBody(configuration: Configuration) -> some View {
        ButtonChrome(
            configuration: configuration, density: density, foreground: DesignTokens.Colors.textPrimary,
            background: DesignTokens.Colors.surfaceRaised, hoverFill: DesignTokens.Colors.surfaceHover,
            border: DesignTokens.Colors.border
        )
    }
}

/// Accent text, no border, `surfaceHover` on hover (Copy JSON, Raw JSON, + Add key).
public struct TextButtonStyle: ButtonStyle {
    public var density: ControlDensity
    public init(density: ControlDensity = .dense) {
        self.density = density
    }

    public func makeBody(configuration: Configuration) -> some View {
        ButtonChrome(
            configuration: configuration, density: density, foreground: DesignTokens.Colors.accent,
            background: Color.clear, hoverFill: DesignTokens.Colors.surfaceHover, border: nil
        )
    }
}

/// Pretty-printing and pasteboard access for the copy controls.
public enum CopyJSON {
    public static let toastMessage = "Copied JSON"

    /// Pretty-printed JSON with sorted keys and unescaped slashes.
    public static func prettyString(_ value: JSONValue) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        guard let data = try? encoder.encode(value), let text = String(data: data, encoding: .utf8) else {
            return value.description
        }
        return text
    }

    /// Puts `text` on the general pasteboard. A no-op where UIKit is unavailable (plain-macOS `swift test`).
    @MainActor
    public static func copyToPasteboard(_ text: String) {
        #if canImport(UIKit)
            UIPasteboard.general.string = text
        #endif
    }
}

/// A 22–28 pt square, borderless.
public struct IconButtonStyle: ButtonStyle {
    public var density: ControlDensity
    public init(density: ControlDensity = .regular) {
        self.density = density
    }

    public func makeBody(configuration: Configuration) -> some View {
        IconChrome(configuration: configuration, density: density)
    }

    private struct IconChrome: View {
        let configuration: ButtonStyleConfiguration
        let density: ControlDensity
        @Environment(\.isEnabled) private var isEnabled
        @State private var hovering = false

        var body: some View {
            configuration.label
                .font(DesignTokens.Typography.ui(
                    DesignTokens.Typography.fsMD,
                    weight: DesignTokens.Typography.weightMedium
                ))
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .frame(width: density.height, height: density.height)
                .background(configuration.isPressed ? DesignTokens.Colors.surfaceActive : hovering && isEnabled
                    ? DesignTokens.Colors.surfaceHover : .clear)
                .clipShape(RoundedRectangle(cornerRadius: DesignTokens.Radius.control))
                .contentShape(RoundedRectangle(cornerRadius: DesignTokens.Radius.control))
                .opacity(isEnabled ? 1 : 0.45)
                .onHover { hovering = $0 }
        }
    }
}

/// Builds a button label from a title and an optional SF Symbol.
private struct ButtonLabel: View {
    let title: String
    let systemImage: String?

    var body: some View {
        HStack(spacing: DesignTokens.Spacing.sp1) {
            if let systemImage {
                Image(systemName: systemImage)
            }
            Text(title).lineLimit(1)
        }
    }
}

public struct PrimaryButton: View {
    private let title: String
    private let systemImage: String?
    private let density: ControlDensity
    private let action: () -> Void

    public init(
        _ title: String, systemImage: String? = nil, density: ControlDensity = .regular,
        action: @escaping () -> Void
    ) {
        self.title = title
        self.systemImage = systemImage
        self.density = density
        self.action = action
    }

    public var body: some View {
        Button(action: action) { ButtonLabel(title: title, systemImage: systemImage) }
            .buttonStyle(PrimaryButtonStyle(density: density))
            .accessibilityLabel(title)
    }
}

/// A section's primary action (D-73): one accent button titled "Add <noun>" with a `plus` symbol, at the trailing end
/// of the section toolbar (and in that section's empty state). `help` is the tooltip, with the shortcut when there is
/// one ("Add a dashboard (⌘⇧N)").
public struct PrimaryAddButton: View {
    private let noun: String
    private let help: String?
    private let action: () -> Void

    public init(noun: String, help: String? = nil, action: @escaping () -> Void) {
        self.noun = noun
        self.help = help
        self.action = action
    }

    /// "Add dashboard", "Add panel": the one label shape every section uses (D-73).
    public static func title(noun: String) -> String {
        "Add \(noun)"
    }

    public var body: some View {
        PrimaryButton(Self.title(noun: noun), systemImage: "plus", action: action)
            .help(help ?? Self.title(noun: noun))
    }
}

public struct SecondaryButton: View {
    private let title: String
    private let systemImage: String?
    private let density: ControlDensity
    private let action: () -> Void

    public init(
        _ title: String, systemImage: String? = nil, density: ControlDensity = .regular,
        action: @escaping () -> Void
    ) {
        self.title = title
        self.systemImage = systemImage
        self.density = density
        self.action = action
    }

    public var body: some View {
        Button(action: action) { ButtonLabel(title: title, systemImage: systemImage) }
            .buttonStyle(SecondaryButtonStyle(density: density))
            .accessibilityLabel(title)
    }
}

public struct TextButton: View {
    private let title: String
    private let systemImage: String?
    private let density: ControlDensity
    private let action: () -> Void

    public init(
        _ title: String, systemImage: String? = nil, density: ControlDensity = .dense,
        action: @escaping () -> Void
    ) {
        self.title = title
        self.systemImage = systemImage
        self.density = density
        self.action = action
    }

    public var body: some View {
        Button(action: action) { ButtonLabel(title: title, systemImage: systemImage) }
            .buttonStyle(TextButtonStyle(density: density))
            .accessibilityLabel(title)
    }
}

/// The state behind a ``CopyButton``: `isCopied` is true for `DesignTokens.Motion.copyConfirmationDuration` after
/// each ``confirm()``, and a second click inside that window restarts the timer (D-129). The clock is injectable
/// so tests do not wait in real time.
@MainActor @Observable
public final class CopyConfirmation {
    /// Whether the button shows its confirmation.
    public private(set) var isCopied = false

    @ObservationIgnored private let duration: Duration
    @ObservationIgnored private let sleep: @Sendable (Duration) async throws -> Void
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var resetTask: Task<Void, Never>?

    public init(
        duration: Duration = DesignTokens.Motion.copyConfirmationDuration,
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) {
        self.duration = duration
        self.sleep = sleep
    }

    /// Shows the confirmation and schedules its end.
    public func confirm() {
        resetTask?.cancel()
        generation += 1
        let current = generation
        isCopied = true
        let duration = duration
        let sleep = sleep
        resetTask = Task { [weak self] in
            do { try await sleep(duration) } catch { return }
            self?.expire(generation: current)
        }
    }

    /// Suspends until the pending timer finishes (tests).
    public func waitUntilReset() async {
        await resetTask?.value
    }

    private func expire(generation expected: Int) {
        guard generation == expected else { return }
        isCopied = false
    }
}

/// A copy control that confirms itself (D-129): after the click the label becomes a `success` check and "Copied"
/// for two seconds (`DesignTokens.Motion.copyConfirmation`), then returns. Both labels share one frame, so the
/// width never jumps. It never posts a toast. Look: ``TextButtonStyle`` for the titled form, ``IconButtonStyle``
/// for the icon form.
public struct CopyButton: View {
    private let title: String
    private let systemImage: String?
    private let density: ControlDensity
    private let copy: () -> Void
    @State private var confirmation: CopyConfirmation

    /// A text button titled `title` ("Copy JSON"); `copy` writes the pasteboard.
    public init(
        _ title: String, density: ControlDensity = .dense, confirmation: CopyConfirmation? = nil,
        copy: @escaping () -> Void
    ) {
        self.title = title
        systemImage = nil
        self.density = density
        self.copy = copy
        _confirmation = State(initialValue: confirmation ?? CopyConfirmation())
    }

    /// An icon button (`systemImage`, usually `doc.on.doc`) described by `label` for accessibility.
    public init(
        systemImage: String, label: String, density: ControlDensity = .regular,
        confirmation: CopyConfirmation? = nil, copy: @escaping () -> Void
    ) {
        title = label
        self.systemImage = systemImage
        self.density = density
        self.copy = copy
        _confirmation = State(initialValue: confirmation ?? CopyConfirmation())
    }

    public var body: some View {
        let action = {
            copy()
            confirmation.confirm()
        }
        Group {
            if let systemImage {
                Button(action: action) {
                    Image(systemName: confirmation.isCopied ? "checkmark" : systemImage)
                        .foregroundStyle(confirmation.isCopied ? DesignTokens.Colors.success : DesignTokens.Colors
                            .textSecondary)
                }
                .buttonStyle(IconButtonStyle(density: density))
                .help(title)
            } else {
                Button(action: action) {
                    ZStack {
                        Text(title).lineLimit(1).opacity(confirmation.isCopied ? 0 : 1)
                        HStack(spacing: DesignTokens.Spacing.sp1) {
                            Image(systemName: "checkmark").foregroundStyle(DesignTokens.Colors.success)
                            Text("Copied").lineLimit(1)
                        }
                        .opacity(confirmation.isCopied ? 1 : 0)
                    }
                }
                .buttonStyle(TextButtonStyle(density: density))
            }
        }
        .accessibilityLabel(title)
        .accessibilityValue(confirmation.isCopied ? "Copied" : "")
    }
}

public struct IconButton: View {
    private let systemImage: String
    private let label: String
    private let density: ControlDensity
    private let action: () -> Void

    /// `label` is the accessibility label (and help text); an icon has no visible title.
    public init(
        systemImage: String, label: String, density: ControlDensity = .regular, action: @escaping () -> Void
    ) {
        self.systemImage = systemImage
        self.label = label
        self.density = density
        self.action = action
    }

    public var body: some View {
        Button(action: action) { Image(systemName: systemImage) }
            .buttonStyle(IconButtonStyle(density: density))
            .accessibilityLabel(label)
            .help(label)
    }
}

#Preview("Buttons") {
    ControlPreviewPair {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp2) {
            HStack {
                PrimaryButton("Save", systemImage: "checkmark") {}
                SecondaryButton("Cancel") {}
                TextButton("Copy JSON") {}
                IconButton(systemImage: "plus", label: "Add") {}
                IconButton(systemImage: "xmark", label: "Close", density: .dense) {}
            }
            HStack {
                PrimaryAddButton(noun: "dashboard", help: "Add a dashboard (⌘⇧N)") {}
                PrimaryAddButton(noun: "panel") {}.disabled(true)
            }
            HStack {
                PrimaryButton("Disabled") {}.disabled(true)
                PrimaryButton("Dense", density: .dense) {}
                SecondaryButton("Dense", density: .dense) {}
            }
            HStack {
                Button("Delete") {}.buttonStyle(DangerButtonStyle())
                Button("Delete") {}.buttonStyle(DangerButtonStyle()).disabled(true)
                Button("Dense") {}.buttonStyle(DangerButtonStyle(density: .dense))
            }
        }
    }
}
