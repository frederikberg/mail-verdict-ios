import Foundation

/// How the calendar writes times and dates. Times follow the phone's 12- or 24-hour setting and
/// weeks start on the phone's first weekday; names are English, day first, the year only when it
/// is not the current one.
public struct MVCalendarClock: Equatable, Sendable {
    public let timeZone: TimeZone
    public let uses24Hour: Bool
    public let firstWeekday: MVWeekday

    public init(timeZone: TimeZone, uses24Hour: Bool, firstWeekday: MVWeekday) {
        self.timeZone = timeZone
        self.uses24Hour = uses24Hour
        self.firstWeekday = firstWeekday
    }

    /// The phone's own: its zone, its clock style and its week start, read from `calendar` and
    /// `locale`.
    public static func current(calendar: Calendar = .current, locale: Locale = .current) -> MVCalendarClock {
        let pattern = DateFormatter.dateFormat(fromTemplate: "j", options: 0, locale: locale) ?? "HH"
        // Foundation counts weekdays from Sunday = 1.
        let weekday = MVWeekday(rawValue: (calendar.firstWeekday + 5) % 7 + 1) ?? .monday
        return MVCalendarClock(
            timeZone: calendar.timeZone, uses24Hour: !pattern.contains("a"), firstWeekday: weekday)
    }

    static let monthNames = [
        "January", "February", "March", "April", "May", "June", "July", "August", "September", "October",
        "November", "December",
    ]

    /// "09:00", or "9:00 AM" on a 12-hour phone.
    public func time(minuteOfDay: Int) -> String {
        let hour = (minuteOfDay / 60) % 24
        let minute = minuteOfDay % 60
        if uses24Hour { return String(format: "%02d:%02d", hour, minute) }
        let shown = hour % 12 == 0 ? 12 : hour % 12
        return String(format: "%d:%02d", shown, minute) + (hour < 12 ? " AM" : " PM")
    }

    public func time(_ date: Date) -> String {
        time(minuteOfDay: MVWallClock(date, in: timeZone).minuteOfDay)
    }

    /// "Monday 21 December", the year added when it is not `today`'s.
    public func dayTitle(_ day: MVCalendarDay, today: MVCalendarDay) -> String {
        let base = "\(day.weekday.name) \(day.day) \(Self.monthNames[day.month - 1])"
        return day.year == today.year ? base : "\(base) \(day.year)"
    }

    /// "Tue", the short weekday a crossing-midnight row names.
    public func shortWeekday(_ day: MVCalendarDay) -> String {
        String(day.weekday.name.prefix(3))
    }

    /// "December", or "January 2027" when it is not the current year.
    public func monthTitle(_ month: MVCalendarMonth, today: MVCalendarDay) -> String {
        let name = Self.monthNames[month.month - 1]
        return month.year == today.year ? name : "\(name) \(month.year)"
    }

    public func monthName(_ month: MVCalendarMonth) -> String {
        Self.monthNames[month.month - 1]
    }

    /// "13:48", or "Mon 21 December, 13:48" when it is not `today`: when a copy on the phone was
    /// saved.
    public func savedTime(_ date: Date, today: MVCalendarDay) -> String {
        let wall = MVWallClock(date, in: timeZone)
        let time = time(minuteOfDay: wall.minuteOfDay)
        guard wall.day != today else { return time }
        return "\(shortWeekday(wall.day)) \(wall.day.day) \(Self.monthNames[wall.day.month - 1]), \(time)"
    }

    /// The widest words each line of the List's time column can hold on this phone, so the
    /// column is as wide as its widest entry at the current text size and no entry is shrunk.
    public var timeColumnSamples: (top: [String], bottom: [String]) {
        let times = [time(minuteOfDay: 10 * 60), time(minuteOfDay: 22 * 60), time(minuteOfDay: 12 * 60)]
        return (top: times + ["all-day", "until"], bottom: times + ["day 30/30"])
    }

    /// "1 week before", "2 days before", "1 h before", "15 min before", "at the start"; `nil` for a
    /// reminder after the start or at a fixed time, which a row does not try to say in words.
    public static func reminderText(offsetMinutes: Int) -> String? {
        guard offsetMinutes <= 0 else { return nil }
        let before = -offsetMinutes
        if before == 0 { return "At the start" }
        if before % (7 * 1440) == 0 {
            let weeks = before / (7 * 1440)
            return weeks == 1 ? "1 week before" : "\(weeks) weeks before"
        }
        if before % 1440 == 0 {
            let days = before / 1440
            return days == 1 ? "1 day before" : "\(days) days before"
        }
        return "\(MVCalendarRelativeText.duration(minutes: before)) before"
    }
}

/// The ISO 8601 week (Monday first, week 1 holds the year's first Thursday) of a day.
public enum MVISOWeek {
    public static func number(of day: MVCalendarDay) -> Int {
        let thursday = day.adding(days: MVWeekday.thursday.rawValue - day.weekday.rawValue)
        let januaryFirst = MVCalendarDay(year: thursday.year, month: 1, day: 1)
        return thursday.days(since: januaryFirst) / 7 + 1
    }
}

/// The number of a week row as the phone's region counts weeks: ISO 8601 where weeks start on
/// Monday; where they start on another day (Sunday in the US), week 1 is the week holding 1
/// January, the count the region's own calendars show. Every day of the row has that number.
public enum MVWeekNumber {
    public static func number(weekStart: MVCalendarDay, firstWeekday: MVWeekday) -> Int {
        guard firstWeekday != .monday else { return MVISOWeek.number(of: weekStart.adding(days: 3)) }
        let year = weekStart.adding(days: 6).year
        let januaryFirst = MVCalendarDay(year: year, month: 1, day: 1)
        let firstWeek = januaryFirst.adding(
            days: -((januaryFirst.weekday.rawValue - firstWeekday.rawValue + 7) % 7))
        return weekStart.days(since: firstWeek) / 7 + 1
    }
}

/// The calendar's offline capsule: what is wrong in one word, when the copy on screen was saved,
/// and how many events made here are not on the server yet: "Offline · saved 13:48 · 1 unsent",
/// "Server unreachable · saved Mon 21 December, 13:48". The time is the clock's, never "15m ago",
/// the same form as the failed-refresh line. `savedAt` is when the month in view was saved, `nil`
/// when that month is not on the phone, so over a month that says it is not saved the capsule
/// says only what is wrong. Beside the Today pill it drops "saved" ("Offline · 13:48 · 1
/// unsent"), so Today fits and the capsule still says what is wrong.
public enum MVCalendarCapsule {
    public static func text(
        reachability: MVReachability, serverUnreachable: Bool, savedAt: Date?, waiting: Int, besideToday: Bool,
        clock: MVCalendarClock, today: MVCalendarDay
    ) -> String? {
        // The network path can be up while the server does not answer; the store's own reads are
        // what knows that.
        let state: String
        switch reachability {
        case .offline: state = "Offline"
        case .serverUnreachable: state = "Server unreachable"
        case .catchingUp(_, let locked):
            guard let text = reachability.stateText() else { return nil }
            guard locked, waiting > 0 else { return text }
            return "\(text) · \(waiting) unsent"
        case .online:
            guard serverUnreachable else { return nil }
            state = "Server unreachable"
        }
        let saved = savedAt.map { clock.savedTime($0, today: today) }
        let unsent = waiting > 0 ? "\(waiting) unsent" : nil
        let parts: [String?] = [state, besideToday ? saved : saved.map { "saved \($0)" }, unsent]
        return parts.compactMap { $0 }.joined(separator: " · ")
    }

    /// A read failed for another reason than the server being unreachable, over a copy saved at
    /// `savedAt`: "Could not refresh · copy from 13:48"; without a saved time only what failed.
    public static func refreshFailed(savedAt: Date?, clock: MVCalendarClock, today: MVCalendarDay) -> String {
        guard let savedAt else { return "Could not refresh" }
        return "Could not refresh · copy from \(clock.savedTime(savedAt, today: today))"
    }
}
