// CredentialsView — the Credentials section's main area (DESIGN §10, D-35). Builds a `CredentialsModel` over the
// runtime's secret store and metadata repository once the runtime is up, and refreshes it when Flows change.

import FlowEngine
import FlowServices
import FlowStore
import SwiftUI

public struct CredentialsView: View {
    let model: AppModel
    @State private var credentials: CredentialsModel?

    public init(model: AppModel) {
        self.model = model
    }

    public var body: some View {
        Group {
            if let credentials {
                CredentialsContentView(
                    model: credentials, now: model.now(), onOpenUse: open, announce: { model.message = $0 }
                )
                .task(id: model.currentFlows) { await credentials.refresh() }
            } else {
                SectionPlaceholder(
                    symbol: "key", title: "Credentials",
                    message: model.loadState == .loaded ? CredentialsMessages.unavailable : "Waiting for the runtime…"
                )
            }
        }
        .task(id: model.loadState) { await connect() }
    }

    private func connect() async {
        if let credentials {
            model.credentialsModel = credentials
            return
        }
        guard model.loadState == .loaded,
              let store = await model.runtime.secretStore,
              let repository = await model.runtime.credentialRepository else { return }
        let made = CredentialsModel(
            secretStore: store, repository: repository,
            flowSource: { [model] in model.currentFlows },
            confirmSensitive: model.sensitiveConfirmer,
            now: { [model] in model.now() }
        )
        credentials = made
        model.credentialsModel = made
    }

    /// Opens the Flow and selects the action.
    private func open(_ use: CredentialUse) {
        guard let flow = model.currentFlows.first(where: { $0.slug.rawValue == use.flowSlug }) else {
            model.message = "That Flow no longer exists."
            return
        }
        model.open(flow.id)
        if let slug = Slug(rawValue: use.actionSlug) {
            model.document?.setSelection([slug])
        }
    }
}
