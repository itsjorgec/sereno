// PaletteModel — the palette's state: mode, query, the highlighted row and the sections for the query. Also the
// launcher that ⌘K / ⌘F / ⌘⇧F and the menu use to say which mode the overlay opens in.

import DeviceKit
import FlowEngine
import Foundation
import Observation

/// Which mode the next palette opens in, and whether the help sheet shows. The shell's key commands and the menu
/// set it; the overlay and `ShellKeyCommands`' sheet read it.
@MainActor
@Observable
public final class PaletteLauncher {
    /// The palette request used when no Flow is open (⌘K / ⌘⇧F from the Flows list, Devices, Settings). With a
    /// Flow open the request lives on `EditorDocument.paletteRequest`, which can carry a canvas anchor.
    public var request: PaletteRequest?
    /// A mode asked for by ⌘F / ⌘⇧F / ⌘K; the overlay applies it when it appears or is already open.
    public var requestedMode: PaletteMode?
    /// The keyboard map sheet (`?`, Help menu).
    public var isHelpPresented = false

    public init() {}

    /// Takes the requested mode, clearing it.
    public func consume() -> PaletteMode? {
        defer { requestedMode = nil }
        return requestedMode
    }

    /// The mode for a request: a canvas request (anchor, source or insert target) is an add; a bare one is ⌘K.
    public static func mode(for request: PaletteRequest, requested: PaletteMode?) -> PaletteMode {
        if let requested {
            return requested
        }
        return request.anchor != nil || request.source != nil || request.insertOn != nil ? .add : .commands
    }
}

@MainActor
@Observable
public final class PaletteModel {
    public private(set) var mode: PaletteMode
    public var query = "" {
        didSet {
            if query != oldValue {
                highlighted = 0
            }
        }
    }

    public var context: PaletteContext
    public private(set) var highlighted = 0

    public init(mode: PaletteMode, context: PaletteContext = PaletteContext()) {
        self.mode = mode
        self.context = context
    }

    /// The mode actually shown: Add and Find in Flow need an open Flow, so without one they show ⌘K's list.
    public var effectiveMode: PaletteMode {
        PaletteSearch.effectiveMode(mode, context: context)
    }

    /// "Open a Flow to add actions" when the requested mode needed a Flow and none is open.
    public var hint: String? {
        effectiveMode == mode ? nil : PaletteSearch.openFlowHint
    }

    public var sections: [PaletteSection] {
        PaletteSearch.sections(mode: mode, query: query, context: context)
    }

    public var items: [PaletteItem] {
        PaletteSearch.flatItems(sections)
    }

    public var highlightedItem: PaletteItem? {
        let rows = items
        return rows.indices.contains(highlighted) ? rows[highlighted] : nil
    }

    /// Switches mode (⌘F while open); the query clears.
    public func setMode(_ new: PaletteMode) {
        guard new != mode else { return }
        mode = new
        query = ""
        highlighted = 0
    }

    /// ↑ / ↓, wrapping.
    public func move(_ delta: Int) {
        let count = items.count
        guard count > 0 else { return }
        highlighted = (highlighted + delta + count) % count
    }

    public func highlight(_ item: PaletteItem) {
        if let index = items.firstIndex(of: item) {
            highlight(index: index)
        }
    }

    /// Highlights the row at `index` (pointer hover, D-56); out-of-range indices are ignored. Same state ↑ / ↓ move.
    public func highlight(index: Int) {
        guard items.indices.contains(index) else { return }
        highlighted = index
    }
}

/// What a palette row shows at its leading edge (D-59): action and node rows the action's icon tile, every other
/// row its group's symbol.
enum PaletteRowLeading: Hashable {
    case actionIcon(ActionType)
    case symbol(String)
}

extension PaletteItem {
    var leading: PaletteRowLeading {
        if let type {
            return .actionIcon(type)
        }
        return switch group {
        case .actions, .nodes: .symbol("square")
        case .flows: .symbol(AppSection.flows.symbol)
        case .devices: .symbol(AppSection.devices.symbol)
        case .commands: .symbol("command")
        case .docs: .symbol(AppSection.docs.symbol)
        }
    }
}
