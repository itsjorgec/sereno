// InspectorView (#14) — the right column (DESIGN §8): the selected action's config, bulk actions for several, the
// selected edge (task 6.14e), or the Flow's settings when nothing is selected. Loads samples, credential names and
// devices from the runtime, reports text editing to the shell (`AppModel.isEditingText`) and ends coalescing when a
// field loses focus.

import FlowEngine
import SwiftUI

public struct InspectorView: View {
    let document: EditorDocument
    let model: AppModel?
    @State private var data = InspectorData()
    @State private var viewState = InspectorViewState()

    public init(document: EditorDocument, model: AppModel?) {
        self.document = document
        self.model = model
    }

    /// Reload samples when the open Flow or its last run changes (the sidebar dot's summary), and devices when the
    /// hub's device count changes: HomeKit connects ~8 s after launch, after a restored Flow has loaded (7c.7).
    private var reloadKey: ReloadKey {
        ReloadKey(
            flowID: document.flow.id, run: model?.runSummaries[document.flow.id],
            deviceCount: model?.status.deviceCount ?? 0
        )
    }

    public var body: some View {
        let selected = document.flow.actions.filter { document.selection.contains($0.slug) }
        Group {
            switch selected.count {
            case 0:
                // A selected edge shows nothing extra (D-38): click selects, ⌫ deletes, the Flow settings stay.
                FlowSettingsView(document: document, model: model)
            case 1:
                ActionInspector(document: document, model: model, action: selected[0], data: data, viewState: viewState)
                    .id(selected[0].id)
            default:
                MultiSelectionView(document: document, actions: selected)
                Spacer(minLength: 0)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(DesignTokens.Colors.surface)
        .background(InspectorEditingProbe { editing in
            model?.isEditingText = editing
            if !editing {
                document.endCoalescing()
            }
        })
        // Unticked rows and the HTTP tabs are kept while this Flow is open, never saved (D-138).
        .onChange(of: document.flow.id) { viewState = InspectorViewState() }
        .task(id: reloadKey) { await data.load(runtime: model?.runtime, flow: document.flow) }
        // A test request chosen as the trigger's sample (ADR 0046 §8) lives with the open Flow, not this view.
        .onChange(of: document.webhookListen.chosenSample, initial: true) { _, sample in data.setTestSample(sample) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Inspector")
    }

    private struct ReloadKey: Hashable {
        var flowID: FlowID
        var run: FlowRunSummary?
        var deviceCount: Int
    }
}
