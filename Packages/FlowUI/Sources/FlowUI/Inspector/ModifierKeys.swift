// ModifierKeys — whether ⌥ (or any modifier) is held. SwiftUI's modifier-key APIs (`onModifierKeysChanged`,
// `Gesture.modifiers`) are unavailable to Mac Catalyst, so this asks AppKit's `NSEvent.modifierFlags`, which is
// loaded in every Catalyst process, by name; anywhere else it reports `false`.

import Foundation

enum ModifierKeys {
    /// `NSEventModifierFlagOption`.
    static let optionFlag: UInt = 1 << 19
    /// Shift, Control, Option and Command (`NSEvent.ModifierFlags`).
    static let anyFlag: UInt = (1 << 17) | (1 << 18) | (1 << 19) | (1 << 20)

    /// Whether the Option key is down right now.
    @MainActor
    static func isOptionDown() -> Bool {
        flags() & optionFlag != 0
    }

    /// Whether ⇧, ⌃, ⌥ or ⌘ is down right now (a lone ↩ is one without any, D-138).
    @MainActor
    static func isAnyModifierDown() -> Bool {
        flags() & anyFlag != 0
    }

    @MainActor
    private static func flags() -> UInt {
        #if targetEnvironment(macCatalyst)
            guard let eventClass = NSClassFromString("NSEvent") as AnyObject?,
                  eventClass.responds(to: NSSelectorFromString("modifierFlags")),
                  let flags = eventClass.value(forKey: "modifierFlags") as? NSNumber
            else { return 0 }
            return flags.uintValue
        #else
            return 0
        #endif
    }
}
