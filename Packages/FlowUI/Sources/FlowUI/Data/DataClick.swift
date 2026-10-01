// DataClick — clicks that report ⇧ and ⌘ (click / ⇧-click sort, ⌘-click / ⇧-click row selection, DESIGN §10).
// SwiftUI's `Gesture.modifiers(_:)` is macOS-only, so on Catalyst a `UITapGestureRecognizer` reads
// `modifierFlags`; the plain-macOS build (tests, previews) reports a click without modifiers.

import SwiftUI

#if canImport(UIKit)
    import UIKit
#endif

/// The modifier keys held during a click.
struct ClickModifiers: Sendable, Hashable {
    var shift = false
    var command = false
}

#if canImport(UIKit)
    /// A tap recognizer that passes the held modifier keys to `action`.
    struct ModifierClick: UIGestureRecognizerRepresentable {
        var count = 1
        var action: (ClickModifiers) -> Void

        /// Lets a single- and a double-click recognizer, and SwiftUI's own gestures, fire together.
        final class Coordinator: NSObject, UIGestureRecognizerDelegate {
            func gestureRecognizer(
                _: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith _: UIGestureRecognizer
            ) -> Bool {
                true
            }
        }

        func makeCoordinator(converter _: CoordinateSpaceConverter) -> Coordinator {
            Coordinator()
        }

        func makeUIGestureRecognizer(context: Context) -> UITapGestureRecognizer {
            let recognizer = UITapGestureRecognizer()
            recognizer.numberOfTapsRequired = count
            recognizer.delegate = context.coordinator
            return recognizer
        }

        func handleUIGestureRecognizerAction(_ recognizer: UITapGestureRecognizer, context _: Context) {
            guard recognizer.state == .ended else { return }
            let flags = recognizer.modifierFlags
            action(ClickModifiers(shift: flags.contains(.shift), command: flags.contains(.command)))
        }
    }
#endif

extension View {
    /// Runs `perform` on a click (or `count` clicks) with the modifier keys that were held.
    func onClick(count: Int = 1, perform: @escaping (ClickModifiers) -> Void) -> some View {
        #if canImport(UIKit)
            gesture(ModifierClick(count: count, action: perform))
        #else
            onTapGesture(count: count) { perform(ClickModifiers()) }
        #endif
    }
}
