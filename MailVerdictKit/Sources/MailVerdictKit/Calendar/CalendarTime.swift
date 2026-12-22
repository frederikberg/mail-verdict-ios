import Foundation

/// A weekday, Monday first, with the two-letter code iCalendar uses.
public enum MVWeekday: Int, CaseIterable, Sendable, Hashable {
    case monday = 1, tuesday, wednesday, thursday, friday, saturday, sunday

    private static let codes = ["MO", "TU", "WE", "TH", "FR", "SA", "SU"]
    private static let names = ["Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday"]

    public var code: String { Self.codes[rawValue - 1] }
    public var name: String { Self.names[rawValue - 1] }

    public init?(code: String) {
        guard let index = Self.codes.firstIndex(of: code.uppercased()) else { return nil }
        self.init(rawValue: index + 1)
    }
}

/// A month of a year, with no day and no zone.
public struct MVCalendarMonth: Hashable, Comparable, Sendable, CustomStringConvertible {
    public let year: Int
    public let month: Int

    public init(year: Int, month: Int) {
        self.year = year
        self.month = month
    }

    public var firstDay: MVCalendarDay { MVCalendarDay(year: year, month: month, day: 1) }

    public func adding(months: Int) -> MVCalendarMonth {
        let index = year * 12 + (month - 1) + months
        return MVCalendarMonth(year: Int(floor(Double(index) / 12)), month: ((index % 12) + 12) % 12 + 1)
    }

    public var description: String { String(format: "%04d-%02d", year, month) }

    public static func < (lhs: MVCalendarMonth, rhs: MVCalendarMonth) -> Bool {
        (lhs.year, lhs.month) < (rhs.year, rhs.month)
    }
}

// Day arithmetic in plain integers (days since 1970-01-01 in the proleptic Gregorian calendar), so
// it gives the same answer on every platform and never depends on a Foundation calendar's zone.
extension MVCalendarDay {
    /// Whether this year, month and day name a day that exists.
    public var exists: Bool {
        (1...12).contains(month) && day >= 1 && day <= Self.daysIn(year: year, month: month)
    }

    public static func daysIn(year: Int, month: Int) -> Int {
        switch month {
        case 2: return (year % 4 == 0 && year % 100 != 0) || year % 400 == 0 ? 29 : 28
        case 4, 6, 9, 11: return 30
        default: return 31
        }
    }

    /// Days since 1970-01-01.
    public var dayNumber: Int {
        let y = month <= 2 ? year - 1 : year
        let era = (y >= 0 ? y : y - 399) / 400
        let yearOfEra = y - era * 400
        let dayOfYear = (153 * (month + (month > 2 ? -3 : 9)) + 2) / 5 + day - 1
        let dayOfEra = yearOfEra * 365 + yearOfEra / 4 - yearOfEra / 100 + dayOfYear
        return era * 146097 + dayOfEra - 719468
    }

    public init(dayNumber: Int) {
        let z = dayNumber + 719468
        let era = (z >= 0 ? z : z - 146096) / 146097
        let dayOfEra = z - era * 146097
        let yearOfEra = (dayOfEra - dayOfEra / 1460 + dayOfEra / 36524 - dayOfEra / 146096) / 365
        let dayOfYear = dayOfEra - (365 * yearOfEra + yearOfEra / 4 - yearOfEra / 100)
        let mp = (5 * dayOfYear + 2) / 153
        let month = mp < 10 ? mp + 3 : mp - 9
        self.init(
            year: yearOfEra + era * 400 + (month <= 2 ? 1 : 0), month: month,
            day: dayOfYear - (153 * mp + 2) / 5 + 1)
    }

    public func adding(days: Int) -> MVCalendarDay { MVCalendarDay(dayNumber: dayNumber + days) }

    /// Whole days from `other` to this day.
    public func days(since other: MVCalendarDay) -> Int { dayNumber - other.dayNumber }

    public var weekday: MVWeekday {
        // 1970-01-01 was a Thursday.
        MVWeekday(rawValue: ((dayNumber + 3) % 7 + 7) % 7 + 1)!
    }

    public var calendarMonth: MVCalendarMonth { MVCalendarMonth(year: year, month: month) }

    /// The first `weekday` on or after this day.
    public func next(_ weekday: MVWeekday, includingToday: Bool) -> MVCalendarDay {
        let ahead = (weekday.rawValue - self.weekday.rawValue + 7) % 7
        return adding(days: ahead == 0 && !includingToday ? 7 : ahead)
    }

    /// The day an instant falls on in UTC — the only zone an all-day event's day is named in.
    public init(utcDayOf date: Date) {
        self.init(dayNumber: Int(floor(date.timeIntervalSince1970 / 86400)))
    }

    var utcMidnight: Date { Date(timeIntervalSince1970: TimeInterval(dayNumber) * 86400) }
}

/// A local date and time read off a wall clock: no zone, minute precision.
public struct MVWallClock: Hashable, Comparable, Sendable, CustomStringConvertible {
    public let day: MVCalendarDay
    public let hour: Int
    public let minute: Int

    public init(day: MVCalendarDay, hour: Int, minute: Int) {
        self.day = day
        self.hour = hour
        self.minute = minute
    }

    /// `minutes` from the start of `day`; past 24 hours lands on a later day.
    public init(day: MVCalendarDay, minutes: Int) {
        let total = day.dayNumber * 1440 + minutes
        let dayNumber = Int(floor(Double(total) / 1440))
        let rest = total - dayNumber * 1440
        self.init(day: MVCalendarDay(dayNumber: dayNumber), hour: rest / 60, minute: rest % 60)
    }

    /// What a clock in `timeZone` shows at `date`, seconds dropped.
    public init(_ date: Date, in timeZone: TimeZone) {
        let local = Self.localSeconds(date, timeZone)
        let dayNumber = Int(floor(Double(local) / 86400))
        self.init(day: MVCalendarDay(dayNumber: dayNumber), minutes: (local - dayNumber * 86400) / 60)
    }

    public var minuteOfDay: Int { hour * 60 + minute }

    public func adding(minutes: Int) -> MVWallClock { MVWallClock(day: day, minutes: minuteOfDay + minutes) }

    /// The instant this wall-clock time names in `timeZone`. A time the clocks skip is moved later by
    /// the length of the gap, and a time that happens twice is the first of the two: what the
    /// server's zone handling (Python's `zoneinfo` with `fold=0`) and java.time both do.
    public func instant(in timeZone: TimeZone) -> Date {
        let wall = TimeInterval(day.dayNumber * 86400 + minuteOfDay * 60)
        let offsetBefore = TimeInterval(timeZone.secondsFromGMT(for: Date(timeIntervalSince1970: wall - 86400)))
        let offsetAfter = TimeInterval(timeZone.secondsFromGMT(for: Date(timeIntervalSince1970: wall + 86400)))
        let earlier = Date(timeIntervalSince1970: wall - offsetBefore)
        if TimeInterval(timeZone.secondsFromGMT(for: earlier)) == offsetBefore { return earlier }
        let later = Date(timeIntervalSince1970: wall - offsetAfter)
        if TimeInterval(timeZone.secondsFromGMT(for: later)) == offsetAfter { return later }
        return earlier
    }

    /// Seconds since 1970-01-01 as a clock in `timeZone` reads them.
    static func localSeconds(_ date: Date, _ timeZone: TimeZone) -> Int {
        Int(floor(date.timeIntervalSince1970)) + timeZone.secondsFromGMT(for: date)
    }

    public var description: String { "\(day)T" + String(format: "%02d:%02d", hour, minute) }

    public static func < (lhs: MVWallClock, rhs: MVWallClock) -> Bool {
        (lhs.day, lhs.minuteOfDay) < (rhs.day, rhs.minuteOfDay)
    }
}

/// How event times travel to the server. A new timed event is sent as the wall-clock time the
/// person chose plus the zone's name, and the server binds it to that zone, so a weekly 09:00 stays
/// 09:00 across a daylight-saving change. An edit is sent as instants: the server keeps the zone the
/// event already has and writes the instants against it. An all-day event has no zone at all; its
/// days are UTC midnights with an exclusive end, on create and edit alike.
public enum CalendarTimeRules {
    public struct WireTimes: Equatable, Sendable {
        public let dtstart: String
        public let dtend: String
        /// The zone name a create sends beside a timed event; nil for every other write.
        public let tz: String?
    }

    public static func createTimed(start: MVWallClock, end: MVWallClock, timeZone: TimeZone) -> WireTimes {
        WireTimes(dtstart: localText(start), dtend: localText(end), tz: timeZone.identifier)
    }

    public static func editTimed(start: MVWallClock, end: MVWallClock, timeZone: TimeZone) -> WireTimes {
        WireTimes(
            dtstart: utcText(start.instant(in: timeZone)), dtend: utcText(end.instant(in: timeZone)), tz: nil)
    }

    /// `first` and `last` inclusive, as both create and edit send them.
    public static func allDay(first: MVCalendarDay, last: MVCalendarDay) -> WireTimes {
        WireTimes(dtstart: utcText(first.utcMidnight), dtend: utcText(last.adding(days: 1).utcMidnight), tz: nil)
    }

    /// The first and the inclusive last day of an all-day event as the server sends it. A `dtend`
    /// not after `dtstart` still names one day.
    public static func allDayDays(dtstart: Date, dtend: Date) -> (first: MVCalendarDay, last: MVCalendarDay) {
        let first = MVCalendarDay(utcDayOf: dtstart)
        let endDay = MVCalendarDay(utcDayOf: dtend)
        return (first, endDay > first ? endDay.adding(days: -1) : first)
    }

    private static func localText(_ wall: MVWallClock) -> String { "\(wall):00" }

    static func utcText(_ date: Date) -> String {
        let seconds = Int(floor(date.timeIntervalSince1970))
        let dayNumber = Int(floor(Double(seconds) / 86400))
        let rest = seconds - dayNumber * 86400
        return "\(MVCalendarDay(dayNumber: dayNumber))T"
            + String(format: "%02d:%02d:%02dZ", rest / 3600, rest / 60 % 60, rest % 60)
    }
}
