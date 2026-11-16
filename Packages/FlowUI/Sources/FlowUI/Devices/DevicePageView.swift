// DevicePageView — one device's page, shown in place of the Devices table (D-85, mockup 05 "Chosen design"): the
// header "Devices › name" with "N of M", previous / next and Create Flow; the device's type, room and reachability
// (D-82); then one card of capability rows under Controls, Readings and Other characteristics, and beside it (below
// it under `Metrics.devicesNarrowWidth`) Used in Flows and Details.

import DeviceKit
import FlowEngine
import SwiftUI

/// What the page asks of the section around it.
struct DevicePageActions {
    var back: () -> Void = {}
    /// "Create Flow from this device" (`nil`) or "Create Flow when … changes…" (the capability).
    var createFlow: (Capability?) -> Void = { _ in }
    /// Copies the text and says so (a menu row has no surface to confirm on: it toasts).
    var copy: (String) -> Void = { _ in }
    /// Copies the text and nothing else: the copy button confirms itself (D-129).
    var copyQuietly: (String) -> Void = { _ in }
    var openFlow: (FlowID) -> Void = { _ in }
    /// "View history in Data": Data › Device events filtered to this device and capability.
    var viewHistory: (Capability) -> Void = { _ in }
    /// "Edit custom capability…" and "Name this…" (D-132): the custom capability sheet (D-131) for that capability's
    /// characteristic.
    var editCustom: (Capability) -> Void = { _ in }
}

struct DevicePageView: View {
    @Bindable var devices: DevicesModel
    let device: Device
    /// The Flows that use this device (`DeviceUsage.uses`).
    let uses: [DeviceFlowUse]
    let runs: [FlowID: FlowRunSummary]
    /// ⎋, ⇧⌘[ and ⇧⌘] are registered (off while a sheet is up: a registered ⎋ would take the sheet's).
    var keysEnabled = true
    var actions = DevicePageActions()
    @State private var width: CGFloat = 0

    private typealias Tokens = DesignTokens.Metrics.DevicePage

    /// The page's own keys stand down while the log confirmation is up (one ⎋ cancels it, not the page).
    private var keys: Bool {
        keysEnabled && devices.exclusionPrompt == nil
    }

    private var isMid: Bool {
        width > 0 && width < DesignTokens.Metrics.devicesNarrowWidth
    }

    private var columns: DevicePageColumns {
        isMid ? .mid : .wide
    }

    private var sections: [DevicePageSection] {
        DevicePageLayout.sections(of: device)
    }

    private var isOtherAccessory: Bool {
        DeviceTableListing.isOtherAccessory(device)
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollViewReader { proxy in
                ScrollView {
                    content
                        .padding(.horizontal, DesignTokens.Spacing.sp6)
                        .padding(.top, DesignTokens.Spacing.sp5)
                        .padding(.bottom, DesignTokens.Spacing.sp6)
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                }
                .task(id: devices.pageFocus) { await reveal(devices.pageFocus, proxy) }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(DesignTokens.Colors.surface)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .overlay { exclusionConfirmation }
        .tokenAnimation(DesignTokens.Motion.base, value: devices.exclusionPrompt)
    }

    @ViewBuilder
    private var exclusionConfirmation: some View {
        if let capability = devices.exclusionPrompt {
            SheetOverlay(dismiss: { devices.cancelLogExclusion() }, content: {
                DeviceLogExclusionSheet(
                    capabilityName: DevicePageLayout.name(of: capability, on: device),
                    deviceName: device.name,
                    onConfirm: { Task { await devices.confirmLogExclusion() } },
                    onCancel: { devices.cancelLogExclusion() }
                )
            })
            .transition(.opacity)
        }
    }

    /// Scrolls to the capability a table reading asked for and keeps it highlighted for `focusHighlight` (D-81).
    private func reveal(_ focus: DevicePageFocus?, _ proxy: ScrollViewProxy) async {
        guard let focus else { return }
        await Task.yield()
        withAnimation(.easeInOut(duration: DesignTokens.Motion.base)) {
            proxy.scrollTo(focus.capability.stringValue, anchor: .center)
        }
        try? await Task.sleep(for: Tokens.focusHighlight)
        guard !Task.isCancelled else { return }
        withAnimation(.easeOut(duration: DesignTokens.Motion.slow)) {
            devices.endPageFocus(focus)
        }
    }

    // MARK: Header

    private var header: some View {
        DataToolbar {
            DevicePageBreadcrumb(name: device.name, onBack: actions.back)
                .keyboardShortcut(keys ? KeyboardShortcut(.escape, modifiers: []) : nil)
            Spacer(minLength: DesignTokens.Spacing.sp2)
            if let position = devices.pagePosition {
                Text("\(position.index) of \(position.count)")
                    .font(DesignTokens.Typography.subtitle)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .monospacedDigit()
                    .accessibilityLabel("Device \(position.index) of \(position.count)")
            }
            HStack(spacing: 0) {
                IconButton(systemImage: "chevron.up", label: "Previous device (⇧⌘[)", density: .dense) {
                    devices.showPreviousDevice()
                }
                .disabled(devices.previousDeviceID == nil)
                .keyboardShortcut(keys ? KeyboardShortcut("[", modifiers: [.command, .shift]) : nil)
                IconButton(systemImage: "chevron.down", label: "Next device (⇧⌘])", density: .dense) {
                    devices.showNextDevice()
                }
                .disabled(devices.nextDeviceID == nil)
                .keyboardShortcut(keys ? KeyboardShortcut("]", modifiers: [.command, .shift]) : nil)
            }
            .padding(.trailing, DesignTokens.Spacing.sp2)
            PrimaryButton("Create Flow from this device", systemImage: "plus") { actions.createFlow(nil) }
        }
    }

    // MARK: Body

    private var content: some View {
        VStack(alignment: .leading, spacing: 0) {
            DevicePageIdentity(device: device, now: devices.now, isOtherAccessory: isOtherAccessory)
                .padding(.bottom, DesignTokens.Spacing.sp4)
            banners
            if isMid {
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp5) {
                    card
                    HStack(alignment: .top, spacing: DesignTokens.Spacing.sp6) {
                        usedIn.frame(maxWidth: .infinity, alignment: .topLeading)
                        details.frame(maxWidth: .infinity, alignment: .topLeading)
                    }
                }
            } else {
                HStack(alignment: .top, spacing: DesignTokens.Spacing.sp8) {
                    card
                    VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp5) {
                        usedIn
                        details
                    }
                    .frame(width: Tokens.sideColumnWidth, alignment: .topLeading)
                }
            }
        }
    }

    @ViewBuilder
    private var banners: some View {
        if !device.reachable {
            DevicePageBanner(
                symbol: "exclamationmark.triangle.fill", tint: DesignTokens.Colors.danger,
                background: DesignTokens.Colors.dangerSoft,
                text: "Sereno cannot reach this device. The values below are the last ones it reported, and the "
                    + "control is off until it is back. A Flow that sets it will fail at that step."
            )
        } else if let reason = devices.homeKitOffReason {
            DevicePageBanner(
                symbol: "exclamationmark.triangle.fill", tint: DesignTokens.Colors.warning,
                background: DesignTokens.Colors.warningSoft, text: reason
            )
        }
        if isOtherAccessory {
            DevicePageBanner(
                symbol: "info.circle", tint: DesignTokens.Colors.info, background: DesignTokens.Colors.surfaceSunken,
                text: "HomeKit reports \(device.capabilities.count) characteristics here that Sereno has no "
                    + "standard capability for. They are shown exactly as HomeKit sends them. A Flow can start "
                    + "when one changes; Sereno cannot set them."
            )
        }
    }

    // MARK: Capabilities card

    private var card: some View {
        VStack(spacing: 0) {
            cardHeader
            if sections.isEmpty {
                Text("This device reports no characteristics.")
                    .font(DesignTokens.Typography.body)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .padding(DesignTokens.Spacing.sp3)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            ForEach(sections) { section in
                DevicePageGroupRow(section: section)
                ForEach(section.capabilities, id: \.stringValue) { capability in
                    row(capability)
                        .id(capability.stringValue)
                    if capability != section.capabilities.last || section.kind != sections.last?.kind {
                        divider
                    }
                }
            }
        }
        .frame(maxWidth: .infinity)
        .clipShape(RoundedRectangle(cornerRadius: DesignTokens.Radius.panel))
        .overlay(RoundedRectangle(cornerRadius: DesignTokens.Radius.panel)
            .strokeBorder(DesignTokens.Colors.border, lineWidth: DesignTokens.Metrics.hairline))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Capabilities of \(device.name)")
    }

    private var divider: some View {
        DesignTokens.Colors.border.frame(height: DesignTokens.Metrics.hairline)
    }

    private var cardHeader: some View {
        HStack(spacing: columns.gap) {
            headerText("Capability")
                .frame(width: Tokens.glyphColumn + columns.gap + columns.name, alignment: .leading)
            headerText("Now").frame(maxWidth: .infinity, alignment: .leading)
            headerText("Changed").frame(width: columns.changed, alignment: .leading)
            headerText("Used in").frame(width: columns.used, alignment: .leading)
            Color.clear.frame(width: Tokens.menuColumn, height: 0)
        }
        .padding(.horizontal, DesignTokens.Spacing.sp3)
        .frame(height: Tokens.headerRowHeight)
        .background(DesignTokens.Colors.surfaceHover)
        .overlay(alignment: .bottom) { divider }
        .accessibilityHidden(true)
    }

    private func headerText(_ text: String) -> some View {
        Text(text)
            .font(DesignTokens.Typography.ui(
                DesignTokens.Typography.fsSM,
                weight: DesignTokens.Typography.weightSemibold
            ))
            .foregroundStyle(DesignTokens.Colors.textSecondary)
            .lineLimit(1)
    }

    private func row(_ capability: Capability) -> some View {
        CapabilityRow(
            devices: devices, device: device, capability: capability, columns: columns,
            changedText: devices.changedText(of: capability, on: device.id),
            logMenu: devices.logMenuState(of: capability, on: device.id),
            usedText: DeviceUsage.usedText(DeviceUsage.flowCount(using: capability, in: uses)),
            isTarget: devices.pageFocus?.capability == capability,
            offReason: offReason,
            onMenu: { perform($0, on: capability) },
            onNameThis: { actions.editCustom(capability) }
        )
    }

    /// Why the controls are off, or `nil`.
    private var offReason: String? {
        if !device.reachable {
            return "Unavailable while the device is unreachable."
        }
        return devices.homeKitOffReason == nil ? nil : "Unavailable until HomeKit is connected."
    }

    private func perform(_ item: DeviceCapabilityMenuItem, on capability: Capability) {
        switch item {
        case .createFlow:
            actions.createFlow(capability)
        case .copyID:
            actions.copy(DeviceCapabilityMenuItem.copyText(for: capability))
        case .viewHistory:
            actions.viewHistory(capability)
        case .leaveOutOfLog:
            devices.toggleLogExclusion(capability)
        case .editCustom:
            // A treated standard capability edits the custom behind it.
            actions.editCustom(device.backendCapability(for: capability))
        }
    }

    // MARK: Side column

    private var usedIn: some View {
        DeviceUsedInFlows(device: device, uses: uses, runs: runs, onOpen: actions.openFlow) {
            actions.createFlow(nil)
        }
    }

    private var details: some View {
        DevicePageDetails(
            device: device, now: devices.now, isOtherAccessory: isOtherAccessory,
            onCopyID: { actions.copyQuietly(device.id.rawValue) },
            onCopyAccessory: { actions.copyQuietly(DevicePageLayout.accessoryDetails(of: device)) }
        )
    }
}

// MARK: - Pieces

/// "Devices › name" (D-85, like "Dashboards › name", D-72): the first crumb goes back to the table.
struct DevicePageBreadcrumb: View {
    let name: String
    var onBack: () -> Void = {}

    var body: some View {
        HStack(spacing: DesignTokens.Spacing.sp2) {
            Button(action: onBack) {
                Text(AppSection.devices.label)
                    .font(DesignTokens.Typography.body)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
            }
            .buttonStyle(.plain)
            .help("Back to the table (Esc)")
            .accessibilityLabel("Back to all devices")
            Text("›")
                .font(DesignTokens.Typography.body)
                .foregroundStyle(DesignTokens.Colors.textTertiary)
                .accessibilityHidden(true)
            Text(name)
                .font(DesignTokens.Typography.ui(
                    DesignTokens.Typography.fsMD,
                    weight: DesignTokens.Typography.weightMedium
                ))
                .foregroundStyle(DesignTokens.Colors.textPrimary)
                .lineLimit(1)
                .accessibilityLabel("Device: \(name)")
                .accessibilityAddTraits(.isHeader)
        }
    }
}

/// The type glyph's tile, then "Light in Dining Room · Reachable, last seen just now", or the unreachable state in
/// `danger` with its warning glyph (D-82: never a bare dot).
struct DevicePageIdentity: View {
    let device: Device
    let now: Date
    let isOtherAccessory: Bool

    private typealias Tokens = DesignTokens.Metrics.DevicePage

    var body: some View {
        HStack(spacing: DesignTokens.Spacing.sp3) {
            Image(systemName: DeviceLabels.symbol(for: device.type))
                .font(DesignTokens.Typography.ui(DesignTokens.Typography.fsLG))
                .foregroundStyle(isOtherAccessory ? DesignTokens.Colors.textSecondary : DesignTokens.Colors.catDevice)
                .frame(width: Tokens.identityTileSize, height: Tokens.identityTileSize)
                .background(DesignTokens.Colors.surfaceHover, in: RoundedRectangle(
                    cornerRadius: DesignTokens.Radius.control
                ))
                .accessibilityHidden(true)
            HStack(spacing: DesignTokens.Spacing.sp1) {
                Text(DevicePageLayout.typeAndRoom(of: device))
                    .foregroundStyle(DesignTokens.Colors.textPrimary)
                Text("·")
                    .foregroundStyle(DesignTokens.Colors.textTertiary)
                    .accessibilityHidden(true)
                reachability
            }
            .font(DesignTokens.Typography.body)
            .lineLimit(1)
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var reachability: some View {
        if device.reachable {
            Text(device.lastSeen == nil ? "Reachable"
                : "Reachable, last seen \(DeviceValueFormatter.relative(device.lastSeen, now: now))")
                .foregroundStyle(DesignTokens.Colors.textSecondary)
        } else {
            HStack(spacing: DesignTokens.Spacing.sp1) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .accessibilityHidden(true)
                Text(DeviceValueFormatter.lastSeen(of: device, now: now))
            }
            .foregroundStyle(DesignTokens.Colors.danger)
        }
    }
}

/// A one-paragraph banner above the card (unreachable, HomeKit not connected, an other accessory's note).
struct DevicePageBanner: View {
    let symbol: String
    let tint: Color
    let background: Color
    let text: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: DesignTokens.Spacing.sp2) {
            Image(systemName: symbol)
                .foregroundStyle(tint)
                .accessibilityHidden(true)
            Text(text)
                .foregroundStyle(DesignTokens.Colors.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(DesignTokens.Typography.body)
        .padding(.horizontal, DesignTokens.Spacing.sp3)
        .padding(.vertical, DesignTokens.Spacing.sp2)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(background, in: RoundedRectangle(cornerRadius: DesignTokens.Radius.panel))
        .padding(.bottom, DesignTokens.Spacing.sp5)
        .accessibilityElement(children: .combine)
    }
}

/// A section's band in the card: its name, its count and what a Flow can do with it (D-85).
struct DevicePageGroupRow: View {
    let section: DevicePageSection

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: DesignTokens.Spacing.sp2) {
            Text(section.kind.title)
                .font(DesignTokens.Typography.ui(
                    DesignTokens.Typography.fsSM,
                    weight: DesignTokens.Typography.weightSemibold
                ))
                .foregroundStyle(DesignTokens.Colors.textPrimary)
                .fixedSize()
                .accessibilityAddTraits(.isHeader)
            Text("\(section.capabilities.count)")
                .foregroundStyle(DesignTokens.Colors.textTertiary)
                .monospacedDigit()
            Text(section.kind.help)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(DesignTokens.Typography.subtitle)
        .padding(.horizontal, DesignTokens.Spacing.sp3)
        .padding(.vertical, DesignTokens.Spacing.sp1 + DesignTokens.Spacing.sp1 / 2)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(DesignTokens.Colors.surfaceSunken)
        .overlay(alignment: .bottom) { DesignTokens.Colors.border.frame(height: DesignTokens.Metrics.hairline) }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Previews (light and dark)

@MainActor
private func pagePreview(_ device: Device, width: CGFloat) -> some View {
    ControlPreviewPair {
        DevicePageView(
            devices: DevicesPreview.pageModel(opening: device), device: device,
            uses: DevicesPreview.pageUses(for: device), runs: [:]
        )
        .frame(width: width, height: DesignTokens.Metrics.minimumWindow.height)
    }
}

#Preview("Device page — Dining Lights") {
    pagePreview(DevicesPreview.diningLights, width: DesignTokens.Metrics.devicesNarrowWidth * 1.1)
}

#Preview("Device page — Dining Lights, narrow") {
    pagePreview(DevicesPreview.diningLights, width: DesignTokens.Metrics.devicesNarrowWidth * 0.7)
}

#Preview("Device page — Aqara Hub") {
    pagePreview(DevicesPreview.aqaraHub, width: DesignTokens.Metrics.devicesNarrowWidth * 1.1)
}

#Preview("Device page — lock") {
    pagePreview(DevicesPreview.backDoor, width: DesignTokens.Metrics.devicesNarrowWidth * 0.7)
}

#Preview("Device page — unreachable fan") {
    pagePreview(DevicesPreview.ceilingFan, width: DesignTokens.Metrics.devicesNarrowWidth * 0.7)
}
