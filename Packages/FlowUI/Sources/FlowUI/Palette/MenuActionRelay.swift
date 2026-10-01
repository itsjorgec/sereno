// MenuActionRelay — the seam between the App's menu bar and the shell (task 6.13). The App's `UIMenuBuilder`
// code calls `perform(_:)` and reads `isEnabled(_:)` / `isChecked(_:)` for validation; the shell registers a
// `Binding` per command. FlowUI never imports the App, the App never reaches into the shell's models.

import Foundation
import Observation

/// What the shell does for one menu command.
public struct MenuBinding {
    public var isEnabled: @MainActor () -> Bool
    public var isChecked: (@MainActor () -> Bool)?
    public var perform: @MainActor () -> Void

    public init(
        isEnabled: @escaping @MainActor () -> Bool = { true },
        isChecked: (@MainActor () -> Bool)? = nil,
        perform: @escaping @MainActor () -> Void
    ) {
        self.isEnabled = isEnabled
        self.isChecked = isChecked
        self.perform = perform
    }
}

@MainActor
public final class MenuActionRelay {
    /// The app-wide relay; tests make their own.
    public static let shared = MenuActionRelay()

    private var bindings: [MenuCommand: MenuBinding] = [:]

    public init() {}

    /// Replaces every binding (the shell registers once when it appears).
    public func install(_ bindings: [MenuCommand: MenuBinding]) {
        self.bindings = bindings
    }

    public func removeAll() {
        bindings = [:]
    }

    public func isRegistered(_ command: MenuCommand) -> Bool {
        bindings[command] != nil
    }

    /// Whether the menu item is enabled: bound and the binding says so.
    public func isEnabled(_ command: MenuCommand) -> Bool {
        bindings[command]?.isEnabled() ?? false
    }

    public func isChecked(_ command: MenuCommand) -> Bool {
        bindings[command]?.isChecked?() ?? false
    }

    /// Runs the command; `false` when nothing is bound or the binding is disabled.
    @discardableResult
    public func perform(_ command: MenuCommand) -> Bool {
        guard let binding = bindings[command], binding.isEnabled() else { return false }
        binding.perform()
        return true
    }
}
