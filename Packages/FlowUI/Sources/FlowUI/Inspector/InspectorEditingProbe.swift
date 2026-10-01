// InspectorEditingProbe — reports whether a text input inside the inspector has the keyboard, so the shell's
// editing shortcuts stand down while one does (`AppModel.isEditingText`, DESIGN §7), and ends focus on ⎋
// (DESIGN §8 "⎋ returns to the canvas"). The shared field controls keep their focus state private, so the probe
// watches UIKit's begin/end-editing notifications and keeps those whose view lies inside the inspector's frame.

import SwiftUI

#if canImport(UIKit)
    import UIKit

    /// A zero-content background view covering the inspector; `onChange(true)` when an input inside it starts
    /// editing, `false` when the last one ends.
    struct InspectorEditingProbe: UIViewRepresentable {
        let onChange: @MainActor (Bool) -> Void

        func makeCoordinator() -> Coordinator {
            Coordinator()
        }

        func makeUIView(context: Context) -> UIView {
            let view = UIView()
            view.isUserInteractionEnabled = false
            view.backgroundColor = .clear
            context.coordinator.probe = view
            context.coordinator.onChange = onChange
            context.coordinator.start()
            return view
        }

        func updateUIView(_: UIView, context: Context) {
            context.coordinator.onChange = onChange
        }

        static func dismantleUIView(_: UIView, coordinator: Coordinator) {
            coordinator.stop()
        }

        @MainActor
        final class Coordinator {
            weak var probe: UIView?
            var onChange: (@MainActor (Bool) -> Void)?
            private var editing: Set<ObjectIdentifier> = []
            private var tokens: [any NSObjectProtocol] = []

            func start() {
                let center = NotificationCenter.default
                let begins = [UITextField.textDidBeginEditingNotification, UITextView.textDidBeginEditingNotification]
                let ends = [UITextField.textDidEndEditingNotification, UITextView.textDidEndEditingNotification]
                for name in begins {
                    tokens.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                        let view = note.object as? UIView
                        MainActor.assumeIsolated { self?.began(view) }
                    })
                }
                for name in ends {
                    tokens.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                        let view = note.object as? UIView
                        MainActor.assumeIsolated { self?.ended(view) }
                    })
                }
            }

            func stop() {
                tokens.forEach(NotificationCenter.default.removeObserver)
                tokens = []
                if !editing.isEmpty {
                    editing = []
                    onChange?(false)
                }
            }

            private func began(_ view: UIView?) {
                guard let view, contains(view) else { return }
                let wasEmpty = editing.isEmpty
                editing.insert(ObjectIdentifier(view))
                if wasEmpty {
                    onChange?(true)
                }
            }

            private func ended(_ view: UIView?) {
                guard let view, editing.remove(ObjectIdentifier(view)) != nil else { return }
                if editing.isEmpty {
                    onChange?(false)
                }
            }

            /// Whether `view`'s centre lies inside the probe's frame, in window coordinates.
            private func contains(_ view: UIView) -> Bool {
                guard let probe, let window = probe.window, view.window === window else { return false }
                let frame = probe.convert(probe.bounds, to: window)
                let center = view.convert(CGPoint(x: view.bounds.midX, y: view.bounds.midY), to: window)
                return frame.contains(center)
            }
        }
    }

    /// Ends editing in the key window (⎋ in an inspector field: focus returns to the canvas).
    @MainActor
    func endInspectorEditing() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }
#else
    /// Plain macOS (`swift test`): nothing to observe.
    struct InspectorEditingProbe: View {
        let onChange: @MainActor (Bool) -> Void

        var body: some View {
            Color.clear
        }
    }

    @MainActor
    func endInspectorEditing() {}
#endif
