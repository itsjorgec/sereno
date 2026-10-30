// CursorController.swift — the resize cursors Catalyst cannot show (D-28, DESIGN §2.2, ADR 0028 §3).
//
// UIKit's pointer API has no column/row resize cursor, and SwiftUI's `pointerStyle` is macOS-only. This bundle is
// a real AppKit binary in the same process, so it can set an `NSCursor`. UIKit's pointer system re-applies its own
// cursor when the pointer moves, so the host re-asserts on every hover move; `set(_:)` is cheap when the cursor
// already showing is the one asked for.

import AppKit
import Foundation
import os

@MainActor
final class CursorController {
    private static let logger = Logger(subsystem: "sereno.macosbridge", category: "cursor")

    /// The last name the host asked for, for the log only (UIKit can change the real cursor behind our back).
    private var requested = "arrow"

    /// `"arrow"`, `"resizeLeftRight"` or `"resizeUpDown"` (`MacBridgeProtocol.setCursor`); anything else is the
    /// arrow.
    func set(_ name: String) {
        let cursor = Self.cursor(named: name)
        if name != requested {
            requested = name
            Self.logger.debug("cursor \(name, privacy: .public)")
        }
        guard NSCursor.current != cursor else { return }
        cursor.set()
    }

    /// The wire names keep the classic AppKit spelling; the cursors are the macOS 15+ replacements
    /// (`resizeLeftRight` / `resizeUpDown` are deprecated in favour of `columnResize` / `rowResize`).
    static func cursor(named name: String) -> NSCursor {
        switch name {
        case "resizeLeftRight": .columnResize
        case "resizeUpDown": .rowResize
        default: .arrow
        }
    }
}
