// ActionPalette — the Add Action filtering the ⌘K palette (`Palette/CommandPalette.swift`, task 6.13) builds its
// Actions group from: the 11 types in tray order, grouped by category (`ActionType.allCases` order).

import FlowEngine
import Foundation

enum ActionPaletteItems {
    /// The types matching `query` (label, raw value or description; case-insensitive), in declaration order.
    static func matching(_ query: String) -> [ActionType] {
        let needle = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !needle.isEmpty else { return ActionType.allCases }
        return ActionType.allCases.filter { type in
            type.label.lowercased().contains(needle) || type.rawValue.contains(needle)
                || type.summaryDescription.lowercased().contains(needle)
        }
    }

    /// `types` grouped by category, categories in declaration order.
    static func grouped(_ types: [ActionType]) -> [(category: ActionCategory, types: [ActionType])] {
        ActionCategory.allCases.compactMap { category in
            let members = types.filter { $0.category == category }
            return members.isEmpty ? nil : (category, members)
        }
    }
}
