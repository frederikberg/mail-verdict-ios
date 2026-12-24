import Foundation

/// The arithmetic of the time grids (Day, 3 Days, Week): every position is a function of the hour
/// height, which is fixed, so the whole day's height is known before anything is drawn and one
/// vertical offset serves every page.
public struct MVCalendarGridGeometry: Equatable, Sendable {
    public static let hourHeight = 48.0
    /// Room above 00:00 and below 24:00, so the first and last hour's labels are drawn whole.
    public static let edgePadding = 10.0

    public init() {}

    public var hourHeight: Double { Self.hourHeight }
    public var contentHeight: Double { 2 * Self.edgePadding + 24 * hourHeight }

    /// Where minute `minute` of a day (0 to 1440) is drawn, from the top of the grid's content.
    public func y(minute: Double) -> Double { Self.edgePadding + minute / 60 * hourHeight }

    /// The minute of the day at `y`, not clamped.
    public func minute(y: Double) -> Double { (y - Self.edgePadding) / hourHeight * 60 }

    /// The column under `x` of a page `width` wide holding `columns` days, 0 to `columns - 1`.
    public func column(x: Double, width: Double, columns: Int) -> Int {
        guard width > 0, columns > 0 else { return 0 }
        return min(max(Int(x / (width / Double(columns))), 0), columns - 1)
    }

    /// Where a block sits across its day column `columnWidth` wide: side by side with what it
    /// overlaps, reaching the right edge when nothing there overlaps it; a lifted block takes the
    /// whole column.
    public func blockSpan(_ block: MVCalendarGridBlock, columnWidth: Double) -> (x: Double, width: Double) {
        guard block.phase != .lifted else { return (0, columnWidth) }
        let share = columnWidth / Double(max(block.columns, 1))
        let x = share * Double(block.column)
        return (x, block.expandable ? columnWidth - x : share)
    }

    /// The block a finger at `x` (within the column) and `minute` touches: the one drawn on top.
    public func block(
        in column: MVCalendarGridColumn, x: Double, minute: Double, columnWidth: Double
    ) -> MVCalendarGridBlock? {
        column.blocks.last { block in
            let span = blockSpan(block, columnWidth: columnWidth)
            return block.phase != .ghost && Double(block.startMinute) <= minute && minute < Double(block.endMinute)
                && span.x <= x && x < span.x + span.width
        }
    }

    /// How far above or below a block a finger still lands on it: a 15-minute event is a 12 pt
    /// target, which a finger misses as often as it hits.
    public static let fingerSlop = 12.0

    /// The block a finger touches, or, where it touches none, the nearest block across `x` within
    /// `fingerSlop` above or below: a tap or a long press just beside a short event takes that
    /// event instead of nothing or a new one.
    public func blockNear(
        in column: MVCalendarGridColumn, x: Double, minute: Double, columnWidth: Double
    ) -> MVCalendarGridBlock? {
        if let hit = block(in: column, x: x, minute: minute, columnWidth: columnWidth) { return hit }
        let slop = Self.fingerSlop / hourHeight * 60
        var nearest: (block: MVCalendarGridBlock, distance: Double)?
        for block in column.blocks where block.phase != .ghost {
            let span = blockSpan(block, columnWidth: columnWidth)
            guard span.x <= x, x < span.x + span.width else { continue }
            let distance = max(Double(block.startMinute) - minute, minute - Double(block.endMinute), 0)
            guard distance <= slop, distance < nearest?.distance ?? .infinity else { continue }
            nearest = (block, distance)
        }
        return nearest?.block
    }

    /// The offset a grid opens at: `minute` a third of the way down what is visible between the
    /// insets, kept inside the content, then moved up to the hour that starts there
    /// (`startingAtAnHour`) unless that takes the minute out of sight.
    public func openingOffset(minute: Int, viewportHeight: Double, topInset: Double, bottomInset: Double) -> Double {
        let visible = max(viewportHeight - topInset - bottomInset, 0)
        let wanted = y(minute: Double(minute)) - visible / 3 - topInset
        let kept = clamped(wanted, viewportHeight: viewportHeight, topInset: topInset, bottomInset: bottomInset)
        let atAnHour = startingAtAnHour(kept)
        // At the end of the day the move up could take the minute below what shows; it stays put.
        return y(minute: Double(minute)) <= atAnHour + topInset + visible ? atAnHour : kept
    }

    /// Where a page opens: today with the time now a third down what is visible; any other day
    /// with its first timed event about an hour below the top (the hour before it, at the top,
    /// its label whole), or 07:00 at the top when the page has none. Never on the night before a
    /// day's first event.
    public func openingOffset(for page: MVCalendarGridPage, viewportHeight: Double, bottomInset: Double) -> Double {
        if let now = page.nowMinute {
            return openingOffset(minute: now, viewportHeight: viewportHeight, topInset: 0, bottomInset: bottomInset)
        }
        let top = y(minute: Double(Self.topMinute(of: page))) - Self.edgePadding
        return startingAtAnHour(clamped(top, viewportHeight: viewportHeight, topInset: 0, bottomInset: bottomInset))
    }

    /// What a page does with an event brought into view (`MVCalendarStore.reveal`).
    public enum Reveal: Equatable, Sendable {
        /// The event's day is still being read: asked again when the page changes.
        case waiting
        /// Nothing to scroll: the event shows already with room around it, sits in the all-day
        /// area, or is not drawn on the page (a hidden calendar) once its day is known.
        case inView
        /// The grid's offset that puts the hour before the event at the top, the event about an
        /// hour below it, the way another day's page opens.
        case scroll(Double)
    }

    /// Where the grid stands for the event `key` on `page`, from `offset`: left alone while the
    /// event shows whole with half an hour above and below it, else moved so the hour before it
    /// starts at the top.
    public func reveal(
        _ key: MVEventKey, on page: MVCalendarGridPage, from offset: Double, viewportHeight: Double,
        bottomInset: Double
    ) -> Reveal {
        let blocks = page.columns.flatMap(\.blocks).filter { $0.key == key && $0.phase == .normal }
        guard let first = blocks.min(by: { ($0.day, $0.startMinute) < ($1.day, $1.startMinute) }) else {
            if page.allDay.contains(where: { $0.key == key }) { return .inView }
            return page.columns.contains { $0.known == .loading } ? .waiting : .inView
        }
        let room = hourHeight / 2
        let visible = max(viewportHeight - bottomInset, 0)
        let top = y(minute: Double(first.startMinute)) - room
        let bottom = y(minute: Double(first.endMinute)) + room
        if top >= offset, bottom <= offset + visible { return .inView }
        let wanted = y(minute: Double(max(first.startMinute - 60, 0))) - Self.edgePadding
        let target = startingAtAnHour(
            clamped(wanted, viewportHeight: viewportHeight, topInset: 0, bottomInset: bottomInset))
        return abs(target - offset) < 0.5 ? .inView : .scroll(target)
    }

    /// The hour at the top of a page that does not show today: the hour before its first timed
    /// event starts, or before 08:00 when it has none.
    public static func topMinute(of page: MVCalendarGridPage) -> Int {
        let first = page.columns.flatMap(\.blocks).filter { $0.phase == .normal }.map(\.startMinute).min()
        return max((first ?? 8 * 60) / 60 - 1, 0) * 60
    }

    private func clamped(_ offset: Double, viewportHeight: Double, topInset: Double, bottomInset: Double) -> Double {
        let lowest = -topInset
        let highest = max(contentHeight + bottomInset - viewportHeight, lowest)
        return min(max(offset, lowest), highest)
    }

    /// An opening offset moved up so what shows starts at an hour: its line `edgePadding` under
    /// the edge, its label whole, and every block starting in that hour whole with its title.
    /// An edge anywhere inside an hour hides the label above it and cuts the blocks that hour
    /// started through their titles. It moves up by less than an hour and never past the start.
    func startingAtAnHour(_ offset: Double) -> Double {
        let hour = max(Int((minute(y: offset + Self.edgePadding + 0.001) / 60).rounded(.down)), 0)
        return min(max(y(minute: Double(hour * 60)) - Self.edgePadding, 0), offset)
    }
}

/// One event's block in a day column.
public struct MVCalendarGridBlock: Equatable, Sendable, Identifiable {
    /// The block: tinted with a strong left edge (yours, or accepted), outlined (not answered),
    /// striped (Tentative), pale without the strong edge (marked Free, does not block time).
    public enum Style: Equatable, Sendable {
        case solid
        case outlined
        case striped
        case free
    }

    public enum Phase: Equatable, Sendable {
        case normal
        /// Drawn faded where it was while it is being moved.
        case ghost
        /// Being moved: drawn where it would land, with its new times.
        case lifted
    }

    /// The lifted block and its ghost are one event drawn twice.
    public var id: String { phase == .lifted ? "\(key) lifted" : key.description }
    public let key: MVEventKey
    public let day: MVCalendarDay
    /// The part drawn in this day's column, in minutes from its midnight; never shorter than
    /// `minimumMinutes`, so a short event still shows its title.
    public let startMinute: Int
    public let endMinute: Int
    /// Side by side with what it overlaps: the column within its group and how many there are.
    public let column: Int
    public let columns: Int
    /// Nothing to its right overlaps it, so it reaches the column's right edge.
    public let expandable: Bool
    public let title: String
    /// The second line when the block has room: the place, "Video call", who invited, who
    /// cancelled; the new times while lifted; "Not sent yet" or the refusal for an event on this
    /// phone only.
    public let detail: String?
    public let colorHex: String
    public let style: Style
    public let isStruck: Bool
    /// Over already today.
    public let isDimmed: Bool
    /// Made on this phone and not on the server yet (`isRefused`: the server refused it).
    public let isQueued: Bool
    public let isRefused: Bool
    public let phase: Phase
    /// What VoiceOver says: "Dentist, 15:00 to 15:45, Personal".
    public let accessibilityLabel: String

    public static let minimumMinutes = 20
}

/// One day column of a grid page.
public struct MVCalendarGridColumn: Equatable, Sendable, Identifiable {
    /// What is known of the day: never shown as free unless its month was read.
    public enum Known: Equatable, Sendable {
        case known
        case loading
        /// Offline, and the month was never saved on this phone.
        case notSaved
        case failed
    }

    public var id: MVCalendarDay { day }
    public let day: MVCalendarDay
    public let isToday: Bool
    public let isSelected: Bool
    public let known: Known
    /// Said in the column when its day is not known.
    public let unknownText: String?
    public let blocks: [MVCalendarGridBlock]
    /// The now line's minute, on today's column only.
    public let nowMinute: Int?
}

/// An all-day event, or a timed event's whole days between its first and last, in the all-day area
/// above the grid: one pill across the days it covers on the page, in its lane.
public struct MVCalendarAllDayItem: Equatable, Sendable, Identifiable {
    public var id: MVEventKey { key }
    public let key: MVEventKey
    public let startColumn: Int
    public let endColumn: Int
    public let lane: Int
    public let title: String
    public let colorHex: String
    public let style: MVCalendarGridBlock.Style
    public let isStruck: Bool
    /// One of the phone's own Birthdays: drawn with the gift mark, and a tap opens the person.
    public let isBirthday: Bool
    /// Part of a series: drawn with the repeat mark where the pill has room for it.
    public let repeats: Bool
    /// It runs on before the page's first day or after its last: that end is drawn square.
    public let continuesBefore: Bool
    public let continuesAfter: Bool
    public let accessibilityLabel: String

    /// Where the pill is drawn on a page whose columns are `columnWidth` wide, its lane `rowHeight`
    /// high with `gap` under each pill: exactly across the columns it covers, less a point at
    /// either end, never wider whatever its title. The pill's view takes this frame as given and
    /// fits its words into it.
    public func frame(columnWidth: Double, rowHeight: Double, gap: Double) -> (
        x: Double, y: Double, width: Double, height: Double
    ) {
        let columns = Double(endColumn - startColumn + 1)
        let inset = min(1, columnWidth * columns / 4)
        return (
            columnWidth * Double(startColumn) + inset, rowHeight * Double(lane),
            max(columnWidth * columns - 2 * inset, 0), max(rowHeight - gap, 0)
        )
    }
}

/// Days of a page whose month is not known, next to each other and for the same reason: said once
/// across them, not once per column.
public struct MVCalendarUnknownRun: Equatable, Sendable {
    public let startColumn: Int
    public let endColumn: Int
    public let text: String
    public let isLoading: Bool
}

/// One page of a time grid: its day columns, the all-day area above them, and the now line.
public struct MVCalendarGridPage: Equatable, Sendable {
    public let firstDay: MVCalendarDay
    public let columns: [MVCalendarGridColumn]
    /// Every all-day item of the page, each in its lane; none is left out. How many lanes the area
    /// shows at once is `MVCalendarAllDayArea`'s; the rest scroll inside it.
    public let allDay: [MVCalendarAllDayItem]
    /// The lanes the page's all-day items take.
    public let allDayLaneCount: Int
    public let unknownRuns: [MVCalendarUnknownRun]
    /// "14:02" while today is on the page.
    public let nowText: String?
    public let nowMinute: Int?

    public var days: [MVCalendarDay] { columns.map(\.day) }
}

/// How many lanes of pills the all-day area above a time grid shows at once, in rows; the area
/// is that many measured rows high and scrolls the rest.
///
/// As tall as the page needs, up to three rows; a page needing more shows three and a half, the
/// half row saying there is more to scroll to. Nothing above the grid changes height under the
/// reader: the height follows the page only when the person turns to another one (or a day is
/// chosen elsewhere), and a change arriving while they read only ever grows it, once, when it
/// needs a row the area does not show. While an event is being moved, a page turned by holding it
/// at an edge counts as such a change, so the grid never shifts under the finger.
public struct MVCalendarAllDayArea: Equatable, Sendable {
    /// Rows shown whole before the area scrolls.
    public static let wholeRows = 3

    /// The rows shown, `0` when the page has no all-day item.
    public private(set) var rows: Double = 0

    public init() {}

    /// The rows a page with `lanes` lanes would show on its own.
    public static func rows(lanes: Int) -> Double {
        lanes > wholeRows ? Double(wholeRows) + 0.5 : Double(max(lanes, 0))
    }

    /// The person turned to a page with `lanes` lanes: the area takes its height. Returns whether
    /// it changed.
    @discardableResult
    public mutating func pageTurned(lanes: Int) -> Bool {
        let wanted = Self.rows(lanes: lanes)
        defer { rows = wanted }
        return wanted != rows
    }

    /// The page in view changed while being read (an event arrived, was moved or removed): the
    /// area grows when the page now needs more, and never shrinks. Returns whether it changed.
    @discardableResult
    public mutating func contentChanged(lanes: Int) -> Bool {
        let wanted = max(rows, Self.rows(lanes: lanes))
        defer { rows = wanted }
        return wanted != rows
    }
}

/// A lifted event being dragged, or a new block being placed: where it would land now.
public struct MVCalendarDragPreview: Equatable, Sendable {
    public let key: MVEventKey
    public let start: Date
    public let end: Date
    /// A new block placed on empty time, not an event yet: drawn with this title.
    public let newTitle: String?

    public init(key: MVEventKey, start: Date, end: Date, newTitle: String? = nil) {
        self.key = key
        self.start = start
        self.end = end
        self.newTitle = newTitle
    }
}

/// Everything a grid page is drawn from: the calendar store's buckets and what it knows, events
/// dropped and still being saved, and the event being dragged.
public struct MVCalendarGridInput: Sendable {
    public var days: [MVCalendarDay: [MVCalendarDayEntry]]
    public var events: [MVEventKey: EventInstance]
    public var queued: [MVEventKey: MVQueuedEvent]
    public var calendars: [UUID: MVCalendar]
    public var knownMonths: Set<MVCalendarMonth>
    public var loadingMonths: Set<MVCalendarMonth>
    public var failedMonths: [MVCalendarMonth: MVCalendarStore.Failure]
    public var selectedDay: MVCalendarDay
    public var now: Date
    public var clock: MVCalendarClock
    public var placed: [MVEventKey: MVCalendarOccurrence]
    public var drag: MVCalendarDragPreview?
    /// The phone's own Birthdays, when they are shown.
    public var birthdays: [MVEventKey: MVBirthdayEntry]
    /// The calendars in the server's order, the order of the calendars sheet: a day's all-day
    /// events stand in it.
    public var calendarOrder: [UUID]
    /// The birthdays stand beside their day's number above the grid
    /// (`MVCalendarChrome.birthdaysInDayHeaders`), so the all-day area leaves them out.
    public var birthdaysInHeaders: Bool

    public init(
        days: [MVCalendarDay: [MVCalendarDayEntry]], events: [MVEventKey: EventInstance],
        queued: [MVEventKey: MVQueuedEvent], calendars: [UUID: MVCalendar], knownMonths: Set<MVCalendarMonth>,
        loadingMonths: Set<MVCalendarMonth>, failedMonths: [MVCalendarMonth: MVCalendarStore.Failure],
        selectedDay: MVCalendarDay, now: Date, clock: MVCalendarClock, placed: [MVEventKey: MVCalendarOccurrence] = [:],
        drag: MVCalendarDragPreview? = nil, birthdays: [MVEventKey: MVBirthdayEntry] = [:],
        calendarOrder: [UUID] = [], birthdaysInHeaders: Bool = false
    ) {
        self.birthdays = birthdays
        self.birthdaysInHeaders = birthdaysInHeaders
        self.calendarOrder = calendarOrder
        self.days = days
        self.events = events
        self.queued = queued
        self.calendars = calendars
        self.knownMonths = knownMonths
        self.loadingMonths = loadingMonths
        self.failedMonths = failedMonths
        self.selectedDay = selectedDay
        self.now = now
        self.clock = clock
        self.placed = placed
        self.drag = drag
    }

    /// The calendar store as it is now, with the moves under way.
    @MainActor
    public init(
        store: MVCalendarStore, placed: [MVEventKey: MVCalendarOccurrence] = [:], drag: MVCalendarDragPreview? = nil,
        birthdaysInHeaders: Bool = false
    ) {
        self.init(
            days: store.days, events: store.cache.events,
            queued: Dictionary(store.queue.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first }),
            calendars: Dictionary(store.calendars.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first }),
            knownMonths: Set(store.cache.months.keys), loadingMonths: store.loadingMonths,
            failedMonths: store.failedMonths, selectedDay: store.selectedDay, now: store.now, clock: store.clock,
            placed: placed, drag: drag, birthdays: store.shownBirthdays, calendarOrder: store.calendars.map(\.id),
            birthdaysInHeaders: birthdaysInHeaders)
    }

    public var today: MVCalendarDay { MVWallClock(now, in: clock.timeZone).day }

    /// Whether a day's entry under `key` has something to draw from: an event of the server's, one
    /// waiting on the phone, or a birthday. Nothing else takes a lane or a column.
    public func draws(_ key: MVEventKey) -> Bool {
        events[key] != nil || queued[key] != nil || birthdays[key] != nil
    }
}

/// Builds the grid's pages: what each day column draws, worked out here so the view only places
/// it.
public enum MVCalendarGridBuilder {
    public static func page(firstDay: MVCalendarDay, columns count: Int, input: MVCalendarGridInput)
        -> MVCalendarGridPage
    {
        let pageDays = (0..<count).map { firstDay.adding(days: $0) }
        let (days, landing) = placedDays(pageDays, input: input)
        let today = input.today
        let clock = input.clock
        let nowMinute = MVWallClock(input.now, in: clock.timeZone).minuteOfDay
        let marks = MVCalendarDays.todayMarks(input.days[today] ?? [], now: input.now)

        let columns = pageDays.map { day -> MVCalendarGridColumn in
            let entries = (days[day] ?? []).filter { !$0.segment.isAllDayRow && input.draws($0.occurrence.key) }
            let (known, text) = knownState(day, input: input)
            let blocks =
                known == .known
                ? blocks(entries, landing: landing[day] ?? [], input: input, marks: day == today ? marks : nil) : []
            return MVCalendarGridColumn(
                day: day, isToday: day == today, isSelected: day == input.selectedDay, known: known,
                unknownText: text, blocks: blocks, nowMinute: day == today ? nowMinute : nil)
        }

        let allDay = allDayRow(pageDays, days: days, input: input)
        let showsToday = pageDays.contains(today)
        return MVCalendarGridPage(
            firstDay: firstDay, columns: columns, allDay: allDay,
            allDayLaneCount: allDay.map { $0.lane + 1 }.max() ?? 0, unknownRuns: unknownRuns(columns),
            nowText: showsToday ? clock.time(minuteOfDay: nowMinute) : nil,
            nowMinute: showsToday ? nowMinute : nil)
    }

    /// Neighbouring columns not known for the same reason, as one run each.
    static func unknownRuns(_ columns: [MVCalendarGridColumn]) -> [MVCalendarUnknownRun] {
        var runs: [MVCalendarUnknownRun] = []
        for (index, column) in columns.enumerated() {
            guard let text = column.unknownText else { continue }
            if let last = runs.last, last.endColumn == index - 1, last.text == text {
                runs[runs.count - 1] = MVCalendarUnknownRun(
                    startColumn: last.startColumn, endColumn: index, text: text, isLoading: last.isLoading)
            } else {
                runs.append(
                    MVCalendarUnknownRun(
                        startColumn: index, endColumn: index, text: text, isLoading: column.known == .loading))
            }
        }
        return runs
    }

    /// The page's days with the dropped events where they were dropped; and apart from them,
    /// where the dragged event would land (its own parts stay among the days, as ghosts).
    static func placedDays(_ pageDays: [MVCalendarDay], input: MVCalendarGridInput) -> (
        days: [MVCalendarDay: [MVCalendarDayEntry]], landing: [MVCalendarDay: [MVCalendarDayEntry]]
    ) {
        var days: [MVCalendarDay: [MVCalendarDayEntry]] = [:]
        let moved = Set(input.placed.keys)
        for day in pageDays {
            days[day] = (input.days[day] ?? []).filter { !moved.contains($0.occurrence.key) }
        }
        let timeZone = input.clock.timeZone
        for (day, entries) in MVCalendarDays.bucket(Array(input.placed.values), timeZone: timeZone)
        where days[day] != nil {
            days[day, default: []].append(contentsOf: entries)
        }
        var landing: [MVCalendarDay: [MVCalendarDayEntry]] = [:]
        if let drag = input.drag {
            let occurrence = MVCalendarOccurrence(key: drag.key, start: drag.start, end: drag.end, allDay: false)
            for (day, entries) in MVCalendarDays.bucket([occurrence], timeZone: timeZone) where days[day] != nil {
                landing[day] = entries
            }
        }
        return (days, landing)
    }

    static func knownState(_ day: MVCalendarDay, input: MVCalendarGridInput) -> (MVCalendarGridColumn.Known, String?) {
        let month = day.calendarMonth
        if input.knownMonths.contains(month) { return (.known, nil) }
        let name = input.clock.monthName(month)
        switch input.failedMonths[month] {
        case .unreachable:
            return (.notSaved, "\(name) \(month.year) is not saved on this phone. It loads when there is a connection.")
        case .failed:
            return (.failed, "\(name) \(month.year) could not be loaded.")
        case nil:
            return (.loading, "Loading \(name)…")
        }
    }

    /// Timed parts of one day: side by side where they overlap, the lifted one on top of the rest
    /// and as wide as the column.
    static func blocks(
        _ entries: [MVCalendarDayEntry], landing: [MVCalendarDayEntry], input: MVCalendarGridInput,
        marks: MVTodayMarks?
    ) -> [MVCalendarGridBlock] {
        let draggedKey = input.drag?.key
        let placements = MVCalendarGridLayout.columns(
            entries.map(MVCalendarGridLayout.TimedItem.init), minimumMinutes: MVCalendarGridBlock.minimumMinutes)
        var blocks: [MVCalendarGridBlock] = []
        for entry in entries {
            let placement = placements[entry.occurrence.key]
            let phase: MVCalendarGridBlock.Phase = entry.occurrence.key == draggedKey ? .ghost : .normal
            if let block = block(
                entry, placement: placement, phase: phase, input: input, mark: marks?.marks[entry.occurrence.key])
            {
                blocks.append(block)
            }
        }
        for entry in landing where !entry.segment.isAllDayRow {
            if let block = block(entry, placement: nil, phase: .lifted, input: input, mark: nil) {
                blocks.append(block)
            }
        }
        return blocks
    }

    static func block(
        _ entry: MVCalendarDayEntry, placement: MVCalendarGridLayout.Placement?, phase: MVCalendarGridBlock.Phase,
        input: MVCalendarGridInput, mark: MVTodayMarks.Mark?
    ) -> MVCalendarGridBlock? {
        let key = entry.occurrence.key
        let clock = input.clock
        let start = entry.startMinute
        let end = min(max(entry.endMinute, start + MVCalendarGridBlock.minimumMinutes), 1440)
        let times = "\(clock.time(minuteOfDay: entry.startMinute)) – \(clock.time(minuteOfDay: entry.endMinute))"
        let liftedTimes: String? = {
            guard phase == .lifted else { return nil }
            let from = MVWallClock(entry.occurrence.start, in: clock.timeZone)
            let to = MVWallClock(entry.occurrence.end, in: clock.timeZone)
            return "\(clock.time(minuteOfDay: from.minuteOfDay)) – \(clock.time(minuteOfDay: to.minuteOfDay))"
        }()
        let column = placement?.column ?? 0
        let columns = placement?.columns ?? 1
        let expandable = placement?.expandable ?? true

        if let queued = input.queued[key] {
            let calendar = input.calendars[queued.calendarId]
            let refused: Bool = {
                if case .refused = queued.state { return true }
                return false
            }()
            let title = MVCalendarListBuilder.title(queued.summary)
            return MVCalendarGridBlock(
                key: key, day: entry.day, startMinute: start, endMinute: end, column: column, columns: columns,
                expandable: expandable, title: title, detail: refused ? "Not saved" : "Not sent yet",
                colorHex: calendar.map(CalendarColor.resolve) ?? MVCalendarListBuilder.fallbackColor,
                style: queued.free ? .free : .solid, isStruck: false, isDimmed: false, isQueued: true,
                isRefused: refused, phase: phase,
                accessibilityLabel: label(
                    title, times: times, calendar: calendar, state: refused ? "not saved" : "not sent yet"))
        }
        guard let event = input.events[key] else {
            guard phase == .lifted, let title = input.drag?.newTitle else { return nil }
            return MVCalendarGridBlock(
                key: key, day: entry.day, startMinute: start, endMinute: end, column: 0, columns: 1, expandable: true,
                title: title, detail: liftedTimes, colorHex: MVCalendarListBuilder.fallbackColor, style: .solid,
                isStruck: false, isDimmed: false, isQueued: false, isRefused: false, phase: phase,
                accessibilityLabel: label(title, times: liftedTimes ?? times, calendar: nil, state: nil))
        }
        let look = MVEventLook(event)
        let calendar = input.calendars[event.calendarId]
        let title = MVCalendarListBuilder.title(event.summary)
        let style: MVCalendarGridBlock.Style =
            switch look.presence {
            case .hollow: .outlined
            case .hatched: .striped
            case .solid, .declined: look.free ? .free : .solid
            }
        let words: String? = {
            if look.cancelled { return "cancelled" }
            switch look.presence {
            case .hollow: return "not answered"
            case .hatched: return "tentative"
            case .declined: return "declined"
            case .solid: return look.free ? "free" : nil
            }
        }()
        return MVCalendarGridBlock(
            key: key, day: entry.day, startMinute: start, endMinute: end, column: column, columns: columns,
            expandable: expandable, title: title,
            detail: liftedTimes ?? MVCalendarListBuilder.detailLine(event, look: look).1,
            colorHex: calendar.map(CalendarColor.resolve) ?? MVCalendarListBuilder.fallbackColor, style: style,
            isStruck: look.isStruck, isDimmed: mark == .finished && phase == .normal, isQueued: false, isRefused: false,
            phase: phase,
            accessibilityLabel: label(title, times: liftedTimes ?? times, calendar: calendar, state: words))
    }

    static func label(_ title: String, times: String, calendar: MVCalendar?, state: String?) -> String {
        [title, times.replacingOccurrences(of: " – ", with: " to "), calendar?.displayName, state]
            .compactMap { $0 }.joined(separator: ", ")
    }

    /// The all-day area: every all-day item of the page in a lane, none folded away, birthdays
    /// left to the day headers where they stand there (`birthdaysInHeaders`). An item over
    /// several days is one pill across them and takes its lane before the single days it starts
    /// with, so its lane lines up across the days it covers; items starting on the same day with
    /// the same length stand by `allDayRank`.
    static func allDayRow(
        _ pageDays: [MVCalendarDay], days: [MVCalendarDay: [MVCalendarDayEntry]], input: MVCalendarGridInput
    ) -> [MVCalendarAllDayItem] {
        guard let first = pageDays.first, let last = pageDays.last else { return [] }
        var spans: [MVEventKey: MVCalendarGridLayout.SpanItem] = [:]
        for day in pageDays {
            for entry in days[day] ?? [] where entry.segment.isAllDayRow && input.draws(entry.occurrence.key) {
                let key = entry.occurrence.key
                guard spans[key] == nil, !(input.birthdaysInHeaders && input.birthdays[key] != nil) else { continue }
                // A timed event's all-day part covers only its whole days in between.
                let firstDay = entry.occurrence.allDay ? entry.firstDay : entry.firstDay.adding(days: 1)
                let lastDay = entry.occurrence.allDay ? entry.lastDay : entry.lastDay.adding(days: -1)
                spans[key] = MVCalendarGridLayout.SpanItem(
                    key: key, firstDay: firstDay, lastDay: lastDay, allDay: entry.occurrence.allDay, startMinute: 0)
            }
        }
        let ranks = allDayRank(Array(spans.values), input: input)
        let items = spans.values.map {
            MVCalendarGridLayout.SpanItem(
                key: $0.key, firstDay: $0.firstDay, lastDay: $0.lastDay, allDay: $0.allDay, startMinute: 0,
                rank: ranks[$0.key] ?? 0)
        }
        let lanes = MVCalendarGridLayout.lanes(items, from: first, through: last, maxRows: .max)
        let clock = input.clock
        return items.compactMap { span -> MVCalendarAllDayItem? in
            guard let lane = lanes.lanes[span.key] else { return nil }
            let startColumn = max(span.firstDay, first).days(since: first)
            let endColumn = min(span.lastDay, last).days(since: first)
            let dayCount = span.lastDay.days(since: span.firstDay) + 1
            let range =
                dayCount > 1
                ? "all-day, \(clock.dayTitle(span.firstDay, today: input.today)) to \(clock.dayTitle(span.lastDay, today: input.today))"
                : "all-day"
            let before = span.firstDay < first
            let after = span.lastDay > last
            if let birthday = input.birthdays[span.key] {
                return MVCalendarAllDayItem(
                    key: span.key, startColumn: startColumn, endColumn: endColumn, lane: lane, title: birthday.title,
                    // Free, as in the List: a birthday takes no time of the day.
                    colorHex: MVBirthdayCalendar.colorHex, style: .free, isStruck: false, isBirthday: true,
                    repeats: false, continuesBefore: before, continuesAfter: after,
                    accessibilityLabel: [birthday.title, range, MVBirthdayCalendar.name, birthday.age]
                        .compactMap { $0 }.joined(separator: ", "))
            }
            if let queued = input.queued[span.key] {
                let calendar = input.calendars[queued.calendarId]
                let title = MVCalendarListBuilder.title(queued.summary)
                return MVCalendarAllDayItem(
                    key: span.key, startColumn: startColumn, endColumn: endColumn, lane: lane, title: title,
                    colorHex: calendar.map(CalendarColor.resolve) ?? MVCalendarListBuilder.fallbackColor,
                    style: queued.free ? .free : .solid, isStruck: false, isBirthday: false,
                    repeats: queued.rrule != nil, continuesBefore: before, continuesAfter: after,
                    accessibilityLabel: [title, range, calendar?.displayName, "not sent yet"].compactMap { $0 }
                        .joined(separator: ", "))
            }
            guard let event = input.events[span.key] else { return nil }
            let look = MVEventLook(event)
            let calendar = input.calendars[event.calendarId]
            let title = MVCalendarListBuilder.title(event.summary)
            let style: MVCalendarGridBlock.Style =
                switch look.presence {
                case .hollow: .outlined
                case .hatched: .striped
                case .solid, .declined: look.free ? .free : .solid
                }
            return MVCalendarAllDayItem(
                key: span.key, startColumn: startColumn, endColumn: endColumn, lane: lane, title: title,
                colorHex: calendar.map(CalendarColor.resolve) ?? MVCalendarListBuilder.fallbackColor, style: style,
                isStruck: look.isStruck, isBirthday: false, repeats: look.recurring && !look.cancelled,
                continuesBefore: before, continuesAfter: after,
                accessibilityLabel: [title, range, calendar?.displayName, look.recurring ? "repeats" : nil]
                    .compactMap { $0 }.joined(separator: ", "))
        }
        .sorted { ($0.lane, $0.startColumn, $0.key) < ($1.lane, $1.startColumn, $1.key) }
    }

    /// The order of all-day items that start on one day and cover as much of the page: the
    /// server's events (and those waiting on the phone) first, longer ones before shorter (so in
    /// Day, too, a vacation stands above the day's own events), then by their calendar's place in
    /// the calendars sheet and by title; the phone's Birthdays after every calendar's events, by
    /// title. A day's plans and holidays come before the birthdays a person mostly glances at.
    static func allDayRank(_ spans: [MVCalendarGridLayout.SpanItem], input: MVCalendarGridInput)
        -> [MVEventKey: Int]
    {
        let place = Dictionary(
            input.calendarOrder.enumerated().map { ($0.element, $0.offset) }, uniquingKeysWith: { first, _ in first })
        func order(_ span: MVCalendarGridLayout.SpanItem) -> (Int, Int, Int, String) {
            let key = span.key
            let shorter = -span.lastDay.days(since: span.firstDay)
            if let birthday = input.birthdays[key] { return (1, shorter, 0, birthday.title.lowercased()) }
            if let queued = input.queued[key] {
                return (
                    0, shorter, place[queued.calendarId] ?? .max,
                    MVCalendarListBuilder.title(queued.summary).lowercased()
                )
            }
            guard let event = input.events[key] else { return (2, 0, 0, "") }
            return (
                0, shorter, place[event.calendarId] ?? .max, MVCalendarListBuilder.title(event.summary).lowercased()
            )
        }
        let sorted = spans.map { ($0.key, order($0)) }.sorted {
            ($0.1.0, $0.1.1, $0.1.2, $0.1.3, $0.0) < ($1.1.0, $1.1.1, $1.1.2, $1.1.3, $1.0)
        }
        return Dictionary(uniqueKeysWithValues: sorted.enumerated().map { ($0.element.0, $0.offset) })
    }
}

/// One label of a grid's hour column: an hour at its line, the time now in red, or, while an event
/// is moved or a new one placed, where it would start and end, at the block's edges and outside
/// the finger.
public struct MVCalendarGutterLabel: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case hour
        case now
        case moving
    }

    public let text: String
    public let minute: Int
    public let kind: Kind
}

extension MVCalendarGridBuilder {
    /// The hour column's labels. An hour label too close to the time now or to a moving edge is
    /// left out, and the time now gives way to a moving edge, so no two labels overlap. A moving
    /// event's end is labelled only when it is at least half an hour after its start.
    public static func gutterLabels(
        clock: MVCalendarClock, now: Date, showsNow: Bool, moving: MVCalendarDragPreview?
    ) -> [MVCalendarGutterLabel] {
        let gap = 15
        var moved: [MVCalendarGutterLabel] = []
        if let moving {
            let start = MVWallClock(moving.start, in: clock.timeZone)
            let end = MVWallClock(moving.end, in: clock.timeZone)
            let endMinute = end.day > start.day ? 1440 : end.minuteOfDay
            moved.append(
                MVCalendarGutterLabel(
                    text: clock.time(minuteOfDay: start.minuteOfDay), minute: start.minuteOfDay, kind: .moving))
            if endMinute - start.minuteOfDay >= 30 {
                moved.append(
                    MVCalendarGutterLabel(
                        text: clock.time(minuteOfDay: end.minuteOfDay), minute: endMinute, kind: .moving))
            }
        }
        var taken = moved.map(\.minute)
        var labels: [MVCalendarGutterLabel] = []
        if showsNow {
            let minute = MVWallClock(now, in: clock.timeZone).minuteOfDay
            if !taken.contains(where: { abs($0 - minute) <= gap }) {
                labels.append(MVCalendarGutterLabel(text: clock.time(minuteOfDay: minute), minute: minute, kind: .now))
                taken.append(minute)
            }
        }
        for hour in 0...24 where !taken.contains(where: { abs($0 - hour * 60) <= gap }) {
            labels.append(MVCalendarGutterLabel(text: clock.hourLabel(hour), minute: hour * 60, kind: .hour))
        }
        return labels + moved
    }
}

extension MVCalendarClock {
    /// An hour in a grid's hour column: "08:00", or "8 AM" on a 12-hour phone ("Noon" at 12).
    public func hourLabel(_ hour: Int) -> String {
        if uses24Hour { return String(format: "%02d:00", hour % 24) }
        let shown = hour % 12 == 0 ? 12 : hour % 12
        if hour % 24 == 12 { return "Noon" }
        return "\(shown) \(hour % 24 < 12 ? "AM" : "PM")"
    }
}
