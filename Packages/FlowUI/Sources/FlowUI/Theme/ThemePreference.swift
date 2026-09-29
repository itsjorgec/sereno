// ThemePreference — the Settings › General "default theme" choice (DESIGN.md §10; PRD §11.10).

import SwiftUI

/// The app's manual theme override (DESIGN.md §10 Settings › General "default theme: system/light/dark";
/// PRD §11.10 "Full light/dark following system, with manual override").
///
/// This type only models the choice and its SwiftUI `ColorScheme` mapping; persistence (`@AppStorage` or
/// similar) is added when the Settings › General pane ships (DESIGN.md §12 component 30).
///
/// `Hashable` is added beyond the literal token list so this type can back a SwiftUI `Picker` selection
/// (`RootView`'s theme picker); it is otherwise free (an enum with no associated values).
public enum ThemePreference: String, CaseIterable, Sendable, Codable, Hashable {
    /// Follow the system appearance (light/dark) automatically.
    case system
    /// Force light appearance regardless of the system setting.
    case light
    /// Force dark appearance regardless of the system setting.
    case dark

    /// The `ColorScheme` to force via `.preferredColorScheme(_:)`; `nil` for `.system`, which defers to
    /// `.preferredColorScheme(nil)` (the system setting).
    public var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}
