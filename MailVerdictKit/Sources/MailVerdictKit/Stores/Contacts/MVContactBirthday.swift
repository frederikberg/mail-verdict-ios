import Foundation

/// A contact's birthday as the list and the person page show it. The server sends `YYYY-MM-DD`,
/// or `--MM-DD` when the year is not known; a birthday Apple's Contacts saved without a year
/// arrives as the year 1604 and reads the same as `--MM-DD`.
public struct MVContactBirthday: Equatable, Sendable {
    public let month: Int
    public let day: Int
    public let year: Int?

    /// How close the next birthday is, which decides the pill's colour: red on the day, blue within
    /// the coming week, grey (person page only) beyond it.
    public enum Nearness: Equatable, Sendable {
        case today
        case thisWeek
        case later
    }

    public init?(_ raw: String?) {
        guard let raw else { return nil }
        let parts = raw.split(separator: "-", omittingEmptySubsequences: true).map(String.init)
        let hasYear = !raw.hasPrefix("--")
        guard parts.count == (hasYear ? 3 : 2) else { return nil }
        let numbers = parts.compactMap { Int($0) }
        guard numbers.count == parts.count else { return nil }
        let month = numbers[hasYear ? 1 : 0]
        let day = numbers[hasYear ? 2 : 1]
        // 2000 is a leap year, so 29 February is a real day there and 31 April is not.
        guard (1...12).contains(month), (1...31).contains(day),
            Self.isRealDay(month: month, day: day)
        else { return nil }
        self.month = month
        self.day = day
        self.year = hasYear && numbers[0] != Self.appleYearUnknown ? numbers[0] : nil
    }

    /// The year Apple's Contacts writes for a birthday saved without one (with
    /// `X-APPLE-OMIT-YEAR`), which other clients pass on as an ordinary date.
    static let appleYearUnknown = 1604

    /// Whole days from today to the next birthday, 0 on the day itself. A 29 February birthday
    /// falls on 28 February in a year without one.
    public func daysUntilNext(now: Date, calendar: Calendar) -> Int {
        let today = calendar.startOfDay(for: now)
        let thisYear = calendar.component(.year, from: today)
        for year in [thisYear, thisYear + 1] {
            guard let date = occurrence(in: year, calendar: calendar), date >= today else { continue }
            return calendar.dateComponents([.day], from: today, to: date).day ?? 0
        }
        return 0
    }

    static func isRealDay(month: Int, day: Int) -> Bool {
        let daysInMonth = [31, 29, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31]
        return day <= daysInMonth[month - 1]
    }

    func occurrence(in year: Int, calendar: Calendar) -> Date? {
        var components = DateComponents(year: year, month: month, day: day)
        if month == 2, day == 29, !Self.isLeapYear(year) { components.day = 28 }
        guard let date = calendar.date(from: components),
            calendar.component(.month, from: date) == components.month
        else { return nil }
        return calendar.startOfDay(for: date)
    }

    static func isLeapYear(_ year: Int) -> Bool {
        (year % 4 == 0 && year % 100 != 0) || year % 400 == 0
    }

    public func nearness(now: Date, calendar: Calendar) -> Nearness {
        switch daysUntilNext(now: now, calendar: calendar) {
        case 0: return .today
        case 1...7: return .thisWeek
        default: return .later
        }
    }

    /// The age reached on the next birthday, when the year is known.
    public func ageAtNext(now: Date, calendar: Calendar) -> Int? {
        guard let year else { return nil }
        let days = daysUntilNext(now: now, calendar: calendar)
        guard let next = calendar.date(byAdding: .day, value: days, to: calendar.startOfDay(for: now)) else {
            return nil
        }
        return calendar.component(.year, from: next) - year
    }

    /// The list row's pill: "today", or the weekday of a birthday in the coming six days ("Sat"),
    /// or its date a week ahead, where a weekday would name today's. `nil` beyond a week.
    public func listPill(now: Date, calendar: Calendar) -> String? {
        let days = daysUntilNext(now: now, calendar: calendar)
        guard days <= 7 else { return nil }
        if days == 0 { return "today" }
        guard let date = calendar.date(byAdding: .day, value: days, to: calendar.startOfDay(for: now)) else {
            return nil
        }
        return Self.formatter(days < 7 ? "EEE" : "d MMM", calendar: calendar).string(from: date)
    }

    /// The person page's line: "12 March 1992", or "12 March" without a year.
    public func dateText(calendar: Calendar) -> String {
        // Named from a leap year, so 29 February reads as written.
        guard let date = occurrence(in: 2000, calendar: calendar) else { return "" }
        let base = Self.formatter("d MMMM", calendar: calendar).string(from: date)
        return year.map { "\(base) \($0)" } ?? base
    }

    /// The person page's pill: "turns 35 in 81 days", "turns 35 tomorrow", "turns 35 today"; without
    /// a year "in 81 days", "tomorrow", "today".
    public func pagePill(now: Date, calendar: Calendar) -> String {
        let days = daysUntilNext(now: now, calendar: calendar)
        let when =
            switch days {
            case 0: "today"
            case 1: "tomorrow"
            default: "in \(days) days"
            }
        guard let age = ageAtNext(now: now, calendar: calendar), age > 0 else { return when }
        return "turns \(age) \(when)"
    }

    /// "January" to "December", in the words the page's date uses, for the form's month wheel. A
    /// calendar without a locale names them "M01" to "M12".
    public static var monthNames: [String] {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        return formatter.standaloneMonthSymbols
    }

    private static func formatter(_ format: String, calendar: Calendar) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = format
        return formatter
    }
}
