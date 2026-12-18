// SecretClipboard — puts a secret on the clipboard the careful way (ADR 0047): one item, local only (no Universal
// Clipboard), expiring after two minutes, marked concealed and transient for clipboard history managers
// (nspasteboard.org markers). In case the system ignores the expiry on Catalyst, Sereno clears the clipboard itself
// after two minutes, but only when it still holds our item (its `changeCount` has not moved), so nothing the user
// copied since is erased. The value is never logged and is not kept here after the write.

import Foundation
#if canImport(UIKit)
    import UIKit
#endif

/// How a secret is written: the options the pasteboard is given (the tests read them).
struct SecretPasteboardOptions: Sendable, Hashable {
    /// The item stays on this Mac (`UIPasteboard.OptionsKey.localOnly`).
    var localOnly: Bool
    /// When the system drops the item (`UIPasteboard.OptionsKey.expirationDate`).
    var expiresAt: Date
    /// Marker types added to the item with empty data, so clipboard managers skip and forget it.
    var markerTypes: [String]
}

/// The pasteboard a secret goes to: `UIPasteboard.general` in the app, a recorder in tests.
@MainActor
protocol SecretPasteboard: AnyObject {
    /// Moves every time the pasteboard's contents change (ours or anyone's).
    var changeCount: Int { get }
    /// Replaces the pasteboard's contents with one plain-text item carrying `text`.
    func writeSecret(_ text: String, options: SecretPasteboardOptions)
    /// Empties the pasteboard.
    func clear()
}

@MainActor
final class SecretClipboard {
    /// How long a copied secret stays on the clipboard.
    static let lifetime: Duration = .seconds(120)
    /// `org.nspasteboard.ConcealedType` (sensitive) and `org.nspasteboard.TransientType` (do not record).
    static let markerTypes = ["org.nspasteboard.ConcealedType", "org.nspasteboard.TransientType"]

    /// The app's clipboard (`UIPasteboard.general`; a no-op where UIKit is unavailable).
    static let shared = SecretClipboard(pasteboard: SystemSecretPasteboard())

    private let pasteboard: any SecretPasteboard
    private let now: @MainActor () -> Date
    private let sleep: @Sendable (Duration) async -> Void
    private var clearTask: Task<Void, Never>?

    init(
        pasteboard: any SecretPasteboard,
        now: @escaping @MainActor () -> Date = { Date() },
        sleep: @escaping @Sendable (Duration) async -> Void = { try? await Task.sleep(for: $0) }
    ) {
        self.pasteboard = pasteboard
        self.now = now
        self.sleep = sleep
    }

    /// Writes `secret` and arranges the two-minute clear. A newer copy replaces the pending clear.
    func copy(_ text: String) {
        let lifetime = Self.lifetime
        let seconds = Double(lifetime.components.seconds)
        pasteboard.writeSecret(text, options: SecretPasteboardOptions(
            localOnly: true, expiresAt: now().addingTimeInterval(seconds), markerTypes: Self.markerTypes
        ))
        let written = pasteboard.changeCount
        clearTask?.cancel()
        clearTask = Task { [pasteboard, sleep] in
            await sleep(lifetime)
            guard !Task.isCancelled, pasteboard.changeCount == written else { return }
            pasteboard.clear()
        }
    }

    /// The pending clear has run or been replaced (tests wait on it).
    func waitForClear() async {
        await clearTask?.value
    }
}

/// `UIPasteboard.general`, or nothing where UIKit is unavailable (plain-macOS `swift test`).
@MainActor
final class SystemSecretPasteboard: SecretPasteboard {
    var changeCount: Int {
        #if canImport(UIKit)
            UIPasteboard.general.changeCount
        #else
            0
        #endif
    }

    func writeSecret(_ text: String, options: SecretPasteboardOptions) {
        #if canImport(UIKit)
            var item: [String: Any] = ["public.utf8-plain-text": text]
            for type in options.markerTypes {
                item[type] = Data()
            }
            UIPasteboard.general.setItems([item], options: [
                .localOnly: options.localOnly,
                .expirationDate: options.expiresAt,
            ])
        #endif
    }

    func clear() {
        #if canImport(UIKit)
            UIPasteboard.general.items = []
        #endif
    }
}
