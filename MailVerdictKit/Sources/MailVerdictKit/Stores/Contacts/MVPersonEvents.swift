import Foundation

/// The two server calls the "Events with Lena" section makes. `MVApiClient` is the real one (its
/// `calendars()` is the calendar's); a test double runs the section's rules on Linux.
public protocol MVPersonEventsBackend: Sendable {
    /// Events where any of `addresses` is a guest or the organizer, upcoming first.
    func events(with addresses: [String], limit: Int, timeZone: TimeZone) async throws -> EventSearchResponse
    func calendars() async throws -> [MVCalendar]
}

extension MVApiClient: MVPersonEventsBackend {
    public func events(with addresses: [String], limit: Int, timeZone: TimeZone) async throws -> EventSearchResponse {
        try await searchEvents(attendees: addresses, limit: limit, timeZone: timeZone)
    }
}

/// One line of the "Events with Lena" section: its calendar's colour, the title, and when and
/// where it is.
public struct MVPersonEventRow: Equatable, Sendable, Identifiable {
    public let key: MVEventKey
    public let title: String
    /// "Tomorrow, 12:30 · Pizzeria Roma".
    public let detail: String
    public let colorHex: String
    public var id: MVEventKey { key }

    public init(key: MVEventKey, title: String, detail: String, colorHex: String) {
        self.key = key
        self.title = title
        self.detail = detail
        self.colorHex = colorHex
    }
}

/// Which of a person's events the section lists, and how each reads.
public enum MVPersonEvents {
    public static let shownCount = 3
    /// Enough hits that three remain once cancelled, declined and hidden ones are left out.
    static let searchLimit = 25

    /// The next events: not over, not cancelled, not declined, in a calendar on show, in the
    /// server's order (nearest first), at most `shownCount`.
    public static func rows(
        _ hits: [EventSearchHit], calendars: [MVCalendar], now: Date, clock: MVCalendarClock
    ) -> [MVPersonEventRow] {
        let colors = Dictionary(calendars.map { ($0.id, CalendarColor.resolve($0)) }, uniquingKeysWith: { a, _ in a })
        return
            hits
            .filter { $0.upcoming && $0.status != .cancelled && $0.partstat != .declined && !$0.calendarHidden }
            .prefix(shownCount)
            .map { hit in
                let place = hit.location?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let when = Self.when(hit, now: now, clock: clock)
                let title = hit.summary.trimmingCharacters(in: .whitespacesAndNewlines)
                return MVPersonEventRow(
                    key: hit.key, title: title.isEmpty ? "(no title)" : title,
                    detail: place.isEmpty ? when : "\(when) · \(place)",
                    colorHex: colors[hit.calendarId] ?? CalendarColor.palette[0])
            }
    }

    /// "Now, until 15:30" for an event under way; "Today, 12:30", "Tomorrow, 12:30", "Sat 26 Dec,
    /// 10:00" (the year added when it is not this one); an all-day event its day alone, read as the
    /// UTC day it is stored as.
    static func when(_ hit: EventSearchHit, now: Date, clock: MVCalendarClock) -> String {
        let today = MVWallClock(now, in: clock.timeZone).day
        if hit.allDay {
            let utc = TimeZone(identifier: "UTC") ?? clock.timeZone
            let day = MVWallClock(hit.dtstart, in: utc).day
            let lastDay = MVWallClock(hit.dtend.addingTimeInterval(-1), in: utc).day
            guard day <= today else { return "\(dayWord(day, today: today)), all day" }
            return lastDay > today ? "Until \(dayWord(lastDay, today: today))" : "Today, all day"
        }
        if hit.dtstart <= now, now < hit.dtend {
            let end = MVWallClock(hit.dtend, in: clock.timeZone)
            let endText =
                end.day == today ? clock.time(hit.dtend) : "\(dayWord(end.day, today: today)), \(clock.time(hit.dtend))"
            return "Now, until \(endText)"
        }
        let start = MVWallClock(hit.dtstart, in: clock.timeZone)
        return "\(dayWord(start.day, today: today)), \(clock.time(hit.dtstart))"
    }

    private static func dayWord(_ day: MVCalendarDay, today: MVCalendarDay) -> String {
        if day == today { return "Today" }
        if day == today.adding(days: 1) { return "Tomorrow" }
        let month = String(MVCalendarClock.monthNames[day.month - 1].prefix(3))
        let base = "\(day.weekday.name.prefix(3)) \(day.day) \(month)"
        return day.year == today.year ? base : "\(base) \(day.year)"
    }
}
