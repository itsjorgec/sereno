// AppShellView — FlowUI's one entry point (ADR 0027 §1): toolbar (#12), sidebar (#13), main area (canvas ·
// Devices · Data · Credentials · Settings), inspector (#14) and runs drawer (#21), laid out by hand with the D-28
// resize handle; first-launch guidance (#33); the Add Action palette; key commands (DESIGN §7).

import FlowServices
import SwiftUI

/// The Sereno window.
public struct AppShellView: View {
    @State private var model: AppModel
    /// Device names for canvas node text (D-93), followed for the window's life.
    @State private var canvasDevices = CanvasDeviceDirectory()
    @Environment(\.undoManager) private var undoManager

    /// The window for `runtime`; pass the host's `observer` to share its status poll and its `services` (login
    /// item, menu-bar mode, sleep/wake; ADR 0028) — `nil` means none of that is available. `docs` names the bundled
    /// guides and examples the Docs section reads (ADR 0043 §2).
    public init(
        runtime: AppRuntime,
        observer: RuntimeObserver? = nil,
        services: (any HostServices)? = nil,
        docs: DocsSource = .none
    ) {
        _model = State(initialValue: AppModel(runtime: runtime, observer: observer, services: services, docs: docs))
    }

    init(model: AppModel) {
        _model = State(initialValue: model)
    }

    public var body: some View {
        GeometryReader { proxy in
            VStack(spacing: 0) {
                ShellToolbar(model: model)
                if SleepBanner.shouldShow(dismissed: model.sleepBannerDismissed, status: model.hostStatus) {
                    SleepBanner(
                        policy: model.hostStatus.sleepPolicy,
                        evidence: StartupModel.sleepEvidence(for: model.hostStatus)
                    ) {
                        model.sleepBannerDismissed = true
                    }
                }
                HStack(spacing: 0) {
                    if !model.layout.sidebarCollapsed {
                        sidebar
                    }
                    mainArea
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    if showsInspector, let document = model.document {
                        inspector(document)
                    }
                }
                .frame(maxHeight: .infinity)
                // D-76: the drawer belongs to Flows; other sections hide it and keep `layout.drawerOpen`.
                if model.showsDrawer {
                    drawer(windowHeight: proxy.size.height)
                }
            }
        }
        .background(DesignTokens.Colors.surface)
        .overlay { palette }
        .overlay(alignment: .bottom) { toast }
        .background(ShellKeyCommands(model: model))
        .environment(\.resizeCursorSetter) { [hostServices = model.hostServices] in hostServices.setCursor($0) }
        .environment(\.navigationBlocker, model.navigationBlocker)
        .environment(\.openCustomCapabilities) { [model] in
            model.showSettings(pane: DevicePageLayout.customCapabilitiesLink)
        }
        .importSlot(model: model)
        .modifier(DisableWaitingFlowSheet(model: model))
        .sheet(isPresented: $model.showsHomeKitPermission) {
            FirstLaunchView { model.homeKitSheetDismissed = true }
                .presentationSizing(.fitted)
        }
        .fileExporter(
            isPresented: Binding(get: { model.pendingExport != nil }, set: {
                if !$0 {
                    model.pendingExport = nil
                }
            }),
            document: model.pendingExport.map { FlowExportFile(data: $0.data) },
            contentType: .json,
            defaultFilename: model.pendingExport?.filename
        ) { result in
            model.pendingExport = nil
            if case .failure = result {
                model.message = "Could not save the export."
            }
        }
        .frame(minWidth: DesignTokens.Metrics.minimumWindow.width, minHeight: DesignTokens.Metrics.minimumWindow.height)
        .preferredColorScheme(model.theme.colorScheme)
        .task { model.start() }
        .task { [runtime = model.runtime] in await canvasDevices.follow { await runtime.deviceHub } }
        .onAppear { model.attach(undoManager: undoManager) }
        .onChange(of: undoManager) { _, manager in model.attach(undoManager: manager) }
    }

    private var showsInspector: Bool {
        model.selectedSection == .flows && !model.layout.inspectorCollapsed
    }

    // MARK: Panes

    private var sidebar: some View {
        SidebarView(model: model)
            .frame(width: model.layout.sidebarWidth)
            .overlay(alignment: .trailing) {
                ShellHairline(axis: .vertical)
            }
            .overlay(alignment: .trailing) {
                ResizeHandle(
                    .vertical, label: "Resize sidebar", size: $model.layout.sidebarWidth,
                    range: PaneLayout.sidebarRange, defaultSize: PaneLayout.sidebarDefault, direction: 1
                )
                .offset(x: DesignTokens.Metrics.resizeHandleHitSize / 2)
            }
            .zIndex(1)
    }

    private func inspector(_ document: EditorDocument) -> some View {
        InspectorSlot(document: document, model: model)
            .frame(width: model.layout.inspectorWidth)
            .overlay(alignment: .leading) {
                ShellHairline(axis: .vertical)
            }
            .overlay(alignment: .leading) {
                ResizeHandle(
                    .vertical, label: "Resize inspector", size: $model.layout.inspectorWidth,
                    range: PaneLayout.inspectorRange, defaultSize: PaneLayout.inspectorDefault, direction: -1
                )
                .offset(x: -DesignTokens.Metrics.resizeHandleHitSize / 2)
            }
            .zIndex(1)
    }

    private func drawer(windowHeight: CGFloat) -> some View {
        let range = PaneLayout.drawerRange(windowHeight: windowHeight)
        let height = Binding(
            get: { PaneLayout.clamp(model.layout.drawerHeight, to: range) },
            set: { model.layout.drawerHeight = $0 }
        )
        return DrawerSlot(model: model)
            .frame(height: height.wrappedValue)
            .overlay(alignment: .top) { ShellHairline() }
            .overlay(alignment: .top) {
                ResizeHandle(
                    .horizontal, label: "Resize runs drawer", size: height,
                    range: range, defaultSize: PaneLayout.drawerDefault, direction: -1
                )
                .offset(y: -DesignTokens.Metrics.resizeHandleHitSize / 2)
            }
            .zIndex(1)
    }

    // MARK: Main area

    @ViewBuilder
    private var mainArea: some View {
        switch model.selectedSection {
        case .flows:
            canvasContent
        case .devices:
            DevicesSection(model: model)
        case .data:
            DataSection(model: model)
        case .dashboards:
            DashboardsView(app: model)
        case .credentials:
            CredentialsSection(model: model)
        case .docs:
            DocsSection(model: model)
        case .settings:
            SettingsSection(model: model)
        }
    }

    /// The canvas slot: `CanvasView` through `ShellCanvas` (a text placeholder on plain macOS builds).
    @ViewBuilder
    private var canvasContent: some View {
        if let document = model.document {
            ShellCanvas(document: document, model: model, devices: canvasDevices)
                .id(document.flow.id)
                .simultaneousGesture(TapGesture().onEnded { model.sidebarActive = false })
        } else {
            switch model.loadState {
            case let .failed(message):
                SectionPlaceholder(
                    symbol: "exclamationmark.triangle", title: "Sereno could not start", message: message
                )
            case .idle, .waitingForRuntime:
                SectionPlaceholder(symbol: "hourglass", title: "Starting…", message: "Opening your Flows.")
            case .loaded:
                emptyState
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: DesignTokens.Spacing.sp3) {
            SectionPlaceholder(
                symbol: "point.3.connected.trianglepath.dotted",
                title: "No Flow open",
                message: "Choose a Flow in the sidebar, or create one."
            )
            .frame(maxHeight: DesignTokens.Metrics.rowHeight * 6)
            HStack(spacing: DesignTokens.Spacing.sp2) {
                PrimaryAddButton(noun: "Flow", help: "Add a Flow (⌘N)") { Task { await model.createFlow() } }
                Button("Import…") { model.requestImport() }
                    .buttonStyle(SecondaryButtonStyle())
            }
            // D-172: the way into Docs for someone who has not found the sidebar row yet.
            TextButton("New to Sereno? Start here") { model.showDocs(.page(DocTopic.startPageID)) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(DesignTokens.Colors.surface)
        .dropDestination(for: URL.self) { urls, _ in model.importDropped(urls) }
    }

    // MARK: Overlays

    private var palette: some View {
        PaletteOverlaySlot(model: model)
    }

    @ViewBuilder
    private var toast: some View {
        if let message = model.message {
            Toast(message)
                .padding(.bottom, DesignTokens.Spacing.sp6)
                .task(id: message) {
                    try? await Task.sleep(for: .seconds(3))
                    if model.message == message {
                        model.message = nil
                    }
                }
                .accessibilityAddTraits(.updatesFrequently)
        }
    }
}

#Preview("App shell") {
    AppShellView(runtime: ShellPreview.runtime())
        .frame(
            width: DesignTokens.Metrics.minimumWindow.width * 1.4,
            height: DesignTokens.Metrics.minimumWindow.height * 1.3
        )
}
