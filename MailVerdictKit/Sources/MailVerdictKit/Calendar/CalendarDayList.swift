import Foundation

/// One event instance's identity: the object plus, for an occurrence of a series, its recurrence
/// id. The object id alone is shared by every occurrence of a series, and a month listing returns
/// an event that crosses a month edge in both months, so this pair is what tells two rows apart and
/// what makes the same row from two months one. It is also what a follow-up call or a saved
/// navigation path names (`Codable`).
public struct MVEventKey: Hashable, Comparable, Codable, Sendable, CustomStringConvertible {
    public let objectId: String
    public let recurrenceId: String?

    public init(objectId: String, recurrenceId: String?) {
        self.objectId = objectId
        self.recurrenceId = recurrenceId
    }

    public init(_ event: EventInstance) {
        self.init(objectId: event.objectId.uuidString.lowercased(), recurrenceId: event.recurrenceId)
    }

    public var description: String { recurrenceId.map { "\(objectId)|\($0)" } ?? objectId }

    public static func < (lhs: MVEventKey, rhs: MVEventKey) -> Bool {
        (lhs.objectId, lhs.recurrenceId ?? "") < (rhs.objectId, rhs.recurrenceId ?? "")
    }
}

/// What the day logic needs of an event instance.
public struct MVCalendarOccurrence: Equatable, Sendable {
    public let key: MVEventKey
    public let start: Date
    public let end: Date
    public let allDay: Bool

    public init(key: MVEventKey, start: Date, end: Date, allDay: Bool) {
        self.key = key
        self.start = start
        self.end = end
        self.allDay = allDay
    }

    public init(_ event: EventInstance) {
        self.init(key: MVEventKey(event), start: event.dtstart, end: event.dtend, allDay: event.allDay)
    }
}

/// An event's part on one day.
public struct MVCalendarDayEntry: Equatable, Sendable {
    public enum Segment: Equatable, Sendable {
        /// Starts and ends this day.
        case timed
        /// A timed event's first day; it runs past midnight.
        case starts
        /// A whole day between a timed event's first and last day: day `index` of `count`.
        case continues(index: Int, count: Int)
        /// A timed event's last day.
        case ends
        /// Day `index` of an all-day event's `count` days.
        case allDay(index: Int, count: Int)

        /// Drawn with the all-day rows: above a grid, at the top of a day in the List.
        public var isAllDayRow: Bool {
            switch self {
            case .continues, .allDay: return true
            case .timed, .starts, .ends: return false
            }
        }
    }

    public let occurrence: MVCalendarOccurrence
    public let day: MVCalendarDay
    public let segment: Segment
    /// The first and last day the event touches.
    public let firstDay: MVCalendarDay
    public let lastDay: MVCalendarDay
    /// Where this day's part starts and ends, in wall-clock minutes from this day's midnight
    /// (0 to 1440): what a time grid draws.
    public let startMinute: Int
    public let endMinute: Int
}

/// The rows of the List view: a month name where the month changes, each day with its events, a
/// free day only when it is today or the selected day, and one row for a month that is not loaded.
/// A day of a month not loaded is never listed, not even today: not known is not free.
public enum MVCalendarListItem: Equatable, Sendable {
    case month(MVCalendarMonth)
    case day(MVCalendarDay, fromToday: Int, isEmpty: Bool)
    case entry(MVCalendarDayEntry)
    case notLoaded(MVCalendarMonth)
}

/// The marks on today's rows: finished rows dimmed, the running one's time left, the next one's
/// time until it starts, and where the now line goes.
public struct MVTodayMarks: Equatable, Sendable {
    public enum Mark: Equatable, Sendable {
        case finished
        case running(minutesLeft: Int)
        case next(minutesUntil: Int)
    }

    public let marks: [MVEventKey: Mark]
    /// The index among today's entries the now line is drawn before.
    public let nowLineIndex: Int
}

public enum MVCalendarDays {
    /// Every event's part on every day it touches, each day's parts in List order. A timed event is
    /// placed by `timeZone`; an all-day event by its UTC days, whatever the zone. An event ending
    /// at midnight does not touch the next day; one with no length sits on the day it starts. Of
    /// two instances with one key, the later in `occurrences` is kept.
    public static func bucket(_ occurrences: [MVCalendarOccurrence], timeZone: TimeZone) -> [MVCalendarDay:
        [MVCalendarDayEntry]]
    {
        var latest: [MVEventKey: MVCalendarOccurrence] = [:]
        for occurrence in occurrences { latest[occurrence.key] = occurrence }

        var days: [MVCalendarDay: [MVCalendarDayEntry]] = [:]
        for occurrence in latest.values {
            for entry in entries(of: occurrence, timeZone: timeZone) {
                days[entry.day, default: []].append(entry)
            }
        }
        return days.mapValues { $0.sorted(by: listOrder) }
    }

    private static func entries(of occurrence: MVCalendarOccurrence, timeZone: TimeZone) -> [MVCalendarDayEntry] {
        if occurrence.allDay {
            let (first, last) = CalendarTimeRules.allDayDays(dtstart: occurrence.start, dtend: occurrence.end)
            let count = last.days(since: first) + 1
            return (0..<count).map { offset in
                MVCalendarDayEntry(
                    occurrence: occurrence, day: first.adding(days: offset),
                    segment: .allDay(index: offset + 1, count: count), firstDay: first, lastDay: last,
                    startMinute: 0, endMinute: 1440)
            }
        }
        let start = MVWallClock(occurrence.start, in: timeZone)
        let endsAtMidnight =
            occurrence.end > occurrence.start
            && MVWallClock.localSeconds(occurrence.end, timeZone) % 86400 == 0
        let end = MVWallClock(occurrence.end, in: timeZone)
        let last = occurrence.end > occurrence.start ? (endsAtMidnight ? end.day.adding(days: -1) : end.day) : start.day
        let first = start.day
        let count = max(last, first).days(since: first) + 1
        if count == 1 {
            let endMinute =
                occurrence.end > occurrence.start ? (endsAtMidnight ? 1440 : end.minuteOfDay) : start.minuteOfDay
            return [
                MVCalendarDayEntry(
                    occurrence: occurrence, day: first, segment: .timed, firstDay: first, lastDay: first,
                    startMinute: start.minuteOfDay, endMinute: max(endMinute, start.minuteOfDay))
            ]
        }
        return (0..<count).map { offset in
            let segment: MVCalendarDayEntry.Segment =
                offset == 0 ? .starts : offset == count - 1 ? .ends : .continues(index: offset + 1, count: count)
            return MVCalendarDayEntry(
                occurrence: occurrence, day: first.adding(days: offset), segment: segment, firstDay: first,
                lastDay: last, startMinute: offset == 0 ? start.minuteOfDay : 0,
                endMinute: offset == count - 1 ? (endsAtMidnight ? 1440 : end.minuteOfDay) : 1440)
        }
    }

    /// All-day rows first, the earlier-started and then the longer span first; then the rest by
    /// start, end and key.
    private static func listOrder(_ a: MVCalendarDayEntry, _ b: MVCalendarDayEntry) -> Bool {
        if a.segment.isAllDayRow != b.segment.isAllDayRow { return a.segment.isAllDayRow }
        if a.segment.isAllDayRow {
            if a.firstDay != b.firstDay { return a.firstDay < b.firstDay }
            if a.lastDay != b.lastDay { return a.lastDay > b.lastDay }
            return a.occurrence.key < b.occurrence.key
        }
        if a.startMinute != b.startMinute { return a.startMinute < b.startMinute }
        if a.endMinute != b.endMinute { return a.endMinute < b.endMinute }
        return a.occurrence.key < b.occurrence.key
    }

    /// The List's rows for the months `from` to `through`, from what `bucket` gave for them.
    public static func listItems(
        days: [MVCalendarDay: [MVCalendarDayEntry]], loadedMonths: Set<MVCalendarMonth>, from: MVCalendarMonth,
        through: MVCalendarMonth, today: MVCalendarDay, selectedDay: MVCalendarDay?
    ) -> [MVCalendarListItem] {
        var byMonth: [MVCalendarMonth: Set<MVCalendarDay>] = [:]
        for day in days.keys { byMonth[day.calendarMonth, default: []].insert(day) }
        for day in [today, selectedDay].compactMap({ $0 }) { byMonth[day.calendarMonth, default: []].insert(day) }

        var items: [MVCalendarListItem] = []
        var month = from
        while month <= through {
            defer { month = month.adding(months: 1) }
            guard loadedMonths.contains(month) else {
                items.append(.notLoaded(month))
                continue
            }
            let listed = (byMonth[month] ?? []).sorted()
            guard !listed.isEmpty else { continue }
            items.append(.month(month))
            for day in listed {
                let entries = days[day] ?? []
                items.append(.day(day, fromToday: day.days(since: today), isEmpty: entries.isEmpty))
                items.append(contentsOf: entries.map(MVCalendarListItem.entry))
            }
        }
        return items
    }

    /// The marks on today's entries (in List order) at `now`. Only rows with times are marked, by
    /// the event's real start and end, so an event from yesterday still running counts its time
    /// left; every event at the earliest start still to come is next. Minutes are rounded up, so a
    /// pill never says less is left than is.
    public static func todayMarks(_ entries: [MVCalendarDayEntry], now: Date) -> MVTodayMarks {
        func minutes(_ interval: TimeInterval) -> Int { Int((interval / 60).rounded(.up)) }
        let timed = entries.filter { !$0.segment.isAllDayRow }.map(\.occurrence)
        let nextStart = timed.map(\.start).filter { $0 > now }.min()
        var marks: [MVEventKey: MVTodayMarks.Mark] = [:]
        for occurrence in timed {
            if occurrence.end <= now {
                marks[occurrence.key] = .finished
            } else if occurrence.start <= now {
                marks[occurrence.key] = .running(minutesLeft: minutes(occurrence.end.timeIntervalSince(now)))
            } else if occurrence.start == nextStart {
                marks[occurrence.key] = .next(minutesUntil: minutes(occurrence.start.timeIntervalSince(now)))
            }
        }
        let nowLine =
            entries.firstIndex { !$0.segment.isAllDayRow && $0.occurrence.start > now } ?? entries.count
        return MVTodayMarks(marks: marks, nowLineIndex: nowLine)
    }
}

/// The relative words of the calendar's pills and day headers.
public enum MVCalendarRelativeText {
    /// "58 min", "1 h", "2 h 30 min".
    public static func duration(minutes: Int) -> String {
        let hours = minutes / 60
        let rest = minutes % 60
        if hours == 0 { return "\(rest) min" }
        return rest == 0 ? "\(hours) h" : "\(hours) h \(rest) min"
    }

    /// "Now · 28 min left", "in 58 min"; nil for a finished event, which is dimmed instead.
    public static func pill(_ mark: MVTodayMarks.Mark) -> String? {
        switch mark {
        case .finished: return nil
        case .running(let left): return "Now · \(duration(minutes: left)) left"
        case .next(let until): return "in \(duration(minutes: until))"
        }
    }

    /// "Today", "Tomorrow", "Yesterday", "in 3 days", "3 days ago"; from 14 days away whole weeks,
    /// rounded down ("in 2 weeks" up to "in 9 weeks"); from 70 days months of 30 days, rounded to
    /// the nearest ("in 2 months"), so a day nearly two months away is never "in 1 month".
    public static func dayHeader(fromToday days: Int) -> String {
        switch days {
        case 0: return "Today"
        case 1: return "Tomorrow"
        case -1: return "Yesterday"
        default:
            let away = abs(days)
            let distance: String
            if away < 14 {
                distance = "\(away) days"
            } else if away < 70 {
                distance = "\(away / 7) weeks"
            } else {
                distance = "\((away + 15) / 30) months"
            }
            return days > 0 ? "in \(distance)" : "\(distance) ago"
        }
    }
}
