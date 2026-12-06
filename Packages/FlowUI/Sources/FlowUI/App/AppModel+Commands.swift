// AppModel+Commands — the scripts-folder catalog as the Run Command inspector, node line, run history and import
// sheet read it (ADR 0042 §7, §10; D-166 to D-169). Read through `commandsService` (`AppRuntime` in the app, a
// fake in tests) after the Flows load, on `RuntimeEvent.commandsChanged`, and when a Run Command form appears.

import FlowEngine
import FlowServices
import Foundation

public extension AppModel {
    /// Rereads the catalog (the service rescans the folder first). A read that finishes after a newer one is
    /// dropped.
    func reloadCommandCatalog() async {
        commandsGeneration += 1
        let generation = commandsGeneration
        let snapshot = await commandsService.commandCatalog()
        guard generation == commandsGeneration else { return }
        if snapshot != commandCatalog {
            commandCatalog = snapshot
        }
    }

    /// Settings › Commands (D-166 "Open Settings › Commands…" and the status lines' links).
    func showCommandsSettings() {
        showSettings(pane: RunCommandForm.settingsLink)
    }
}
