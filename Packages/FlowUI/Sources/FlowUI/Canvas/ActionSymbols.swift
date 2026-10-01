// ActionSymbols — the SF Symbol standing in for each action type's mockup stroke icon (DESIGN §3). UIKit-free so
// the canvas tiles, the tray and the inspector header share one table.

import FlowEngine

public enum ActionSymbols {
    /// The SF Symbol name for `type` (`mockups/shared/sample-flow.js` `ICONS`).
    public static func name(for type: ActionType) -> String {
        switch type {
        case .deviceEvent: "bolt"
        case .schedule: "clock"
        case .webhook: "globe"
        case .httpRequest: "arrow.up.right"
        case .deviceAction: "lightbulb"
        case .condition: "arrow.triangle.branch"
        case .transform: "shuffle"
        case .delay: "hourglass"
        case .store: "cylinder"
        case .notify: "bell"
        case .sendToFlow: "arrow.right.square"
        }
    }
}
