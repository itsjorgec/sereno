// FlowClipboard — where ⌘C/⌘X/⌘V read and write text (D-09). The system pasteboard in the app; an in-memory
// board for `swift test` on macOS, where FlowUI does not use AppKit.

import Foundation
#if canImport(UIKit)
    import UIKit
#endif

/// A text clipboard (D-09).
@MainActor
public protocol FlowClipboard: AnyObject {
    var string: String? { get set }
}

/// A clipboard held in memory — tests, previews and the plain-macOS build.
@MainActor
public final class MemoryClipboard: FlowClipboard {
    public var string: String?

    public init(string: String? = nil) {
        self.string = string
    }
}

#if canImport(UIKit)
    /// `UIPasteboard.general` as a ``FlowClipboard``.
    @MainActor
    public final class SystemClipboard: FlowClipboard {
        public init() {}

        public var string: String? {
            get { UIPasteboard.general.string }
            set { UIPasteboard.general.string = newValue }
        }
    }
#endif

public enum FlowClipboards {
    /// The clipboard documents use unless told otherwise.
    @MainActor
    public static func system() -> any FlowClipboard {
        #if canImport(UIKit)
            SystemClipboard()
        #else
            shared
        #endif
    }

    @MainActor private static let shared = MemoryClipboard()
}
