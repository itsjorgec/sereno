// HomeKitProbeView.swift — the `--homekit-probe` diagnostics console (PRD §3 C5; ADR 0025 §5).
//
// Plain SwiftUI, a precursor of the Devices view and Settings › HomeKit (DESIGN.md §10), not the final design.
// Read-only by default; "Write test…" exists only when launched with `--homekit-probe-allow-write` and then
// still needs the device name typed (checkpoint (d)).

import DeviceKit
import FlowEngine
import HomeKitAdapter
import SwiftUI
import UIKit

struct HomeKitProbeView: View {
    let probe: HomeKitProbe
    @State private var search = ""
    @State private var showWriteTest = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ProbeHeader(probe: probe).padding(16)
            Divider()
            actions.padding(.horizontal, 16).padding(.vertical, 8)
            TextField("Search devices", text: $search)
                .textFieldStyle(.roundedBorder)
                .padding(.horizontal, 16)
            ProbeDeviceTable(devices: filtered)
            Divider()
            HStack(spacing: 0) {
                ProbeEventList(events: probe.events)
                Divider()
                ProbeLog(lines: probe.log)
            }
            .frame(height: 220)
        }
        .frame(minWidth: 900, maxWidth: .infinity, minHeight: 600, maxHeight: .infinity, alignment: .topLeading)
        .task { probe.start() }
        .sheet(isPresented: $showWriteTest) { WriteTestSheet(probe: probe) }
    }

    private var actions: some View {
        HStack {
            Button("Re-subscribe all") { Task { await probe.resubscribeAll() } }
            Button("Reconcile") { Task { await probe.reconcile() } }
            Button("Try accessory setup (C3 spike)") { Task { await probe.runSetupSpike() } }
            if probe.allowWrite {
                Button("Write test…") { showWriteTest = true }
            }
            Spacer()
            Text("\(filtered.count) of \(probe.devices.count) devices").foregroundStyle(.secondary)
        }
    }

    private var filtered: [Device] {
        let needle = search.trimmingCharacters(in: .whitespaces).lowercased()
        guard !needle.isEmpty else { return probe.devices }
        return probe.devices.filter {
            [$0.name, $0.room ?? "", $0.type.rawValue, $0.id.rawValue].contains { $0.lowercased().contains(needle) }
        }
    }
}

private struct ProbeHeader: View {
    let probe: HomeKitProbe

    var body: some View {
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 16, verticalSpacing: 4) {
            row("Authorization", probe.authorization)
            row("Homes", probe.homeSummary)
            if let health = probe.health {
                row("Backend", "\(health.state) (authorization \(health.authorization))")
                row("Home", health.homeName ?? "—")
                row("Subscriptions", "\(health.subscriptionCount)")
                row("Reachable", "\(health.reachableCount) reachable, \(health.unreachableCount) unreachable")
                row(
                    "Last event",
                    health.lastEventAt.map { $0.formatted(date: .abbreviated, time: .standard) } ?? "none"
                )
                row("Last error", health.lastError ?? "none")
            } else {
                row("Health", probe.healthSummary)
            }
        }
    }

    private func row(_ label: String, _ value: String) -> some View {
        GridRow {
            Text(label).foregroundStyle(.secondary).gridColumnAlignment(.trailing)
            Text(value).fontDesign(.monospaced).textSelection(.enabled)
        }
    }
}

private struct ProbeDeviceTable: View {
    let devices: [Device]

    var body: some View {
        Table(devices) {
            TableColumn("Type") { Text($0.type.rawValue) }.width(min: 70, ideal: 90)
            TableColumn("Name") { Text($0.name) }.width(min: 120, ideal: 170)
            TableColumn("Room") { Text($0.room ?? "—") }.width(min: 80, ideal: 110)
            TableColumn("Up") { device in
                Circle().fill(device.reachable ? Color.green : Color.red).frame(width: 9, height: 9)
            }
            .width(32)
            TableColumn("Capabilities") { Text($0.capabilities.map(\.stringValue).joined(separator: ", ")) }
            TableColumn("State") { Text(Self.stateSummary($0)).fontDesign(.monospaced) }
            TableColumn("ID") { device in
                HStack {
                    Text(device.id.rawValue).fontDesign(.monospaced).font(.caption).lineLimit(1)
                    Button("Copy", systemImage: "doc.on.doc") { UIPasteboard.general.string = device.id.rawValue }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                }
            }
            .width(min: 160, ideal: 260)
        }
        .frame(minHeight: 240)
    }

    private static func stateSummary(_ device: Device) -> String {
        device.state.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: ", ")
    }
}

private struct ProbeEventList: View {
    let events: [ProbeEvent]

    var body: some View {
        List(events) { event in
            HStack(alignment: .firstTextBaseline) {
                Text(event.timestamp.formatted(date: .omitted, time: .standard))
                    .foregroundStyle(.secondary)
                    .fontDesign(.monospaced)
                Text(event.text).font(.caption).textSelection(.enabled)
            }
        }
        .overlay {
            if events.isEmpty {
                Text("No events yet").foregroundStyle(.secondary)
            }
        }
    }
}

private struct ProbeLog: View {
    let lines: [String]

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 1) {
                    ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                        Text(line).font(.caption.monospaced()).textSelection(.enabled).id(index)
                    }
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .onChange(of: lines.count) { _, count in proxy.scrollTo(count - 1, anchor: .bottom) }
        }
    }
}

// MARK: - Write test (checkpoint (d))

private struct WriteTestSheet: View {
    private enum Stage { case configure, confirm, done }

    private static let supported: [Capability] = [.onOff, .brightness, .lock, .colorTemperature, .targetPosition]

    let probe: HomeKitProbe
    @Environment(\.dismiss) private var dismiss
    @State private var stage = Stage.configure
    @State private var deviceID: DeviceID?
    @State private var capability = Capability.onOff
    @State private var flag = true
    @State private var level = 50.0
    @State private var kelvin = 2700.0
    @State private var typedName = ""
    @State private var result = ""
    @State private var writing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Write test").font(.title2.bold())
            switch stage {
            case .configure: configure
            case .confirm: confirm
            case .done: done
            }
        }
        .padding(24)
        .frame(minWidth: 520, minHeight: 360, alignment: .topLeading)
        .onAppear { deviceID = deviceID ?? candidates.first?.id }
    }

    // MARK: Stages

    private var configure: some View {
        Form {
            Picker("Device", selection: $deviceID) {
                ForEach(candidates) { Text("\($0.name) — \($0.room ?? "no room")").tag(Optional($0.id)) }
            }
            Picker("Capability", selection: $capability) {
                ForEach(capabilities, id: \.self) { Text($0.stringValue).tag($0) }
            }
            valueControl
            HStack {
                Button("Cancel") { dismiss() }
                Button("Continue") { stage = .confirm }.disabled(selected == nil)
            }
        }
        .onChange(of: deviceID) { _, _ in capability = capabilities.first ?? .onOff }
    }

    private var confirm: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Checkpoint (d): this is the first write to a real accessory")
                .font(.headline)
                .foregroundStyle(.red)
            Text("Will set \(capability.stringValue) = \(value.description) on “\(selected?.name ?? "?")”.")
            Text("Type the device name exactly to enable the button:").foregroundStyle(.secondary)
            TextField(selected?.name ?? "", text: $typedName).textFieldStyle(.roundedBorder)
            HStack {
                Button("Back") { stage = .configure }
                Button("Write to accessory") { Task { await write() } }
                    .disabled(typedName != selected?.name || writing)
            }
        }
    }

    private var done: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Result").font(.headline)
            ScrollView { Text(result).font(.caption.monospaced()).textSelection(.enabled) }
            Button("Close") { dismiss() }
        }
    }

    @ViewBuilder private var valueControl: some View {
        switch capability {
        case .onOff: Toggle("On", isOn: $flag)
        case .brightness:
            HStack {
                Slider(value: $level, in: 0 ... 100, step: 1)
                Text("\(Int(level))%").monospacedDigit()
            }
        case .lock:
            Picker("Lock", selection: $flag) {
                Text("secured").tag(true)
                Text("unsecured").tag(false)
            }
        case .targetPosition:
            Picker("Position", selection: $flag) {
                Text("open").tag(true)
                Text("closed").tag(false)
            }
        default: TextField("Kelvin", value: $kelvin, format: .number)
        }
    }

    // MARK: Model

    private var candidates: [Device] {
        probe.devices.filter { $0.reachable && !supportedCapabilities(of: $0).isEmpty }
    }

    private var selected: Device? {
        candidates.first { $0.id == deviceID }
    }

    private var capabilities: [Capability] {
        selected.map(supportedCapabilities(of:)) ?? []
    }

    private func supportedCapabilities(of device: Device) -> [Capability] {
        device.capabilities.filter { $0.isWritable && Self.supported.contains($0) }
    }

    private var value: JSONValue {
        switch capability {
        case .onOff: .bool(flag)
        case .brightness: .number(level)
        case .lock: .string(flag ? "secured" : "unsecured")
        case .targetPosition: .string(flag ? "open" : "closed")
        default: .number(kelvin)
        }
    }

    private func write() async {
        guard let deviceID else { return }
        writing = true
        let output = await probe.writeTest(device: deviceID, capability: capability, value: value)
        result = Self.pretty(output)
        writing = false
        stage = .done
    }

    private static func pretty(_ json: JSONValue) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return (try? encoder.encode(json)).flatMap { String(data: $0, encoding: .utf8) } ?? json.description
    }
}
