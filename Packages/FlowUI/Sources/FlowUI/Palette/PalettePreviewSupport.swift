// PalettePreviewSupport — sample data for the palette's #Previews.

import DeviceKit
import FlowEngine
import Foundation

@MainActor
enum PalettePreview {
    static let device = Device(
        id: DeviceID(backend: "homekit", accessory: "porch", service: "lamp"),
        backend: "homekit",
        name: "Porch lamp",
        room: "Outside",
        type: DeviceType(rawValue: "light"),
        capabilities: [.onOff],
        reachable: true,
        lastSeen: nil,
        state: [:]
    )

    static let context = PaletteContext(
        flows: [ShellPreview.flow, Flow(slug: "garage", name: "Garage door alert")],
        openFlowID: ShellPreview.flow.id,
        devices: [device]
    )
}
