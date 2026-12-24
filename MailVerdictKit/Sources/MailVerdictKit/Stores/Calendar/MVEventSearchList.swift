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
/// A person's next birthday is a hit too, among the upcoming ones; its key opens the person
/// (`MVCalendarStore.destination(for:)`).
public struct MVEventSearchRow: Equatable, Sendable, Identifiable {
    public struct Detail: Equatable, Sendable {
        public let symbol: String
        public let text: MVMarkedText
    }

    public let key: MVEventKey
    /// "Today", "Tomorrow", "Thu 17 Jun".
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
    /// "In Work, a hidden calendar".
    public let hiddenLine: String?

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

    /// - Parameters:
    ///   - birthdays: The people's next birthdays matching the query (`MVEventSearchStore.birthdays`),
    ///     placed among the upcoming hits by their day, before a timed hit of the same day.
    ///   - birthdaysHidden: Birthdays is hidden on this phone: its hits say so, as a hidden
    ///     calendar's do.
    public static func sections(
        _ hits: [EventSearchHit], query: String, calendars: [MVCalendar], now: Date, clock: MVCalendarClock,
        birthdays: [MVBirthdayEntry] = [], birthdaysHidden: Bool = false
    ) -> MVEventSearchSections {
        let byId = Dictionary(calendars.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let today = MVWallClock(now, in: clock.timeZone).day
        var sections = MVEventSearchSections()
        var upcoming: [(day: MVCalendarDay, allDay: Bool, row: MVEventSearchRow)] = []
        for hit in hits {
            let calendar = byId[hit.calendarId]
            let row = row(
                hit, query: query, color: calendar.map(CalendarColor.resolve), calendarName: calendar?.displayName,
                now: now, clock: clock)
            if hit.upcoming {
                upcoming.append((day(of: hit, clock: clock), hit.allDay, row))
            } else {
                sections.past.append(row)
            }
        }
        for entry in birthdays {
            upcoming.append(
                (entry.day, true, row(entry, query: query, hidden: birthdaysHidden, today: today, clock: clock)))
        }
        // The server's order (nearest first) holds among events; a stable sort by day places the
        // birthdays and keeps it.
        sections.upcoming = upcoming.enumerated().sorted { a, b in
            if a.element.day != b.element.day { return a.element.day < b.element.day }
            if a.element.allDay != b.element.allDay { return a.element.allDay }
            return a.offset < b.offset
        }.map(\.element.row)
        return sections
    }

    private static func day(of hit: EventSearchHit, clock: MVCalendarClock) -> MVCalendarDay {
        hit.allDay
            ? CalendarTimeRules.allDayDays(dtstart: hit.dtstart, dtend: hit.dtend).first
            : MVWallClock(hit.dtstart, in: clock.timeZone).day
    }

    /// "Today", "Tomorrow", "Yesterday", else "Thu 17 Jun": the weekday is half of "when was it".
    static func dayText(_ day: MVCalendarDay, today: MVCalendarDay, clock: MVCalendarClock) -> String {
        if day == today { return "Today" }
        if day == today.adding(days: 1) { return "Tomorrow" }
        if day == today.adding(days: -1) { return "Yesterday" }
        return "\(clock.shortWeekday(day)) \(day.day) \(MVCalendarClock.monthNames[day.month - 1].prefix(3))"
    }

    static func hiddenLine(_ name: String?) -> String {
        name.map { "In \($0), a hidden calendar" } ?? "In a hidden calendar"
    }

    static func row(
        _ entry: MVBirthdayEntry, query: String, hidden: Bool, today: MVCalendarDay, clock: MVCalendarClock
    ) -> MVEventSearchRow {
        let otherYear = entry.day.year != today.year
        let details =
            entry.age.map { [MVEventSearchRow.Detail(symbol: "birthday.cake.fill", text: .marking("", in: $0))] } ?? []
        return MVEventSearchRow(
            key: entry.key, dayText: dayText(entry.day, today: today, clock: clock),
            secondText: otherYear ? String(entry.day.year) : "all-day", colorHex: MVBirthdayCalendar.colorHex,
            title: .marking(query, in: entry.title), details: details, pill: nil, isRunning: false, isPast: false,
            isStruck: false, inHiddenCalendar: hidden, hiddenLine: hidden ? hiddenLine(MVBirthdayCalendar.name) : nil)
    }

    /// "Upcoming · 2"; the number only once every hit is read (`MVEventSearchStore.isComplete`), so
    /// it never counts a part of the list as the whole.
    public static func header(_ title: String, count: Int, complete: Bool) -> String {
        complete ? "\(title) · \(count)" : title
    }

    static func row(
        _ hit: EventSearchHit, query: String, color: String?, calendarName: String? = nil, now: Date,
        clock: MVCalendarClock
    ) -> MVEventSearchRow {
        let today = MVWallClock(now, in: clock.timeZone).day
        let day = day(of: hit, clock: clock)
        let otherYear = day.year != today.year
        let dayText = dayText(day, today: today, clock: clock)
        let time = hit.allDay ? "all-day" : clock.time(hit.dtstart)
        var details: [MVEventSearchRow.Detail] = []
        // The short form: a hit answers "when was it", and the page has the whole rule.
        if hit.isRecurring, let rule = RecurrenceSentence.short(rrule: hit.rrule) {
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
            isStruck: hit.status == .cancelled || hit.partstat == .declined, inHiddenCalendar: hit.calendarHidden,
            hiddenLine: hit.calendarHidden ? hiddenLine(calendarName) : nil)
    }
}
