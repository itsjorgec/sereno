// ActionSymbols — the SF Symbol standing in for each action type's mockup stroke icon (DESIGN §3). UIKit-free so
// the canvas tiles, the tray and the inspector header share one table.

import FlowEngine

public enum ActionSymbols {
    /// The SF Symbol name for `type` (`mockups/shared/sample-flow.js` `ICONS`). The table is complete for every
    /// `ActionType` (a test asserts it); the fallback only guards a type added without an icon.
    public static func name(for type: ActionType) -> String {
        table[type] ?? "square"
    }

    private static let table: [ActionType: String] = [
        .deviceEvent: "bolt", .schedule: "clock", .webhook: "globe", .httpRequest: "arrow.up.right",
        .deviceAction: "lightbulb", .condition: "arrow.triangle.branch", .transform: "shuffle", .delay: "hourglass",
        .store: "cylinder", .notify: "bell", .sendToFlow: "arrow.right.square",
        .approval: "hand.raised", .runCommand: "terminal",
    ]
}
