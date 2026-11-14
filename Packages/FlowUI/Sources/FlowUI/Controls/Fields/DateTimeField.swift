// DateTimeField — the app's own date-and-time field (D-121; DESIGN §12): the look of `RoundedTextField` showing the
// value in the Mac's medium date and short time ("Nov 6, 2026, 11:27 PM") with a calendar `IconButton` at its
// trailing edge that opens `CalendarPopover` under the field. Typing is allowed: text the Mac's date formats read
// (medium, short or long date, with or without a time; a date alone keeps the time) becomes the value as it is
// typed, and on ↩ or leaving the field the text is rewritten in the field's format; text that does not read puts the
// last good value back and draws the field's border in `danger` for one beat (`Motion.fieldErrorBeat`). A value
// outside `range` is clamped into it. Used by `CustomRangeSheet` for From and To.

import SwiftUI

/// The field's text: how a date is shown and how typed text is read. Pure; the locale and zone are injected.
enum DateTimeFieldText {
    /// "Nov 6, 2026, 11:27 PM": the medium date and the short time, joined with a comma.
    static func format(_ date: Date, locale: Locale = .current, timeZone: TimeZone = .current) -> String {
        let day = formatter(date: .medium, time: .none, locale: locale, timeZone: timeZone).string(from: date)
        let time = formatter(date: .none, time: .short, locale: locale, timeZone: timeZone).string(from: date)
        return "\(day), \(time)"
    }

    /// The date `text` names, or nil when it does not read as one. A date without a time takes `previous`'s time
    /// of day. The result is clamped into `range`.
    static func parse(
        _ text: String, previous: Date, range: ClosedRange<Date>? = nil,
        locale: Locale = .current, timeZone: TimeZone = .current
    ) -> Date? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let calendar = CalendarMonth.calendar(locale: locale, timeZone: timeZone)
        let found = dateAndTime(trimmed, locale: locale, timeZone: timeZone)
            ?? split(trimmed, locale: locale, timeZone: timeZone, calendar: calendar)
            ?? dateOnly(trimmed, locale: locale, timeZone: timeZone).map {
                CalendarMonth.combining(day: $0, timeOf: previous, calendar: calendar)
            }
        return found.map { CalendarMonth.clamp($0, to: range) }
    }

    private static let dateStyles: [DateFormatter.Style] = [.medium, .short, .long]

    /// The Mac's own date-and-time formats ("Nov 6, 2026 at 11:27 PM", "11/6/26, 11:27 PM").
    private static func dateAndTime(_ text: String, locale: Locale, timeZone: TimeZone) -> Date? {
        for style in dateStyles {
            if let date = formatter(date: style, time: .short, locale: locale, timeZone: timeZone).date(from: text) {
                return date
            }
        }
        return nil
    }

    private static func dateOnly(_ text: String, locale: Locale, timeZone: TimeZone) -> Date? {
        for style in dateStyles {
            if let date = formatter(date: style, time: .none, locale: locale, timeZone: timeZone).date(from: text) {
                return date
            }
        }
        return nil
    }

    /// The field's own format (`format`): a date, a comma, a time.
    private static func split(_ text: String, locale: Locale, timeZone: TimeZone, calendar: Calendar) -> Date? {
        guard let comma = text.range(of: ",", options: .backwards) else { return nil }
        let dayText = text[..<comma.lowerBound].trimmingCharacters(in: .whitespaces)
        let timeText = text[comma.upperBound...].trimmingCharacters(in: .whitespaces)
        guard let day = dateOnly(dayText, locale: locale, timeZone: timeZone),
              let time = formatter(date: .none, time: .short, locale: locale, timeZone: timeZone)
              .date(from: timeText)
        else { return nil }
        return CalendarMonth.combining(day: day, timeOf: time, calendar: calendar)
    }

    private static func formatter(
        date: DateFormatter.Style, time: DateFormatter.Style, locale: Locale, timeZone: TimeZone
    ) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.timeZone = timeZone
        formatter.calendar = CalendarMonth.calendar(locale: locale, timeZone: timeZone)
        formatter.dateStyle = date
        formatter.timeStyle = time
        formatter.isLenient = false
        return formatter
    }
}

struct DateTimeField: View {
    @Binding var date: Date
    var range: ClosedRange<Date>?
    /// The VoiceOver name ("From").
    var accessibilityName: String

    @State private var text = ""
    @State private var focused = false
    @State private var showsCalendar = false
    /// What the popover edits; written back when it closes, unless it was cancelled.
    @State private var draft = Date()
    @State private var cancelled = false
    @State private var showsError = false
    @Environment(\.escapeAction) private var escapeAction

    init(date: Binding<Date>, range: ClosedRange<Date>? = nil, accessibilityName: String) {
        _date = date
        self.range = range
        self.accessibilityName = accessibilityName
    }

    var body: some View {
        EscapeAwareTextField(
            placeholder: DateTimeFieldText.format(date),
            text: $text,
            bordered: true,
            accessibilityName: accessibilityName,
            focused: $focused,
            onEscape: { escapeAction?() },
            // ↩ commits the text; it does not also confirm the sheet, so a typo is seen before Apply.
            onSubmit: commit
        )
        .overlay(alignment: .trailing) {
            // Inside the bezel; the value's text never reaches this far in a sheet-wide field.
            IconButton(systemImage: "calendar", label: "Show calendar", density: .dense) { showsCalendar.toggle() }
                .padding(.trailing, DesignTokens.Metrics.hairline)
        }
        .overlay {
            RoundedRectangle(cornerRadius: DesignTokens.Radius.control)
                .strokeBorder(
                    showsError ? DesignTokens.Colors.danger : .clear,
                    lineWidth: DesignTokens.Metrics.hairline
                )
                .allowsHitTesting(false)
        }
        .tokenAnimation(DesignTokens.Motion.fast, value: showsError)
        .popover(isPresented: $showsCalendar, arrowEdge: .bottom) {
            CalendarPopover(
                selection: $draft, range: range,
                onApply: { showsCalendar = false },
                onCancel: {
                    cancelled = true
                    showsCalendar = false
                }
            )
        }
        .onAppear { text = DateTimeFieldText.format(date) }
        .onChange(of: date) { _, new in
            if !focused {
                text = DateTimeFieldText.format(new)
            }
        }
        .onChange(of: text) { _, new in
            // Live while typing, so Apply's gate follows the text; the text itself is rewritten only on commit.
            guard focused, let parsed = DateTimeFieldText.parse(new, previous: date, range: range) else { return }
            if parsed != date {
                date = parsed
            }
        }
        .onChange(of: focused) { _, isFocused in
            if !isFocused {
                commit()
            }
        }
        .onChange(of: showsCalendar) { _, shown in
            if shown {
                draft = date
                cancelled = false
            } else if !cancelled {
                date = CalendarMonth.clamp(draft, to: range)
            }
        }
    }

    private func commit() {
        if let parsed = DateTimeFieldText.parse(text, previous: date, range: range) {
            date = parsed
            text = DateTimeFieldText.format(parsed)
            return
        }
        text = DateTimeFieldText.format(date)
        showsError = true
        Task { @MainActor in
            try? await Task.sleep(for: DesignTokens.Motion.fieldErrorBeat)
            showsError = false
        }
    }
}

#Preview("Date and time field") {
    @Previewable @State var date = Date()
    ControlPreviewPair {
        LabeledRow("From") { DateTimeField(date: $date, accessibilityName: "From") }
            .frame(width: DesignTokens.Metrics.dashboardCustomRangeWidth)
    }
}
