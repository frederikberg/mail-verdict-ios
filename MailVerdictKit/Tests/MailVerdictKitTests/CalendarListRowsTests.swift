import XCTest

@testable import MailVerdictKit

/// The look of an event (the port of the web's `deriveEventLook`), which events are drawn at all,
/// the List's rows and the strips, from plain data.
final class CalendarListRowsTests: XCTestCase {
    private let mira = EventOrganizer(email: "mira.klein@example.com", cn: "Mira Klein")
    private let sam = EventOrganizer(email: "Sam@Example.com", cn: "Sam Berger")

    private func event(
        partstat: MVPartstat? = nil, organizer: EventOrganizer? = nil, status: MVEventStatus = .confirmed,
        reply: String? = nil, calendar: UUID = CalendarFixture.work
    ) -> EventInstance {
        let base = CalendarFixture.event(
            1, "Planning", start: CalendarFixture.local("2026-12-21T15:30"),
            end: CalendarFixture.local("2026-12-21T16:30"), calendar: calendar, organizer: organizer,
            partstat: partstat, status: status)
        guard let reply else { return base }
        return EventInstance(
            objectId: base.objectId, recurrenceId: nil, calendarId: base.calendarId, uid: base.uid,
            summary: base.summary, dtstart: base.dtstart, dtend: base.dtend, tz: base.tz, allDay: false,
            location: nil, description: nil, status: status, sequence: 0, rrule: nil, organizer: organizer,
            partstat: partstat, isRecurring: false, isException: false, pending: false, syncError: nil,
            ownReply: OwnReply(
                partstat: partstat ?? .accepted, outboxId: UUID(), outboxStatus: reply, error: nil,
                updatedAt: CalendarFixture.now),
            sourceMessageId: nil, readOnly: false, transparency: .opaque)
    }

    // MARK: - The event look, case by case as the web derives it

    func testTheLookFollowsTheWebsRules() {
        XCTAssertEqual(MVEventLook(event()).presence, .solid)
        XCTAssertEqual(MVEventLook(event(partstat: .accepted, organizer: mira)).presence, .solid)
        XCTAssertEqual(MVEventLook(event(partstat: .needsAction, organizer: mira)).presence, .hollow)
        // An event without an organizer is the person's own, so it never waits for their answer.
        XCTAssertEqual(MVEventLook(event(partstat: .needsAction)).presence, .solid)
        XCTAssertEqual(MVEventLook(event(partstat: .tentative, organizer: mira)).presence, .hatched)
        XCTAssertEqual(MVEventLook(event(partstat: .declined, organizer: mira)).presence, .declined)
        XCTAssertTrue(MVEventLook(event(partstat: .declined, organizer: mira)).isStruck)
        XCTAssertTrue(MVEventLook(event(status: .cancelled)).isStruck)

        XCTAssertTrue(MVEventLook(event(partstat: .accepted, organizer: mira, reply: "dead")).replyNotSent)
        XCTAssertFalse(MVEventLook(event(partstat: .accepted, organizer: mira, reply: "sent")).replyNotSent)
        XCTAssertFalse(MVEventLook(event(partstat: .needsAction, organizer: mira, reply: "dead")).replyNotSent)
    }

    // MARK: - What is drawn

    func testOwnCancelledOccurrencesAndDeclinedEventsAreNotDrawn() {
        let links = CalendarLinksOut(
            baseRevision: 1,
            rows: [
                CalendarLinkRowOut(
                    identityId: CalendarFixture.identity, identityAddress: "sam@example.com",
                    accountId: CalendarFixture.identity, calendarIds: [CalendarFixture.work],
                    receivesInvitationsCalendarId: nil)
            ])
        let rules = MVCalendarDrawRules(calendars: CalendarFixture.calendars(), links: links, showsDeclined: false)

        XCTAssertFalse(rules.draws(event(organizer: sam, status: .cancelled)), "own deleted occurrence")
        XCTAssertFalse(rules.draws(event(status: .cancelled)), "no organizer: the person's own")
        XCTAssertTrue(rules.draws(event(organizer: mira, status: .cancelled)), "cancelled by someone else")
        XCTAssertFalse(rules.draws(event(partstat: .declined, organizer: mira)))
        XCTAssertFalse(rules.draws(event(calendar: CalendarFixture.hidden)), "a calendar taken out of the view")
        let showing = MVCalendarDrawRules(calendars: CalendarFixture.calendars(), links: links, showsDeclined: true)
        XCTAssertTrue(showing.draws(event(partstat: .declined, organizer: mira)))
    }

    // MARK: - Rows

    private func rows(_ events: [EventInstance], now: Date = CalendarFixture.now, known: [MVCalendarMonth]? = nil)
        -> [MVCalendarRow]
    {
        let days = MVCalendarDays.bucket(events.map(MVCalendarOccurrence.init), timeZone: CalendarFixture.berlin)
        return MVCalendarListBuilder.rows(
            MVCalendarListInput(
                days: days, events: Dictionary(uniqueKeysWithValues: events.map { ($0.id, $0) }), queued: [:],
                calendars: Dictionary(uniqueKeysWithValues: CalendarFixture.calendars().map { ($0.id, $0) }),
                knownMonths: Set(known ?? [CalendarFixture.month(2026, 12), CalendarFixture.month(2027, 1)]),
                failedMonths: [:], span: MVCalendarListSpan(centre: CalendarFixture.month(2026, 12)), now: now,
                tappedDay: nil, clock: CalendarFixture.clock))
    }

    private func eventRow(_ rows: [MVCalendarRow], _ title: String) -> MVCalendarEventRow? {
        for case .event(let row) in rows where row.title == title { return row }
        return nil
    }

    func testTodaysRowsCarryTheNowLineBetweenPastAndComingAndOnePillEach() throws {
        let invitation = CalendarFixture.event(
            6, "Quarterly planning", start: CalendarFixture.local("2026-12-21T15:30"),
            end: CalendarFixture.local("2026-12-21T16:30"), calendar: CalendarFixture.work, organizer: mira,
            partstat: .needsAction)
        let built = rows(CalendarFixture.standardEvents() + [invitation])
        let ids = built.map(\.id)
        let running = ids.firstIndex(
            of: .event(
                MVEventKey(objectId: CalendarFixture.id(2).uuidString.lowercased(), recurrenceId: nil),
                CalendarFixture.day("2026-12-21")))!
        let nowLine = try XCTUnwrap(ids.firstIndex(of: .nowLine))
        XCTAssertEqual(nowLine, running + 1, "the now line follows the running event")
        guard case .nowLine(let time) = built[nowLine] else { return XCTFail() }
        XCTAssertEqual(time, "14:02")

        XCTAssertTrue(try XCTUnwrap(eventRow(built, "Standup")).isDimmed)
        XCTAssertEqual(eventRow(built, "1:1 with Mira")?.pillTone, .now)
        XCTAssertEqual(eventRow(built, "1:1 with Mira")?.pill, "Now · 28 min left")
        XCTAssertEqual(eventRow(built, "Dentist")?.pill, "in 58 min")
        let planning = try XCTUnwrap(eventRow(built, "Quarterly planning"))
        XCTAssertEqual(planning.pillTone, .waits)
        XCTAssertEqual(planning.bar, .outlined)
        XCTAssertEqual(planning.detail, "Mira Klein invited you")
        // Another day's event has no time pill.
        XCTAssertNil(eventRow(built, "Haircut")?.pill)
    }

    func testAnEventOverMidnightIsListedOnEachDayWithItsOwnTimes() throws {
        let train = CalendarFixture.event(
            9, "Night train", start: CalendarFixture.local("2026-12-25T22:30"),
            end: CalendarFixture.local("2026-12-27T06:00"), location: "Aachen Hbf")
        let built = rows([train])
        let parts = built.compactMap { row -> (MVCalendarDay, String, String?)? in
            if case .event(let event) = row { return (event.day, event.timeTop, event.timeBottom) }
            return nil
        }
        XCTAssertEqual(parts.map(\.0), ["2026-12-25", "2026-12-26", "2026-12-27"].map(CalendarFixture.day))
        XCTAssertEqual(parts[0].1, "22:30")
        // The end does not fit the time column: the first day says it first on its second line.
        XCTAssertNil(parts[0].2)
        XCTAssertEqual(eventRow(built, "Night train")?.detail, "until Sun 06:00 · Aachen Hbf")
        XCTAssertEqual(parts[1].1, "all-day")
        XCTAssertEqual(parts[1].2, "day 2/3")
        XCTAssertEqual(parts[2].1, "until")
        XCTAssertEqual(parts[2].2, "06:00")
    }

    func testARunOfMonthsNotSavedIsOneRowThatSaysItOnce() throws {
        let days = MVCalendarDays.bucket([], timeZone: CalendarFixture.berlin)
        let offline: [MVCalendarMonth: MVCalendarStore.Failure] = Dictionary(
            uniqueKeysWithValues: (1...3).map { (CalendarFixture.month(2027, $0), .unreachable) }
                + [(CalendarFixture.month(2027, 5), .unreachable)])
        let built = MVCalendarListBuilder.rows(
            MVCalendarListInput(
                days: days, events: [:], queued: [:], calendars: [:],
                knownMonths: [CalendarFixture.month(2026, 12), CalendarFixture.month(2027, 4)], failedMonths: offline,
                span: MVCalendarListSpan(centre: CalendarFixture.month(2026, 12)), now: CalendarFixture.now,
                tappedDay: nil, clock: CalendarFixture.clock))
        let missing = built.compactMap { row -> MVCalendarNotLoadedRow? in
            if case .notLoaded(let month) = row, month.state == .notSaved { return month }
            return nil
        }
        // January to March is one row; April is known (and free), so May starts a row of its own.
        XCTAssertEqual(missing.map(\.month), [CalendarFixture.month(2027, 1), CalendarFixture.month(2027, 5)])
        XCTAssertEqual(missing.first?.through, CalendarFixture.month(2027, 3))
        XCTAssertEqual(missing.first?.title, "January 2027 to March 2027 are not saved on this phone.")
        XCTAssertEqual(missing.last?.through, CalendarFixture.month(2027, 5))

        let geometry = MVCalendarListGeometry(
            heights: [.dayHeader: 40, .event: 58, .emptyDay: 36, .missingMonth: 120, .edge: 90, .month: 44],
            viewportHeight: 100)
        // A jump to a day inside the run lands on the run's row, and waits there for its month.
        let target = try XCTUnwrap(geometry.offsetY(jumpingTo: CalendarFixture.day("2027-02-10"), in: built))
        let runTop = geometry.tops(built)[
            try XCTUnwrap(built.firstIndex { $0.id == .notLoaded(CalendarFixture.month(2027, 1)) })]
        XCTAssertEqual(target, runTop)
        XCTAssertFalse(MVCalendarListGeometry.jumpIsFinal(CalendarFixture.day("2027-02-10"), in: built))
        let runRow = try XCTUnwrap(built.first { $0.id == .notLoaded(CalendarFixture.month(2027, 1)) })
        XCTAssertEqual(MVCalendarListGeometry.months(of: runRow), (1...3).map { CalendarFixture.month(2027, $0) })
    }

    /// A month the server could not finish says so under its own name, so the line scrolls with
    /// the month instead of appearing above the List, and a free-looking day there does not claim
    /// to be free.
    func testAnUnfinishedMonthSaysSoUnderItsNameAndItsEmptyDaysClaimNothing() throws {
        let days = MVCalendarDays.bucket(
            CalendarFixture.standardEvents().map(MVCalendarOccurrence.init), timeZone: CalendarFixture.berlin)
        func build(truncated: Set<MVCalendarMonth>, tapped: MVCalendarDay?) -> [MVCalendarRow] {
            MVCalendarListBuilder.rows(
                MVCalendarListInput(
                    days: days,
                    events: Dictionary(uniqueKeysWithValues: CalendarFixture.standardEvents().map { ($0.id, $0) }),
                    queued: [:],
                    calendars: Dictionary(uniqueKeysWithValues: CalendarFixture.calendars().map { ($0.id, $0) }),
                    knownMonths: [
                        CalendarFixture.month(2026, 12), CalendarFixture.month(2027, 1), CalendarFixture.month(2027, 2),
                    ],
                    failedMonths: [:], span: MVCalendarListSpan(centre: CalendarFixture.month(2026, 12)),
                    now: CalendarFixture.now, tappedDay: tapped, clock: CalendarFixture.clock,
                    truncatedMonths: truncated))
        }
        let january = CalendarFixture.month(2027, 1)
        let february = CalendarFixture.month(2027, 2)
        let built = build(truncated: [january, february], tapped: CalendarFixture.day("2027-01-03"))
        let ids = built.map(\.id)
        let line = try XCTUnwrap(ids.firstIndex(of: .truncated(january)))
        XCTAssertEqual(ids[line - 1], .month(january), "the line sits under its month's name")
        XCTAssertLessThan(line, try XCTUnwrap(ids.firstIndex(of: .day(CalendarFixture.day("2027-01-03")))))
        // February lists no day at all and still says it, under its own name, before the next month.
        let februaryLine = try XCTUnwrap(ids.firstIndex(of: .truncated(february)))
        XCTAssertEqual(ids[februaryLine - 1], .month(february))
        XCTAssertLessThan(februaryLine, try XCTUnwrap(ids.firstIndex(of: .notLoaded(CalendarFixture.month(2027, 3)))))
        XCTAssertTrue(
            built.contains(.emptyDay(CalendarFixture.day("2027-01-03"), text: "Nothing known for this day yet")))

        let finished = build(truncated: [], tapped: CalendarFixture.day("2027-01-03"))
        XCTAssertFalse(finished.contains { if case .truncated = $0 { return true } else { return false } })
        XCTAssertTrue(finished.contains(.emptyDay(CalendarFixture.day("2027-01-03"), text: "Nothing planned")))

        // A day opened near the top of such a month lands with the month's name and line above it.
        let geometry = MVCalendarListGeometry(
            heights: [
                .month: 44, .truncated: 60, .dayHeader: 40, .emptyDay: 36, .event: 58, .eventWithPill: 58, .nowLine: 20,
                .notLoaded: 230, .missingMonth: 120, .edge: 90,
            ],
            viewportHeight: 700)
        let tops = geometry.tops(built)
        let target = try XCTUnwrap(geometry.offsetY(jumpingTo: CalendarFixture.day("2027-01-03"), in: built))
        XCTAssertEqual(target, tops[line - 1])
        // In a finished month the same jump puts the day itself at the top.
        let finishedTops = geometry.tops(finished)
        let header = try XCTUnwrap(finished.firstIndex { $0.id == .day(CalendarFixture.day("2027-01-03")) })
        XCTAssertEqual(
            geometry.offsetY(jumpingTo: CalendarFixture.day("2027-01-03"), in: finished), finishedTops[header])
    }

    func testAMonthNotKnownIsOneRowAndNeverAFreeDay() {
        let built = rows(CalendarFixture.standardEvents(), known: [CalendarFixture.month(2026, 12)])
        XCTAssertTrue(built.contains { $0.id == .notLoaded(CalendarFixture.month(2027, 1)) })
        XCTAssertNil(eventRow(built, "Haircut"))
        XCTAssertEqual(built.first?.id, .edge(.start))
        XCTAssertEqual(built.last?.id, .edge(.end))
        // Today is listed even with nothing planned.
        let quiet = rows([])
        XCTAssertTrue(quiet.contains { $0.id == .empty(CalendarFixture.day("2026-12-21")) })
    }

    func testAVideoLinkReadsAsAVideoCallAndAFreeEventIsDrawnThin() {
        let call = CalendarFixture.event(
            10, "Standup", start: CalendarFixture.local("2026-12-22T09:00"),
            end: CalendarFixture.local("2026-12-22T09:15"),
            location: "https://meet.example.com/standup")
        let todo = CalendarFixture.event(
            11, "Renew passport", start: CalendarFixture.local("2026-12-22T10:00"),
            end: CalendarFixture.local("2026-12-22T10:30"), transparency: .transparent)
        let built = rows([call, todo])
        XCTAssertEqual(eventRow(built, "Standup")?.detail, "Video call")
        // Free is said by the thin bar and the regular title, as the row is drawn.
        XCTAssertNil(eventRow(built, "Renew passport")?.detail)
        XCTAssertEqual(eventRow(built, "Renew passport")?.bar, .thin)
        XCTAssertEqual(eventRow(built, "Renew passport")?.isRegularWeight, true)
    }

    // MARK: - Strips

    func testTheWeekStripStartsOnThePhonesFirstDayAndMarksUnknownDays() {
        let colors = [CalendarFixture.day("2026-12-21"): ["#a", "#b", "#a", "#c", "#d"]]
        let monday = MVCalendarStripBuilder(
            today: CalendarFixture.day("2026-12-21"), selectedDay: CalendarFixture.day("2026-12-23"),
            firstWeekday: .monday, knownMonths: [CalendarFixture.month(2026, 12)], colorsByDay: colors)
        let week = monday.week(containing: CalendarFixture.day("2026-12-31"))
        XCTAssertEqual(week.days.first?.day, CalendarFixture.day("2026-12-28"))
        XCTAssertEqual(week.number, 53)
        XCTAssertEqual(week.days.map(\.isNotKnown), [false, false, false, false, true, true, true])

        let thisWeek = monday.week(containing: CalendarFixture.day("2026-12-21"))
        XCTAssertEqual(thisWeek.number, 52)
        XCTAssertEqual(thisWeek.days[0].dots, ["#a", "#b", "#c"], "distinct calendars, three at most")
        XCTAssertTrue(thisWeek.days[2].isSelected)

        let sunday = MVCalendarStripBuilder(
            today: CalendarFixture.day("2026-12-21"), selectedDay: CalendarFixture.day("2026-12-21"),
            firstWeekday: .sunday, knownMonths: [], colorsByDay: [:])
        XCTAssertEqual(
            sunday.week(containing: CalendarFixture.day("2026-12-21")).days.first?.day,
            CalendarFixture.day("2026-12-20"))
        // Where weeks start on Sunday the region counts them: week 1 holds 1 January, so the row
        // of 27 December 2026 to 2 January 2027 is week 1 and the next one week 2.
        XCTAssertEqual(sunday.week(containing: CalendarFixture.day("2027-01-01")).number, 1)
        XCTAssertEqual(sunday.week(containing: CalendarFixture.day("2026-12-26")).number, 52)
        XCTAssertEqual(sunday.week(containing: CalendarFixture.day("2027-01-04")).number, 2)
    }

    /// The open month is one height whatever month it shows, so the List under it never moves
    /// when the month in view changes.
    func testEveryOpenMonthHasTheSameNumberOfWeekRows() {
        for first in [MVWeekday.monday, .sunday] {
            let builder = MVCalendarStripBuilder(
                today: CalendarFixture.day("2026-12-21"), selectedDay: CalendarFixture.day("2026-12-21"),
                firstWeekday: first, knownMonths: [], colorsByDay: [:])
            // February 2026 fills four Sunday-start weeks; August 2026 needs six of them.
            let counts = Set(
                (1...24).map { builder.month(CalendarFixture.month(2025 + ($0 - 1) / 12, ($0 - 1) % 12 + 1)).count })
            XCTAssertEqual(counts.count, 1, "\(first): \(counts)")
            let february = builder.month(CalendarFixture.month(2026, 2))
            XCTAssertTrue(february[0].days.contains { $0.day == CalendarFixture.day("2026-02-01") })
            XCTAssertEqual(february.last?.days.last?.isOtherMonth, true)
        }
    }

    /// The Today pill stays away while today's month is still loading: its row is where the List
    /// shows today.
    func testTodaysMonthStillLoadingCountsAsTodayOnScreen() {
        XCTAssertTrue(
            MVCalendarListGeometry.standsForToday(
                .notLoaded(
                    MVCalendarNotLoadedRow(
                        month: CalendarFixture.month(2026, 12), state: .loading, title: "Loading December…", text: nil)),
                today: CalendarFixture.day("2026-12-21")),
            "today's month still loading is where the List shows today")
        XCTAssertFalse(
            MVCalendarListGeometry.standsForToday(
                .notLoaded(
                    MVCalendarNotLoadedRow(
                        month: CalendarFixture.month(2027, 1), state: .loading, title: "Loading January…", text: nil)),
                today: CalendarFixture.day("2026-12-21")))
    }

    func testTimesFollowThePhonesClockStyle() {
        let twelve = MVCalendarClock(timeZone: CalendarFixture.berlin, uses24Hour: false, firstWeekday: .sunday)
        XCTAssertEqual(twelve.time(minuteOfDay: 0), "12:00 AM")
        XCTAssertEqual(twelve.time(minuteOfDay: 13 * 60 + 5), "1:05 PM")
        XCTAssertEqual(CalendarFixture.clock.time(minuteOfDay: 9 * 60), "09:00")
    }

    // MARK: - The gate

    func testNoCalendarDestinationOpensWithTheSwitchOffOutsideAFixtureRun() {
        let key = MVEventKey(objectId: "e", recurrenceId: nil)
        let routes: [Route] = [
            .calendar, .calendarEvent(key), .calendarInvitations, .calendarSearch, .calendarSettings,
            .calendarPage(UUID()), .calendarSetup,
        ]
        for route in routes {
            XCTAssertFalse(off(route, fixtureMode: false), "\(route)")
            XCTAssertTrue(off(route, fixtureMode: true), "\(route)")
        }
    }

    private func off(_ route: Route, fixtureMode: Bool) -> Bool {
        MVCalendarContactsGate.allowsDestination(
            route, areasAreReachable: false, areasAreOffered: false, fixtureMode: fixtureMode)
    }
}
