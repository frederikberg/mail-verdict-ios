import XCTest

@testable import MailVerdictKit

/// A calendar server holding events, answering a range of months with every instance touching
/// it, the way the month route does; it can be taken down, made to refuse creates, and changed
/// between reads.
/// A server whose answers to month reads can be held after they were made: an answer that left the
/// server before a change, still on its way when the change arrives.
actor HeldReadsServer: MVCalendarBackend {
    let inner: FakeCalendarServer
    private var held: [CheckedContinuation<Void, Never>] = []
    private var holds = false

    init(_ inner: FakeCalendarServer) { self.inner = inner }

    func hold() { holds = true }
    var waiting: Int { held.count }

    /// Lets the oldest held answer go; later reads stay held while `holds` is set.
    func releaseOne() {
        guard !held.isEmpty else { return }
        held.removeFirst().resume()
    }

    func releaseAll() {
        holds = false
        for continuation in held { continuation.resume() }
        held = []
    }

    func calendars() async throws -> [MVCalendar] { try await inner.calendars() }
    func calendarLinks() async throws -> CalendarLinksOut { try await inner.calendarLinks() }

    func events(from: MVCalendarMonth, through: MVCalendarMonth, timeZone: TimeZone) async throws
        -> MVCalendarRangeAnswer
    {
        let answer = try await inner.events(from: from, through: through, timeZone: timeZone)
        if holds { await withCheckedContinuation { held.append($0) } }
        return answer
    }

    func event(objectId: UUID, recurrenceId: String?, timeZone: TimeZone) async throws -> EventInstance {
        try await inner.event(objectId: objectId, recurrenceId: recurrenceId, timeZone: timeZone)
    }

    func createEvent(_ request: EventCreateRequest) async throws -> EventInstance {
        try await inner.createEvent(request)
    }

    func updateEvent(objectId: UUID, _ request: EventUpdateRequest) async throws -> EventInstance {
        try await inner.updateEvent(objectId: objectId, request)
    }

    func deleteEvent(objectId: UUID, _ request: EventDeleteRequest?) async throws -> EventMailOut? {
        try await inner.deleteEvent(objectId: objectId, request)
    }

    func calendarSettings() async throws -> MVCalendarSettings { try await inner.calendarSettings() }

    func openInvitationCount() async throws -> Int? { try await inner.openInvitationCount() }
}

actor FakeCalendarServer: MVCalendarBackend {
    var events: [EventInstance]
    var calendarList: [MVCalendar]
    var isDown = false
    var createFailure: Error?
    private(set) var ranges: [ClosedRange<MVCalendarMonth>] = []
    private(set) var creates: [EventCreateRequest] = []
    private(set) var updates: [(UUID, EventUpdateRequest)] = []
    private(set) var deletes: [(UUID, EventDeleteRequest?)] = []
    /// Who an answered write says it mailed.
    var mailed: EventMailOut?
    var writeFailure: Error?
    /// How long a create takes to answer: the person may type on meanwhile.
    var createDelay: Duration?
    let timeZone: TimeZone

    init(events: [EventInstance], calendars: [MVCalendar], timeZone: TimeZone) {
        self.events = events
        calendarList = calendars
        self.timeZone = timeZone
    }

    func setEvents(_ events: [EventInstance]) { self.events = events }
    func setDown(_ down: Bool) { isDown = down }
    func setCreateFailure(_ error: Error?) { createFailure = error }
    func setWriteFailure(_ error: Error?) { writeFailure = error }
    func setMailed(_ mailed: EventMailOut?) { self.mailed = mailed }
    func setCreateDelay(_ delay: Duration?) { createDelay = delay }
    func clearRanges() { ranges = [] }

    func calendars() async throws -> [MVCalendar] {
        if isDown { throw URLError(.notConnectedToInternet) }
        return calendarList
    }

    func calendarLinks() async throws -> CalendarLinksOut {
        if isDown { throw URLError(.notConnectedToInternet) }
        return CalendarLinksOut(
            baseRevision: 1,
            rows: [
                CalendarLinkRowOut(
                    identityId: CalendarFixture.identity, identityAddress: "sam@example.com",
                    accountId: CalendarFixture.identity, calendarIds: [CalendarFixture.work],
                    receivesInvitationsCalendarId: CalendarFixture.work)
            ])
    }

    func events(from: MVCalendarMonth, through: MVCalendarMonth, timeZone: TimeZone) async throws
        -> MVCalendarRangeAnswer
    {
        ranges.append(from...through)
        if isDown { throw URLError(.notConnectedToInternet) }
        let range = from...through
        return MVCalendarRangeAnswer(
            events: events.filter { event in
                MVCalendarCache.touchedMonths(event, timeZone: timeZone).contains { range.contains($0) }
            })
    }

    func event(objectId: UUID, recurrenceId: String?, timeZone: TimeZone) async throws -> EventInstance {
        if isDown { throw URLError(.notConnectedToInternet) }
        let key = MVEventKey(objectId: objectId.uuidString.lowercased(), recurrenceId: recurrenceId)
        guard let found = events.first(where: { $0.id == key }) else {
            throw MVError.detail("Event not found", statusCode: 404)
        }
        return found
    }

    func createEvent(_ request: EventCreateRequest) async throws -> EventInstance {
        creates.append(request)
        if let createDelay { try await Task.sleep(for: createDelay) }
        if isDown { throw URLError(.notConnectedToInternet) }
        if let createFailure { throw createFailure }
        let start = CalendarTimeRules.instant(wire: request.dtstart, timeZone: timeZone)!
        let end = CalendarTimeRules.instant(wire: request.dtend, timeZone: timeZone)!
        let created = CalendarFixture.event(
            900 + creates.count, request.summary, start: start, end: end, calendar: request.calendarId,
            allDay: request.allDay, rrule: request.rrule, uid: request.uid, mailed: mailed)
        events.append(created)
        return created
    }

    /// Applies the title and times it is sent to the instance named (the series' own when no
    /// occurrence is), and answers it.
    func updateEvent(objectId: UUID, _ request: EventUpdateRequest) async throws -> EventInstance {
        updates.append((objectId, request))
        if isDown { throw URLError(.notConnectedToInternet) }
        if let writeFailure { throw writeFailure }
        guard
            let index = events.firstIndex(where: {
                $0.objectId == objectId && (request.recurrenceId == nil || $0.recurrenceId == request.recurrenceId)
            })
        else { throw MVError.detail("Event not found", statusCode: 404) }
        let found = events[index]
        let start = request.dtstart.flatMap { CalendarTimeRules.instant(wire: $0, timeZone: timeZone) } ?? found.dtstart
        let end = request.dtend.flatMap { CalendarTimeRules.instant(wire: $0, timeZone: timeZone) } ?? found.dtend
        let changed = EventInstance(
            objectId: found.objectId, recurrenceId: found.recurrenceId,
            calendarId: request.calendarId ?? found.calendarId,
            uid: found.uid, summary: request.summary ?? found.summary, dtstart: start, dtend: end, tz: found.tz,
            allDay: request.allDay ?? found.allDay, location: request.location ?? found.location,
            description: request.description ?? found.description, status: found.status, sequence: found.sequence + 1,
            rrule: found.rrule, organizer: found.organizer, attendees: found.attendees, partstat: found.partstat,
            isRecurring: found.isRecurring, isException: request.scope == .this, pending: false, syncError: nil,
            ownReply: nil, sourceMessageId: nil, readOnly: false, reminders: request.reminders ?? found.reminders,
            transparency: request.transparency ?? found.transparency, mailed: mailed)
        events[index] = changed
        return changed
    }

    func deleteEvent(objectId: UUID, _ request: EventDeleteRequest?) async throws -> EventMailOut? {
        deletes.append((objectId, request))
        if isDown { throw URLError(.notConnectedToInternet) }
        if let writeFailure { throw writeFailure }
        if request?.scope == .this {
            events.removeAll { $0.objectId == objectId && $0.recurrenceId == request?.recurrenceId }
        } else {
            events.removeAll { $0.objectId == objectId }
        }
        return mailed
    }

    func calendarSettings() async throws -> MVCalendarSettings {
        if isDown { throw URLError(.notConnectedToInternet) }
        return MVCalendarSettings(
            defaultEventDurationMinutes: 60, defaultCalendarId: CalendarFixture.work, defaultReminderMinutes: 15)
    }

    func openInvitationCount() async throws -> Int? { 2 }
}

enum CalendarFixture {
    static let berlin = TimeZone(identifier: "Europe/Berlin")!
    static let clock = MVCalendarClock(timeZone: berlin, uses24Hour: true, firstWeekday: .monday)
    static let identity = UUID(uuidString: "00000000-0000-4000-8000-00000000a001")!
    static let personal = UUID(uuidString: "00000000-0000-4000-8000-00000000c001")!
    static let work = UUID(uuidString: "00000000-0000-4000-8000-00000000c002")!
    static let hidden = UUID(uuidString: "00000000-0000-4000-8000-00000000c003")!
    /// Monday 21 December 2026, 14:02 in Berlin.
    static let now = instant("2026-12-21T13:02:00Z")

    static func instant(_ text: String) -> Date {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: text)!
    }

    /// "2026-12-21T15:00" read on a Berlin wall clock.
    static func local(_ text: String) -> Date {
        let parts = text.split(separator: "T")
        let day = MVCalendarDay(isoString: String(parts[0]))!
        let time = parts[1].split(separator: ":").map { Int($0)! }
        return MVWallClock(day: day, hour: time[0], minute: time[1]).instant(in: berlin)
    }

    static func parseLocal(_ wire: String) -> Date { local(String(wire.prefix(16))) }

    static func id(_ n: Int) -> UUID {
        UUID(uuidString: String(format: "00000000-0000-4000-8000-%012x", n))!
    }

    static func calendars() -> [MVCalendar] {
        func calendar(_ id: UUID, _ name: String, _ color: String, visible: Bool = true, identity: UUID? = nil)
            -> MVCalendar
        {
            MVCalendar(
                id: id, davAccountId: id, davAccountName: "Home", displayName: name, color: color, colorOverride: nil,
                isVisible: visible, isEnabled: true, readOnly: false, identityId: identity, intake: .none,
                holdsEvents: true, syncError: nil, initialSyncDone: true, totalCount: 0, defaultReminderMinutes: nil,
                remindersEnabled: nil, resolvedDefaultReminderMinutes: nil)
        }
        return [
            calendar(personal, "Personal", "#0d9488"), calendar(work, "Work", "#2563eb", identity: identity),
            calendar(hidden, "Hidden", "#a78bfa", visible: false),
        ]
    }

    static func event(
        _ n: Int, _ summary: String, start: Date, end: Date, calendar: UUID = personal, allDay: Bool = false,
        recurrence: String? = nil, rrule: String? = nil, organizer: EventOrganizer? = nil,
        partstat: MVPartstat? = nil, status: MVEventStatus = .confirmed, location: String? = nil,
        transparency: MVEventTransparency = .opaque, uid: String? = nil, attendees: [EventAttendee] = [],
        mailed: EventMailOut? = nil
    ) -> EventInstance {
        EventInstance(
            objectId: id(n), recurrenceId: recurrence, calendarId: calendar, uid: uid ?? "\(n)@example.com",
            summary: summary, dtstart: start, dtend: end, tz: allDay ? nil : "Europe/Berlin", allDay: allDay,
            location: location, description: nil, status: status, sequence: 0, rrule: rrule, organizer: organizer,
            attendees: attendees, partstat: partstat, isRecurring: rrule != nil, isException: false, pending: false,
            syncError: nil, ownReply: nil, sourceMessageId: nil, readOnly: false, transparency: transparency,
            mailed: mailed)
    }

    static func timed(_ n: Int, _ summary: String, _ from: String, _ to: String, calendar: UUID = personal)
        -> EventInstance
    {
        event(n, summary, start: local(from), end: local(to), calendar: calendar)
    }

    static func month(_ year: Int, _ month: Int) -> MVCalendarMonth { MVCalendarMonth(year: year, month: month) }

    static func day(_ text: String) -> MVCalendarDay { MVCalendarDay(isoString: text)! }

    /// Today: one event over, one running, one to come; a day in January; one in November.
    static func standardEvents() -> [EventInstance] {
        [
            timed(1, "Standup", "2026-12-21T09:00", "2026-12-21T09:15", calendar: work),
            timed(2, "1:1 with Mira", "2026-12-21T13:30", "2026-12-21T14:30", calendar: work),
            timed(3, "Dentist", "2026-12-21T15:00", "2026-12-21T15:45"),
            timed(4, "Haircut", "2027-01-13T17:30", "2027-01-13T18:15"),
            timed(5, "Team dinner", "2026-11-20T19:00", "2026-11-20T22:00", calendar: work),
        ]
    }
}

@MainActor
final class CalendarStoreTests: XCTestCase {
    private func makeStore(
        _ server: FakeCalendarServer, storage: MVMemoryCalendarStorage = MVMemoryCalendarStorage(),
        now: Date = CalendarFixture.now
    ) -> MVCalendarStore {
        MVCalendarStore(
            backend: server, storage: storage, clock: CalendarFixture.clock, now: { now },
            saveDelay: .milliseconds(1))
    }

    private func server(_ events: [EventInstance] = CalendarFixture.standardEvents()) -> FakeCalendarServer {
        FakeCalendarServer(events: events, calendars: CalendarFixture.calendars(), timeZone: CalendarFixture.berlin)
    }

    private func eventTitles(_ store: MVCalendarStore, on day: MVCalendarDay) -> [String] {
        store.rows.compactMap { row in
            if case .event(let event) = row, event.day == day { return event.title }
            return nil
        }
    }

    // MARK: - Ranges and day states

    func testOpeningReadsTodaysThreeMonthsAndTellsKnownFromFreeFromNotKnown() async {
        let server = server()
        let store = makeStore(server)
        await store.load()
        await store.settle()

        let asked = await server.ranges
        XCTAssertEqual(asked, [CalendarFixture.month(2026, 12)...CalendarFixture.month(2027, 2)])
        XCTAssertEqual(store.dayState(CalendarFixture.day("2026-12-21")), .events)
        XCTAssertEqual(store.dayState(CalendarFixture.day("2026-12-22")), .free)
        // November holds an event on the server, but the phone has not read it: not known, never free.
        XCTAssertEqual(store.dayState(CalendarFixture.day("2026-11-20")), .notKnown)
        XCTAssertTrue(store.rows.contains { $0.id == .notLoaded(CalendarFixture.month(2026, 11)) })
        XCTAssertFalse(store.rows.contains { $0.id == .day(CalendarFixture.day("2026-11-20")) })
        XCTAssertEqual(eventTitles(store, on: CalendarFixture.day("2027-01-13")), ["Haircut"])
    }

    func testTheListSpansTwentyFourMonthsEachWayInRangesOfThree() {
        let span = MVCalendarListSpan(centre: CalendarFixture.month(2026, 12))
        XCTAssertEqual(span.first, CalendarFixture.month(2024, 12))
        XCTAssertEqual(span.last, CalendarFixture.month(2028, 12))
        XCTAssertEqual(
            span.range(containing: CalendarFixture.month(2026, 11)),
            CalendarFixture.month(2026, 9)...CalendarFixture.month(2026, 11))
        XCTAssertEqual(
            span.range(containing: CalendarFixture.month(2028, 12)),
            CalendarFixture.month(2028, 12)...CalendarFixture.month(2028, 12))
        XCTAssertNil(span.range(containing: CalendarFixture.month(2029, 1)))
        // Reading every month of the span, nothing is asked twice and nothing beyond the edges.
        let ranges = Set(span.months.compactMap(span.range(containing:)))
        XCTAssertEqual(ranges.reduce(0) { $0 + $1.upperBound.months(since: $1.lowerBound) + 1 }, 49)
    }

    func testARangeArrivingAboveTheReaderKeepsTheRowTheyAreReading() async {
        let store = makeStore(server())
        await store.load()
        await store.settle()
        let geometry = MVCalendarListGeometry(
            heights: [
                .month: 44, .dayHeader: 40, .event: 58, .eventWithPill: 58, .nowLine: 20, .emptyDay: 36,
                .notLoaded: 230,
                .edge: 90,
            ], viewportHeight: 700)
        let before = store.rows
        let todayHeader = MVCalendarRowID.day(CalendarFixture.day("2026-12-21"))
        let tops = geometry.tops(before)
        let readerOffset = tops[before.firstIndex { $0.id == todayHeader }!] + 25
        let anchor = geometry.anchor(offsetY: readerOffset, in: before)!
        XCTAssertEqual(anchor.id, todayHeader)

        store.ensureLoaded([CalendarFixture.month(2026, 11)])
        await store.settle()

        let after = store.rows
        XCTAssertTrue(after.contains { $0.id == .day(CalendarFixture.day("2026-11-20")) }, "November did not arrive")
        let restored = geometry.offsetY(restoring: anchor, in: after)!
        let afterTops = geometry.tops(after)
        let todayTop = afterTops[after.firstIndex { $0.id == todayHeader }!]
        // The reader's row sits exactly where it sat, though everything above it changed height.
        XCTAssertEqual(restored - todayTop, readerOffset - tops[before.firstIndex { $0.id == todayHeader }!])
        XCTAssertNotEqual(restored, readerOffset)
    }

    // MARK: - Live changes

    func testALiveChangeOfOneEventRereadsOnlyTheMonthsItTouches() async {
        let server = server()
        let store = makeStore(server)
        await store.load()
        await store.settle()
        await server.clearRanges()

        // Haircut moves from January to February.
        await server.setEvents(
            CalendarFixture.standardEvents().filter { $0.summary != "Haircut" } + [
                CalendarFixture.timed(4, "Haircut", "2027-02-03T17:30", "2027-02-03T18:15")
            ])
        store.apply([
            .calendarObjectChanged(
                MVCalendarObjectChange(
                    objectId: CalendarFixture.id(4), calendarId: CalendarFixture.personal, op: "update",
                    dtstart: CalendarFixture.local("2027-02-03T17:30"),
                    dtend: CalendarFixture.local("2027-02-03T18:15"),
                    isRecurring: false))
        ])
        await store.settle()

        let asked = await server.ranges
        XCTAssertEqual(asked, [CalendarFixture.month(2027, 1)...CalendarFixture.month(2027, 2)])
        XCTAssertEqual(eventTitles(store, on: CalendarFixture.day("2027-01-13")), [])
        XCTAssertEqual(eventTitles(store, on: CalendarFixture.day("2027-02-03")), ["Haircut"])
    }

    func testAChangeToASeriesRereadsEveryKnownMonth() async {
        let server = server()
        let store = makeStore(server)
        await store.load()
        await store.settle()
        store.ensureLoaded([CalendarFixture.month(2026, 11)])
        await store.settle()
        await server.clearRanges()

        store.apply([
            .calendarObjectChanged(
                MVCalendarObjectChange(
                    objectId: CalendarFixture.id(1), calendarId: CalendarFixture.work, op: "update",
                    dtstart: CalendarFixture.local("2026-12-21T09:00"),
                    dtend: CalendarFixture.local("2026-12-21T09:15"),
                    isRecurring: true))
        ])
        await store.settle()

        let asked = Set(
            await server.ranges.flatMap { range in
                (0...range.upperBound.months(since: range.lowerBound)).map { range.lowerBound.adding(months: $0) }
            })
        XCTAssertEqual(
            asked,
            Set((9...12).map { CalendarFixture.month(2026, $0) } + [1, 2].map { CalendarFixture.month(2027, $0) }))
    }

    func testARemovalShowsAtOnceAndTheMonthIsReadToConfirmIt() async {
        let server = server()
        let store = makeStore(server)
        await store.load()
        await store.settle()
        await server.setEvents(CalendarFixture.standardEvents().filter { $0.summary != "Dentist" })

        store.apply([
            .calendarObjectChanged(
                MVCalendarObjectChange(
                    objectId: CalendarFixture.id(3), calendarId: CalendarFixture.personal, op: "delete",
                    isRecurring: nil))
        ])
        XCTAssertFalse(eventTitles(store, on: CalendarFixture.day("2026-12-21")).contains("Dentist"))
        await store.settle()
        XCTAssertEqual(eventTitles(store, on: CalendarFixture.day("2026-12-21")), ["Standup", "1:1 with Mira"])
    }

    // MARK: - Merging

    func testAnEventTwoMonthsReturnIsOneEventAndLeavesOnlyWhenNoMonthHoldsIt() async {
        let overnight = CalendarFixture.timed(7, "New Year's party", "2026-12-31T21:00", "2027-01-01T03:00")
        let seriesA = CalendarFixture.event(
            8, "Yoga", start: CalendarFixture.local("2027-01-04T07:00"), end: CalendarFixture.local("2027-01-04T08:00"),
            recurrence: "20270104T060000Z", rrule: "FREQ=WEEKLY")
        let seriesB = CalendarFixture.event(
            8, "Yoga", start: CalendarFixture.local("2027-01-11T07:00"), end: CalendarFixture.local("2027-01-11T08:00"),
            recurrence: "20270111T060000Z", rrule: "FREQ=WEEKLY")
        let server = server([overnight, seriesA, seriesB])
        let store = makeStore(server)
        await store.load()
        await store.settle()

        XCTAssertEqual(store.cache.events.count, 3, "one party, two occurrences of one series")
        XCTAssertEqual(eventTitles(store, on: CalendarFixture.day("2026-12-31")), ["New Year's party"])
        XCTAssertEqual(eventTitles(store, on: CalendarFixture.day("2027-01-01")), ["New Year's party"])
        XCTAssertEqual(eventTitles(store, on: CalendarFixture.day("2027-01-11")), ["Yoga"])

        // The party is gone from the server. The change names only January, but December holds the
        // party too, so both months are read and it leaves.
        await server.setEvents([seriesA, seriesB])
        store.apply([
            .calendarObjectChanged(
                MVCalendarObjectChange(
                    objectId: CalendarFixture.id(7), calendarId: CalendarFixture.personal, op: "update",
                    dtstart: CalendarFixture.local("2027-01-01T00:30"),
                    dtend: CalendarFixture.local("2027-01-01T01:00"),
                    isRecurring: false))
        ])
        await store.settle()
        XCTAssertNil(store.event(MVEventKey(overnight)))
    }

    // MARK: - Offline

    func testTheSavedCopyOpensOfflineAndUnsavedMonthsSaySo() async {
        let storage = MVMemoryCalendarStorage()
        let online = server()
        let first = makeStore(online, storage: storage)
        await first.load()
        await first.settle()
        // The copy is written a moment after the last change; wait for the write, not a fixed time.
        for _ in 0..<200 where await storage.copySaves == 0 { try? await Task.sleep(for: .milliseconds(25)) }
        let saves = await storage.copySaves
        XCTAssertGreaterThan(saves, 0, "the copy was never written")

        let offline = server()
        await offline.setDown(true)
        let second = makeStore(offline, storage: storage)
        await second.load()
        await second.settle()
        second.ensureLoaded([CalendarFixture.month(2026, 11)])
        await second.settle()

        XCTAssertEqual(
            eventTitles(second, on: CalendarFixture.day("2026-12-21")), ["Standup", "1:1 with Mira", "Dentist"])
        XCTAssertNotNil(second.savedCopyAt)
        XCTAssertNil(second.blockingFailure)
        guard
            case .notLoaded(let november) = second.rows.first(where: {
                MVCalendarListGeometry.stands(for: CalendarFixture.month(2026, 11), $0)
            })
        else { return XCTFail("November should be listed as not known") }
        XCTAssertEqual(november.state, .notSaved)
        XCTAssertEqual(second.dayState(CalendarFixture.day("2026-12-22")), .free)

        // A day opened in a month not saved: the title names its month, not the last month the
        // List can show above it.
        let december = CalendarFixture.month(2026, 12)
        XCTAssertEqual(second.listMonthInView(top: december), december)
        second.open(CalendarFixture.day("2026-11-10"))
        await second.settle()
        XCTAssertEqual(second.listMonthInView(top: CalendarFixture.month(2026, 10)), CalendarFixture.month(2026, 11))

        // Scrolling on offline sends nothing more: the failed and the unconfirmed months wait.
        await offline.clearRanges()
        second.ensureLoaded(Set((10...12).map { CalendarFixture.month(2026, $0) }))
        await second.settle()
        let asked = await offline.ranges
        XCTAssertEqual(asked, [])
    }

    func testNothingSavedAndNoServerBlocksTheScreenWithTheReason() async {
        let offline = server()
        await offline.setDown(true)
        let store = makeStore(offline)
        await store.load()
        await store.settle()
        XCTAssertEqual(store.blockingFailure, .unreachable)
    }

    // MARK: - The queue

    private func queued(_ uid: String, _ summary: String, _ from: String, _ to: String, calendar: UUID)
        -> MVQueuedEvent
    {
        let start = CalendarFixture.local(from)
        let end = CalendarFixture.local(to)
        return MVQueuedEvent(
            uid: uid, calendarId: calendar, summary: summary,
            times: CalendarTimeRules.createTimed(
                start: MVWallClock(start, in: CalendarFixture.berlin),
                end: MVWallClock(end, in: CalendarFixture.berlin),
                timeZone: CalendarFixture.berlin), allDay: false, start: start, end: end, createdAt: CalendarFixture.now
        )
    }

    func testAnEventMadeOfflineWaitsOnThePhoneAndIsSentWhenTheNetworkReturns() async {
        let server = server()
        let storage = MVMemoryCalendarStorage()
        let store = makeStore(server, storage: storage)
        await store.load()
        await store.settle()
        await server.setDown(true)

        await store.enqueue(
            queued(
                "u-1", "Call the landlord", "2026-12-21T20:30", "2026-12-21T21:00", calendar: CalendarFixture.personal))
        await store.settle()
        let kept = await storage.loadQueue()
        XCTAssertEqual(kept.map(\.uid), ["u-1"], "written to the phone before anything is sent")
        guard
            case .event(let row) = store.rows.first(where: { row in
                if case .event(let event) = row { return event.title == "Call the landlord" }
                return false
            })
        else { return XCTFail("the waiting event is not drawn") }
        // Still to come and still to be worried about: drawn at full strength, unlike what is over.
        XCTAssertFalse(row.isDimmed)
        XCTAssertEqual(row.detail, "Not sent yet · on this phone only")
        XCTAssertEqual(store.waitingCount, 1)

        await server.setDown(false)
        store.networkPathRestored()
        try? await Task.sleep(for: .milliseconds(50))
        await store.settle()

        let sent = await server.creates
        XCTAssertEqual(sent.last?.uid, "u-1", "the phone's own uid makes a repeated send one event")
        XCTAssertEqual(store.queue, [])
        let left = await storage.loadQueue()
        XCTAssertEqual(left, [])
        XCTAssertEqual(eventTitles(store, on: CalendarFixture.day("2026-12-21")).last, "Call the landlord")
        XCTAssertEqual(store.waitingCount, 0)
    }

    func testARefusedEventStaysWithTheServersReasonAndIsNotCountedAsWaiting() async {
        let server = server()
        await server.setCreateFailure(MVError.detail("Travel is read-only", statusCode: 400))
        let store = makeStore(server)
        await store.load()
        await store.settle()

        await store.enqueue(
            queued("u-2", "Collect the parcel", "2026-12-21T21:30", "2026-12-21T21:45", calendar: CalendarFixture.work))
        await store.settle()

        XCTAssertEqual(store.queue.first?.state, .refused(reason: "Travel is read-only"))
        XCTAssertEqual(store.waitingCount, 0)
        guard
            case .event(let row) = store.rows.first(where: { row in
                if case .event(let event) = row { return event.title == "Collect the parcel" }
                return false
            })
        else { return XCTFail("the refused event left the List") }
        XCTAssertEqual(row.detail, "Not saved: Travel is read-only")
        XCTAssertEqual(row.detailTone, .refused)
        XCTAssertFalse(row.isDimmed)

        // A server fault is not an answer about the event: it keeps waiting.
        await server.setCreateFailure(MVError.detail("boom", statusCode: 500))
        await store.enqueue(
            queued("u-3", "Water plants", "2026-12-22T08:00", "2026-12-22T08:15", calendar: CalendarFixture.personal))
        await store.settle()
        XCTAssertEqual(store.queue.first { $0.uid == "u-3" }?.state, .waiting)
    }

    // MARK: - The fixture states the screenshots draw

    func testEachScriptedFixtureStateReachesTheScreenItIsFor() async {
        let now = Date()
        let calendar = Calendar.current
        let clock = MVCalendarClock(timeZone: calendar.timeZone, uses24Hour: true, firstWeekday: .monday)
        func store(_ behaviour: MVCalendarFixtureBackend.Behaviour, _ storage: MVMemoryCalendarStorage) async
            -> MVCalendarStore
        {
            let made = MVCalendarStore(
                backend: MVCalendarFixtureBackend(behaviour: behaviour, now: now, calendar: calendar), storage: storage,
                clock: clock, now: { now }, saveDelay: .milliseconds(1))
            await made.load()
            await made.settle()
            return made
        }
        let offline = await store(
            .unreachable,
            MVMemoryCalendarStorage(
                copy: MVCalendarFixtureBackend.savedCopy(now: now, calendar: calendar, savedAgo: 900),
                queue: MVCalendarFixtureBackend.queuedEvents(now: now, calendar: calendar)))
        XCTAssertNotNil(offline.savedCopyAt)
        XCTAssertEqual(offline.waitingCount, 1)
        let tones = offline.rows.compactMap { row -> MVCalendarEventRow.DetailTone? in
            if case .event(let event) = row, event.key.objectId.hasPrefix("queued:") { return event.detailTone }
            return nil
        }
        XCTAssertEqual(Set(tones), [.waiting, .refused])
        XCTAssertEqual(offline.invitationsLine, "4 invitations wait for you")

        let failing = await store(.failing, MVMemoryCalendarStorage())
        XCTAssertEqual(failing.blockingFailure, .failed("The calendar service failed to answer."))

        let syncing = await store(.firstSync, MVMemoryCalendarStorage())
        XCTAssertTrue(syncing.isFirstSyncRunning)
        XCTAssertFalse(syncing.cache.months.isEmpty)
    }

    // MARK: - Moving around

    func testADayBeyondTheEdgeMovesTheListOntoIt() async {
        let store = makeStore(server())
        await store.load()
        await store.settle()
        let far = CalendarFixture.day("2029-03-10")
        store.open(far)
        XCTAssertEqual(store.span.centre, CalendarFixture.month(2029, 3))
        XCTAssertEqual(store.jump?.day, far)
        XCTAssertTrue(store.rows.contains { $0.id == .notLoaded(CalendarFixture.month(2029, 3)) })
        guard case .edge(.end, let text) = store.rows.last else { return XCTFail("no end edge") }
        XCTAssertTrue(text.contains("24 months from March 2029"), text)
        store.goToToday()
        XCTAssertEqual(store.span.centre, CalendarFixture.month(2026, 12))
    }

    /// A calendar that emptied (a server refusing MailVerdict lists nothing) and filled again goes
    /// back to the day the reader had chosen: the empty List kept no row to stand by.
    func testAListFilledAgainAfterHoldingNothingGoesBackToTheChosenDay() async {
        let server = server()
        let store = makeStore(server)
        await store.load()
        await store.settle()
        store.showSelectedDayOnce()
        store.jumpLanded(store.jump!)
        let chosen = CalendarFixture.day("2026-12-23")
        store.follow(chosen)

        await store.refresh()
        XCTAssertNil(store.jump, "a List that never held nothing stays where the reader is")

        let events = await server.events
        await server.setEvents([])
        await store.refresh()
        XCTAssertTrue(store.days.isEmpty, "the calendar holds nothing now")
        await server.setEvents(events)
        await store.refresh()
        XCTAssertEqual(store.jump?.day, chosen)
    }

    func testACalendarLeftOpenOvernightGoesToTodayOnTheNewDay() async {
        let clock = TestClock()
        func set(_ local: String) { clock.advance(by: CalendarFixture.local(local).timeIntervalSince(clock.now)) }
        set("2026-12-21T23:58")
        let store = MVCalendarStore(
            backend: server(), storage: MVMemoryCalendarStorage(), clock: CalendarFixture.clock,
            now: { clock.now }, saveDelay: .milliseconds(1))
        await store.load()
        await store.settle()
        store.open(CalendarFixture.day("2027-01-13"))
        store.jumpLanded(store.jump!)

        set("2026-12-21T23:59")
        store.tick()
        XCTAssertEqual(store.selectedDay, CalendarFixture.day("2027-01-13"), "a minute later is the same day")
        XCTAssertNil(store.jump)

        set("2026-12-22T07:15")
        store.tick()
        XCTAssertEqual(store.selectedDay, CalendarFixture.day("2026-12-22"))
        XCTAssertEqual(store.jump?.day, CalendarFixture.day("2026-12-22"))
        XCTAssertEqual(store.jump?.isNewDay, true, "the List gives it up if the reader's finger is on it")
        XCTAssertNil(store.tappedDay, "the day opened yesterday is not listed as an empty day any more")
    }

    func testAnAnswerThatLeftBeforeARemovalDoesNotBringTheEventBack() async {
        let inner = server()
        let held = HeldReadsServer(inner)
        let reader = MVCalendarStore(
            backend: held, storage: MVMemoryCalendarStorage(), clock: CalendarFixture.clock,
            now: { CalendarFixture.now }, saveDelay: .milliseconds(1))
        await reader.load()
        await reader.settle()
        let today = CalendarFixture.day("2026-12-21")
        XCTAssertTrue(eventTitles(reader, on: today).contains("Dentist"), "nothing to remove: proves nothing")

        // A read leaves the server while the Dentist still exists, and is still on its way...
        await held.hold()
        reader.retry(CalendarFixture.month(2026, 12))
        for _ in 0..<500 where await held.waiting == 0 { await Task.yield() }
        let leftBefore = await held.waiting
        XCTAssertEqual(leftBefore, 1, "the read never left")

        // ...when another device deletes the event.
        await inner.setEvents(CalendarFixture.standardEvents().filter { $0.summary != "Dentist" })
        reader.apply([
            .calendarObjectChanged(
                MVCalendarObjectChange(
                    objectId: CalendarFixture.id(3), calendarId: CalendarFixture.personal, op: "delete",
                    isRecurring: nil))
        ])
        XCTAssertFalse(eventTitles(reader, on: today).contains("Dentist"))

        // The old answer lands; the read that confirms the removal is held behind it.
        await held.releaseOne()
        for _ in 0..<500 where await held.waiting == 0 { await Task.yield() }
        let confirming = await held.waiting
        XCTAssertEqual(confirming, 1, "the removal did not ask the months again")
        XCTAssertFalse(eventTitles(reader, on: today).contains("Dentist"), "the old answer brought it back")

        await held.releaseAll()
        await reader.settle()
        XCTAssertEqual(eventTitles(reader, on: today), ["Standup", "1:1 with Mira"])
    }

    func testAReadThatLeftBeforeAnEventWasMadeHereDoesNotDropIt() async throws {
        let inner = server()
        let held = HeldReadsServer(inner)
        let reader = MVCalendarStore(
            backend: held, storage: MVMemoryCalendarStorage(), clock: CalendarFixture.clock,
            now: { CalendarFixture.now }, saveDelay: .milliseconds(1))
        await reader.load()
        await reader.settle()
        let tomorrow = CalendarFixture.day("2026-12-22")

        // A read leaves the server before the event exists, and is still on its way...
        await held.hold()
        reader.retry(CalendarFixture.month(2026, 12))
        for _ in 0..<500 where await held.waiting == 0 { await Task.yield() }
        let leftBefore = await held.waiting
        XCTAssertEqual(leftBefore, 1, "the read never left")

        // ...when the person adds one here.
        let created = try await reader.create(
            EventCreateRequest(
                calendarId: CalendarFixture.personal, summary: "Lunch", dtstart: "2026-12-22T12:30:00",
                dtend: "2026-12-22T13:30:00", tz: "Europe/Berlin", uid: "lunch@example.com"))
        XCTAssertEqual(eventTitles(reader, on: tomorrow), ["Lunch"])

        await held.releaseOne()
        for _ in 0..<500 where reader.loadingMonths.contains(CalendarFixture.month(2026, 12)) { await Task.yield() }
        XCTAssertEqual(eventTitles(reader, on: tomorrow), ["Lunch"], "the old answer took the new event away")

        // The next read decides: the server no longer has it, so it leaves.
        await held.releaseAll()
        await inner.setEvents(CalendarFixture.standardEvents())
        reader.retry(CalendarFixture.month(2026, 12))
        await reader.settle()
        XCTAssertNil(reader.event(created.id))
        XCTAssertEqual(eventTitles(reader, on: tomorrow), [])
    }

    func testTheFailureLineNamesACopysTimeOnlyForAMonthWhoseOwnReadFailed() async {
        let storage = MVMemoryCalendarStorage()
        let first = makeStore(server(), storage: storage)
        await first.load()
        first.ensureLoaded([CalendarFixture.month(2027, 3)])
        await first.settle()
        for _ in 0..<200 {
            if let copy = await storage.loadCopy(), copy.cache.isKnown(CalendarFixture.month(2027, 3)) { break }
            try? await Task.sleep(for: .milliseconds(25))
        }

        let failing = MVCalendarStore(
            backend: MVCalendarFixtureBackend(behaviour: .failing, now: CalendarFixture.now),
            storage: storage, clock: CalendarFixture.clock, now: { CalendarFixture.now }, saveDelay: .milliseconds(1))
        await failing.load()
        await failing.settle()
        XCTAssertTrue(failing.cache.isKnown(CalendarFixture.month(2027, 3)), "March is on the phone")
        XCTAssertEqual(
            failing.refreshFailureLine(for: CalendarFixture.month(2026, 12)), "Could not refresh · copy from 14:02")
        // March was not read in this run, so its copy is not what failed.
        XCTAssertEqual(failing.refreshFailureLine(for: CalendarFixture.month(2027, 3)), "Could not refresh")
    }

    func testTheCapsuleAndTheFailureLineSpeakOfTheMonthInView() async {
        let storage = MVMemoryCalendarStorage()
        let first = makeStore(server(), storage: storage)
        await first.load()
        await first.settle()
        // The copy is written a moment after the last change; wait for the write, not a fixed time.
        for _ in 0..<200 where await storage.copySaves == 0 { try? await Task.sleep(for: .milliseconds(25)) }

        let offline = server()
        await offline.setDown(true)
        let away = makeStore(offline, storage: storage)
        await away.load()
        await away.settle()
        away.ensureLoaded([CalendarFixture.month(2026, 11)])
        await away.settle()
        XCTAssertEqual(away.offlineSavedAt(CalendarFixture.month(2026, 12)), CalendarFixture.now)
        // November is not on the phone: the capsule names no save time over it.
        XCTAssertNil(away.offlineSavedAt(CalendarFixture.month(2026, 11)))
        func capsule(_ reachability: MVReachability, _ month: MVCalendarMonth, besideToday: Bool = false) -> String? {
            MVCalendarCapsule.text(
                reachability: reachability, serverUnreachable: away.isServerUnreachable,
                savedAt: away.offlineSavedAt(month), waiting: 1, besideToday: besideToday, clock: away.clock,
                today: away.today)
        }
        XCTAssertEqual(capsule(.offline, CalendarFixture.month(2026, 11)), "Offline · 1 unsent")
        XCTAssertEqual(capsule(.offline, CalendarFixture.month(2026, 12)), "Offline · saved 14:02 · 1 unsent")
        // The network path is up, the server does not answer: the capsule says which.
        XCTAssertEqual(
            capsule(.online, CalendarFixture.month(2026, 12)), "Server unreachable · saved 14:02 · 1 unsent")
        // Beside Today it stays a state, not a bare time.
        XCTAssertEqual(
            capsule(.offline, CalendarFixture.month(2026, 12), besideToday: true), "Offline · 14:02 · 1 unsent")
        XCTAssertNil(away.refreshFailureLine(for: CalendarFixture.month(2026, 12)), "unreachable is the capsule's")

        let failing = MVCalendarStore(
            backend: MVCalendarFixtureBackend(behaviour: .failing, now: CalendarFixture.now),
            storage: storage, clock: CalendarFixture.clock, now: { CalendarFixture.now.addingTimeInterval(3600) },
            saveDelay: .milliseconds(1))
        await failing.load()
        await failing.settle()
        XCTAssertNil(failing.blockingFailure)
        XCTAssertEqual(
            failing.refreshFailureLine(for: CalendarFixture.month(2026, 12)),
            "Could not refresh · copy from 14:02")
        XCTAssertEqual(failing.refreshFailureLine(for: CalendarFixture.month(2026, 11)), "Could not refresh")
        XCTAssertNil(
            MVCalendarCapsule.text(
                reachability: .online, serverUnreachable: failing.isServerUnreachable, savedAt: nil, waiting: 0,
                besideToday: false, clock: failing.clock, today: failing.today),
            "a server that answers with an error is the failure line's, not the capsule's")
    }

    func testAStripDotKeepsItsCalendarsPlaceFromDayToDay() async {
        let store = makeStore(
            server([
                CalendarFixture.timed(
                    1, "Early work", "2026-12-22T08:00", "2026-12-22T09:00", calendar: CalendarFixture.work),
                CalendarFixture.timed(2, "Late personal", "2026-12-22T18:00", "2026-12-22T19:00"),
                CalendarFixture.timed(3, "Early personal", "2026-12-23T08:00", "2026-12-23T09:00"),
                CalendarFixture.timed(
                    4, "Late work", "2026-12-23T18:00", "2026-12-23T19:00", calendar: CalendarFixture.work),
            ]))
        await store.load()
        await store.settle()
        XCTAssertEqual(store.colorsByDay[CalendarFixture.day("2026-12-22")], ["#0d9488", "#2563eb"])
        XCTAssertEqual(store.colorsByDay[CalendarFixture.day("2026-12-23")], ["#0d9488", "#2563eb"])
    }

    func testFollowingTheFingerMovesTheStripButNoRow() async {
        let store = makeStore(server())
        await store.load()
        await store.settle()
        let rows = store.rows
        store.follow(CalendarFixture.day("2027-01-13"))
        XCTAssertEqual(store.selectedDay, CalendarFixture.day("2027-01-13"))
        XCTAssertEqual(store.rows, rows)
        XCTAssertNil(store.jump)
    }
}
