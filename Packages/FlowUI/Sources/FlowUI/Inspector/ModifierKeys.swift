// ModifierKeys — whether ⌥ is held during a click. SwiftUI's modifier-key APIs (`onModifierKeysChanged`,
// `Gesture.modifiers`) are unavailable to Mac Catalyst, so this asks AppKit's `NSEvent.modifierFlags`, which is
// loaded in every Catalyst process, by name; anywhere else it reports `false`.

import Foundation

enum ModifierKeys {
    /// `NSEventModifierFlagOption`.
    static let optionFlag: UInt = 1 << 19

    /// Whether the Option key is down right now.
    @MainActor
    static func isOptionDown() -> Bool {
        #if targetEnvironment(macCatalyst)
            guard let eventClass = NSClassFromString("NSEvent") as AnyObject?,
                  eventClass.responds(to: NSSelectorFromString("modifierFlags")),
                  let flags = eventClass.value(forKey: "modifierFlags") as? NSNumber
            else { return false }
            return flags.uintValue & optionFlag != 0
        #else
            return false
        #endif
    }
}
