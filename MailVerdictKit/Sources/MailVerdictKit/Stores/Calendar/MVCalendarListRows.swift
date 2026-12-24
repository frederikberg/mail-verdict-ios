import Foundation

/// Which end of the List.
public enum MVCalendarListEdge: Hashable, Sendable {
    case start
    case end
}

/// A row's identity: what the List restores a position by, never an index or a pixel offset. An
/// event that spans days has one row per day, so its identity carries the day.
public enum MVCalendarRowID: Hashable, Sendable, CustomStringConvertible {
    case month(MVCalendarMonth)
    case day(MVCalendarDay)
    case event(MVEventKey, MVCalendarDay)
    case nowLine
    case empty(MVCalendarDay)
    case notLoaded(MVCalendarMonth)
    case truncated(MVCalendarMonth)
    case edge(MVCalendarListEdge)

    public var description: String {
        switch self {
        case .month(let month): return "month \(month)"
        case .day(let day): return "day \(day)"
        case .event(let key, let day): return "event \(key) \(day)"
        case .nowLine: return "now"
        case .empty(let day): return "empty \(day)"
        case .notLoaded(let month): return "notLoaded \(month)"
        case .truncated(let month): return "truncated \(month)"
        case .edge(let edge): return "edge \(edge)"
        }
    }
}

/// The List's kinds of row. Each has one height per text size, measured once from the real view,
/// so every position in the List is known before anything is drawn.
public enum MVCalendarRowKind: String, CaseIterable, Hashable, Sendable {
    case month
    case dayHeader
    case event
    /// An event with a pill ("Now", "in 58 min", "No answer"): the same height as `event` where the
    /// pill shares the title's line, one line more where the largest text sizes give it its own.
    case eventWithPill
    case nowLine
    case emptyDay
    /// A month being read: its name and placeholders.
    case notLoaded
    /// A month not saved on this phone while offline, or one the server refused: what is missing
    /// and why, in words.
    case missingMonth
    /// "Some events may be missing in January": the server could not finish a month.
    case truncated
    case edge
}

/// One event's row on one day: everything the view draws, decided here.
public struct MVCalendarEventRow: Equatable, Sendable {
    /// The colour bar: solid (yours or accepted), outlined (not answered), striped (Tentative),
    /// thin (marked Free).
    public enum Bar: Equatable, Sendable {
        case solid
        case outlined
        case striped
        case thin
    }

    public enum DetailTone: Equatable, Sendable {
        case plain
        /// On this phone only.
        case waiting
        /// The server refused it.
        case refused
    }

    public enum PillTone: Equatable, Sendable {
        /// Running now: red.
        case now
        /// Next today: blue.
        case soon
        /// Waits for the person: amber.
        case waits
    }

    public let key: MVEventKey
    public let day: MVCalendarDay
    /// "09:00", "all-day", "until".
    public let timeTop: String
    /// "09:15", "day 2/3"; `nil` for a one-day all-day event and for the first day of an event
    /// crossing midnight, whose end is said in `detail`.
    public let timeBottom: String?
    /// Both on one line, for the layout that puts the time above the title at the largest text
    /// sizes: "09:00 – 09:15", "all-day · day 2/3", "until 06:00".
    public let timeLine: String
    public let colorHex: String
    public let bar: Bar
    public let title: String
    public let isStruck: Bool
    /// Over already today.
    public let isDimmed: Bool
    /// Marked Free: the title in regular weight.
    public let isRegularWeight: Bool
    public let detailSymbol: String?
    public let detail: String?
    public let detailTone: DetailTone
    public let pill: String?
    public let pillTone: PillTone?
    public let repeats: Bool

    public init(
        key: MVEventKey, day: MVCalendarDay, timeTop: String, timeBottom: String?, colorHex: String, bar: Bar,
        title: String, isStruck: Bool, isDimmed: Bool, isRegularWeight: Bool, detailSymbol: String?,
        detail: String?, detailTone: DetailTone, pill: String?, pillTone: PillTone?, repeats: Bool,
        timeLine: String? = nil
    ) {
        self.key = key
        self.day = day
        self.timeTop = timeTop
        self.timeBottom = timeBottom
        self.timeLine = timeLine ?? [timeTop, timeBottom].compactMap { $0 }.joined(separator: " – ")
        self.colorHex = colorHex
        self.bar = bar
        self.title = title
        self.isStruck = isStruck
        self.isDimmed = isDimmed
        self.isRegularWeight = isRegularWeight
        self.detailSymbol = detailSymbol
        self.detail = detail
        self.detailTone = detailTone
        self.pill = pill
        self.pillTone = pillTone
        self.repeats = repeats
    }
}

public struct MVCalendarDayHeaderRow: Equatable, Sendable {
    public let day: MVCalendarDay
    /// "Today · Monday 21 December", "Wednesday 13 January".
    public let title: String
    /// The distance from today in `MVCalendarRelativeText.dayHeader`'s words; `nil` where the
    /// title already says it.
    public let relative: String?
    public let isToday: Bool

    public init(day: MVCalendarDay, title: String, relative: String?, isToday: Bool) {
        self.day = day
        self.title = title
        self.relative = relative
        self.isToday = isToday
    }
}

/// A month the phone does not know: being read, not saved while offline, or refused. Months not
/// saved that follow each other are one row, from `month` through `through`, which says so once.
public struct MVCalendarNotLoadedRow: Equatable, Sendable {
    public enum Status: Equatable, Sendable {
        case loading
        case notSaved
        case failed
    }

    /// The first month the row stands for, and its identity.
    public let month: MVCalendarMonth
    /// The last month the row stands for: `month` itself unless the row is a run.
    public let through: MVCalendarMonth
    public let state: Status
    public let title: String
    public let text: String?

    public init(
        month: MVCalendarMonth, through: MVCalendarMonth? = nil, state: Status, title: String, text: String?
    ) {
        self.month = month
        self.through = through ?? month
        self.state = state
        self.title = title
        self.text = text
    }

    public func covers(_ other: MVCalendarMonth) -> Bool { month <= other && other <= through }
}

public enum MVCalendarRow: Equatable, Sendable {
    case month(MVCalendarMonth, title: String)
    case dayHeader(MVCalendarDayHeaderRow)
    case event(MVCalendarEventRow)
    case nowLine(time: String)
    case emptyDay(MVCalendarDay, text: String)
    case notLoaded(MVCalendarNotLoadedRow)
    /// Under the month's name: the server could not finish this month, so a day of it that looks
    /// free may not be. Tapping it reads the month again.
    case truncated(MVCalendarMonth, text: String)
    case edge(MVCalendarListEdge, text: String)

    public var id: MVCalendarRowID {
        switch self {
        case .month(let month, _): return .month(month)
        case .dayHeader(let header): return .day(header.day)
        case .event(let row): return .event(row.key, row.day)
        case .nowLine: return .nowLine
        case .emptyDay(let day, _): return .empty(day)
        case .notLoaded(let row): return .notLoaded(row.month)
        case .truncated(let month, _): return .truncated(month)
        case .edge(let edge, _): return .edge(edge)
        }
    }

    public var kind: MVCalendarRowKind {
        switch self {
        case .month: return .month
        case .dayHeader: return .dayHeader
        case .event(let row): return row.pill == nil ? .event : .eventWithPill
        case .nowLine: return .nowLine
        case .emptyDay: return .emptyDay
        case .notLoaded(let row): return row.state == .loading ? .notLoaded : .missingMonth
        case .truncated: return .truncated
        case .edge: return .edge
        }
    }
}

/// Everything the List is built from.
public struct MVCalendarListInput: Sendable {
    /// What `MVCalendarDays.bucket` gave for the drawn events and the queued ones.
    public var days: [MVCalendarDay: [MVCalendarDayEntry]]
    public var events: [MVEventKey: EventInstance]
    public var queued: [MVEventKey: MVQueuedEvent]
    public var calendars: [UUID: MVCalendar]
    public var knownMonths: Set<MVCalendarMonth>
    /// Known months the server could not finish (`truncated`).
    public var truncatedMonths: Set<MVCalendarMonth>
    /// Months whose last read failed, and how.
    public var failedMonths: [MVCalendarMonth: MVCalendarStore.Failure]
    public var span: MVCalendarListSpan
    public var now: Date
    public var tappedDay: MVCalendarDay?
    public var clock: MVCalendarClock
    /// The phone's own Birthdays calendar, when it is shown.
    public var birthdays: [MVEventKey: MVBirthdayEntry]

    public init(
        days: [MVCalendarDay: [MVCalendarDayEntry]], events: [MVEventKey: EventInstance],
        queued: [MVEventKey: MVQueuedEvent], calendars: [UUID: MVCalendar], knownMonths: Set<MVCalendarMonth>,
        failedMonths: [MVCalendarMonth: MVCalendarStore.Failure], span: MVCalendarListSpan, now: Date,
        tappedDay: MVCalendarDay?, clock: MVCalendarClock, truncatedMonths: Set<MVCalendarMonth> = [],
        birthdays: [MVEventKey: MVBirthdayEntry] = [:]
    ) {
        self.days = days
        self.truncatedMonths = truncatedMonths
        self.events = events
        self.queued = queued
        self.calendars = calendars
        self.knownMonths = knownMonths
        self.failedMonths = failedMonths
        self.span = span
        self.now = now
        self.tappedDay = tappedDay
        self.clock = clock
        self.birthdays = birthdays
    }

    public var today: MVCalendarDay { MVWallClock(now, in: clock.timeZone).day }
}

/// The List's rows: an edge at each end, a month name where the month changes, each day with its
/// events, today always (with the now line among its rows), a day tapped in a strip even when
/// free, one row for each month that is not known, saying why, and under the name of a month the
/// server could not finish, a row that says so: it belongs to that month, so it scrolls with it
/// and nothing above the List changes height as the reader passes.
public enum MVCalendarListBuilder {
    static let fallbackColor = "#8e8e93"

    public static func rows(_ input: MVCalendarListInput) -> [MVCalendarRow] {
        let today = input.today
        let clock = input.clock
        let items = MVCalendarDays.listItems(
            days: input.days, loadedMonths: input.knownMonths, from: input.span.first, through: input.span.last,
            today: today, selectedDay: input.tappedDay)
        let todayEntries = input.days[today] ?? []
        let marks = MVCalendarDays.todayMarks(todayEntries, now: input.now)
        let hasTimedToday = todayEntries.contains { !$0.segment.isAllDayRow }

        var rows: [MVCalendarRow] = [.edge(.start, text: edgeText(.start, input: input))]
        var todayIndex = 0
        // A month the server could not finish says so under its name, also when none of its days
        // is listed: then its name and the line stand alone where the month would be.
        var unsaid = input.truncatedMonths.filter { input.span.contains($0) }.sorted()
        func sayTruncated(before month: MVCalendarMonth?) {
            while let first = unsaid.first, month.map({ first < $0 }) ?? true {
                unsaid.removeFirst()
                rows.append(.month(first, title: clock.monthTitle(first, today: today)))
                rows.append(truncatedRow(first, input: input))
            }
        }
        for item in items {
            sayTruncated(before: item.month)
            switch item {
            case .month(let month):
                rows.append(.month(month, title: clock.monthTitle(month, today: today)))
                if unsaid.first == month {
                    unsaid.removeFirst()
                    rows.append(truncatedRow(month, input: input))
                }
            case .day(let day, let fromToday, let isEmpty):
                rows.append(.dayHeader(header(day, fromToday: fromToday, today: today, clock: clock)))
                if isEmpty {
                    rows.append(.emptyDay(day, text: emptyText(day, today: today, input: input)))
                }
            case .entry(let entry):
                if entry.day == today, hasTimedToday, todayIndex == marks.nowLineIndex {
                    rows.append(.nowLine(time: clock.time(input.now)))
                }
                if entry.day == today { todayIndex += 1 }
                if let row = eventRow(entry, input: input, marks: entry.day == today ? marks : nil) {
                    rows.append(.event(row))
                }
                if entry.day == today, hasTimedToday, todayIndex == todayEntries.count,
                    marks.nowLineIndex == todayEntries.count
                {
                    rows.append(.nowLine(time: clock.time(input.now)))
                }
            case .notLoaded(let month):
                let row = notLoaded(month, input: input)
                // A month not saved right after another joins its row: one statement, not a wall.
                if row.state == .notSaved, case .notLoaded(let previous) = rows.last, previous.state == .notSaved,
                    previous.through.adding(months: 1) == month
                {
                    rows[rows.count - 1] = .notLoaded(notSaved(from: previous.month, through: month, clock: clock))
                } else {
                    rows.append(.notLoaded(row))
                }
            }
        }
        sayTruncated(before: nil)
        rows.append(.edge(.end, text: edgeText(.end, input: input)))
        return rows
    }

    static func truncatedRow(_ month: MVCalendarMonth, input: MVCalendarListInput) -> MVCalendarRow {
        .truncated(month, text: "Some events may be missing in \(input.clock.monthTitle(month, today: input.today)).")
    }

    /// A free day says so, except in a month the server could not finish, where it may not be free.
    static func emptyText(_ day: MVCalendarDay, today: MVCalendarDay, input: MVCalendarListInput) -> String {
        if input.truncatedMonths.contains(day.calendarMonth) {
            return day == today ? "Nothing known for today yet" : "Nothing known for this day yet"
        }
        return day == today ? "Nothing planned today" : "Nothing planned"
    }

    static func header(_ day: MVCalendarDay, fromToday: Int, today: MVCalendarDay, clock: MVCalendarClock)
        -> MVCalendarDayHeaderRow
    {
        let title = clock.dayTitle(day, today: today)
        let relative = MVCalendarRelativeText.dayHeader(fromToday: fromToday)
        if abs(fromToday) <= 1 {
            return MVCalendarDayHeaderRow(
                day: day, title: "\(relative) · \(title)", relative: nil, isToday: fromToday == 0)
        }
        return MVCalendarDayHeaderRow(day: day, title: title, relative: relative, isToday: false)
    }

    static func notLoaded(_ month: MVCalendarMonth, input: MVCalendarListInput) -> MVCalendarNotLoadedRow {
        let full = "\(input.clock.monthName(month)) \(month.year)"
        switch input.failedMonths[month] {
        case .unreachable:
            return notSaved(from: month, through: month, clock: input.clock)
        case .failed(let message):
            return MVCalendarNotLoadedRow(
                month: month, state: .failed, title: "\(full) could not be loaded.",
                text: "\(message) Tap to try again.")
        case nil:
            return MVCalendarNotLoadedRow(
                month: month, state: .loading, title: "Loading \(input.clock.monthName(month))…", text: nil)
        }
    }

    static func notSaved(from first: MVCalendarMonth, through last: MVCalendarMonth, clock: MVCalendarClock)
        -> MVCalendarNotLoadedRow
    {
        func full(_ month: MVCalendarMonth) -> String { "\(clock.monthName(month)) \(month.year)" }
        guard first != last else {
            return MVCalendarNotLoadedRow(
                month: first, state: .notSaved, title: "\(full(first)) is not saved on this phone.",
                text: "It may hold events. They load when there is a connection.")
        }
        return MVCalendarNotLoadedRow(
            month: first, through: last, state: .notSaved,
            title: "\(full(first)) to \(full(last)) are not saved on this phone.",
            text: "They may hold events. They load when there is a connection.")
    }

    static func edgeText(_ edge: MVCalendarListEdge, input: MVCalendarListInput) -> String {
        let centre = input.span.centre
        let from =
            centre == input.today.calendarMonth
            ? "today" : "\(input.clock.monthName(centre)) \(centre.year)"
        let months = MVCalendarListSpan.monthsEachWay
        switch edge {
        case .start:
            return "The list starts here, \(months) months before \(from). For earlier days, tap the month name above."
        case .end:
            return "The list ends here, \(months) months from \(from). For later days, tap the month name above."
        }
    }

    static func eventRow(_ entry: MVCalendarDayEntry, input: MVCalendarListInput, marks: MVTodayMarks?)
        -> MVCalendarEventRow?
    {
        let key = entry.occurrence.key
        let (top, bottom) = times(entry, clock: input.clock)
        let line = timeLine(entry, clock: input.clock)
        let until = untilText(entry, clock: input.clock)
        if let birthday = input.birthdays[key] {
            // Marked Free, so drawn with the Free event's look: a thin bar and a regular title.
            return MVCalendarEventRow(
                key: key, day: entry.day, timeTop: top, timeBottom: bottom, colorHex: MVBirthdayCalendar.colorHex,
                bar: .thin, title: birthday.title, isStruck: false, isDimmed: false, isRegularWeight: true,
                detailSymbol: birthday.age == nil ? nil : "birthday.cake.fill", detail: birthday.age,
                detailTone: .plain, pill: nil,
                pillTone: nil, repeats: false, timeLine: line)
        }
        if let queued = input.queued[key] {
            let calendar = input.calendars[queued.calendarId]
            let refusedReason: String? = {
                if case .refused(let reason) = queued.state { return reason }
                return nil
            }()
            return MVCalendarEventRow(
                key: key, day: entry.day, timeTop: top, timeBottom: bottom,
                colorHex: calendar.map(CalendarColor.resolve) ?? fallbackColor, bar: queued.free ? .thin : .solid,
                // Waiting is said by the hourglass line; dimmed means only "over already today".
                title: title(queued.summary), isStruck: false, isDimmed: marks?.marks[key] == .finished,
                isRegularWeight: queued.free,
                detailSymbol: refusedReason == nil ? "hourglass" : "exclamationmark.triangle",
                detail: joined(until, refusedReason.map { "Not saved: \($0)" } ?? "Not sent yet · on this phone only"),
                detailTone: refusedReason == nil ? .waiting : .refused, pill: nil, pillTone: nil,
                repeats: queued.rrule != nil, timeLine: line)
        }
        guard let event = input.events[key] else { return nil }
        let look = MVEventLook(event)
        let calendar = input.calendars[event.calendarId]
        let bar: MVCalendarEventRow.Bar =
            switch look.presence {
            case .hollow: .outlined
            case .hatched: .striped
            case .solid, .declined: look.free ? .thin : .solid
            }
        let (symbol, detail) = detailLine(event, look: look)
        let mark = marks?.marks[key]
        let pill: (String, MVCalendarEventRow.PillTone)? = {
            if look.isStruck { return nil }
            if case .running = mark, let text = mark.flatMap(MVCalendarRelativeText.pill) { return (text, .now) }
            if look.waitsForAnswer { return ("No answer", .waits) }
            if case .next = mark, let text = mark.flatMap(MVCalendarRelativeText.pill) { return (text, .soon) }
            return nil
        }()
        return MVCalendarEventRow(
            key: key, day: entry.day, timeTop: top, timeBottom: bottom,
            colorHex: calendar.map(CalendarColor.resolve) ?? fallbackColor, bar: bar, title: title(event.summary),
            isStruck: look.isStruck, isDimmed: mark == .finished, isRegularWeight: look.free,
            detailSymbol: until == nil ? symbol : nil, detail: joined(until, detail), detailTone: .plain,
            pill: pill?.0, pillTone: pill?.1, repeats: look.recurring && !look.cancelled, timeLine: line)
    }

    private static func joined(_ first: String?, _ second: String?) -> String? {
        let parts = [first, second].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// "until Tue 02:00" on the first day of an event crossing midnight: said first on the row's
    /// second line, where it has room, not in the time column.
    static func untilText(_ entry: MVCalendarDayEntry, clock: MVCalendarClock) -> String? {
        guard case .starts = entry.segment else { return nil }
        let end = MVWallClock(entry.occurrence.end, in: clock.timeZone)
        return "until \(clock.shortWeekday(end.day)) \(clock.time(minuteOfDay: end.minuteOfDay))"
    }

    /// The time column's two lines as one, for the layout that puts the time above the title.
    static func timeLine(_ entry: MVCalendarDayEntry, clock: MVCalendarClock) -> String {
        switch entry.segment {
        case .timed:
            return "\(clock.time(minuteOfDay: entry.startMinute)) – \(clock.time(minuteOfDay: entry.endMinute))"
        case .starts:
            return clock.time(minuteOfDay: entry.startMinute)
        case .continues(let index, let count):
            return "all-day · day \(index)/\(count)"
        case .ends:
            return "until \(clock.time(minuteOfDay: entry.endMinute))"
        case .allDay(let index, let count):
            return count > 1 ? "all-day · day \(index)/\(count)" : "all-day"
        }
    }

    static func title(_ summary: String) -> String {
        let trimmed = summary.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "(no title)" : trimmed
    }

    /// The two lines of the time column for this day's part of the event.
    static func times(_ entry: MVCalendarDayEntry, clock: MVCalendarClock) -> (String, String?) {
        switch entry.segment {
        case .timed:
            return (clock.time(minuteOfDay: entry.startMinute), clock.time(minuteOfDay: entry.endMinute))
        case .starts:
            return (clock.time(minuteOfDay: entry.startMinute), nil)
        case .continues(let index, let count):
            return ("all-day", "day \(index)/\(count)")
        case .ends:
            return ("until", clock.time(minuteOfDay: entry.endMinute))
        case .allDay(let index, let count):
            return ("all-day", count > 1 ? "day \(index)/\(count)" : nil)
        }
    }

    /// The one line under the title, as the List's row is drawn: who cancelled it, who invited the
    /// person, else where it is, or that it is a video call. A Free event says so by its thin bar
    /// and regular title, not in words.
    static func detailLine(_ event: EventInstance, look: MVEventLook) -> (String?, String?) {
        let organizer = event.organizer.map { organizer in
            let name = organizer.cn?.trimmingCharacters(in: .whitespaces) ?? ""
            return name.isEmpty ? organizer.email : name
        }
        var symbol: String?
        var text: String?
        if look.cancelled {
            symbol = "nosign"
            text = organizer.map { "Cancelled by \($0)" } ?? "Cancelled"
        } else if look.waitsForAnswer, let organizer {
            symbol = "person"
            text = "\(organizer) invited you"
        } else if let place = firstLine(event.location) {
            if isOnlyLinks(place) || EventLinks.meetingLink(in: [place]) != nil {
                symbol = "video"
                text = "Video call"
            } else {
                symbol = "mappin"
                text = place
            }
        } else if EventLinks.meetingLink(in: [event.description]) != nil {
            symbol = "video"
            text = "Video call"
        }
        return (symbol, text)
    }

    private static func firstLine(_ text: String?) -> String? {
        let line = text?.split(whereSeparator: \.isNewline).first.map {
            $0.trimmingCharacters(in: .whitespaces)
        }
        return line.flatMap { $0.isEmpty ? nil : $0 }
    }

    private static func isOnlyLinks(_ text: String) -> Bool {
        let parts = EventLinks.split(text)
        return !parts.isEmpty
            && parts.allSatisfy { part in
                if case .text(let plain) = part { return plain.trimmingCharacters(in: .whitespaces).isEmpty }
                return true
            } && parts.contains { if case .url = $0 { return true } else { return false } }
    }
}

extension MVCalendarListItem {
    /// The month an item belongs to, for placing what is said about a month at its start.
    fileprivate var month: MVCalendarMonth {
        switch self {
        case .month(let month), .notLoaded(let month): return month
        case .day(let day, _, _): return day.calendarMonth
        case .entry(let entry): return entry.day.calendarMonth
        }
    }
}
