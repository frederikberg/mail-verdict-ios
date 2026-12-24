import Foundation

/// The month view's rows: one per week, every row the same height, over a fixed range of weeks
/// two hundred years wide around the week the view was opened in. Nothing is ever inserted above
/// the reader, and a week's position is its index times the row height.
public struct MVCalendarMonthIndex: Equatable, Sendable {
    /// Weeks either way of the anchor week.
    public static let weeksEachWay = 5200

    public let firstWeekday: MVWeekday
    /// The first day of week 0.
    public let firstWeekStart: MVCalendarDay

    public init(around day: MVCalendarDay, firstWeekday: MVWeekday) {
        self.firstWeekday = firstWeekday
        firstWeekStart = Self.weekStart(of: day, firstWeekday: firstWeekday).adding(days: -7 * Self.weeksEachWay)
    }

    public var weekCount: Int { 2 * Self.weeksEachWay + 1 }

    public static func weekStart(of day: MVCalendarDay, firstWeekday: MVWeekday) -> MVCalendarDay {
        day.adding(days: -((day.weekday.rawValue - firstWeekday.rawValue + 7) % 7))
    }

    /// The row holding `day`, kept inside the range.
    public func week(of day: MVCalendarDay) -> Int {
        let index = Self.weekStart(of: day, firstWeekday: firstWeekday).days(since: firstWeekStart) / 7
        return min(max(index, 0), weekCount - 1)
    }

    public func weekStart(_ week: Int) -> MVCalendarDay { firstWeekStart.adding(days: 7 * week) }
}

public struct MVCalendarMonthDay: Equatable, Sendable, Identifiable {
    public var id: MVCalendarDay { day }
    public let day: MVCalendarDay
    public let isToday: Bool
    public let isSelected: Bool
    /// Outside the month in view: drawn grey.
    public let isOtherMonth: Bool
    /// Its month is not known yet: never drawn as a free day.
    public let isNotKnown: Bool
    /// "+3": events of this day that do not fit the row.
    public let more: Int
    /// What VoiceOver says for the day.
    public let accessibilityLabel: String
    /// The number drawn in the cell; the first of a month names its month ("1 Jan"), so a month
    /// that begins mid-screen is named where it begins, not only told by grey numbers.
    public var numberText: String = ""
}

/// An event in a week row: a filled bar across its days for one that runs over several days; a
/// chip with its title, tinted the way the grids draw it, for an event of one day, all-day or
/// timed. Solid is kept for what spans days, so it means one thing.
public struct MVCalendarMonthItem: Equatable, Sendable, Identifiable {
    public var id: MVEventKey { key }
    public let key: MVEventKey
    public let startColumn: Int
    public let endColumn: Int
    public let lane: Int
    public let title: String
    public let colorHex: String
    public let isFilled: Bool
    public let style: MVCalendarGridBlock.Style
    public let isStruck: Bool
    /// The event continues before this week or after it.
    public let continuesBefore: Bool
    public let continuesAfter: Bool
}

public struct MVCalendarMonthWeek: Equatable, Sendable, Identifiable {
    public static let lanes = 4

    public var id: Int { index }
    public let index: Int
    /// The ISO week number shown at the row's left edge.
    public let number: Int
    public let days: [MVCalendarMonthDay]
    public let items: [MVCalendarMonthItem]
}

public enum MVCalendarMonthBuilder {
    /// The week `index`, with `focus` the month in view (its days in ink, the rest grey), at most
    /// `lanes` lanes of titles (`MVCalendarChrome.monthLanes`), the rest counted as "+n".
    public static func week(
        _ index: Int, in monthIndex: MVCalendarMonthIndex, focus: MVCalendarMonth, input: MVCalendarGridInput,
        lanes maxLanes: Int = MVCalendarMonthWeek.lanes
    ) -> MVCalendarMonthWeek {
        let start = monthIndex.weekStart(index)
        let weekDays = (0..<7).map { start.adding(days: $0) }
        let today = input.today
        var spans: [MVEventKey: MVCalendarGridLayout.SpanItem] = [:]
        var countPerDay: [MVCalendarDay: Int] = [:]
        for day in weekDays where input.knownMonths.contains(day.calendarMonth) {
            for entry in input.days[day] ?? [] where input.draws(entry.occurrence.key) {
                // A timed event shorter than a day is a chip on the day it starts, also when it
                // runs past midnight: a bar across two days would read as two days taken.
                let isShort =
                    !entry.occurrence.allDay && entry.occurrence.end.timeIntervalSince(entry.occurrence.start) < 86_400
                let lastDay = isShort ? entry.firstDay : entry.lastDay
                guard day <= lastDay else { continue }
                countPerDay[day, default: 0] += 1
                let key = entry.occurrence.key
                guard spans[key] == nil else { continue }
                spans[key] = MVCalendarGridLayout.SpanItem(
                    key: key, firstDay: entry.firstDay, lastDay: lastDay, allDay: entry.occurrence.allDay,
                    startMinute: entry.firstDay == day ? entry.startMinute : 0)
            }
        }
        let lanes = MVCalendarGridLayout.lanes(
            Array(spans.values), from: start, through: start.adding(days: 6), maxRows: maxLanes)
        let items = spans.values.compactMap { span -> MVCalendarMonthItem? in
            guard let lane = lanes.lanes[span.key] else { return nil }
            return item(span, lane: lane, weekStart: start, input: input)
        }
        .sorted { ($0.lane, $0.startColumn, $0.key) < ($1.lane, $1.startColumn, $1.key) }
        let days = weekDays.map { day -> MVCalendarMonthDay in
            let notKnown = !input.knownMonths.contains(day.calendarMonth)
            let count = countPerDay[day] ?? 0
            let words =
                notKnown
                ? "not loaded yet" : count == 0 ? "nothing planned" : count == 1 ? "1 event" : "\(count) events"
            let title = input.clock.dayTitle(day, today: today)
            return MVCalendarMonthDay(
                day: day, isToday: day == today, isSelected: day == input.selectedDay,
                isOtherMonth: day.calendarMonth != focus, isNotKnown: notKnown, more: lanes.hiddenPerDay[day] ?? 0,
                accessibilityLabel: [title, day == today ? "today" : nil, words].compactMap { $0 }.joined(
                    separator: ", "),
                numberText: day.day == 1
                    ? "1 \(input.clock.monthName(day.calendarMonth).prefix(3))" : "\(day.day)")
        }
        return MVCalendarMonthWeek(
            index: index, number: MVWeekNumber.number(weekStart: start, firstWeekday: monthIndex.firstWeekday),
            days: days, items: items)
    }

    static func item(
        _ span: MVCalendarGridLayout.SpanItem, lane: Int, weekStart: MVCalendarDay, input: MVCalendarGridInput
    ) -> MVCalendarMonthItem? {
        let weekEnd = weekStart.adding(days: 6)
        let startColumn = max(span.firstDay, weekStart).days(since: weekStart)
        let endColumn = min(span.lastDay, weekEnd).days(since: weekStart)
        let filled = span.firstDay != span.lastDay
        let before = span.firstDay < weekStart
        let after = span.lastDay > weekEnd
        if let birthday = input.birthdays[span.key] {
            return MVCalendarMonthItem(
                key: span.key, startColumn: startColumn, endColumn: endColumn, lane: lane, title: birthday.title,
                // Free, as in the List: a birthday takes no time of the day.
                colorHex: MVBirthdayCalendar.colorHex, isFilled: filled, style: .free, isStruck: false,
                continuesBefore: before, continuesAfter: after)
        }
        if let queued = input.queued[span.key] {
            return MVCalendarMonthItem(
                key: span.key, startColumn: startColumn, endColumn: endColumn, lane: lane,
                title: MVCalendarListBuilder.title(queued.summary),
                colorHex: input.calendars[queued.calendarId].map(CalendarColor.resolve)
                    ?? MVCalendarListBuilder.fallbackColor,
                isFilled: filled, style: queued.free ? .free : .solid, isStruck: false,
                continuesBefore: span.firstDay < weekStart, continuesAfter: span.lastDay > weekEnd)
        }
        guard let event = input.events[span.key] else { return nil }
        let look = MVEventLook(event)
        let style: MVCalendarGridBlock.Style =
            switch look.presence {
            case .hollow: .outlined
            case .hatched: .striped
            case .solid, .declined: look.free ? .free : .solid
            }
        return MVCalendarMonthItem(
            key: span.key, startColumn: startColumn, endColumn: endColumn, lane: lane,
            title: MVCalendarListBuilder.title(event.summary),
            colorHex: input.calendars[event.calendarId].map(CalendarColor.resolve)
                ?? MVCalendarListBuilder.fallbackColor,
            isFilled: filled, style: style, isStruck: look.isStruck,
            continuesBefore: span.firstDay < weekStart, continuesAfter: span.lastDay > weekEnd)
    }

    /// The months a run of week rows touches: what the month view asks the store to read.
    public static func months(weeks: ClosedRange<Int>, in monthIndex: MVCalendarMonthIndex) -> Set<MVCalendarMonth> {
        var months: Set<MVCalendarMonth> = []
        var day = monthIndex.weekStart(weeks.lowerBound)
        let end = monthIndex.weekStart(weeks.upperBound).adding(days: 6)
        while day <= end {
            months.insert(day.calendarMonth)
            day = day.adding(days: 7)
        }
        months.insert(end.calendarMonth)
        return months
    }

    /// The month a row stands for: the month that holds most of its seven days, which is the
    /// month of its fourth.
    public static func month(ofWeek week: Int, in monthIndex: MVCalendarMonthIndex) -> MVCalendarMonth {
        monthIndex.weekStart(week).adding(days: 3).calendarMonth
    }

    /// The month the view names and greys the rest against. On opening and after a jump that is
    /// the month of the day opened (`held`), so the day just opened is never drawn as another
    /// month's; once the reader's own finger moves the view, the month of the row a third down
    /// what is visible.
    public static func monthInView(
        firstVisibleWeek first: Int, visibleRows rows: Int, held: MVCalendarMonth?, in monthIndex: MVCalendarMonthIndex
    ) -> MVCalendarMonth {
        if let held { return held }
        let middle = min(max(first, 0) + max(rows / 3, 1), monthIndex.weekCount - 1)
        return month(ofWeek: middle, in: monthIndex)
    }
}
