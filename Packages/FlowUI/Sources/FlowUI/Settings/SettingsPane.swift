// SettingsPane — the seven Settings tabs (DESIGN §10) and the deep-link strings other views pass through
// `AppModel.showSettings(pane:)` (the health pill sends "homekit").

import Foundation

enum SettingsPane: String, CaseIterable, Sendable, Hashable, Identifiable {
    case general
    case homekit
    case customCapabilities
    case notifications
    case webhook
    case mcp
    case advanced

    var id: String {
        rawValue
    }

    var title: String {
        switch self {
        case .general: "General"
        case .homekit: "HomeKit"
        case .customCapabilities: "Custom capabilities"
        case .notifications: "Notifications"
        case .webhook: "Webhook server"
        case .mcp: "MCP"
        case .advanced: "Advanced"
        }
    }

    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .homekit: "house"
        case .customCapabilities: "tag"
        case .notifications: "bell"
        case .webhook: "network"
        case .mcp: "sparkles"
        case .advanced: "slider.horizontal.3"
        }
    }

    /// The pane a deep link names, case-insensitively; `nil` for an unknown name.
    init?(deepLink: String) {
        let key = deepLink.lowercased()
        switch key {
        case "webhook-server", "webhooks": self = .webhook
        case "custom-capabilities", "custom_capabilities": self = .customCapabilities
        case "mcp-server", "claude", "claude-access": self = .mcp
        default:
            guard let pane = Self(rawValue: key) else { return nil }
            self = pane
        }
    }

    /// The pane to show after a deep link arrives: the named pane, else `current` (an unknown link is ignored).
    static func resolve(link: String?, current: SettingsPane) -> SettingsPane {
        link.flatMap(Self.init(deepLink:)) ?? current
    }
}
