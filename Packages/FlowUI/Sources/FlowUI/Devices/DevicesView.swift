// DevicesView — the Devices section (DESIGN §10, §11.9, D-36): toolbar (search, Room and Type popups, Add
// device…), the table, the detail panel sliding in from the right with a D-28 resize handle, and the two sheets
// as overlays.

import DeviceKit
import SwiftUI

public struct DevicesView: View {
    let model: AppModel
    @State private var devices: DevicesModel

    public init(model: AppModel) {
        self.model = model
        _devices = State(initialValue: DevicesModel(appModel: model))
    }

    init(model: AppModel, devices: DevicesModel) {
        self.model = model
        _devices = State(initialValue: devices)
    }

    public var body: some View {
        ZStack {
            VStack(spacing: 0) {
                toolbar
                DesignTokens.Colors.border.frame(height: 1)
                DevicesTable(devices: devices)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .trailing) { detail }
            if devices.showsAddDevice {
                SheetOverlay(dismiss: { devices.showsAddDevice = false }, content: {
                    AddDeviceSheet(
                        onOpenHome: openHome,
                        onResync: { await devices.resync() },
                        onClose: { devices.showsAddDevice = false }
                    )
                })
                .transition(.opacity)
            }
            if let current = devices.flowDraft {
                SheetOverlay(dismiss: { devices.flowDraft = nil }, content: {
                    CreateFlowSheet(
                        draft: Binding(
                            get: { devices.flowDraft ?? current },
                            set: { devices.flowDraft = $0 }
                        ),
                        onCreate: createFlow,
                        onCancel: { devices.flowDraft = nil }
                    )
                })
                .transition(.opacity)
            }
        }
        .background(DesignTokens.Colors.surface)
        .tokenAnimation(DesignTokens.Motion.slow, value: devices.selectedID)
        .tokenAnimation(DesignTokens.Motion.base, value: devices.showsAddDevice)
        .tokenAnimation(DesignTokens.Motion.base, value: devices.flowDraft != nil)
        .task {
            devices.start()
        }
        .onDisappear { devices.stop() }
    }

    // MARK: Toolbar

    private var toolbar: some View {
        HStack(spacing: DesignTokens.Spacing.sp2) {
            TextFieldControl("Search devices", text: $devices.searchText, placeholder: "Search devices")
                .frame(width: 220)
            PopupButton(
                selection: $devices.roomFilter,
                items: devices.rooms.map { PopupItem($0, title: $0) },
                placeholder: "All rooms",
                actions: devices.roomFilter == nil ? [] : [PopupAction("All rooms") { devices.roomFilter = nil }],
                accessibilityLabel: "Room"
            )
            PopupButton(
                selection: $devices.typeFilter,
                items: devices.types.map { PopupItem($0, title: DeviceLabels.typeName($0)) },
                placeholder: "All types",
                actions: devices.typeFilter == nil ? [] : [PopupAction("All types") { devices.typeFilter = nil }],
                accessibilityLabel: "Type"
            )
            Text(countLabel)
                .font(DesignTokens.Typography.subtitle)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
            Spacer()
            PrimaryAddButton(noun: "device", help: "Add a device") { devices.showsAddDevice = true }
        }
        .padding(.horizontal, DesignTokens.Spacing.sp3)
        .frame(height: DesignTokens.Metrics.toolbarHeight)
    }

    private var countLabel: String {
        let shown = devices.visibleDevices.count
        let total = devices.devices.count
        return shown == total ? "\(total) devices" : "\(shown) of \(total)"
    }

    // MARK: Detail panel

    @ViewBuilder
    private var detail: some View {
        if let device = devices.selectedDevice {
            DeviceDetailPanel(
                devices: devices,
                device: device,
                onCopyID: {
                    CopyJSON.copyToPasteboard(device.id.rawValue)
                    model.message = "Copied"
                },
                onCreateFlow: { devices.flowDraft = DeviceFlowDraft(device: device) }
            )
            .frame(width: devices.detailWidth)
            .overlay(alignment: .leading) { DesignTokens.Colors.border.frame(width: 1) }
            .overlay(alignment: .leading) {
                ResizeHandle(
                    .vertical, label: "Resize device panel", size: $devices.detailWidth,
                    range: DevicesModel.detailRange, defaultSize: DesignTokens.Metrics.detailPanelWidth,
                    direction: -1
                )
                .offset(x: -DesignTokens.Metrics.resizeHandleHitSize / 2)
            }
            .tokenShadow(.popover)
            .id(device.id)
            .transition(.move(edge: .trailing))
        }
    }

    // MARK: Actions

    private func openHome() {
        Task {
            if await !HomeApp.open() {
                model.message = "Could not open the Home app."
            }
        }
    }

    private func createFlow() {
        guard let draft = devices.flowDraft else { return }
        devices.flowDraft = nil
        Task { await model.createFlow(from: draft) }
    }
}

#Preview("Devices") {
    DevicesView(model: ShellPreview.model(), devices: DevicesPreview.model())
        .frame(
            width: DesignTokens.Metrics.minimumWindow.width * 1.3,
            height: DesignTokens.Metrics.minimumWindow.height * 1.1
        )
}

#Preview("Devices — detail") {
    DevicesView(model: ShellPreview.model(), devices: DevicesPreview.model(selecting: "Living Room Lamp"))
        .frame(
            width: DesignTokens.Metrics.minimumWindow.width * 1.3,
            height: DesignTokens.Metrics.minimumWindow.height * 1.1
        )
}

#Preview("Add device sheet") {
    ZStack {
        DesignTokens.Colors.surface
        AddDeviceSheet(onOpenHome: {}, onResync: {}, onClose: {})
            .padding(DesignTokens.Spacing.sp4)
            .frame(width: DesignTokens.Metrics.sheetWidth)
            .background(DesignTokens.Colors.surfaceRaised)
    }
    .frame(width: 520, height: 260)
}

#Preview("Create Flow sheet") {
    @Previewable @State var draft = DeviceFlowDraft(device: DevicesPreview.fallbackLamp, capability: .brightness)
    CreateFlowSheet(draft: $draft, onCreate: {}, onCancel: {})
        .padding(DesignTokens.Spacing.sp4)
        .frame(width: DesignTokens.Metrics.sheetWidth)
        .background(DesignTokens.Colors.surfaceRaised)
}
