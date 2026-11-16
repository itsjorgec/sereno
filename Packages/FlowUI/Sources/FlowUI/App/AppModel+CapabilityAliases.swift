// AppModel+CapabilityAliases — ⌘C / ⌘V on Settings › Custom capabilities (D-130, ADR 0037 §6), the way the Dashboards
// list's ⌘V goes through `AppModel.pasteDashboard()`: `ShellKeyCommands` turns the keys on while the pane shows, and
// these forward to the pane's model. The pane registers its model in `CustomCapabilitiesKeyTarget` while it is on
// screen (Settings keeps its pane models in view state, so `AppModel` holds no reference of its own). Also the pane's
// live model, which keeps the window's open rows (D-135) in `AppModel.customCapabilitiesExpanded`.

import FlowServices
import Foundation

/// The Custom capabilities pane on screen, if any; the pane sets and clears it.
@MainActor
final class CustomCapabilitiesKeyTarget {
    static let shared = CustomCapabilitiesKeyTarget()

    private(set) weak var model: CustomCapabilitiesModel?

    func register(_ model: CustomCapabilitiesModel) {
        self.model = model
    }

    func unregister(_ model: CustomCapabilitiesModel) {
        if self.model === model {
            self.model = nil
        }
    }
}

extension AppModel {
    /// Settings shows the Custom capabilities pane (its model registers itself while it is on screen).
    var isCustomCapabilitiesPaneShown: Bool {
        selectedSection == .settings && settingsShownPane == .customCapabilities
    }

    /// ⌘C on the pane: every alias as a `sereno.capability_aliases` document, or the selected row alone.
    func copyCapabilityAliases() {
        guard let target = CustomCapabilitiesKeyTarget.shared.model else { return }
        Task { await target.copyJSON() }
    }

    /// ⌘V on the pane (D-122's conditions): a whole aliases document opens the paste sheet; anything else does
    /// nothing. Returns whether a sheet will open.
    @discardableResult
    func pasteCapabilityAliases() -> Bool {
        CustomCapabilitiesKeyTarget.shared.model?.pasteFromClipboard() ?? false
    }
}

extension CustomCapabilitiesModel {
    /// The model the Settings window uses: the runtime's aliases and devices, the app's Flows and clipboard, its toast,
    /// and the window's open rows (D-135): it starts with `customCapabilitiesExpanded` and writes every change back, so
    /// the pane built again after Back from a device page opens the same rows.
    static func live(app: AppModel) -> CustomCapabilitiesModel {
        let model = CustomCapabilitiesModel(
            service: .live(app.runtime),
            flowSource: { [weak app] in app?.currentFlows ?? [] },
            clipboard: { [weak app] in app?.clipboard ?? FlowClipboards.system() },
            announce: { [weak app] in app?.message = $0 },
            now: { [weak app] in app?.now() ?? Date() },
            showDevice: { [weak app] id, name in app?.showDevicePage(id, name: name) }
        )
        model.expandedIDs = app.customCapabilitiesExpanded
        model.expandedChanged = { [weak app] in app?.customCapabilitiesExpanded = $0 }
        return model
    }
}
