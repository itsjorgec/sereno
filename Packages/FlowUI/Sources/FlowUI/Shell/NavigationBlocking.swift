// NavigationBlocking — Back and Forward stand down while a sheet, a confirmation or an alert is up (D-101), also
// when the dialog lives in a view's own state where `AppModel.isNavigationBlocked` cannot read it (the Test action
// sheet, the Delete Flow confirmation, the Delete panel alert). Such a view adds `.blocksNavigation(while:)`: while
// its dialog is up it holds a token in the window's `NavigationBlocker` (`AppModel.navigationBlocker`, injected by
// `AppShellView` as `\.navigationBlocker`), and it gives the token back when the dialog closes or the view goes
// away. Dialogs whose state is on a model are listed in `isNavigationBlocked` instead.

import Foundation
import Observation
import SwiftUI

/// The dialogs up in one window that the models do not know about, one token per presenting view.
@MainActor
@Observable
final class NavigationBlocker {
    private(set) var presenters: Set<UUID> = []

    var isBlocking: Bool {
        !presenters.isEmpty
    }

    /// `presenting` true holds the token of the view `id`, false gives it back (again is harmless).
    func set(_ id: UUID, presenting: Bool) {
        if presenting {
            presenters.insert(id)
        } else {
            presenters.remove(id)
        }
    }
}

extension EnvironmentValues {
    /// The window's blocker; `nil` (previews, a view outside the shell) blocks nothing.
    @Entry var navigationBlocker: NavigationBlocker?
}

extension View {
    /// Back and Forward are off while `isPresented` (the dialog this view presents from its own state) is true.
    func blocksNavigation(while isPresented: Bool) -> some View {
        modifier(NavigationBlockingModifier(isPresented: isPresented))
    }
}

private struct NavigationBlockingModifier: ViewModifier {
    let isPresented: Bool
    @Environment(\.navigationBlocker) private var blocker
    @State private var token = UUID()

    func body(content: Content) -> some View {
        content
            .onChange(of: isPresented, initial: true) { _, presented in
                blocker?.set(token, presenting: presented)
            }
            .onAppear {
                if isPresented {
                    blocker?.set(token, presenting: true)
                }
            }
            // A view that leaves while its dialog is up takes the dialog with it.
            .onDisappear { blocker?.set(token, presenting: false) }
    }
}
