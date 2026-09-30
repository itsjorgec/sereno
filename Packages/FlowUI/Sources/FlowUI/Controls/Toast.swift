// Toast and ToastCenter — transient confirmations such as "Copied JSON" (D-27).

import Observation
import SwiftUI

/// Shows one message at a time and clears it after `displayDuration` (1.5 s by default). The clock is
/// injectable so tests do not wait in real time.
@MainActor @Observable
public final class ToastCenter {
    /// The message currently on screen, `nil` when none.
    public private(set) var message: String?

    @ObservationIgnored private let displayDuration: Duration
    @ObservationIgnored private let sleep: @Sendable (Duration) async throws -> Void
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var dismissTask: Task<Void, Never>?

    public static let defaultDuration: Duration = .milliseconds(1500)

    public init(
        displayDuration: Duration = ToastCenter.defaultDuration,
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) {
        self.displayDuration = displayDuration
        self.sleep = sleep
    }

    /// Shows `message`, replacing any toast already visible and restarting the timer.
    public func show(_ message: String) {
        dismissTask?.cancel()
        generation += 1
        let current = generation
        self.message = message
        let duration = displayDuration
        let sleep = sleep
        dismissTask = Task { [weak self] in
            do { try await sleep(duration) } catch { return }
            self?.expire(generation: current)
        }
    }

    /// Clears the toast immediately.
    public func dismiss() {
        dismissTask?.cancel()
        generation += 1
        message = nil
    }

    /// Suspends until the pending timer finishes (tests).
    public func waitUntilDismissed() async {
        await dismissTask?.value
    }

    private func expire(generation expected: Int) {
        guard generation == expected else { return }
        message = nil
    }
}

/// The toast pill: a raised capsule with a hairline and the popover shadow.
public struct Toast: View {
    private let message: String

    public init(_ message: String) {
        self.message = message
    }

    public var body: some View {
        Text(message)
            .font(DesignTokens.Typography.ui(
                DesignTokens.Typography.fsMD,
                weight: DesignTokens.Typography.weightMedium
            ))
            .foregroundStyle(DesignTokens.Colors.textPrimary)
            .padding(.horizontal, DesignTokens.Spacing.sp3)
            .padding(.vertical, DesignTokens.Spacing.sp2)
            .background(DesignTokens.Colors.surfaceRaised, in: Capsule())
            .overlay(Capsule().strokeBorder(DesignTokens.Colors.border, lineWidth: 1))
            .tokenShadow(.popover)
            .accessibilityAddTraits(.isStaticText)
    }
}

private struct ToastHostModifier: ViewModifier {
    let center: ToastCenter

    func body(content: Content) -> some View {
        content
            .environment(center)
            .overlay(alignment: .bottom) {
                if let message = center.message {
                    Toast(message)
                        .padding(.bottom, DesignTokens.Spacing.sp5)
                        .transition(.opacity)
                        .accessibilityAddTraits(.updatesFrequently)
                        .allowsHitTesting(false)
                }
            }
            .tokenAnimation(DesignTokens.Motion.base, value: center.message)
    }
}

public extension View {
    /// Shows `center`'s toast over this view and makes it available as `@Environment(ToastCenter.self)`.
    func toastHost(_ center: ToastCenter) -> some View {
        modifier(ToastHostModifier(center: center))
    }
}

#Preview("Toast") {
    ControlPreviewPair { Toast("Copied JSON") }
}
