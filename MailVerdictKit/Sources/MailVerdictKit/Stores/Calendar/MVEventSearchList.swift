import Foundation

/// Text with the searched words marked: pieces in order, each marked or not.
public struct MVMarkedText: Equatable, Sendable {
    public struct Piece: Equatable, Sendable {
        public let text: String
        public let marked: Bool
    }

    public let pieces: [Piece]

    public var plain: String { pieces.map(\.text).joined() }

    /// `text` with every occurrence of `query` marked, ignoring case and accents.
    public static func marking(_ query: String, in text: String) -> MVMarkedText {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return MVMarkedText(pieces: [Piece(text: text, marked: false)]) }
        var pieces: [Piece] = []
        var rest = text[...]
        while let range = rest.range(of: needle, options: [.caseInsensitive, .diacriticInsensitive]) {
            if range.lowerBound > rest.startIndex {
                pieces.append(Piece(text: String(rest[rest.startIndex..<range.lowerBound]), marked: false))
            }
            pieces.append(Piece(text: String(rest[range]), marked: true))
            rest = rest[range.upperBound...]
        }
        if !rest.isEmpty { pieces.append(Piece(text: String(rest), marked: false)) }
        return MVMarkedText(pieces: pieces)
    }
}

/// One hit as the result list draws it: the date column, the calendar's bar, the title with the
/// searched words marked, and one detail line saying where it matched when that is not the title.
public struct MVEventSearchRow: Equatable, Sendable, Identifiable {
    public struct Detail: Equatable, Sendable {
        public let symbol: String
        public let text: MVMarkedText
    }

    public let key: MVEventKey
    /// "Today", "Tomorrow", "16 Jun".
    public let dayText: String
    /// The time, "all-day", or the year when it is not this one.
    public let secondText: String
    public let colorHex: String
    public let title: MVMarkedText
    public let details: [Detail]
    /// "in 58 min", "Now · 28 min left": only for an event today.
    public let pill: String?
    public let isRunning: Bool
    /// Over: drawn dimmed.
    public let isPast: Bool
    /// Cancelled, or declined by the person: struck through.
    public let isStruck: Bool
    /// In a calendar hidden from the List: the row says so.
    public let inHiddenCalendar: Bool

    public var id: MVEventKey { key }
}

public struct MVEventSearchSections: Equatable, Sendable {
    public var upcoming: [MVEventSearchRow] = []
    public var past: [MVEventSearchRow] = []
}

public enum MVEventSearchList {
    /// Every text the date column of these rows shows, day line and second line apart: the column
    /// is as wide as the widest of them at the text size in use, the same for every row, so the
    /// calendars' bars stand in one line.
    public static func columnTexts(_ sections: MVEventSearchSections) -> (days: [String], seconds: [String]) {
        let rows = sections.upcoming + sections.past
        return (Array(Set(rows.map(\.dayText))).sorted(), Array(Set(rows.map(\.secondText))).sorted())
    }

    public static func sections(
        _ hits: [EventSearchHit], query: String, calendars: [MVCalendar], now: Date, clock: MVCalendarClock
    ) -> MVEventSearchSections {
        let colors = Dictionary(calendars.map { ($0.id, CalendarColor.resolve($0)) }, uniquingKeysWith: { a, _ in a })
        var sections = MVEventSearchSections()
        for hit in hits {
            let row = row(hit, query: query, color: colors[hit.calendarId], now: now, clock: clock)
            if hit.upcoming { sections.upcoming.append(row) } else { sections.past.append(row) }
        }
        return sections
    }

    /// "Upcoming · 2"; the number only once every hit is read (`MVEventSearchStore.isComplete`), so
    /// it never counts a part of the list as the whole.
    public static func header(_ title: String, count: Int, complete: Bool) -> String {
        complete ? "\(title) · \(count)" : title
    }

    static func row(_ hit: EventSearchHit, query: String, color: String?, now: Date, clock: MVCalendarClock)
        -> MVEventSearchRow
    {
        let today = MVWallClock(now, in: clock.timeZone).day
        let day: MVCalendarDay =
            hit.allDay
            ? CalendarTimeRules.allDayDays(dtstart: hit.dtstart, dtend: hit.dtend).first
            : MVWallClock(hit.dtstart, in: clock.timeZone).day
        let otherYear = day.year != today.year
        let dayText: String = {
            if day == today { return "Today" }
            if day == today.adding(days: 1) { return "Tomorrow" }
            if day == today.adding(days: -1) { return "Yesterday" }
            return "\(day.day) \(MVCalendarClock.monthNames[day.month - 1].prefix(3))"
        }()
        let time = hit.allDay ? "all-day" : clock.time(hit.dtstart)
        var details: [MVEventSearchRow.Detail] = []
        if hit.isRecurring,
            let rule = RecurrenceSentence.describe(rrule: hit.rrule, start: hit.dtstart, timeZone: clock.timeZone)
        {
            details.append(MVEventSearchRow.Detail(symbol: "repeat", text: MVMarkedText.marking("", in: rule)))
        }
        switch hit.match.field {
        case "notes":
            details.append(MVEventSearchRow.Detail(symbol: "text.alignleft", text: .marking(query, in: hit.match.text)))
        case "guest":
            details.append(
                MVEventSearchRow.Detail(symbol: "person", text: .marking(query, in: "guest: \(hit.match.text)")))
        case "organizer":
            details.append(
                MVEventSearchRow.Detail(symbol: "person", text: .marking(query, in: "organizer: \(hit.match.text)")))
        default:
            if let place = hit.location?.trimmingCharacters(in: .whitespacesAndNewlines), !place.isEmpty {
                let line = place.split(whereSeparator: \.isNewline).first.map(String.init) ?? place
                details.append(MVEventSearchRow.Detail(symbol: "mappin", text: .marking(query, in: line)))
            }
        }
        // Away from this year the second line of the date column carries the year; the time then
        // ends the first detail line ("Praxis Dr. Weber · 9:30 AM"), or is the line, under the
        // calendar symbol: a clock would read as a reminder.
        if otherYear, !hit.allDay {
            if let first = details.first {
                details[0] = MVEventSearchRow.Detail(
                    symbol: first.symbol,
                    text: MVMarkedText(pieces: first.text.pieces + [.init(text: " · \(time)", marked: false)]))
            } else {
                details.append(MVEventSearchRow.Detail(symbol: "calendar", text: .marking("", in: time)))
            }
        }
        var pill: String?
        var running = false
        if day == today, !hit.allDay,
            let found = MVEventPage.pill(
                start: hit.dtstart, end: hit.dtend, allDay: false, now: now, clock: clock)
        {
            switch found.tone {
            case .now:
                pill = found.text
                running = true
            case .soon: pill = found.text
            default: break
            }
        }
        return MVEventSearchRow(
            key: hit.key, dayText: dayText, secondText: otherYear ? String(day.year) : time,
            colorHex: color ?? CalendarColor.palette[0],
            title: .marking(query, in: MVCalendarListBuilder.title(hit.summary)),
            details: details, pill: pill, isRunning: running, isPast: !hit.upcoming,
            isStruck: hit.status == .cancelled || hit.partstat == .declined, inHiddenCalendar: hit.calendarHidden)
    }
}
