import Foundation
import Observation

/// The calendar as the phone keeps it: events by month around the reader, read in ranges of three
/// months as the List approaches them, kept under Application Support for reading offline, kept
/// current by the live stream, and events made on the phone waiting in a queue until the server
/// accepts them.
///
/// Every day is in one of three states, never mixed up: known with events, known and free, or not
/// known (its month is being read, is not saved while offline, or could not be read).
///
/// The server parts that make this cheaper are not in its contract yet; each has one place here
/// that changes when it arrives:
/// - changes since the last sync, removals included: `revalidate()`, which reads the months near
///   the reader again and leaves the rest to be read when the reader comes back to them;
///
/// An event made on the phone has no reminder ids of the server's until the server accepts it:
/// `MVQueuedEvent` keeps the reminder offsets and the `uid` the phone's own reminder names are made
/// from.
@Observable
@MainActor
public final class MVCalendarStore {
    public enum Failure: Equatable, Sendable {
        /// No network or no server: what the saved copy stands in for.
        case unreachable
        case failed(String)

        init(_ error: Error) {
            self = error.mvIsServerUnreachable ? .unreachable : .failed(error.mvUserMessage)
        }
    }

    /// A position the List owes the reader: one immediate jump to a day, kept until the List has
    /// landed on it for good.
    public struct Jump: Equatable, Sendable {
        public let day: MVCalendarDay
        /// The calendar day changed while the screen was open: a jump the List gives up when the
        /// reader's finger is on it, rather than pulling the list from under them.
        public let isNewDay: Bool
        /// An event brought into view (just added, or "Show in calendar"): its day is the selected
        /// day, and the List brings its row to the top with the day's heading above it where both
        /// fit; the time grids open an hour above it.
        public let reveal: MVEventKey?
        let serial: Int

        init(day: MVCalendarDay, isNewDay: Bool, reveal: MVEventKey? = nil, serial: Int) {
            self.day = day
            self.isNewDay = isNewDay
            self.reveal = reveal
            self.serial = serial
        }
    }

    public private(set) var calendars: [MVCalendar] = []
    public private(set) var links: CalendarLinksOut?
    public private(set) var cache = MVCalendarCache()
    public private(set) var queue: [MVQueuedEvent] = []
    /// What the tab's badge and the menu say; the line above the List is `invitationsLine`.
    public private(set) var invitationCount: Int? {
        didSet {
            // A first count landing after the List drew its rows would push them down by its line,
            // so the line waits for the List's next jump or opening (`showSelectedDayOnce`).
            if oldValue == nil, (invitationCount ?? 0) > 0, hasShownSelectedDay, !cache.months.isEmpty {
                holdsInvitationsLine = true
            }
        }
    }
    /// The first count came after the rows were drawn: its line is not drawn yet.
    private var holdsInvitationsLine = false
    /// The person's defaults for new events (length, calendar, reminder), as last read.
    public private(set) var eventSettings: MVCalendarSettings?
    /// The calendar a new event went to last on this phone (`calendarPicked`).
    public private(set) var lastCalendar: MVLastCalendar?
    public private(set) var span: MVCalendarListSpan
    /// The day the strip marks: follows the reader's finger, or the day a jump went to.
    public private(set) var selectedDay: MVCalendarDay
    /// A day opened from a strip: listed even when free.
    public private(set) var tappedDay: MVCalendarDay?
    public private(set) var jump: Jump?
    /// Months being read now.
    public private(set) var loadingMonths: Set<MVCalendarMonth> = []
    public private(set) var failedMonths: [MVCalendarMonth: Failure] = [:]
    /// Months the server confirmed since the store opened; a known month not in here is shown from
    /// the copy saved on the phone.
    public private(set) var freshMonths: Set<MVCalendarMonth> = []
    /// Known months whose confirmation failed: not asked again until a retry, the network or the
    /// stream coming back, so a List scrolled offline sends nothing.
    private var unconfirmedMonths: Set<MVCalendarMonth> = []
    /// How the last read ended; `nil` after a success.
    public private(set) var lastFailure: Failure?
    public private(set) var hasLoadedCopy = false
    public private(set) var now: Date
    public private(set) var rows: [MVCalendarRow] = []
    /// Every drawn and queued event's part on each day it touches, in List order: what the time
    /// grids and the month view draw, from the same bucketing as the List's rows.
    public private(set) var days: [MVCalendarDay: [MVCalendarDayEntry]] = [:]
    /// The colours of the calendars with an event on each day, for the strips' dots.
    public private(set) var colorsByDay: [MVCalendarDay: [String]] = [:]
    /// The shown Birthdays on each day, by title: the cake beside a day's number in the strips and
    /// the grids' day headers, which stands for them instead of a dot.
    public private(set) var birthdaysByDay: [MVCalendarDay: [MVBirthdayEntry]] = [:]
    public var showsDeclined = false {
        didSet {
            guard showsDeclined != oldValue else { return }
            phonePreferences?.set(showsDeclined, for: .showsDeclined)
            rebuild()
        }
    }
    /// Where this phone's own calendar choices are kept (Show declined events, Birthdays shown);
    /// set once, after which the store starts from what it holds.
    public var phonePreferences: MVCalendarPhonePreferences? {
        didSet {
            guard let phonePreferences else { return }
            if let declined = phonePreferences.value(for: .showsDeclined) { showsDeclined = declined }
            if let birthdays = phonePreferences.value(for: .showsBirthdays) { showsBirthdays = birthdays }
            if let weeks = phonePreferences.value(for: .showsWeekNumbers) { showsWeekNumbers = weeks }
        }
    }
    /// Whether the strips, the month view and Week show week numbers; a choice of this phone.
    public var showsWeekNumbers = true {
        didSet {
            guard showsWeekNumbers != oldValue else { return }
            phonePreferences?.set(showsWeekNumbers, for: .showsWeekNumbers)
        }
    }
    /// Events the person declined while the calendar was open: drawn, struck through, until they
    /// leave the calendar, so a row does not vanish under the answer that hid it.
    public private(set) var keptDeclined: Set<String> = []
    /// Events deleted while their Undo is still offered, or whose delete is on its way: drawn
    /// nowhere, sent to the server once the Undo's time is over (`holdDelete`).
    public private(set) var heldDeletes: Set<MVEventKey> = []
    /// The held deletes as written to the phone, oldest first.
    @ObservationIgnored private var heldRecords: [MVHeldDelete] = []
    /// The held deletes made in this run whose Undo still stands.
    @ObservationIgnored private var heldUndoable: [MVEventKey: MVHeldEventDelete] = [:]
    @ObservationIgnored private var heldSending: Set<MVEventKey> = []
    @ObservationIgnored private var heldLoadTask: Task<Void, Never>?
    @ObservationIgnored private var heldSaveTask: Task<Void, Never>?
    /// The phone's own Birthdays calendar, drawn from the contacts on the phone.
    public private(set) var birthdays: [MVEventKey: MVBirthdayEntry] = [:]
    /// The birthdays drawn: none while Birthdays is hidden.
    public var shownBirthdays: [MVEventKey: MVBirthdayEntry] { showsBirthdays ? birthdays : [:] }
    /// Whether Birthdays is drawn; a choice remembered on this phone, not on the server.
    public var showsBirthdays = true {
        didSet {
            guard showsBirthdays != oldValue else { return }
            phonePreferences?.set(showsBirthdays, for: .showsBirthdays)
            rebuild()
        }
    }
    /// Counts the replies to invitations whose outbox row changed, so an open event page reads
    /// what became of its answer.
    public private(set) var replyRevision = 0
    /// The notes typed into a reply confirmation, by event object: the one being written (kept
    /// through Cancel, a refusal and leaving the page) and the one last sent, which Send again
    /// offers once more. Kept for as long as the app runs.
    public var replyNotes: [UUID: MVReplyNotes] = [:]
    private var birthdayContacts: [ContactResponse] = []

    public let clock: MVCalendarClock

    private let backend: any MVCalendarBackend
    private let storage: any MVCalendarStorage
    private let clockSource: @Sendable () -> Date
    private let saveDelay: Duration
    private var loadTask: Task<Void, Never>?
    private var rangeTasks: [ClosedRange<MVCalendarMonth>: Task<Void, Never>] = [:]
    private var rangesAskedAgain: Set<ClosedRange<MVCalendarMonth>> = []
    private var queueTask: Task<Void, Never>?
    private var calendarsTask: Task<Void, Never>?
    private var queueAskedAgain = false
    private var countTask: Task<Void, Never>?
    private var countAskedAgain = false
    private var saveTask: Task<Void, Never>?
    private var liveToken: MVSubscriptionToken?
    private var wasConnected: Bool?
    private var jumpSerial = 0
    /// The last rebuild drew no event, queued event or birthday at all.
    @ObservationIgnored private var listHeldNothing = true
    private var hasShownSelectedDay = false
    /// Objects a live delete removed, each with the number of changes made here up to it: a read
    /// that left before a removal never brings the removed object back (`readOnce`).
    private var removals: [(serial: Int, objectId: String)] = []
    /// Events made or taken here (an add, an edit, the server's answer for an event's page, a
    /// queued event sent), each with the number of changes up to it: a read that left before one
    /// never drops it or puts an older copy back; the next read decides (`readOnce`).
    private var takes: [(serial: Int, event: EventInstance)] = []
    private var changeSerial = 0
    /// The months the List last asked for: what a revalidation reads first.
    private var nearReader: Set<MVCalendarMonth> = []

    public init(
        backend: any MVCalendarBackend, storage: any MVCalendarStorage, clock: MVCalendarClock,
        now: @escaping @Sendable () -> Date = { Date() }, saveDelay: Duration = .milliseconds(500)
    ) {
        self.backend = backend
        self.storage = storage
        self.clock = clock
        clockSource = now
        self.saveDelay = saveDelay
        let current = now()
        self.now = current
        let today = MVWallClock(current, in: clock.timeZone).day
        selectedDay = today
        span = MVCalendarListSpan(centre: today.calendarMonth)
        rebuild()
    }

    public var today: MVCalendarDay { MVWallClock(now, in: clock.timeZone).day }

    // MARK: - Opening

    /// Opens the copy saved on the phone and starts reading the calendars, the three months from
    /// today and the waiting queue. Returns once the copy is on screen, never waiting for the
    /// server; only the first call does anything.
    public func load() async {
        if let loadTask { return await loadTask.value }
        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            if let copy = await self.storage.loadCopy() {
                self.calendars = copy.calendars
                self.links = copy.links
                self.cache = copy.cache
                // A count the server already gave (the bar's badge reads it before the List opens)
                // is newer than the copy's.
                self.invitationCount = self.invitationCount ?? copy.invitationCount
                self.eventSettings = copy.settings
                self.lastCalendar = self.lastCalendar ?? copy.lastCalendar
            }
            self.queue = await self.storage.loadQueue()
            // Before the copy is drawn: an event deleted before the app last ended never shows.
            await self.loadHeldDeletes()
            self.hasLoadedCopy = true
            self.rebuild()
            self.refreshCalendars()
            self.read(self.span.range(containing: self.today.calendarMonth)!, force: true)
            self.flushQueue()
        }
        loadTask = task
        await task.value
    }

    /// Reads the calendars and the months near the reader again and waits for them.
    public func refresh() async {
        await load()
        failedMonths = [:]
        unconfirmedMonths = []
        await refreshCalendars().value
        await revalidate()
    }

    /// Waits for every read and send under way.
    public func settle() async {
        while let task = rangeTasks.values.first ?? queueTask ?? calendarsTask {
            await task.value
        }
    }

    // MARK: - Reading months

    /// The List asks for the months around the reader (at least two screens either way). A month
    /// not known, or shown from the copy and not confirmed since the store opened, is read with
    /// its range; one whose read failed waits for a retry, the network or the stream coming back.
    public func ensureLoaded(_ months: Set<MVCalendarMonth>) {
        nearReader = months
        for month in months.sorted() where span.contains(month) {
            guard !freshMonths.contains(month), failedMonths[month] == nil, !unconfirmedMonths.contains(month),
                !loadingMonths.contains(month),
                let range = span.range(containing: month)
            else { continue }
            read(range, force: false)
        }
    }

    /// A time grid or the month view shows these months. Those views have no edge, so a month
    /// beyond the List's 24 months moves the span onto them first; then they are read like the
    /// List's months.
    public func show(months: Set<MVCalendarMonth>) {
        guard let first = months.min(), let last = months.max() else { return }
        if !span.contains(first) || !span.contains(last) {
            span = MVCalendarListSpan(centre: first.adding(months: last.months(since: first) / 2))
            failedMonths = [:]
            unconfirmedMonths = []
            rebuild()
        }
        ensureLoaded(months)
    }

    /// Reads the month again after it failed, or after the server said it could not finish it.
    public func retry(_ month: MVCalendarMonth) {
        guard let range = span.range(containing: month) else { return }
        for item in monthsIn(range) {
            failedMonths[item] = nil
            unconfirmedMonths.remove(item)
        }
        rebuild()
        read(range, force: true)
    }

    /// Reads every month of `range`; a read already under way for it is followed by one more. A
    /// forced read also makes every overlapping read under way go again, so an answer that left
    /// the server before a change cannot land after the one that saw it.
    private func read(_ range: ClosedRange<MVCalendarMonth>, force: Bool) {
        if force {
            for running in rangeTasks.keys where running != range && running.overlaps(range) {
                rangesAskedAgain.insert(running)
            }
        }
        if rangeTasks[range] != nil {
            if force { rangesAskedAgain.insert(range) }
            return
        }
        let months = monthsIn(range)
        loadingMonths.formUnion(months)
        rebuild()
        rangeTasks[range] = Task { @MainActor [weak self] in
            guard let self else { return }
            repeat {
                self.rangesAskedAgain.remove(range)
                await self.readOnce(range)
            } while self.rangesAskedAgain.contains(range)
            self.rangeTasks[range] = nil
            if self.rangeTasks.isEmpty {
                self.removals = []
                self.takes = []
            }
            self.loadingMonths.subtract(months)
            self.rebuild()
        }
    }

    private func readOnce(_ range: ClosedRange<MVCalendarMonth>) async {
        let months = monthsIn(range)
        let sentAfter = changeSerial
        do {
            var answer = try await backend.events(
                from: range.lowerBound, through: range.upperBound, timeZone: clock.timeZone)
            // An answer that left the server before a live delete still holds the deleted event;
            // applied, it would bring the row back until the confirming read lands.
            let removedSince = Set(removals.filter { $0.serial > sentAfter }.map(\.objectId))
            if !removedSince.isEmpty {
                answer.events.removeAll { removedSince.contains(MVEventKey($0).objectId) }
            }
            cache.apply(answer, for: range, at: clockSource(), timeZone: clock.timeZone)
            // An event made or taken after the read left is newer than anything it holds.
            for taken in takes where taken.serial > sentAfter {
                cache.upsert(taken.event, timeZone: clock.timeZone)
            }
            freshMonths.formUnion(months)
            for month in months { failedMonths[month] = nil }
            unconfirmedMonths.subtract(months)
            lastFailure = nil
            saveSoon()
        } catch {
            guard !error.mvIsCancellation else { return }
            let failure = Failure(error)
            lastFailure = failure
            // A month already known keeps showing what the phone has; only an unknown month says
            // why it is empty.
            for month in months {
                if cache.isKnown(month) {
                    unconfirmedMonths.insert(month)
                } else {
                    failedMonths[month] = failure
                }
            }
        }
        rebuild()
    }

    private func monthsIn(_ range: ClosedRange<MVCalendarMonth>) -> [MVCalendarMonth] {
        var months: [MVCalendarMonth] = []
        var month = range.lowerBound
        while month <= range.upperBound {
            months.append(month)
            month = month.adding(months: 1)
        }
        return months
    }

    /// Reads exactly these months, in runs of consecutive ones: what a live change asks for.
    private func reread(_ months: Set<MVCalendarMonth>) {
        let sorted = months.filter { span.contains($0) }.sorted()
        var index = 0
        while index < sorted.count {
            var end = index
            while end + 1 < sorted.count, sorted[end + 1] == sorted[end].adding(months: 1),
                sorted[end + 1].months(since: sorted[index]) < MVCalendarListSpan.rangeMonths
            {
                end += 1
            }
            read(sorted[index]...sorted[end], force: true)
            index = end + 1
        }
    }

    /// What the server changed while the phone was not listening. The months near the reader are
    /// read again now; every other known month counts as unconfirmed and is read again when the
    /// reader comes back to it.
    public func revalidate() async {
        freshMonths = []
        let todayRange = span.range(containing: today.calendarMonth).map(monthsIn) ?? []
        reread(nearReader.union(todayRange).filter { cache.isKnown($0) || failedMonths[$0] != nil })
        await settle()
    }

    /// Reads the calendars, their address links and the invitation count; one read at a time.
    @discardableResult
    private func refreshCalendars() -> Task<Void, Never> {
        if let calendarsTask { return calendarsTask }
        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.readCalendars()
            self.calendarsTask = nil
        }
        calendarsTask = task
        return task
    }

    private func readCalendars() async {
        // The count is asked beside the directory, not after it, so on a first start it usually
        // lands before the months the List draws.
        async let count = try? backend.openInvitationCount()
        do {
            async let calendars = backend.calendars()
            async let links = backend.calendarLinks()
            let (fetched, fetchedLinks) = try await (calendars, links)
            self.calendars = fetched
            self.links = fetchedLinks
        } catch {
            if !error.mvIsCancellation { lastFailure = Failure(error) }
        }
        if let count = await count { invitationCount = count }
        if let settings = try? await backend.calendarSettings() { eventSettings = settings }
        rebuild()
        saveSoon()
    }

    // MARK: - Moving around

    /// The reader's own finger moved the List onto `day`: the strip follows, nothing else moves.
    public func follow(_ day: MVCalendarDay) {
        guard day != selectedDay else { return }
        selectedDay = day
    }

    /// A day tapped in a strip: selected, listed even when free, and jumped to. A day beyond the
    /// List's edge moves the List's 24 months onto it.
    public func open(_ day: MVCalendarDay) {
        tappedDay = day
        go(to: day)
    }

    /// The strip swiped a week (or, open, a month) sideways: the same weekday there.
    public func shift(days: Int) {
        go(to: selectedDay.adding(days: days))
    }

    /// The open month strip swiped sideways: the same day of the month there, or the month's last.
    public func shift(months: Int) {
        let month = selectedDay.calendarMonth.adding(months: months)
        let day = min(selectedDay.day, MVCalendarDay.daysIn(year: month.year, month: month.month))
        go(to: MVCalendarDay(year: month.year, month: month.month, day: day))
    }

    /// The List opens on the selected day, once per store: coming back to the screen keeps where
    /// the reader was.
    public func showSelectedDayOnce() {
        holdsInvitationsLine = false
        guard !hasShownSelectedDay else { return }
        hasShownSelectedDay = true
        go(to: selectedDay)
    }

    public func goToToday() {
        tappedDay = nil
        go(to: today)
    }

    private func go(to day: MVCalendarDay, isNewDay: Bool = false, reveal: MVEventKey? = nil) {
        selectedDay = day
        if !span.contains(day) || (day == today && span.centre != today.calendarMonth) {
            span = MVCalendarListSpan(centre: day.calendarMonth)
            failedMonths = [:]
            unconfirmedMonths = []
            _ = placeBirthdays()
        }
        jumpSerial += 1
        jump = Jump(day: day, isNewDay: isNewDay, reveal: reveal, serial: jumpSerial)
        // The List moves anyway: a line that waited is drawn with it.
        holdsInvitationsLine = false
        rebuild()
        if let range = span.range(containing: day.calendarMonth), !freshMonths.contains(day.calendarMonth) {
            read(range, force: false)
        }
    }

    /// An event on `day` is brought into view (added from the quick sheet or the form): its day is
    /// selected, so the strip, the title and the List agree, and the List shows its row
    /// (`MVCalendarListGeometry.offsetY(revealing:)`). An open quick sheet keeps the day it opened
    /// with as its own default. A day beyond the List's edge moves the List's 24 months onto it.
    public func reveal(_ key: MVEventKey, on day: MVCalendarDay) {
        go(to: day, reveal: key)
    }

    /// "Show in calendar" on an event's page: its day opened as from a strip (listed even when the
    /// event itself is not drawn), and the event brought into view.
    public func show(_ key: MVEventKey, on day: MVCalendarDay) {
        tappedDay = day
        go(to: day, reveal: key)
    }

    /// The List landed on the jump's day for good.
    public func jumpLanded(_ landed: Jump) {
        if jump == landed { jump = nil }
    }

    /// A gesture took the reader elsewhere before the jump could land.
    public func cancelJump() {
        jump = nil
    }

    /// The clock moved on: the now line, the pills and what is over today follow it. On a new
    /// calendar day the List goes to today, the way it opens, instead of staying on the day left
    /// yesterday; called while the screen shows and when the app comes back to the front.
    public func tick() {
        let current = clockSource()
        let before = MVWallClock(now, in: clock.timeZone)
        let after = MVWallClock(current, in: clock.timeZone)
        now = current
        if after.day != before.day {
            tappedDay = nil
            go(to: after.day, isNewDay: true)
        } else if after != before {
            rebuild()
        }
    }

    // MARK: - What the screen shows

    /// The calendars the List draws, and which address each answers invitations as.
    public var drawRules: MVCalendarDrawRules {
        MVCalendarDrawRules(calendars: calendars, links: links, showsDeclined: showsDeclined, kept: keptDeclined)
    }

    /// Rebuilt after every change: the rows and the strips' dots come from one bucketing of the
    /// drawn events and the queued ones.
    private func rebuild() {
        let rules = drawRules
        let drawn = cache.events.values.filter { rules.draws($0) && !heldDeletes.contains($0.id) }
        let queuedByKey = Dictionary(queue.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
        let shownBirthdays = self.shownBirthdays
        let occurrences =
            drawn.map(MVCalendarOccurrence.init) + queue.map(\.occurrence) + shownBirthdays.values.map(\.occurrence)
        let days = MVCalendarDays.bucket(occurrences, timeZone: clock.timeZone)
        if days != self.days { self.days = days }
        // A List holding nothing keeps no row to stand by. Filled again (a server letting
        // MailVerdict in again, a calendar shown again) it goes back to the selected day, never to
        // wherever its offset lands in the new rows, 24 months back at worst.
        let holdsNothing = occurrences.isEmpty
        if listHeldNothing, !holdsNothing, hasShownSelectedDay, jump == nil {
            jumpSerial += 1
            jump = Jump(day: selectedDay, isNewDay: false, serial: jumpSerial)
        }
        listHeldNothing = holdsNothing
        let calendarsById = Dictionary(calendars.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let built = MVCalendarListBuilder.rows(
            MVCalendarListInput(
                days: days, events: cache.events, queued: queuedByKey, calendars: calendarsById,
                knownMonths: Set(cache.months.keys),
                failedMonths: failedMonths, span: span, now: now, tappedDay: tappedDay, clock: clock,
                truncatedMonths: Set(cache.months.filter(\.value.truncated).keys), birthdays: shownBirthdays))
        // Assigned only when different: an unchanged List is never redrawn.
        if built != rows { rows = built }
        // In the order of the calendars, not of the day's events: a calendar's dot keeps its place
        // from one day to the next.
        let position = Dictionary(
            calendars.enumerated().map { ($0.element.id, $0.offset) }, uniquingKeysWith: { first, _ in first })
        let colors = days.mapValues { entries in
            entries.compactMap { entry -> UUID? in
                queuedByKey[entry.occurrence.key]?.calendarId ?? cache.events[entry.occurrence.key]?.calendarId
            }
            .sorted { (position[$0] ?? .max) < (position[$1] ?? .max) }
            .compactMap { calendarsById[$0].map(CalendarColor.resolve) }
        }
        if colors != colorsByDay { colorsByDay = colors }
        let birthdays = Dictionary(grouping: shownBirthdays.values, by: \.day)
            .mapValues { $0.sorted { ($0.title, $0.key) < ($1.title, $1.key) } }
        if birthdays != birthdaysByDay { birthdaysByDay = birthdays }
    }

    /// Known with events, known and free, or not known: the one answer the List and the strips
    /// draw a day by.
    public func dayState(_ day: MVCalendarDay) -> MVCalendarDayState {
        guard cache.isKnown(day.calendarMonth) else { return .notKnown }
        return (colorsByDay[day] ?? []).isEmpty && birthdaysByDay[day] == nil ? .free : .events
    }

    public var strip: MVCalendarStripBuilder {
        MVCalendarStripBuilder(
            today: today, selectedDay: selectedDay, firstWeekday: clock.firstWeekday,
            knownMonths: Set(cache.months.keys), colorsByDay: colorsByDay, birthdaysByDay: birthdaysByDay)
    }

    /// "December", or "January 2027" away from the current year: the month the strip shows.
    public var title: (month: String, year: String?) { title(of: selectedDay.calendarMonth) }

    /// The month the List's title names, given the month of its top row: that month, except while
    /// a jump is owed (the List is about to go to the selected day) or while the selected day's
    /// month is not known (being read, or not saved offline). The List cannot bring such a day to
    /// its top, since nothing of its month is listed, so the title names the month the strip shows
    /// instead of the last month above it. So does a List at its end with the selected day's row in
    /// view (`selectedShownAtEnd`): a day in the last screenful can never reach the top.
    public func listMonthInView(top: MVCalendarMonth?, selectedShownAtEnd: Bool = false) -> MVCalendarMonth {
        let selected = selectedDay.calendarMonth
        // A jump still owed: the List has not moved yet, and its top row is the old place's.
        guard let top, jump == nil, cache.isKnown(selected), !selectedShownAtEnd else { return selected }
        return top
    }

    /// A month's name for the top of the screen, the year added away from the current one.
    public func title(of month: MVCalendarMonth) -> (month: String, year: String?) {
        (clock.monthName(month), month.year == today.year ? nil : String(month.year))
    }

    /// "4 invitations wait for you"; `nil` when nothing waits, the server cannot say, or the first
    /// count came after the List's rows were drawn and waits for the List to move.
    public var invitationsLine: String? {
        guard !holdsInvitationsLine, let invitationCount, invitationCount > 0 else { return nil }
        return invitationCount == 1 ? "1 invitation waits for you" : "\(invitationCount) invitations wait for you"
    }

    /// A calendar's first read from its server is still under way: events appear as they arrive.
    public var isFirstSyncRunning: Bool {
        calendars.contains { $0.isEnabled && $0.holdsEvents && !$0.initialSyncDone }
    }

    /// Nothing is known and the first read failed: the whole screen says so, with Try again.
    public var blockingFailure: Failure? {
        guard cache.months.isEmpty, loadingMonths.isEmpty, hasLoadedCopy else { return nil }
        return lastFailure
    }

    /// When the months on screen were last confirmed, for the offline capsule: set only while the
    /// server cannot be reached and what shows came from the copy.
    public var savedCopyAt: Date? {
        guard lastFailure == .unreachable else { return nil }
        return cache.months.filter { !freshMonths.contains($0.key) }.map(\.value.savedAt).max()
    }

    /// When `month` was last read from the server, while the server cannot be reached: what the
    /// offline capsule says about the month in view. `nil` online, and for a month not on the
    /// phone, which says so itself.
    public func offlineSavedAt(_ month: MVCalendarMonth) -> Date? {
        guard lastFailure == .unreachable else { return nil }
        return cache.months[month]?.savedAt
    }

    /// How many events wait on this phone for the server (a refused one does not wait).
    public var waitingCount: Int {
        queue.filter { $0.state == .waiting }.count
    }

    /// A read failed for another reason than the server being unreachable, over a List that shows
    /// what the phone has: that it failed, and, when the month in view's own read is the one that
    /// failed, when its copy was saved, in the offline capsule's form ("Could not refresh · copy
    /// from 13:48"); "Could not refresh" alone when the month in view is not the one.
    public func refreshFailureLine(for month: MVCalendarMonth) -> String? {
        guard case .failed = lastFailure, !cache.months.isEmpty else { return nil }
        let ownReadFailed = unconfirmedMonths.contains(month)
        return MVCalendarCapsule.refreshFailed(
            savedAt: ownReadFailed ? cache.months[month]?.savedAt : nil, clock: clock, today: today)
    }

    /// The server could not be reached on the last read, while the network path may be up: what
    /// the offline capsule names when the phone itself reports no problem.
    public var isServerUnreachable: Bool { lastFailure == .unreachable }

    public func event(_ key: MVEventKey) -> EventInstance? { cache.events[key] }

    /// Where a tap on a List row goes: a birthday opens the person's page, anything else the
    /// event's.
    public func destination(for key: MVEventKey) -> Route {
        MVBirthdayCalendar.contactId(of: key).map { .person(.contact($0)) } ?? .calendarEvent(key)
    }

    /// The event the server holds under `uid`, as the phone's copy has it: an event made here
    /// that the queue has sent.
    public func event(uid: String) -> EventInstance? {
        cache.events.values.first { $0.uid == uid }
    }

    public func queued(_ key: MVEventKey) -> MVQueuedEvent? { queue.first { $0.key == key } }

    public func queued(uid: String) -> MVQueuedEvent? { queue.first { $0.uid == uid } }

    public func calendar(_ id: UUID) -> MVCalendar? { calendars.first { $0.id == id } }

    /// The server's answer for one event, read by its page: it replaces the copy every known month
    /// holds, so the List shows what the page shows.
    public func take(_ event: EventInstance) {
        guard cache.events[event.id] != event else { return }
        upsertTaken(event)
        rebuild()
        saveSoon()
    }

    /// Places an event made or taken here, remembered against every read still on its way.
    private func upsertTaken(_ event: EventInstance) {
        cache.upsert(event, timeZone: clock.timeZone)
        guard !rangeTasks.isEmpty else { return }
        changeSerial += 1
        takes.removeAll { $0.event.id == event.id }
        takes.append((changeSerial, event))
    }

    /// An event gone here: no read still on its way brings back what was taken of it.
    private func forgetTaken(_ matches: (MVEventKey) -> Bool) {
        takes.removeAll { matches($0.event.id) }
    }

    /// The server says this event no longer exists: it leaves the List at once, before the months
    /// are read again.
    public func forget(_ key: MVEventKey) {
        guard cache.events[key] != nil else { return }
        forgetTaken { $0 == key }
        cache.remove(key)
        rebuild()
        saveSoon()
    }

    // MARK: - The person's own side

    /// A calendar as the server answered a change of it, or a new one: in place, so the sheet,
    /// the List and the strips show it at once.
    public func take(_ calendar: MVCalendar) {
        if let index = calendars.firstIndex(where: { $0.id == calendar.id }) {
            guard calendars[index] != calendar else { return }
            calendars[index] = calendar
        } else {
            calendars.append(calendar)
        }
        rebuild()
        saveSoon()
    }

    // MARK: - Deletes held for their Undo

    /// Takes a single event without guests off every view at once and keeps its delete on the
    /// phone. The delete is sent once `window` has passed, unless the answer's `undo()` comes
    /// first; at once when the app leaves the screen (`sendHeldDeletes`), where Undo ends; and on
    /// the next start when the app was closed before either (`sendLeftoverDeletes`), so what the
    /// person deleted is deleted. `undoEnds` runs when the delete goes before its time; a delete
    /// the server refuses brings the event back and is said through `failed`.
    public func holdDelete(
        _ event: EventInstance, after window: Duration, failed: @escaping @MainActor (String) -> Void,
        undoEnds: @escaping @MainActor () -> Void = {}
    ) -> MVHeldEventDelete {
        let record = MVHeldDelete(
            key: event.id, objectId: event.objectId, title: MVCalendarListBuilder.title(event.summary))
        let held = MVHeldEventDelete(record: record, calendarStore: self, failed: failed, undoEnds: undoEnds)
        heldRecords.removeAll { $0.key == record.key }
        heldRecords.append(record)
        heldUndoable[record.key] = held
        if heldDeletes.insert(record.key).inserted { rebuild() }
        saveHeldDeletes()
        held.sending = Task { @MainActor [weak self] in
            try? await Task.sleep(for: window)
            guard !Task.isCancelled, let self else { return }
            _ = await self.sendHeld(record.key)
        }
        return held
    }

    /// Undo before the delete was sent: nothing is sent and the event is drawn again. Whether it
    /// was in time.
    func undoHeld(_ held: MVHeldEventDelete) -> Bool {
        guard heldUndoable[held.key] === held else { return false }
        heldUndoable[held.key] = nil
        held.sending?.cancel()
        heldRecords.removeAll { $0.key == held.key }
        saveHeldDeletes()
        if heldDeletes.remove(held.key) != nil { rebuild() }
        return true
    }

    /// The app leaves the screen: Undo ends, and every held delete is sent now. Waits for the
    /// answers and for the phone's record of them. A refusal of a delete made in this run is said
    /// where it was made; the others' refusals are the answer, for the app to say.
    public func sendHeldDeletes() async -> [String] {
        await sendHeld(where: { _ in true })
    }

    /// The app starts, or comes back to the screen: the deletes held when it last ended are sent;
    /// one whose Undo still stands in this run keeps it.
    public func sendLeftoverDeletes() async -> [String] {
        await sendHeld(where: { [heldUndoable] in heldUndoable[$0] == nil })
    }

    private func sendHeld(where chosen: (MVEventKey) -> Bool) async -> [String] {
        // The copy first: a delete changes it, and a copy written before the saved one was read
        // would replace the saved months with nothing.
        await load()
        var failures: [String] = []
        for record in heldRecords where chosen(record.key) {
            if let failure = await sendHeld(record.key) { failures.append(failure) }
        }
        await heldSaveTask?.value
        return failures
    }

    /// Sends one held delete and waits for the server's answer; one already gone from the server
    /// counts as deleted. A refusal, or no answer at all, draws the event again and names it: the
    /// answer is that sentence when no one in this run is there to say it.
    private func sendHeld(_ key: MVEventKey) async -> String? {
        guard let record = heldRecords.first(where: { $0.key == key }), heldSending.insert(key).inserted else {
            return nil
        }
        let undoable = heldUndoable.removeValue(forKey: key)
        undoable?.undoEnds()
        var failure: String?
        do {
            try await delete(key, objectId: record.objectId, EventDeleteRequest(notify: false))
        } catch  where (error as? MVError)?.statusCode == 404 {
            forget(key)
        } catch {
            let why =
                error.mvIsServerUnreachable
                ? "The server cannot be reached. Delete it again when you are online." : error.mvUserMessage
            failure = "Not deleted: \(record.title). \(why)"
        }
        heldSending.remove(key)
        heldRecords.removeAll { $0.key == key }
        saveHeldDeletes()
        if heldDeletes.remove(key) != nil { rebuild() }
        guard let failure else { return nil }
        if let undoable {
            undoable.failed(failure)
            return nil
        }
        return failure
    }

    /// Reads the deletes held when the app last ended, once, and hides their events.
    private func loadHeldDeletes() async {
        if let heldLoadTask { return await heldLoadTask.value }
        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            let saved = await self.storage.loadHeldDeletes()
            let made = Set(self.heldRecords.map(\.key))
            self.heldRecords = saved.filter { !made.contains($0.key) } + self.heldRecords
            let hidden = self.heldDeletes.union(saved.map(\.key))
            if hidden != self.heldDeletes {
                self.heldDeletes = hidden
                self.rebuild()
            }
        }
        heldLoadTask = task
        await task.value
    }

    /// One write at a time, each of the deletes held when it runs, after the saved ones were read
    /// so a new hold never writes over them.
    private func saveHeldDeletes() {
        let previous = heldSaveTask
        heldSaveTask = Task { @MainActor [weak self] in
            await previous?.value
            guard let self else { return }
            await self.loadHeldDeletes()
            await self.storage.saveHeldDeletes(self.heldRecords)
        }
    }

    /// What the phone's own reminders are made from: an event whose delete is held reminds of
    /// nothing.
    public var remindableEvents: [EventInstance] {
        cache.events.values.filter { !heldDeletes.contains($0.id) }
    }

    /// The person declined this event here: it stays drawn, struck through, until they leave the
    /// calendar.
    public func keepDeclined(objectId: UUID) {
        guard keptDeclined.insert(objectId.uuidString.lowercased()).inserted else { return }
        rebuild()
    }

    /// Whether the calendar is still where the person is when `top` is the screen above it: a page
    /// opened from the calendar (an event, a person, a calendar's page, its lists) keeps them in it.
    public static func staysInCalendar(top: Route?) -> Bool {
        switch top {
        case .calendarEvent, .calendarPage, .calendarInvitations, .calendarSearch, .calendarSettings, .person:
            return true
        default:
            return false
        }
    }

    /// The person left the calendar: what they declined meanwhile is hidden like any declined event.
    public func leftCalendar() {
        guard !keptDeclined.isEmpty else { return }
        keptDeclined = []
        rebuild()
    }

    /// Draws Birthdays from the contacts on the phone, for the years the List can reach.
    public func setBirthdays(from contacts: [ContactResponse]) {
        birthdayContacts = contacts
        if placeBirthdays() { rebuild() }
    }

    /// Draws Birthdays from the address book on the phone, then again once its read from the server
    /// has ended: `load()` returns with the saved copy, before the server's answer, so a screen
    /// opened ahead of that read would otherwise keep a book without the birthdays.
    public func feedBirthdays(from book: MVContactsStore) async {
        setBirthdays(from: book.contacts)
        await book.load()
        setBirthdays(from: book.contacts)
        await book.settle()
        setBirthdays(from: book.contacts)
    }

    /// Places the birthdays in the years of the List's span; whether anything changed.
    private func placeBirthdays() -> Bool {
        let entries = MVBirthdayCalendar.entries(birthdayContacts, years: span.first.year...span.last.year)
        let byKey = Dictionary(entries.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
        guard byKey != birthdays else { return false }
        birthdays = byKey
        return true
    }

    // MARK: - The queue

    /// Keeps an event made on the phone: written to the phone before anything is sent, then sent
    /// when the server can be reached. An event with guests is never queued.
    public func enqueue(_ event: MVQueuedEvent) async {
        var event = event
        event.state = .waiting
        queue.removeAll { $0.uid == event.uid }
        queue.append(event)
        await storage.saveQueue(queue)
        rebuild()
        flushQueue()
    }

    /// The person let a refused event go.
    public func discardQueued(uid: String) async {
        queue.removeAll { $0.uid == uid }
        await storage.saveQueue(queue)
        rebuild()
    }

    /// Sends every waiting event in order, one at a time; stops at the first that cannot reach the
    /// server. A request while sending asks for one more pass after it.
    @discardableResult
    public func flushQueue() -> Task<Void, Never> {
        if let queueTask {
            queueAskedAgain = true
            return queueTask
        }
        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            repeat {
                self.queueAskedAgain = false
                await self.sendWaiting()
            } while self.queueAskedAgain
            self.queueTask = nil
        }
        queueTask = task
        return task
    }

    private func sendWaiting() async {
        for entry in queue where entry.state == .waiting {
            do {
                let created = try await backend.createEvent(entry.request)
                // The server's copy first, so a page following the event never finds it in neither
                // place while the queue is written.
                upsertTaken(created)
                queue.removeAll { $0.uid == entry.uid }
                rebuild()
                await storage.saveQueue(queue)
                saveSoon()
            } catch {
                if error.mvIsCancellation || error.mvIsServerUnreachable { return }
                let mvError = error as? MVError
                guard let status = mvError?.statusCode, (400..<500).contains(status), mvError?.endsSession != true
                else {
                    // Not an answer about this event (no answer at all, a server fault, a sign-in to
                    // renew): it keeps waiting for the next pass.
                    return
                }
                guard let index = queue.firstIndex(where: { $0.uid == entry.uid }) else { continue }
                queue[index].state = .refused(reason: error.mvUserMessage)
                await storage.saveQueue(queue)
                rebuild()
            }
        }
    }

    // MARK: - Writing

    /// The calendars a new event can go to, in the server's order.
    public var writableCalendars: [MVCalendar] {
        calendars.filter { $0.isEnabled && $0.holdsEvents && !$0.readOnly }
    }

    /// The calendars an existing event can be in: its own, and the writable ones of the same calendar
    /// account. The server refuses the others, since another account means another sign-in.
    public func calendars(forEventIn calendarId: UUID) -> [MVCalendar] {
        guard let own = calendar(calendarId) else { return [] }
        let choices = writableCalendars.filter { $0.davAccountId == own.davAccountId }
        return choices.contains { $0.id == own.id } ? choices : [own] + choices
    }

    /// Creates an event on the server and shows it at once: a single event from the answer, a
    /// series by reading the known months again (the answer names only its first occurrence).
    @discardableResult
    public func create(_ request: EventCreateRequest) async throws -> EventInstance {
        let created = try await backend.createEvent(request)
        applyWritten(created)
        return created
    }

    /// Changes an event on the server and shows the answer at once. A change of a whole series,
    /// or of a time, can move occurrences anywhere, so the months holding the object are read
    /// again as well.
    @discardableResult
    public func update(_ key: MVEventKey, objectId: UUID, _ request: EventUpdateRequest) async throws -> EventInstance {
        let updated = try await backend.updateEvent(objectId: objectId, request)
        if request.scope == .this || !updated.isRecurring {
            if updated.id != key {
                forgetTaken { $0 == key }
                cache.remove(key)
            }
            applyWritten(updated)
        } else {
            reread(Set(cache.months.keys))
        }
        return updated
    }

    /// Deletes an event, or one occurrence with `scope` `this`, on the server; it leaves the List
    /// at once, and a read that left before the delete cannot bring it back.
    /// Answers who the server says it mailed a cancellation to, `nil` when it did not say.
    @discardableResult
    public func delete(_ key: MVEventKey, objectId: UUID, _ request: EventDeleteRequest?) async throws
        -> EventMailOut?
    {
        let mailed = try await backend.deleteEvent(objectId: objectId, request)
        let months = Set(cache.months.filter { $0.value.keys.contains(key) }.map(\.key))
        changeSerial += 1
        if request?.scope == .this {
            forgetTaken { $0 == key }
            cache.remove(key)
        } else {
            removals.append((changeSerial, objectId.uuidString.lowercased()))
            forgetTaken { $0.objectId == objectId.uuidString.lowercased() }
            cache.removeObject(objectId)
        }
        rebuild()
        saveSoon()
        reread(months)
        return mailed
    }

    /// One event or occurrence (`recurrenceId` `nil`: a series as a whole) as the server has it
    /// now.
    public func fetch(objectId: UUID, recurrenceId: String?) async throws -> EventInstance {
        try await backend.event(objectId: objectId, recurrenceId: recurrenceId, timeZone: clock.timeZone)
    }

    private func applyWritten(_ event: EventInstance) {
        if event.isRecurring {
            reread(Set(cache.months.keys))
            return
        }
        upsertTaken(event)
        rebuild()
        saveSoon()
    }

    /// One read at a time: a burst of changed events (a sync bringing hundreds) asks once more
    /// after the read under way, not once per event. Works before `load()` too, for the Calendar
    /// tab's badge; the copy is written only once it was read, so an early count never replaces
    /// the saved months with an empty copy.
    public func refreshInvitationCount() {
        if countTask != nil {
            countAskedAgain = true
            return
        }
        countTask = Task { @MainActor [weak self] in
            guard let self else { return }
            repeat {
                self.countAskedAgain = false
                if let count = try? await self.backend.openInvitationCount(), count != self.invitationCount {
                    self.invitationCount = count
                    if self.hasLoadedCopy { self.saveSoon() }
                }
            } while self.countAskedAgain
            self.countTask = nil
        }
    }

    /// The invitations list's own count, computed from the items it draws: the line and the badge
    /// then say the number opening the list shows.
    public func takeInvitationCount(_ count: Int) {
        guard count != invitationCount else { return }
        invitationCount = count
        if hasLoadedCopy { saveSoon() }
    }

    /// The person's defaults for new events as the settings screen last read or wrote them.
    public func takeEventSettings(_ settings: MVCalendarSettings) {
        guard settings != eventSettings else { return }
        eventSettings = settings
        if hasLoadedCopy { saveSoon() }
    }

    /// What a new event starts with on this phone: the quick sheet, the form and the calendars
    /// sheet's "New events go here" all read this one answer.
    public var newEventDefaults: MVNewEventDefaults {
        MVNewEventDefaults(writable: writableCalendars, last: lastCalendar, settings: eventSettings)
    }

    /// A new event went to `id`: the next one starts there too, until the default calendar setting
    /// changes.
    public func calendarPicked(_ id: UUID) {
        let picked = MVLastCalendar(id: id, defaultWhenPicked: eventSettings?.defaultCalendarId)
        guard picked != lastCalendar else { return }
        lastCalendar = picked
        if hasLoadedCopy { saveSoon() }
    }

    /// The person picked the default calendar setting's own calendar: new events go there again.
    public func forgetCalendarPick() {
        guard lastCalendar != nil else { return }
        lastCalendar = nil
        if hasLoadedCopy { saveSoon() }
    }

    // MARK: - Saving

    private var currentCopy: MVCalendarCopy {
        MVCalendarCopy(
            cache: cache, calendars: calendars, links: links, invitationCount: invitationCount, settings: eventSettings,
            lastCalendar: lastCalendar)
    }

    /// Changes in quick succession (three months arriving, a burst of live updates) are written once.
    private func saveSoon() {
        saveTask?.cancel()
        saveTask = Task { @MainActor [weak self, saveDelay] in
            try? await Task.sleep(for: saveDelay)
            guard !Task.isCancelled, let self else { return }
            await self.storage.saveCopy(self.currentCopy)
        }
    }

    /// Signing out: deletes the copy, the queue and the held deletes, and every save still on its
    /// way is ignored.
    public func discardCopy() async {
        saveTask?.cancel()
        saveTask = nil
        for held in heldUndoable.values { held.sending?.cancel() }
        heldUndoable = [:]
        heldRecords = []
        await storage.discard()
    }
}

extension MVCalendarStore: LiveEventSubscriber {
    public func apply(_ invalidations: [MVLiveInvalidation]) {
        for invalidation in invalidations {
            switch invalidation {
            case .calendarObjectChanged(let change):
                // An answer given in another calendar app changes what waits without an event of
                // its own; the badge follows it whether or not the List was opened.
                refreshInvitationCount()
                guard hasLoadedCopy else { continue }
                if change.op == "delete", let objectId = change.objectId {
                    changeSerial += 1
                    removals.append((changeSerial, objectId.uuidString.lowercased()))
                    forgetTaken { $0.objectId == objectId.uuidString.lowercased() }
                    cache.removeObject(objectId)
                    rebuild()
                    saveSoon()
                }
                reread(cache.monthsTouched(by: change, timeZone: clock.timeZone))
            case .calendarInvitationsChanged(let count):
                if let count {
                    if count != invitationCount {
                        invitationCount = count
                        if hasLoadedCopy { saveSoon() }
                    }
                } else {
                    refreshInvitationCount()
                }
            case .invitationOrEventChanged:
                replyRevision += 1
            case .calendarCollectionChanged, .calendarLinksChanged:
                guard hasLoadedCopy else { continue }
                refreshCalendars()
            case .settingsChanged(let category) where category == nil || category == "calendar":
                guard hasLoadedCopy else { continue }
                refreshCalendars()
            case .calendarAccountChanged:
                guard hasLoadedCopy else { continue }
                Task {
                    await self.refreshCalendars().value
                    await self.revalidate()
                }
            case .resync:
                guard hasLoadedCopy else {
                    refreshInvitationCount()
                    continue
                }
                Task { await self.catchUp() }
            default:
                continue
            }
        }
    }

    /// The stream coming back after a drop may have missed changes.
    public func setConnected(_ connected: Bool) {
        defer { wasConnected = connected }
        guard connected, wasConnected == false else { return }
        guard hasLoadedCopy else { return refreshInvitationCount() }
        Task { await catchUp() }
    }

    public func networkPathRestored() {
        guard hasLoadedCopy, lastFailure == .unreachable || !failedMonths.isEmpty || waitingCount > 0 else { return }
        Task { await catchUp() }
    }

    private func catchUp() async {
        failedMonths = failedMonths.filter { $0.value != .unreachable }
        unconfirmedMonths = []
        flushQueue()
        await refreshCalendars().value
        await revalidate()
    }

    public func subscribeToLive(_ hub: LiveEventHub) {
        guard liveToken == nil else { return }
        liveToken = hub.subscribe(self)
    }
}
