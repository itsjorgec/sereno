// CustomCapabilityDevices — a Custom capabilities row opened to the devices that report it (D-135): the pure lines
// (`CustomCapabilityDeviceRow`: the name and room the Devices section shows, the value as the Last value cell renders
// it, by device name), the nested `SectionGridDetail` the pane's table passes to `SectionGrid`, and opening a device's
// page from a nested row (`AppModel.showDevicePage`, the way a Devices row opens it; D-101 Back returns to the pane).

import DeviceKit
import FlowEngine
import SwiftUI

/// One line of a row's nested device table (D-135): a device that reports the characteristic, its room and its value.
struct CustomCapabilityDeviceRow: Identifiable, Equatable, Sendable {
    let id: DeviceID
    /// The name the Devices section shows.
    let name: String
    /// The room the Devices section shows ("Unassigned" when it has none), "—" for a device the hub does not list.
    let room: String
    /// The alias's rendering when named (unit or List label), the raw value when not, "—" when never seen.
    let value: String
    /// The value is raw (no alias renders it): drawn in monospace.
    let isRaw: Bool
}

extension CustomCapabilitiesListing {
    /// The nested device table of `row` (D-135): every device that reports it, with the room from the hub's `Device`
    /// (as the Devices section shows it) and the value as the Last value cell renders it, sorted by device name.
    static func deviceRows(of row: CustomCapabilityRow, devices: [Device]) -> [CustomCapabilityDeviceRow] {
        let byID = Dictionary(devices.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return row.devices.map { listed in
            let device = byID[listed.deviceID]
            let seen = listed.value.map { !$0.isNull } ?? false
            return CustomCapabilityDeviceRow(
                id: listed.deviceID,
                name: device?.name ?? listed.deviceName,
                room: device.map(DeviceTableListing.roomName(of:)) ?? CapabilityValueFormatter.placeholder,
                value: CustomCapabilityText.value(listed.value, alias: row.alias),
                isRaw: row.alias == nil && seen
            )
        }
        .sorted { lhs, rhs in
            let order = lhs.name.localizedStandardCompare(rhs.name)
            return order == .orderedSame ? lhs.id.rawValue < rhs.id.rawValue : order == .orderedAscending
        }
    }
}

extension CustomCapabilityText {
    /// "1 device", "3 devices", "no devices": a row's count as VoiceOver says it (D-135).
    static func deviceCount(_ count: Int) -> String {
        switch count {
        case 0: "no devices"
        case 1: "1 device"
        default: "\(count) devices"
        }
    }

    static let noDeviceNow = "No device reports this characteristic now."
}

extension CustomCapabilitiesModel {
    /// The nested device table of row `id`.
    func deviceRows(of id: String) -> [CustomCapabilityDeviceRow] {
        row(id).map { CustomCapabilitiesListing.deviceRows(of: $0, devices: devices) } ?? []
    }

    /// A double click or ↩ on a nested device row: that device's page (D-101 Back returns here).
    func openDevice(_ id: DeviceID, under row: String) {
        cancelNameEdit()
        headerMenus.dismiss()
        selection = row
        let name = deviceRows(of: row).first { $0.id == id }?.name ?? ""
        showDevice(id, name)
    }
}

extension CustomCapabilitiesTable {
    /// Every row opens to the devices that report the characteristic (D-135): Device · Room · Value, by device name;
    /// a double click or ↩ on one opens its page.
    var expansion: SectionGridExpansion<CustomCapabilityRow> {
        let model = model
        return SectionGridExpansion(
            expanded: $model.expandedIDs,
            detail: { row in Self.detail(model.deviceRows(of: row.id)) },
            spokenName: \.displayName,
            spokenCount: { CustomCapabilityText.deviceCount($0.deviceCount) },
            onOpenDetail: { row, device in
                if let id = DeviceID(rawValue: device) {
                    model.openDevice(id, under: row)
                }
            }
        )
    }

    private typealias DeviceColumns = DesignTokens.Metrics.CustomCapabilityDeviceColumns

    /// The nested table of one row; its ids are the devices' raw ids.
    static func detail(_ devices: [CustomCapabilityDeviceRow]) -> SectionGridDetail {
        SectionGridDetail(
            columns: [
                SectionGridDetail.Column(id: "device", title: "Device", width: DeviceColumns.device),
                SectionGridDetail.Column(id: "room", title: "Room", width: DeviceColumns.room),
                SectionGridDetail.Column(id: "value", title: "Value", width: nil, minWidth: DeviceColumns.valueMin),
            ],
            items: devices.map { device in
                SectionGridDetail.Item(
                    id: device.id.rawValue,
                    cells: [
                        SectionGridDetail.Cell(text: device.name, style: .primary),
                        SectionGridDetail.Cell(text: device.room),
                        SectionGridDetail.Cell(
                            text: device.value,
                            style: device.value == CapabilityValueFormatter.placeholder ? .tertiary : .secondary,
                            isMonospaced: device.isRaw
                        ),
                    ],
                    spoken: "\(device.name), \(device.room), \(device.value)"
                )
            },
            emptyMessage: CustomCapabilityText.noDeviceNow
        )
    }
}

extension AppModel {
    /// Opens `id`'s device page from a nested device row of Settings › Custom capabilities (D-135), the way a row of
    /// the Devices table does (`DevicesModel.open`); Back (D-101) returns to the pane. The Devices section is not
    /// showing (Settings is), so its device list may be empty (never shown in this window) or older than the hub's:
    /// a device it does not know yet is set as the page to show, and the section's load on showing keeps it, or closes
    /// it with its "no longer in this Home" notice (`reconcilePage`).
    func showDevicePage(_ id: DeviceID, name: String) {
        let devices = devicesModel
        if let device = devices.devices.first(where: { $0.id == id }) {
            reveal(home: device.home?.id)
        }
        if devices.devices.contains(where: { $0.id == id }) {
            devices.open(id)
        } else {
            devices.selectedID = id
            devices.openedID = id
            devices.openedName = name
        }
        selectedSection = .devices
    }
}
