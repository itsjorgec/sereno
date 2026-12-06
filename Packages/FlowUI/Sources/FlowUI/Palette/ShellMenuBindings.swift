// ShellMenuBindings — what each menu command does in the shell (task 6.13). One place for the enabled/checked
// rules, so the menu bar, the ⌘K palette's Commands group and the shell's remaining key commands agree.
// Text fields keep ⌘A/⌘C/⌘X/⌘V/⌫/⌘Z through the responder chain; the commands here that would clash with typing
// (Duplicate, Enable/Disable, Set as Flow Return) stand down while `AppModel.isEditingText` is set.

import FlowEngine
import Foundation

@MainActor
enum ShellMenuBindings {
    static func make(model: AppModel) -> [MenuCommand: MenuBinding] {
        let launcher = model.palette
        var bindings: [MenuCommand: MenuBinding] = [:]

        /// The commands that need an open Flow (and the Flows section showing it).
        func document(
            _ command: MenuCommand,
            enabled: @escaping @MainActor (EditorDocument) -> Bool = { _ in true },
            perform: @escaping @MainActor (EditorDocument) -> Void
        ) {
            bindings[command] = MenuBinding(
                isEnabled: { model.document.map { model.selectedSection == .flows && enabled($0) } ?? false },
                perform: { model.document.map(perform) ?? () }
            )
        }
        func always(_ command: MenuCommand, perform: @escaping @MainActor () -> Void) {
            bindings[command] = MenuBinding(perform: perform)
        }
        func editing(_ document: EditorDocument) -> Bool {
            !model.isEditingText && document.paletteRequest == nil
        }

        always(.newFlow) { Task { await model.createFlow() } }
        always(.settings) { model.showSettings() }
        bindNavigation(into: &bindings, model: model)
        always(.toggleSidebar) { model.toggleSidebar() }
        always(.toggleInspector) { model.toggleInspector() }
        // D-76: the drawer belongs to Flows; elsewhere ⌘3 is disabled and the palette hides the command.
        bindings[.toggleDrawer] = MenuBinding(isEnabled: { model.drawerAvailable }, perform: { model.toggleDrawer() })
        always(.keyboardShortcuts) { launcher.isHelpPresented = true }
        always(.openDocs) { model.showDocs() }
        bindings[.closeFlow] = MenuBinding(isEnabled: { model.document != nil }, perform: { model.open(nil) })
        // D-159: the open Flow into another home; off (and out of the palette) with one home.
        bindings[.duplicateToHome] = MenuBinding(
            isEnabled: { model.canDuplicateToHome(model.openFlowID) && !model.isNavigationBlocked },
            perform: { model.openFlowID.map(model.requestDuplicateToHome) ?? () }
        )
        always(.importFlow) { model.requestImport() }
        bindDashboards(into: &bindings, model: model)
        bindExport(into: &bindings, model: model)
        for theme in ThemePreference.allCases {
            let command: MenuCommand = switch theme {
            case .system: .themeSystem
            case .light: .themeLight
            case .dark: .themeDark
            }
            bindings[command] = MenuBinding(isChecked: { model.theme == theme }, perform: { model.theme = theme })
        }

        document(.save) { document in Task { await document.save() } }
        document(.runFlow) { $0.runFlow(from: nil) }
        document(.testAction, enabled: { $0.selection.count == 1 }, perform: { document in
            document.selection.first.map { document.testAction($0) } ?? ()
        })
        document(.autoLayout) { $0.autoLayout(nil) }
        document(.setAsReturn, enabled: { editing($0) && $0.selection.count == 1 }, perform: { document in
            guard let slug = document.selection.first else { return }
            document.setReturnAction(document.flow.returnAction == slug ? nil : slug)
        })
        bindDuplicate(into: &bindings, model: model)
        document(.toggleEnabled, enabled: { editing($0) }, perform: { toggleEnabled(model: model, document: $0) })
        document(.fit) { $0.requestZoom(.fit) }
        document(.actualSize) { $0.requestZoom(.actualSize) }
        document(.zoomIn) { $0.requestZoom(.zoomIn) }
        document(.zoomOut) { $0.requestZoom(.zoomOut) }
        // ⌘K and ⌘⇧F work without an open Flow: the palette then lives on the model.
        always(.commandPalette) { open(.commands, model: model) }
        // ⌘F belongs to the sidebar's search while the sidebar has focus (D-05).
        document(
            .findInFlow,
            enabled: { _ in !model.sidebarActive },
            perform: { open(.findInFlow, document: $0, launcher: launcher) }
        )
        bindings[.findInFlow] = docsAware(bindings[.findInFlow], model: model)
        always(.findAcrossFlows) { open(.findAcrossFlows, model: model) }

        for (command, keyPath) in [
            (MenuCommand.toggleGrid, \CanvasOptions.showGrid),
            (.toggleSnap, \CanvasOptions.snapToGrid),
            (.toggleMinimap, \CanvasOptions.showMinimap),
        ] {
            bindings[command] = MenuBinding(
                isEnabled: { model.document != nil && model.selectedSection == .flows },
                isChecked: { model.document?.canvasOptions[keyPath: keyPath] ?? false },
                perform: { model.document?.toggleCanvasOption(keyPath) }
            )
        }
        return bindings
    }

    /// File › Export… (⌘⇧E, D-127): in Dashboards, the open, loaded dashboard (`<slug>.dashboard.json`; off on the
    /// list page); anywhere else, the open Flow as before (`<slug>.flow.json`).
    static func bindExport(into bindings: inout [MenuCommand: MenuBinding], model: AppModel) {
        bindings[.exportFlow] = MenuBinding(
            isEnabled: {
                model.selectedSection == .dashboards ? loadedDashboard(model) != nil : model.document != nil
            },
            perform: {
                if model.selectedSection == .dashboards {
                    if let slug = loadedDashboard(model)?.slug {
                        Task { await model.requestDashboardExport(slug) }
                    }
                } else if let id = model.document?.flow.id {
                    Task { await model.requestExport(id) }
                }
            }
        )
    }

    /// View › Back / Forward (D-101): one path with the toolbar arrows and the mouse buttons; off with nowhere to go
    /// or while a sheet or the palette is up.
    static func bindNavigation(into bindings: inout [MenuCommand: MenuBinding], model: AppModel) {
        bindings[.back] = MenuBinding(isEnabled: { model.backPlace != nil }, perform: { model.navigate(.back) })
        bindings[.forward] = MenuBinding(
            isEnabled: { model.forwardPlace != nil }, perform: { model.navigate(.forward) }
        )
    }

    /// Edit › Duplicate (⌘D): the selected actions of the open Flow in Flows; the selected panel of the open
    /// dashboard in Dashboards, which becomes the selection (D-120, `DashboardModel.duplicatePanel`). Off while
    /// text is being edited.
    static func bindDuplicate(into bindings: inout [MenuCommand: MenuBinding], model: AppModel) {
        func flow() -> EditorDocument? {
            guard model.selectedSection == .flows, let document = model.document, !model.isEditingText,
                  document.paletteRequest == nil, !document.selection.isEmpty else { return nil }
            return document
        }
        func panel() -> (DashboardModel, Panel.ID)? {
            guard !model.isEditingText, let section = loadedDashboard(model),
                  let id = section.document?.selectedPanel?.id else { return nil }
            return (section, id)
        }
        bindings[.duplicate] = MenuBinding(
            isEnabled: { flow() != nil || panel() != nil },
            perform: {
                if let document = flow() {
                    document.duplicateActions(document.selection)
                } else if let (section, id) = panel() {
                    section.duplicatePanel(id)
                }
            }
        )
    }

    /// The open, loaded dashboard on screen, or `nil` (the list page, another section, still loading).
    static func loadedDashboard(_ model: AppModel) -> DashboardModel? {
        guard model.selectedSection == .dashboards, case let .open(slug) = model.dashboardRoute,
              let section = model.dashboards, section.slug == slug, section.document != nil else { return nil }
        return section
    }

    /// View › Dashboards (D-63, D-72): ⌘5 always shows the section; ⌘⇧N (Add dashboard) works anywhere in it; the
    /// rest need an open, loaded dashboard on screen.
    static func bindDashboards(
        into bindings: inout [MenuCommand: MenuBinding],
        model: AppModel
    ) {
        func loaded() -> DashboardModel? {
            loadedDashboard(model)
        }
        func bind(_ command: MenuCommand, perform: @escaping @MainActor (DashboardModel) -> Void) {
            bindings[command] = MenuBinding(isEnabled: { loaded() != nil }, perform: { loaded().map(perform) ?? () })
        }
        bindings[.dashboardsSection] = MenuBinding { model.selectedSection = .dashboards }
        bindings[.addDashboard] = MenuBinding(
            isEnabled: { model.selectedSection == .dashboards },
            perform: { model.requestAddDashboard() }
        )
        bind(.addPanel) { $0.requestAddPanel() }
        bind(.refreshDashboard) { $0.refresh() }
    }

    /// Opens the palette in `mode` (switching when it is already open).
    static func open(_ mode: PaletteMode, document: EditorDocument, launcher: PaletteLauncher) {
        launcher.requestedMode = mode
        if document.paletteRequest == nil {
            document.paletteRequest = PaletteRequest()
        }
    }

    /// Opens the palette on the open Flow when there is one (its request may carry a canvas anchor), else on the
    /// model.
    static func open(_ mode: PaletteMode, model: AppModel) {
        if let document = model.document, model.selectedSection == .flows {
            open(mode, document: document, launcher: model.palette)
            return
        }
        model.palette.requestedMode = mode
        if model.palette.request == nil {
            model.palette.request = PaletteRequest()
        }
    }

    /// ⌘E: the selected actions, or the Flow itself when nothing is selected (DESIGN §7).
    static func toggleEnabled(model: AppModel, document: EditorDocument) {
        let selected = document.flow.actions.filter { document.selection.contains($0.slug) }
        if selected.isEmpty {
            let enabled = !document.flow.enabled
            Task { await model.setEnabled(enabled, for: document.flow.id) }
        } else {
            document.setEnabled(!selected.allSatisfy(\.enabled), for: Set(selected.map(\.slug)))
        }
    }

    /// In Docs, ⌘F focuses "Search Docs" (D-172), the same pattern as the Flows sidebar's search (D-05); elsewhere it
    /// is the Flow's find.
    private static func docsAware(_ flow: MenuBinding?, model: AppModel) -> MenuBinding {
        MenuBinding(
            isEnabled: { model.selectedSection == .docs || flow?.isEnabled() == true },
            perform: {
                if model.selectedSection == .docs {
                    model.docsModel.requestSearchFocus()
                } else {
                    flow?.perform()
                }
            }
        )
    }
}
