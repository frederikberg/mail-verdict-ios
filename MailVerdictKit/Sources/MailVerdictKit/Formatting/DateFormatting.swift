import Foundation

/// Day-first, 24-hour, English month/weekday names regardless of the device's own locale — the
/// one date/time convention every timestamp in the app uses, porting `ui/src/lib/format.ts`'s
/// identical rule (an English-locale `date-fns` call ignores the browser's locale too).
public enum MVDateFormat {

    // `DateFormatter` is not `Sendable`, but every instance here is built once, configured, and
    // only ever read from afterward.
    nonisolated(unsafe) private static let timeFormatter = makeFormatter("HH:mm")
    nonisolated(unsafe) private static let weekdayFormatter = makeFormatter("EEE")
    nonisolated(unsafe) private static let dayMonthFormatter = makeFormatter("d MMM")
    nonisolated(unsafe) private static let dayMonthYearFormatter = makeFormatter("d MMM yyyy")
    nonisolated(unsafe) private static let weekdayDayMonthFormatter = makeFormatter("EEE d MMM")
    nonisolated(unsafe) private static let weekdayDayMonthYearFormatter = makeFormatter("EEE d MMM yyyy")
    nonisolated(unsafe) private static let fullFormatter = makeFormatter("EEE, d MMM yyyy, HH:mm")

    private static func makeFormatter(_ format: String) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = format
        return formatter
    }

    /// A list row's timestamp: the time for anything received today, the weekday name for the
    /// six days before that, and a day-first date beyond it — with the year appended only once
    /// it is not the current one. Never a relative duration ("2h", "3d"): those drift as the
    /// clock moves on without the row re-rendering. A date after today (spam routinely dates
    /// itself ahead to sit at the top of a list) is always the plain date, never a bare weekday
    /// that would pass for one in the past week.
    ///
    /// `time` names today's time in another convention: the calendar and contacts screens follow
    /// the phone's 12- or 24-hour clock, as their own times do.
    public static func relativeDate(
        _ date: Date?, now: Date = Date(), calendar: Calendar = .current, time: ((Date) -> String)? = nil
    ) -> String {
        guard let date else { return "" }
        // `Calendar.isDateInToday`/`isDateInYesterday` compare against the real wall-clock date,
        // never an injected `now` — exactly the one thing a test needs to control, so "today" and
        // "yesterday" are derived from `now` by hand instead.
        let daysAgo =
            calendar.dateComponents(
                [.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)
            ).day ?? 0
        if daysAgo == 0 { return time?(date) ?? timeFormatter.string(from: date) }
        if daysAgo == 1 { return "Yesterday" }
        if daysAgo > 0, daysAgo < 7 {
            return weekdayFormatter.string(from: date)
        }

        let sameYear = calendar.component(.year, from: date) == calendar.component(.year, from: now)
        return (sameYear ? dayMonthFormatter : dayMonthYearFormatter).string(from: date)
    }

    /// When something started that still goes on: the time today, the weekday with the time in the week
    /// before, the date beyond it.
    public static func since(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        let days =
            calendar.dateComponents(
                [.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)
            ).day ?? 0
        if days <= 0 { return timeFormatter.string(from: date) }
        if days < 7 { return "\(weekdayFormatter.string(from: date)) \(timeFormatter.string(from: date))" }
        return day(date, now: now, calendar: calendar)
    }

    /// A time of day on its own.
    public static func time(_ date: Date) -> String { timeFormatter.string(from: date) }

    /// "3 Jan", with the year once it is not the current one.
    public static func day(_ date: Date, now: Date = Date()) -> String { day(date, now: now, calendar: .current) }

    /// `relativeDate` plus a trailing "ago" a sentence like "Synced … ago" needs — only for
    /// something within the last hour, the one case `relativeDate` reads as a bare clock time
    /// that would otherwise make no sense mid-sentence ("Synced 14:32").
    public static func relativeAgo(_ date: Date?, now: Date = Date(), calendar: Calendar = .current) -> String {
        guard let date else { return "" }
        let minutesAgo = calendar.dateComponents([.minute], from: date, to: now).minute ?? 0
        if minutesAgo < 1 { return "just now" }
        if minutesAgo < 60 { return "\(minutesAgo)m ago" }
        return relativeDate(date, now: now, calendar: calendar)
    }

    /// The full date/time shown in the reading pane and thread header.
    public static func fullDate(_ date: Date?) -> String {
        guard let date else { return "" }
        return fullFormatter.string(from: date)
    }

    /// An order row's own dates: "21 Apr – 23 Apr", the year appended only once it is not the
    /// current one, one date when both fall on the same day. Either bound can be missing (an
    /// order with no written text yet) -- the other one alone is shown.
    public static func dateRange(
        _ first: Date?, _ last: Date?, now: Date = Date(), calendar: Calendar = .current
    ) -> String {
        guard let first else { return last.map { day($0, now: now, calendar: calendar) } ?? "" }
        guard let last else { return day(first, now: now, calendar: calendar) }
        if calendar.isDate(first, inSameDayAs: last) {
            return day(first, now: now, calendar: calendar)
        }
        return "\(day(first, now: now, calendar: calendar)) – \(day(last, now: now, calendar: calendar))"
    }

    /// A `YYYY-MM-DD` event day as "Sat 31 Oct", the year appended once it is not the current one.
    /// Text that is not a day is returned as it came.
    public static func eventDay(_ day: String, now: Date = Date(), calendar: Calendar = .current) -> String {
        guard let date = MVOrderDay.date(from: day, calendar: calendar) else { return day }
        let sameYear = calendar.component(.year, from: date) == calendar.component(.year, from: now)
        return (sameYear ? weekdayDayMonthFormatter : weekdayDayMonthYearFormatter).string(from: date)
    }

    /// "Sat 31 Oct", or "Sat 31 Oct – Mon 2 Nov" when the event spans days; `nil` with no start.
    public static func eventRange(
        start: String?, end: String?, now: Date = Date(), calendar: Calendar = .current
    ) -> String? {
        guard let start else { return nil }
        let first = eventDay(start, now: now, calendar: calendar)
        guard let end, end != start else { return first }
        return "\(first) – \(eventDay(end, now: now, calendar: calendar))"
    }

    private static func day(_ date: Date, now: Date, calendar: Calendar) -> String {
        let sameYear = calendar.component(.year, from: date) == calendar.component(.year, from: now)
        return (sameYear ? dayMonthFormatter : dayMonthYearFormatter).string(from: date)
    }
}

/// Human-readable file size.
public func formatSize(_ bytes: Int?) -> String {
    guard let bytes, bytes > 0 else { return "0 B" }
    let units = ["B", "KB", "MB", "GB"]
    let exponent = min(Int(log(Double(bytes)) / log(1024)), units.count - 1)
    let value = Double(bytes) / pow(1024, Double(exponent))
    return String(format: exponent > 0 ? "%.1f %@" : "%.0f %@", value, units[exponent])
}
