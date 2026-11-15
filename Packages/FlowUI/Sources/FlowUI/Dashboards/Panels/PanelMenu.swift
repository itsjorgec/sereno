// PanelMenu — the "…" menu on a panel card (D-123): the app's own menu (the shell the column header menus use,
// `Controls/Menu/AppMenu.swift`), three text rows with their key at the trailing edge, "Edit…" `E`, "Duplicate" `D`,
// a divider, "Delete…" in `danger` with `⌫`. The hints are `fs.sm` `textTertiary` plain text.
//
// Keys, only while the menu is open (it takes the keyboard when it opens): E, D and ⌫ (or ⌦) trigger their row and
// close the menu; ↑ ↓ move a drawn highlight, ↩ triggers the highlighted row, ⎋ closes. The letters take no
// modifier (⇧ or Caps Lock is fine; ⌘, ⌥ or ⌃ is not theirs, so ⌘D still reaches Edit › Duplicate, D-120). With the
// menu closed nothing here listens. The key rules are the pure `PanelMenuState`.
//
// Placement and closing come from the host (`.appMenuHost()` above the grid's scroll view): right-aligned to the
// button, flipped only when there is no room; a click outside, a window resize or a scroll (the button moved) closes
// it. When it closes the host asks for the keyboard back and the grid takes it (`.tableHeaderMenuReturnsFocus`), so
// ⌫ and the arrows act on the selected panel at once. Without a host up the hierarchy (a preview of a lone card) the
// button opens nothing.

import FlowEngine
import SwiftUI

/// One row of the panel menu, top to bottom.
enum PanelMenuItem: CaseIterable, Equatable, Sendable {
    case edit
    case duplicate
    case delete

    var title: String {
        switch self {
        case .edit: "Edit…"
        case .duplicate: "Duplicate"
        case .delete: "Delete…"
        }
    }

    /// The row's name for VoiceOver (no ellipsis).
    var spokenTitle: String {
        switch self {
        case .edit: "Edit"
        case .duplicate: "Duplicate"
        case .delete: "Delete"
        }
    }

    /// The key drawn at the row's trailing edge.
    var keyHint: String {
        switch self {
        case .edit: "E"
        case .duplicate: "D"
        case .delete: "⌫"
        }
    }

    /// The key as VoiceOver reads it, the row's hint ("Edit, E").
    var spokenKey: String {
        switch self {
        case .edit: "E"
        case .duplicate: "D"
        case .delete: "Delete key"
        }
    }

    var isDestructive: Bool {
        self == .delete
    }
}

/// A key the open panel menu understands.
enum PanelMenuKey: Equatable, Sendable {
    /// A typed letter, lowercased.
    case letter(Character)
    case up
    case down
    case enter
    case escape
    /// ⌫ or ⌦.
    case delete

    /// The menu's reading of a key press; `nil` for anything else, and for any key held with ⌘, ⌥ or ⌃.
    static func from(key: KeyEquivalent, characters: String, modifiers: EventModifiers) -> PanelMenuKey? {
        guard modifiers.isDisjoint(with: [.command, .option, .control]) else { return nil }
        switch key {
        case .upArrow: return .up
        case .downArrow: return .down
        case .return: return .enter
        case .escape: return .escape
        case .delete, .deleteForward: return .delete
        default:
            guard characters.count == 1, let letter = characters.lowercased().first, letter.isLetter else {
                return nil
            }
            return .letter(letter)
        }
    }
}

/// What a key press asks the menu to do.
enum PanelMenuOutcome: Equatable, Sendable {
    /// Not the menu's key: let it go on.
    case ignored
    /// Taken (the highlight moved, or ↩ with nothing highlighted).
    case handled
    /// Trigger this row and close.
    case trigger(PanelMenuItem)
    /// Close without acting (⎋).
    case close
}

/// The open menu's keyboard state: the highlighted row and what each key does (pure, tested).
struct PanelMenuState: Equatable, Sendable {
    var highlight: PanelMenuItem?

    static let items = PanelMenuItem.allCases

    mutating func handle(_ key: PanelMenuKey) -> PanelMenuOutcome {
        switch key {
        case .letter("e"): return .trigger(.edit)
        case .letter("d"): return .trigger(.duplicate)
        case .letter: return .ignored
        case .delete: return .trigger(.delete)
        case .escape: return .close
        case .enter: return highlight.map(PanelMenuOutcome.trigger) ?? .handled
        case .up:
            move(-1)
            return .handled
        case .down:
            move(1)
            return .handled
        }
    }

    /// ↓ from nothing highlights the first row, ↑ the last; then the highlight moves and stops at either end.
    private mutating func move(_ delta: Int) {
        let items = Self.items
        guard let highlight, let index = items.firstIndex(of: highlight) else {
            highlight = delta > 0 ? items.first : items.last
            return
        }
        self.highlight = items[min(max(0, index + delta), items.count - 1)]
    }
}

/// The menu itself: three rows and a divider on the app menu surface.
struct PanelMenuView: View {
    let panelTitle: String
    /// A row was chosen (a click or its key); the caller closes the menu and acts.
    let onSelect: (PanelMenuItem) -> Void
    let onClose: () -> Void
    @State private var state = PanelMenuState()
    @FocusState private var isFocused: Bool

    private typealias Size = DesignTokens.Metrics.HeaderMenu

    var body: some View {
        #if DEBUG
            let _ = PanelMenuProbe.drew( // swiftlint:disable:this redundant_discardable_let
                rows: PanelMenuState.items.map { ($0.title, $0.keyHint) },
                highlight: state.highlight,
                press: { press($0) }
            )
        #endif
        VStack(alignment: .leading, spacing: 0) {
            row(.edit)
            row(.duplicate)
            TableMenuSeparator()
            row(.delete)
        }
        .padding(Size.padding)
        .frame(width: DesignTokens.Metrics.dashboardPanelMenuWidth)
        .appMenuSurface()
        .focusable()
        .focusEffectDisabled()
        .focused($isFocused)
        .onAppear { isFocused = true }
        .onKeyPress(phases: .down) { keyPress in
            guard let key = PanelMenuKey.from(
                key: keyPress.key, characters: keyPress.characters, modifiers: keyPress.modifiers
            ) else { return .ignored }
            return press(key) ? .handled : .ignored
        }
        #if DEBUG
        .onDisappear { PanelMenuProbe.closed() }
        #endif
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Actions for \(panelTitle)")
        .accessibilityAddTraits(.isModal)
    }

    /// Applies one key; returns whether the menu took it.
    @discardableResult
    func press(_ key: PanelMenuKey) -> Bool {
        var next = state
        let outcome = next.handle(key)
        state = next
        switch outcome {
        case .ignored: return false
        case .handled: return true
        case let .trigger(item): onSelect(item)
        case .close: onClose()
        }
        return true
    }

    private func row(_ item: PanelMenuItem) -> some View {
        TableMenuRow(isHighlighted: state.highlight == item) {
            onSelect(item)
        } label: { _ in
            HStack(spacing: DesignTokens.Spacing.sp2) {
                Text(item.title)
                    .foregroundStyle(item.isDestructive ? DesignTokens.Colors.danger : DesignTokens.Colors.textPrimary)
                Spacer(minLength: 0)
                Text(item.keyHint)
                    .font(DesignTokens.Typography.subtitle)
                    .foregroundStyle(DesignTokens.Colors.textTertiary)
            }
        }
        .accessibilityLabel(item.spokenTitle)
        .accessibilityHint(item.spokenKey)
    }
}

/// The card header's "…" button and the menu it opens.
struct PanelMenuButton: View {
    let panelID: Panel.ID
    let panelTitle: String
    let onEdit: () -> Void
    let onDuplicate: () -> Void
    let onDelete: () -> Void

    @Environment(\.tableHeaderMenuCenter) private var center
    @Environment(\.colorScheme) private var colorScheme
    @State private var anchor = TableHeaderAnchorBox()

    /// The menu's id in its host (the host's `columnID`).
    static func menuID(_ id: Panel.ID) -> String {
        "panel-menu:\(id.uuidString)"
    }

    private var menuID: String {
        Self.menuID(panelID)
    }

    private var isOpen: Bool {
        center?.openColumn == menuID
    }

    var body: some View {
        Button(action: toggle) {
            Image(systemName: "ellipsis")
                .font(DesignTokens.Typography.ui(DesignTokens.Typography.fsSM))
                .foregroundStyle(isOpen ? DesignTokens.Colors.textPrimary : DesignTokens.Colors.textSecondary)
                .frame(width: DesignTokens.Spacing.sp6, height: DesignTokens.Spacing.sp6)
                .background(
                    isOpen ? DesignTokens.Colors.surfaceActive : Color.clear,
                    in: RoundedRectangle(cornerRadius: DesignTokens.Radius.pill)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .fixedSize()
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { [anchor, center, menuID] new in
            // The open menu was placed from the old frame: a scroll or a moved card closes it.
            let moved = anchor.frame != .zero && anchor.frame != new
            anchor.frame = new
            if moved, center?.openColumn == menuID {
                center?.dismiss()
            }
        }
        .onAppear {
            center?.register(menuID)
            #if DEBUG
                PanelMenuProbe.openers[menuID] = { open() }
            #endif
        }
        .onDisappear {
            center?.unregister(menuID)
            #if DEBUG
                PanelMenuProbe.openers[menuID] = nil
            #endif
        }
        .onChange(of: center?.pendingOpen) { _, requested in
            guard requested == menuID else { return }
            center?.clearRequest()
            open()
        }
        .help("Panel actions")
        .accessibilityLabel("Actions for \(panelTitle)")
    }

    private func toggle() {
        if isOpen {
            center?.dismiss()
        } else {
            open()
        }
    }

    /// Opens the menu in the host (`.appMenuHost()`); with none there is nowhere to draw it.
    private func open() {
        guard let center else { return }
        let frame = anchor.frame
        let menu = PanelMenuView(panelTitle: panelTitle, onSelect: { [center] item in
            center.dismiss()
            perform(item)
        }, onClose: { [center] in center.dismiss() })
        center.present(TableHeaderMenuCenter.Presentation(
            columnID: menuID, button: frame, column: frame, tableLeadingEdge: nil,
            content: AnyView(menu.environment(\.colorScheme, colorScheme))
        ))
    }

    private func perform(_ item: PanelMenuItem) {
        switch item {
        case .edit: onEdit()
        case .duplicate: onDuplicate()
        case .delete: onDelete()
        }
    }
}

#if DEBUG
    /// What the open panel menu last drew (rows and their key hints, the highlight) and a way to press its keys as the
    /// keyboard would, for the hosted tests (an offscreen host takes no key events). `press` is `nil` while no menu
    /// is open. `openers` opens a card's menu as a click on its "…" button would, keyed by `PanelMenuButton.menuID`.
    /// One global, so those tests are serialized. Debug builds only.
    @MainActor
    enum PanelMenuProbe {
        struct Row: Equatable {
            let title: String
            let hint: String
        }

        static var rows: [Row] = []
        static var highlight: PanelMenuItem?
        static var press: ((PanelMenuKey) -> Bool)?
        static var openers: [String: () -> Void] = [:]

        static func reset() {
            closed()
            openers = [:]
        }

        static func drew(
            rows: [(String, String)], highlight: PanelMenuItem?, press: @escaping (PanelMenuKey) -> Bool
        ) -> Bool {
            self.rows = rows.map { Row(title: $0.0, hint: $0.1) }
            self.highlight = highlight
            self.press = press
            return true
        }

        static func closed() {
            rows = []
            highlight = nil
            press = nil
        }
    }
#endif

#Preview("Panel menu") {
    ControlPreviewPair {
        PanelMenuView(panelTitle: "Humidity by room", onSelect: { _ in }, onClose: {})
            .padding(DesignTokens.Spacing.sp4)
    }
}
