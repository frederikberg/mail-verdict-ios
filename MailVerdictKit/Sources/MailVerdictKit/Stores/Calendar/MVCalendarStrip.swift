import Foundation

/// One day in the week or month strip.
public struct MVCalendarStripDay: Equatable, Sendable, Identifiable {
    public var id: MVCalendarDay { day }
    public let day: MVCalendarDay
    /// "M", "T", …
    public let letter: String
    public let isToday: Bool
    public let isSelected: Bool
    /// A day of the month before or after, in the month strip's first and last rows.
    public let isOtherMonth: Bool
    public let isWeekend: Bool
    /// Up to three calendar colours with an event that day, in the order the List shows them.
    public let dots: [String]
    /// The day's month is not known: one hollow dot instead of colours, never a free day.
    public let isNotKnown: Bool

    public init(
        day: MVCalendarDay, letter: String, isToday: Bool, isSelected: Bool, isOtherMonth: Bool, isWeekend: Bool,
        dots: [String], isNotKnown: Bool
    ) {
        self.day = day
        self.letter = letter
        self.isToday = isToday
        self.isSelected = isSelected
        self.isOtherMonth = isOtherMonth
        self.isWeekend = isWeekend
        self.dots = dots
        self.isNotKnown = isNotKnown
    }
}

public struct MVCalendarStripWeek: Equatable, Sendable, Identifiable {
    public var id: MVCalendarDay { days[0].day }
    /// The ISO week number.
    public let number: Int
    public let days: [MVCalendarStripDay]

    public init(number: Int, days: [MVCalendarStripDay]) {
        self.number = number
        self.days = days
    }
}

/// The strips' days: the week holding the selected day, or the weeks of its month.
public struct MVCalendarStripBuilder: Sendable {
    public let today: MVCalendarDay
    public let selectedDay: MVCalendarDay
    public let firstWeekday: MVWeekday
    public let knownMonths: Set<MVCalendarMonth>
    /// The colours of the calendars with a drawn event on each day, in List order.
    public let colorsByDay: [MVCalendarDay: [String]]

    public init(
        today: MVCalendarDay, selectedDay: MVCalendarDay, firstWeekday: MVWeekday, knownMonths: Set<MVCalendarMonth>,
        colorsByDay: [MVCalendarDay: [String]]
    ) {
        self.today = today
        self.selectedDay = selectedDay
        self.firstWeekday = firstWeekday
        self.knownMonths = knownMonths
        self.colorsByDay = colorsByDay
    }

    /// The first day of the week holding `day`, by the phone's week start.
    public func weekStart(of day: MVCalendarDay) -> MVCalendarDay {
        day.adding(days: -((day.weekday.rawValue - firstWeekday.rawValue + 7) % 7))
    }

    public func week(containing day: MVCalendarDay, month: MVCalendarMonth? = nil) -> MVCalendarStripWeek {
        let start = weekStart(of: day)
        let days = (0..<7).map { offset -> MVCalendarStripDay in
            let current = start.adding(days: offset)
            let known = knownMonths.contains(current.calendarMonth)
            var seen = Set<String>()
            let dots = known ? Array((colorsByDay[current] ?? []).filter { seen.insert($0).inserted }.prefix(3)) : []
            return MVCalendarStripDay(
                day: current, letter: String(current.weekday.name.prefix(1)), isToday: current == today,
                isSelected: current == selectedDay, isOtherMonth: month.map { current.calendarMonth != $0 } ?? false,
                isWeekend: current.weekday == .saturday || current.weekday == .sunday, dots: dots,
                isNotKnown: !known)
        }
        // The ISO week of the strip's Thursday-or-later middle: the same number whichever day the
        // week starts on.
        return MVCalendarStripWeek(number: MVISOWeek.number(of: start.adding(days: 3)), days: days)
    }

    /// Every week touching `month`.
    public func month(_ month: MVCalendarMonth) -> [MVCalendarStripWeek] {
        var weeks: [MVCalendarStripWeek] = []
        var start = weekStart(of: month.firstDay)
        while start.calendarMonth <= month || weeks.isEmpty {
            weeks.append(week(containing: start, month: month))
            start = start.adding(days: 7)
            if start.calendarMonth > month { break }
        }
        return weeks
    }
}
