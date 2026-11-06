// DevicesView — the Devices section (DESIGN §10, §11.9, D-36): toolbar (search, Filter with its "Where" chips
// (D-103), Room, Type and Capability (D-86) popups, the "N unreachable" chip of D-82, Add device…) and the table, or
// one device's page in their place (D-85; `DevicesModel.openedID` routes it), and the two sheets as overlays. While a
// page is open the table stays in the hierarchy, hidden and inert, so it comes back with its scroll position. The
// model is `AppModel.devicesModel`, kept for the window's life, so the table, its filters and the page survive a
// section switch and Back / Forward (D-101).

import DeviceKit
import SwiftUI

public struct DevicesView: View {
    let model: AppModel
    @Bindable private var devices: DevicesModel
    @State private var filterPresentation = TableFilterPresentation()

    public init(model: AppModel) {
        self.model = model
        devices = model.devicesModel
    }

    init(model: AppModel, devices: DevicesModel) {
        self.model = model
        self.devices = devices
    }

    public var body: some View {
        ZStack {
            VStack(spacing: 0) {
                toolbar
                tableFilters.bar
                DevicesTable(devices: devices)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .opacity(devices.openedID == nil ? 1 : 0)
            .allowsHitTesting(devices.openedID == nil)
            .accessibilityHidden(devices.openedID != nil)
            page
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
        .tokenAnimation(DesignTokens.Motion.base, value: devices.openedID)
        .tokenAnimation(DesignTokens.Motion.base, value: devices.showsAddDevice)
        .tokenAnimation(DesignTokens.Motion.base, value: devices.flowDraft != nil)
        .task {
            devices.start()
        }
        .onDisappear { devices.stop() }
        .onChange(of: devices.notice) { _, notice in
            guard let notice else { return }
            model.message = notice
            devices.notice = nil
        }
    }

    // MARK: Toolbar

    private var toolbar: some View {
        SectionListHeader(
            title: "Devices", search: $devices.searchText, searchPlaceholder: "Search devices", count: countLabel,
            addNoun: "device", addHelp: "Add a device", onAdd: { devices.showsAddDevice = true },
            filters: {
                tableFilters.button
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
                PopupButton(
                    selection: $devices.capabilityFilter,
                    items: devices.capabilityChoices.map { PopupItem($0, title: DeviceTableListing.title(of: $0)) },
                    placeholder: "All capabilities",
                    actions: devices.capabilityFilter == nil ? []
                        : [PopupAction("All capabilities") { devices.capabilityFilter = nil }],
                    accessibilityLabel: "Capability"
                )
            },
            secondary: {
                if devices.unreachableCount > 0 {
                    UnreachableChip(
                        count: devices.unreachableCount, isOn: devices.showsOnlyUnreachable, short: devices.isNarrow,
                        action: { devices.unreachableOnly.toggle() }
                    )
                }
            }
        )
    }

    /// The Filter button and the "Where" chips (D-103), beside and independent of the popups.
    private var tableFilters: SectionTableFilters {
        SectionTableFilters(
            columns: DeviceTableListing.filterColumns, filters: $devices.tableFilters,
            presentation: $filterPresentation
        )
    }

    private var countLabel: String {
        SectionCount.text(
            shown: devices.visibleDevices.count, total: devices.devices.count, singular: "device", plural: "devices",
            filtered: devices.isNarrowed
        )
    }

    // MARK: Device page (D-85)

    @ViewBuilder
    private var page: some View {
        if let device = devices.openedDevice {
            DevicePageView(
                devices: devices,
                device: device,
                uses: DeviceUsage.uses(of: device.id, in: model.currentFlows),
                runs: model.runSummaries,
                keysEnabled: !devices.showsAddDevice && devices.flowDraft == nil,
                actions: DevicePageActions(
                    back: { devices.closePage() },
                    createFlow: { devices.flowDraft = DeviceFlowDraft(device: device, capability: $0) },
                    copy: { text in
                        CopyJSON.copyToPasteboard(text)
                        model.message = "Copied"
                    },
                    openFlow: { model.open($0) },
                    viewHistory: { model.showHistory(of: $0, on: device) }
                )
            )
            .id(device.id)
            .transition(.opacity)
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

#Preview("Devices — device page") {
    DevicesView(model: ShellPreview.model(), devices: DevicesPreview.model(opening: "Living Room Lamp"))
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
