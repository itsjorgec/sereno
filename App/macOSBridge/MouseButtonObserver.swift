// MouseButtonObserver.swift — a mouse's back and forward side buttons (D-101, ADR 0028 §3 v4).
//
// UIKit on Catalyst delivers no event for the extra mouse buttons, so Back / Forward from a mouse needs AppKit: a
// local `NSEvent` monitor for `.otherMouseDown`. It reacts to AppKit's zero-based button numbers 3 (back) and 4
// (forward) only, swallowing those two presses, and hands every other event back untouched. The monitor exists
// only while the host asks for it (`setObserving(true)`), and is removed when it stops asking or this object goes.

import AppKit
import Foundation
import os

@MainActor
final class MouseButtonObserver {
    private static let logger = Logger(subsystem: "sereno.macosbridge", category: "mouse")
    /// AppKit's `buttonNumber` for a mouse's side buttons (0 left, 1 right, 2 middle).
    static let backButton = 3
    static let forwardButton = 4

    weak var delegate: (any MacBridgeDelegate)?
    private var monitor: Any?

    /// `"back"` / `"forward"` for a side button, `nil` for any other button.
    nonisolated static func direction(forButton number: Int) -> String? {
        switch number {
        case backButton: "back"
        case forwardButton: "forward"
        default: nil
        }
    }

    func setObserving(_ on: Bool) {
        if on, monitor == nil {
            monitor = NSEvent.addLocalMonitorForEvents(matching: .otherMouseDown) { [weak self] event in
                guard let direction = Self.direction(forButton: event.buttonNumber) else { return event }
                MainActor.assumeIsolated {
                    self?.delegate?.bridgeNavigationButton?(direction)
                }
                return nil
            }
            Self.logger.notice("mouse navigation buttons observed")
        } else if !on, let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
            Self.logger.notice("mouse navigation buttons no longer observed")
        }
    }

    isolated deinit {
        if let monitor {
            NSEvent.removeMonitor(monitor)
        }
    }
}
