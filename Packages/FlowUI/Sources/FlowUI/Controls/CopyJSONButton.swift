// CopyJSONButton — the "Copy JSON" text button every JSON view carries in its header (DESIGN §2.5, D-27).

import FlowEngine
import Foundation
import SwiftUI

#if canImport(UIKit)
    import UIKit
#endif

/// Pretty-printing and pasteboard access for Copy JSON.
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

public struct CopyJSONButton: View {
    private let text: String
    private let toasts: ToastCenter?
    private let copy: @MainActor (String) -> Void
    @Environment(ToastCenter.self) private var environmentToasts: ToastCenter?

    /// Copies the pretty-printed `value`. `toasts` overrides the environment's `ToastCenter`; `copy` replaces the
    /// pasteboard write (tests, previews).
    public init(
        value: JSONValue, toasts: ToastCenter? = nil,
        copy: @escaping @MainActor (String) -> Void = CopyJSON.copyToPasteboard
    ) {
        self.init(text: CopyJSON.prettyString(value), toasts: toasts, copy: copy)
    }

    public init(
        text: String, toasts: ToastCenter? = nil,
        copy: @escaping @MainActor (String) -> Void = CopyJSON.copyToPasteboard
    ) {
        self.text = text
        self.toasts = toasts
        self.copy = copy
    }

    public var body: some View {
        TextButton("Copy JSON") {
            copy(text)
            (toasts ?? environmentToasts)?.show(CopyJSON.toastMessage)
        }
        .accessibilityLabel("Copy JSON")
    }
}

#Preview("Copy JSON") {
    ControlPreviewPair { CopyJSONButton(value: ["ok": true, "n": 1]) }
}
