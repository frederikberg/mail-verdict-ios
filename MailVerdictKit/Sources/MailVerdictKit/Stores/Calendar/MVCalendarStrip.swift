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
    /// Up to three calendar colours with an event that day, in the order of the calendars.
    public let dots: [String]
    /// The day's month is not known: one hollow dot instead of colours, never a free day.
    public let isNotKnown: Bool
    /// Whose birthday it is: a cake beside the number, a tap on it opening the person.
    public let birthdays: [MVBirthdayEntry]

    public init(
        day: MVCalendarDay, letter: String, isToday: Bool, isSelected: Bool, isOtherMonth: Bool,
        dots: [String], isNotKnown: Bool, birthdays: [MVBirthdayEntry] = []
    ) {
        self.birthdays = birthdays
        self.day = day
        self.letter = letter
        self.isToday = isToday
        self.isSelected = isSelected
        self.isOtherMonth = isOtherMonth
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
    /// The colours of the calendars with a drawn event on each day, in the order of the calendars.
    public let colorsByDay: [MVCalendarDay: [String]]
    /// The shown Birthdays on each day.
    public let birthdaysByDay: [MVCalendarDay: [MVBirthdayEntry]]

    public init(
        today: MVCalendarDay, selectedDay: MVCalendarDay, firstWeekday: MVWeekday, knownMonths: Set<MVCalendarMonth>,
        colorsByDay: [MVCalendarDay: [String]], birthdaysByDay: [MVCalendarDay: [MVBirthdayEntry]] = [:]
    ) {
        self.birthdaysByDay = birthdaysByDay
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
                dots: dots,
                isNotKnown: !known, birthdays: birthdaysByDay[current] ?? [])
        }
        return MVCalendarStripWeek(
            number: MVWeekNumber.number(weekStart: start, firstWeekday: firstWeekday), days: days)
    }

    /// Every month strip has this many week rows, the weeks after the month filling the rest, so
    /// the open month is one height whichever month it shows and the List under it never moves
    /// when the month in view changes.
    public static let monthWeeks = 6

    /// The six weeks from the one holding `month`'s first day: every week touching the month, then
    /// the following ones.
    public func month(_ month: MVCalendarMonth) -> [MVCalendarStripWeek] {
        let start = weekStart(of: month.firstDay)
        return (0..<Self.monthWeeks).map { week(containing: start.adding(days: 7 * $0), month: month) }
    }
}
