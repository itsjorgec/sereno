// ImportSlot — hosts File › Import…'s open panel and the import sheet on the shell (ADR 0029 §1, ADR 0018, D-39;
// D-122 for a pasted document). The orchestrator attaches it to `AppShellView` with `.importSlot(model:)`.

import FlowEngine
import FlowFormat
import SwiftUI
import UniformTypeIdentifiers

/// `.fileImporter` on `model.showsImportPicker` (JSON only) and the import sheet while `model.pendingImport` (a file)
/// or `model.pendingPaste` (⌘V on the Flows list, D-122) or `model.pendingDuplicate` ("Duplicate to home…", D-159) is
/// set; the "Duplicate to home…" step 1 sheet (`DuplicateHomeSheet`) while `model.duplicateHomeRequest` is.
public struct ImportSlot: ViewModifier {
    @Bindable var model: AppModel
    @State private var importModel: ImportModel?
    /// Step 1's choice, handed to `pendingDuplicate` when its sheet has dismissed.
    @State private var duplicateTarget: DuplicateRequest?

    public init(model: AppModel) {
        self.model = model
    }

    /// What is waiting for the sheet; the task restarts when either source changes.
    struct Pending: Hashable {
        var file: URL?
        var pasted: Data?
        var duplicate: DuplicateRequest?

        var isEmpty: Bool {
            file == nil && pasted == nil && duplicate == nil
        }
    }

    public func body(content: Content) -> some View {
        content
            .fileImporter(isPresented: $model.showsImportPicker, allowedContentTypes: [.json]) { result in
                switch result {
                case let .success(url):
                    model.importFile(url)
                case .failure:
                    model.message = "Could not open the file."
                }
            }
            .task(id: Pending(
                file: model.pendingImport, pasted: model.pendingPaste, duplicate: model.pendingDuplicate
            )) {
                if let request = model.pendingDuplicate {
                    importModel = await model.makeDuplicateModel(for: request)
                } else if let url = model.pendingImport {
                    importModel = await model.makeImportModel(for: url)
                } else if let data = model.pendingPaste {
                    importModel = await model.makeImportModel(pasted: data)
                } else {
                    importModel = nil
                }
            }
            .sheet(
                isPresented: Binding(
                    get: { model.duplicateHomeRequest != nil },
                    set: { presented in
                        if !presented {
                            model.duplicateHomeRequest = nil
                        }
                    }
                ),
                onDismiss: {
                    // Step 2 opens once step 1 has gone, so the two sheets never overlap (D-159).
                    if let target = duplicateTarget {
                        duplicateTarget = nil
                        model.pendingDuplicate = target
                    }
                },
                content: {
                    if let id = model.duplicateHomeRequest {
                        DuplicateHomeSheet(
                            flowName: model.flow(id)?.name ?? "Flow", homes: model.duplicateTargets(for: id),
                            onCancel: { model.duplicateHomeRequest = nil },
                            onContinue: { home in
                                duplicateTarget = DuplicateRequest(flowID: id, home: home)
                                model.duplicateHomeRequest = nil
                            }
                        )
                        .presentationSizing(.fitted)
                    }
                }
            )
            .sheet(isPresented: Binding(
                get: { importModel != nil },
                set: { presented in
                    if !presented {
                        importModel = nil
                        model.clearPendingImport()
                    }
                }
            )) {
                if let importModel {
                    ImportSheet(model: importModel)
                        .presentationSizing(.fitted)
                        .interactiveDismissDisabled(importModel.isImporting)
                }
            }
    }
}

public extension View {
    /// Attaches File › Import…'s panel and the import sheet (``ImportSlot``).
    func importSlot(model: AppModel) -> some View {
        modifier(ImportSlot(model: model))
    }
}

/// Preview fixtures for the import sheet (never used by the app).
@MainActor
enum FlowImportPreview {
    static let document = FlowDocument(
        flow: .init(slug: "porch_lights", name: "Porch lights at dusk", tags: ["lights"]),
        actions: [
            .init(slug: "dusk", type: .schedule, name: "Dusk", config: ["mode": "sunset"]),
            .init(
                slug: "lamp", type: .deviceAction, name: "Porch lamp on",
                config: ["device_id": "$device.porch_lamp", "capability": "on_off", "value": true],
                position: Point(x: 0, y: 140)
            ),
            .init(
                slug: "tell", type: .httpRequest, name: "Tell the hub",
                config: ["method": "POST", "url": "https://example.com/{{ credentials.hub_token }}"],
                position: Point(x: 0, y: 280)
            ),
        ],
        edges: [Edge(from: "dusk", to: "lamp"), Edge(from: "lamp", to: "tell")],
        deviceRefs: ["porch_lamp": .init(type: "light", capabilities: ["on_off"], hint: "Porch · Lamp")],
        credentialRefs: ["hub_token"]
    )

    static func model() -> ImportModel {
        let plan = FlowImportPlan(
            document: document,
            devices: [DevicesPreview.fallbackLamp],
            credentialNames: [],
            existing: ShellPreview.flow
        )
        return ImportModel(plan: .flow(plan), app: ShellPreview.model())
    }
}

#Preview("Import slot") {
    let model = ShellPreview.model()
    return Text("Shell")
        .frame(width: DesignTokens.Metrics.minimumWindow.width, height: DesignTokens.Metrics.minimumWindow.height)
        .importSlot(model: model)
}
