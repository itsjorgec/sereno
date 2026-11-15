// CalendarPopover — the month calendar `DateTimeField` opens under itself (D-121; DESIGN §12): a header with the
// month and year, ‹ › and Today; the weekday row in the locale's order; six weeks of 28 pt day cells (other months'
// days `textTertiary`, today an `accent` ring, the selected day filled `accent`, days outside the range disabled); and
// a time row with hour and minute fields, AM/PM where the locale uses it, and the zone's abbreviation. A click on a
// day moves the selection to that day at the same time and closes nothing; ↩ applies and closes, as does a click
// outside (the field writes the selection back when the popover goes); ⎋ closes without change. In the grid, ← →
// move a day, ↑ ↓ a week, ⌥← ⌥→ a month, Home / End the first / last day of the month. In a time field ↑ ↓ step
// it (minutes by 1, ⇧ by 5) and typing a valid hour or minute sets it. All date arithmetic is `CalendarMonth`'s.

import SwiftUI
#if canImport(UIKit)
    import UIKit
#elseif canImport(AppKit)
    import AppKit
#endif

struct CalendarPopover: View {
    @Binding var selection: Date
    var range: ClosedRange<Date>?
    let onApply: () -> Void
    let onCancel: () -> Void
    var now = Date()
    var calendar = CalendarMonth.calendar()

    @State private var month: CalendarMonth?
    @FocusState private var gridFocused: Bool

    private typealias Size = DesignTokens.Metrics

    var body: some View {
        let month = month ?? CalendarMonth(containing: selection, calendar: calendar)
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp2) {
            header(month)
            grid(month)
            DesignTokens.Colors.border.frame(height: Size.hairline)
            timeRow
        }
        .padding(DesignTokens.Spacing.sp3)
        .frame(width: Size.calendarGridWidth + 2 * DesignTokens.Spacing.sp3)
        .background(DesignTokens.Colors.surfaceRaised, in: RoundedRectangle(cornerRadius: DesignTokens.Radius.panel))
        .overlay {
            RoundedRectangle(cornerRadius: DesignTokens.Radius.panel).strokeBorder(DesignTokens.Colors.border)
        }
        .tokenShadow(.popover)
        .escapeAction { onCancel() }
        .submitAction { onApply() }
        .onAppear { gridFocused = true }
    }

    // MARK: Header

    @ViewBuilder private func header(_ month: CalendarMonth) -> some View {
        #if DEBUG
            let _ = CalendarProbe.header( // swiftlint:disable:this redundant_discardable_let
                month.title,
                previous: { self.month = month.adding(months: -1) },
                next: { self.month = month.adding(months: 1) }
            )
        #endif
        HStack(spacing: DesignTokens.Spacing.sp1) {
            Text(month.title)
                .font(DesignTokens.Typography.ui(
                    DesignTokens.Typography.fsMD, weight: DesignTokens.Typography.weightMedium
                ))
                .foregroundStyle(DesignTokens.Colors.textPrimary)
                .lineLimit(1)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            IconButton(systemImage: "chevron.left", label: "Previous month", density: .dense) {
                self.month = month.adding(months: -1)
            }
            IconButton(systemImage: "chevron.right", label: "Next month", density: .dense) {
                self.month = month.adding(months: 1)
            }
            TextButton("Today") { pick(day: now) }
                .disabled(!month.allows(month.day(containing: now), in: range))
        }
    }

    // MARK: Grid

    private func grid(_ month: CalendarMonth) -> some View {
        VStack(spacing: DesignTokens.Spacing.sp1) {
            HStack(spacing: DesignTokens.Spacing.sp1) {
                ForEach(Array(zip(month.weekdaySymbols, month.weekdayNames)), id: \.1) { symbol, name in
                    Text(symbol)
                        .font(DesignTokens.Typography.subtitle)
                        .foregroundStyle(DesignTokens.Colors.textTertiary)
                        .frame(width: Size.calendarCell)
                        .accessibilityLabel(name)
                }
            }
            .accessibilityHidden(true)
            ForEach(Array(month.weeks.enumerated()), id: \.offset) { _, week in
                HStack(spacing: DesignTokens.Spacing.sp1) {
                    ForEach(week) { day in
                        #if DEBUG
                            let _ = CalendarProbe.day( // swiftlint:disable:this redundant_discardable_let
                                month.accessibilityLabel(for: day), isEnabled: month.allows(day, in: range)
                            ) { pick(day: day.start) }
                        #endif
                        CalendarDayCell(
                            number: day.number,
                            isInMonth: day.isInMonth,
                            isSelected: month.isSelected(day, selection: selection),
                            isToday: month.isToday(day, now: now),
                            isEnabled: month.allows(day, in: range),
                            label: month.accessibilityLabel(for: day)
                        ) { pick(day: day.start) }
                    }
                }
            }
        }
        .focusable()
        .focusEffectDisabled()
        .focused($gridFocused)
        .onKeyPress(phases: .down) { press in
            handle(key: press.key, modifiers: press.modifiers)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Calendar, \(month.title)")
    }

    /// The selection moved to `day` at its current time, clamped to the range.
    private func pick(day: Date) {
        select(CalendarMonth.combining(day: day, timeOf: selection, calendar: calendar))
    }

    /// Every change of the selection made here: clamped to the range, and the grid moves to its month when it was
    /// showing another (set here, not from an `onChange`, which may run after a later ‹ › and undo it).
    private func select(_ date: Date) {
        let clamped = CalendarMonth.clamp(date, to: range)
        if clamped != selection {
            selection = clamped
        }
        let shown = month ?? CalendarMonth(containing: clamped, calendar: calendar)
        if !shown.contains(clamped) {
            month = CalendarMonth(containing: clamped, calendar: calendar)
        }
    }

    private func handle(key: KeyEquivalent, modifiers: EventModifiers) -> KeyPress.Result {
        switch key {
        case .return:
            onApply()
            return .handled
        case .escape:
            onCancel()
            return .handled
        default:
            guard let step = Self.step(for: key, modifiers: modifiers) else { return .ignored }
            select(CalendarMonth.step(selection, by: step, calendar: calendar, range: range))
            return .handled
        }
    }

    /// The grid's keys (D-121): ← → a day, ↑ ↓ a week, ⌥← ⌥→ a month, Home / End the month's first / last day.
    nonisolated static func step(for key: KeyEquivalent, modifiers: EventModifiers) -> CalendarMonth.Step? {
        let byMonth = modifiers.contains(.option)
        return switch key {
        case .leftArrow where byMonth: .month(-1)
        case .leftArrow: .day(-1)
        case .rightArrow where byMonth: .month(1)
        case .rightArrow: .day(1)
        case .upArrow: .week(-1)
        case .downArrow: .week(1)
        case .home: .firstOfMonth
        case .end: .lastOfMonth
        default: nil
        }
    }

    // MARK: Time row

    private var twelveHour: Bool {
        CalendarTime.uses12Hour(calendar.locale ?? .current)
    }

    private var timeRow: some View {
        HStack(spacing: DesignTokens.Spacing.sp1) {
            CalendarTimeField(
                value: CalendarTime.hourText(selection, calendar: calendar, twelveHour: twelveHour),
                accessibilityName: "Hour",
                onStep: { delta, _ in setTime(CalendarTime.steppingHour(selection, by: delta, calendar: calendar)) },
                onText: { text in
                    guard let hour = CalendarTime.typedHour(
                        text, isPM: CalendarTime.isPM(selection, calendar: calendar), twelveHour: twelveHour
                    ) else { return }
                    setTime(CalendarTime.setting(
                        hour: hour, minute: CalendarTime.minute(of: selection, calendar: calendar), of: selection,
                        calendar: calendar
                    ))
                },
                onEscape: onCancel,
                onReturn: onApply
            )
            Text(":")
                .font(DesignTokens.Typography.mono(DesignTokens.Typography.fsMD))
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .accessibilityHidden(true)
            CalendarTimeField(
                value: CalendarTime.minuteText(selection, calendar: calendar),
                accessibilityName: "Minute",
                onStep: { delta, shifted in
                    let step = shifted ? CalendarTime.shiftedMinuteStep : CalendarTime.minuteStep
                    setTime(CalendarTime.steppingMinute(selection, by: delta * step, calendar: calendar))
                },
                onText: { text in
                    guard let minute = CalendarTime.typedMinute(text) else { return }
                    setTime(CalendarTime.setting(
                        hour: CalendarTime.hour(of: selection, calendar: calendar), minute: minute, of: selection,
                        calendar: calendar
                    ))
                },
                onEscape: onCancel,
                onReturn: onApply
            )
            if twelveHour {
                SegmentedControl(
                    selection: Binding(
                        get: { CalendarTime.isPM(selection, calendar: calendar) },
                        set: { setTime(CalendarTime.settingPM($0, of: selection, calendar: calendar)) }
                    ),
                    options: [false, true], accessibilityLabel: "AM or PM", density: .dense
                ) { $0 ? calendar.pmSymbol : calendar.amSymbol }
                    .fixedSize()
            }
            Spacer(minLength: 0)
            Text(CalendarTime.zoneAbbreviation(selection, calendar: calendar))
                .font(DesignTokens.Typography.subtitle)
                .foregroundStyle(DesignTokens.Colors.textTertiary)
                .lineLimit(1)
                .help(calendar.timeZone.identifier)
        }
    }

    private func setTime(_ date: Date) {
        select(date)
    }
}

// MARK: - Day cell

/// One day: `calendar.cell` square, `r.control`; selected = `accent` fill and `textOnAccent`, today = an `accent`
/// hairline ring, hover = `surfaceHover`; a day outside the range is `textTertiary`, with no hover and no click.
struct CalendarDayCell: View {
    let number: Int
    let isInMonth: Bool
    let isSelected: Bool
    let isToday: Bool
    let isEnabled: Bool
    let label: String
    let action: () -> Void
    @State private var hovering = false

    private var foreground: Color {
        if isSelected {
            return DesignTokens.Colors.textOnAccent
        }
        return isInMonth && isEnabled ? DesignTokens.Colors.textPrimary : DesignTokens.Colors.textTertiary
    }

    private var fill: Color {
        if isSelected {
            return DesignTokens.Colors.accent
        }
        return hovering && isEnabled ? DesignTokens.Colors.surfaceHover : .clear
    }

    var body: some View {
        Button(action: action) {
            Text("\(number)")
                .font(DesignTokens.Typography.ui(
                    DesignTokens.Typography.fsMD,
                    weight: isSelected ? DesignTokens.Typography.weightMedium : DesignTokens.Typography.weightRegular
                ))
                .monospacedDigit()
                .foregroundStyle(foreground)
                .frame(width: DesignTokens.Metrics.calendarCell, height: DesignTokens.Metrics.calendarCell)
                .background(fill, in: RoundedRectangle(cornerRadius: DesignTokens.Radius.control))
                .overlay {
                    if isToday, !isSelected {
                        RoundedRectangle(cornerRadius: DesignTokens.Radius.control)
                            .strokeBorder(DesignTokens.Colors.accent, lineWidth: DesignTokens.Metrics.hairline)
                    }
                }
                .contentShape(RoundedRectangle(cornerRadius: DesignTokens.Radius.control))
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .onHover { hovering = $0 }
        .accessibilityLabel(label)
        .accessibilityValue(isToday ? "Today" : "")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

// MARK: - Time field width

/// The width of a time field, from its font (D-121): two monospaced digits plus the dense padding on both sides,
/// rounded up, never under `calendarTimeFieldWidth`. A fixed width truncated the digits to "…" once the system
/// bezel's own insets were taken out of it.
enum CalendarTimeFieldMetrics {
    static let padding = DesignTokens.Spacing.sp2

    /// The width the two digits "00" take in the field's font (monospaced, so every pair measures the same).
    static func digitsWidth(fontSize: CGFloat = DesignTokens.Typography.fsMD) -> CGFloat {
        #if canImport(UIKit)
            let font = UIFont.monospacedSystemFont(ofSize: fontSize, weight: .regular)
            return ("00" as NSString).size(withAttributes: [.font: font]).width
        #elseif canImport(AppKit)
            let font = NSFont.monospacedSystemFont(ofSize: fontSize, weight: .regular)
            return ("00" as NSString).size(withAttributes: [.font: font]).width
        #else
            return fontSize * 1.2
        #endif
    }

    static func width(fontSize: CGFloat = DesignTokens.Typography.fsMD) -> CGFloat {
        max(DesignTokens.Metrics.calendarTimeFieldWidth, (digitsWidth(fontSize: fontSize) + 2 * padding).rounded(.up))
    }
}

// MARK: - Time field

#if canImport(UIKit)
    /// A two-digit monospaced field (the dense `RoundedTextField` look) that owns ↑ ↓ (⇧ too), ⎋ and ↩ while
    /// focused. The text follows `value` except while the user is typing in it; a step resyncs it at once.
    struct CalendarTimeField: UIViewRepresentable {
        let value: String
        let accessibilityName: String
        let onStep: (Int, Bool) -> Void
        let onText: (String) -> Void
        let onEscape: () -> Void
        let onReturn: () -> Void

        func makeUIView(context _: Context) -> CalendarTimeUITextField {
            let field = CalendarTimeUITextField()
            field.borderStyle = .none
            field.horizontalPadding = CalendarTimeFieldMetrics.padding
            field.layer.cornerRadius = DesignTokens.Radius.control
            field.layer.borderWidth = DesignTokens.Metrics.hairline
            field.font = UIFont.monospacedSystemFont(ofSize: DesignTokens.Typography.fsMD, weight: .regular)
            field.textAlignment = .center
            field.textColor = TemplatePalette.textPrimary
            field.keyboardType = .numberPad
            field.autocorrectionType = .no
            field.spellCheckingType = .no
            field.text = value
            return field
        }

        func updateUIView(_ field: CalendarTimeUITextField, context _: Context) {
            field.value = value
            if !field.isEditing || field.syncPending {
                field.syncPending = false
                if field.text != value {
                    field.text = value
                }
            }
            field.accessibilityLabel = accessibilityName
            field.onStep = onStep
            field.onText = onText
            field.onEscape = onEscape
            field.onReturn = onReturn
        }

        func sizeThatFits(_: ProposedViewSize, uiView: CalendarTimeUITextField, context _: Context) -> CGSize? {
            CGSize(
                width: CalendarTimeFieldMetrics.width(),
                height: max(DesignTokens.Metrics.ValueControls.controlHeight, uiView.intrinsicContentSize.height)
            )
        }
    }

    final class CalendarTimeUITextField: UITextField, UITextFieldDelegate {
        var value = ""
        var syncPending = false
        var onStep: (Int, Bool) -> Void = { _, _ in }
        var onText: (String) -> Void = { _ in }
        var onEscape: () -> Void = {}
        var onReturn: () -> Void = {}
        /// Space between the field's edge and its text, on both sides.
        var horizontalPadding: CGFloat = 0

        override init(frame: CGRect) {
            super.init(frame: frame)
            delegate = self
            addAction(UIAction { [weak self] _ in
                guard let self else { return }
                onText(text ?? "")
            }, for: .editingChanged)
        }

        @available(*, unavailable)
        required init?(coder _: NSCoder) {
            fatalError("CalendarTimeUITextField is built in code")
        }

        override func textRect(forBounds bounds: CGRect) -> CGRect {
            bounds.insetBy(dx: horizontalPadding, dy: 0)
        }

        override func editingRect(forBounds bounds: CGRect) -> CGRect {
            bounds.insetBy(dx: horizontalPadding, dy: 0)
        }

        /// The `surface` fill and `border` hairline, resolved for the current appearance.
        override func layoutSubviews() {
            super.layoutSubviews()
            backgroundColor = UIColor(DesignTokens.Colors.surface).resolvedColor(with: traitCollection)
            layer.borderColor = UIColor(DesignTokens.Colors.border).resolvedColor(with: traitCollection).cgColor
        }

        override var keyCommands: [UIKeyCommand]? {
            guard markedTextRange == nil else { return super.keyCommands }
            let own = [
                Self.command(UIKeyCommand.inputUpArrow, [], #selector(up)),
                Self.command(UIKeyCommand.inputDownArrow, [], #selector(down)),
                Self.command(UIKeyCommand.inputUpArrow, .shift, #selector(shiftUp)),
                Self.command(UIKeyCommand.inputDownArrow, .shift, #selector(shiftDown)),
                Self.command(UIKeyCommand.inputEscape, [], #selector(escape)),
            ]
            return (super.keyCommands ?? []) + own
        }

        private static func command(
            _ input: String, _ flags: UIKeyModifierFlags, _ action: Selector
        ) -> UIKeyCommand {
            let command = UIKeyCommand(input: input, modifierFlags: flags, action: action)
            command.wantsPriorityOverSystemBehavior = true
            return command
        }

        @objc private func up() {
            step(1, shifted: false)
        }

        @objc private func down() {
            step(-1, shifted: false)
        }

        @objc private func shiftUp() {
            step(1, shifted: true)
        }

        @objc private func shiftDown() {
            step(-1, shifted: true)
        }

        @objc private func escape() {
            onEscape()
        }

        private func step(_ delta: Int, shifted: Bool) {
            syncPending = true
            onStep(delta, shifted)
        }

        func textFieldDidEndEditing(_: UITextField) {
            text = value
        }

        func textFieldShouldReturn(_: UITextField) -> Bool {
            onReturn()
            return false
        }

        /// Digits only, at most two.
        func textField(
            _ field: UITextField, shouldChangeCharactersIn range: NSRange, replacementString string: String
        ) -> Bool {
            let current = (field.text ?? "") as NSString
            let next = current.replacingCharacters(in: range, with: string)
            return next.count <= 2 && next.allSatisfy(\.isASCIIDigitCharacter)
        }
    }

    private extension Character {
        var isASCIIDigitCharacter: Bool {
            isASCII && isNumber
        }
    }
#else
    struct CalendarTimeField: View {
        let value: String
        let accessibilityName: String
        let onStep: (Int, Bool) -> Void
        let onText: (String) -> Void
        let onEscape: () -> Void
        let onReturn: () -> Void
        @State private var text = ""
        @FocusState private var focused: Bool

        var body: some View {
            TextField(accessibilityName, text: $text)
                .textFieldStyle(.roundedBorder)
                .font(DesignTokens.Typography.mono(DesignTokens.Typography.fsMD))
                .multilineTextAlignment(.center)
                .frame(width: CalendarTimeFieldMetrics.width())
                .accessibilityLabel(accessibilityName)
                .focused($focused)
                .onAppear { text = value }
                .onChange(of: value) { _, new in
                    if !focused {
                        text = new
                    }
                }
                .onChange(of: text) { _, new in
                    if focused {
                        onText(new)
                    }
                }
                .onChange(of: focused) { _, isFocused in
                    if !isFocused {
                        text = value
                    }
                }
                .onSubmit(onReturn)
                .onKeyPress(phases: .down) { press in
                    switch press.key {
                    case .upArrow, .downArrow:
                        onStep(press.key == .upArrow ? 1 : -1, press.modifiers.contains(.shift))
                        Task { @MainActor in text = value }
                        return .handled
                    case .escape:
                        onEscape()
                        return .handled
                    default:
                        return .ignored
                    }
                }
        }
    }
#endif

#if DEBUG
    /// What the date-time picker last drew (its header title, each day cell's label, enablement and press action) and
    /// what the Custom time range sheet's Apply gate showed, for `CalendarHostedTests`, which press through it
    /// as a click would (an offscreen host exposes no accessibility tree to press). One global, so those tests are
    /// serialized. Debug builds only.
    @MainActor
    enum CalendarProbe {
        struct DayCell {
            let isEnabled: Bool
            let press: () -> Void
        }

        static var title: String?
        static var previousMonth: (() -> Void)?
        static var nextMonth: (() -> Void)?
        static var days: [String: DayCell] = [:]
        /// `CustomRangeSheet`: Apply enabled, and whether "From must be before To" shows.
        static var sheetCanApply: Bool?
        static var sheetShowsOrderProblem = false

        static func reset() {
            title = nil
            previousMonth = nil
            nextMonth = nil
            days = [:]
            sheetCanApply = nil
            sheetShowsOrderProblem = false
        }

        static func header(_ title: String, previous: @escaping () -> Void, next: @escaping () -> Void) -> Bool {
            if self.title != title {
                days = [:]
            }
            self.title = title
            previousMonth = previous
            nextMonth = next
            return true
        }

        static func day(_ label: String, isEnabled: Bool, press: @escaping () -> Void) -> Bool {
            days[label] = DayCell(isEnabled: isEnabled, press: press)
            return true
        }

        static func sheet(canApply: Bool) -> Bool {
            sheetCanApply = canApply
            sheetShowsOrderProblem = !canApply
            return true
        }
    }
#endif

#Preview("Calendar popover") {
    @Previewable @State var date = Date()
    ControlPreviewPair {
        CalendarPopover(selection: $date, onApply: {}, onCancel: {})
    }
}
