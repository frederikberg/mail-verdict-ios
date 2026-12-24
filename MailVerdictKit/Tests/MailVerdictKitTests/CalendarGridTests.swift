import XCTest

@testable import MailVerdictKit

/// A server answering the revert of a moved occurrence: it records each one and answers the
/// occurrence at the time its recurrence id names.
actor FakeMoveServer: MVCalendarMoveBackend {
    private(set) var reverts: [(UUID, String, Bool)] = []
    let events: [MVEventKey: EventInstance]

    init(_ events: [EventInstance]) {
        self.events = Dictionary(events.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    func revertOccurrence(objectId: UUID, recurrenceId: String, notify: Bool) async throws -> EventInstance {
        reverts.append((objectId, recurrenceId, notify))
        let key = MVEventKey(objectId: objectId.uuidString.lowercased(), recurrenceId: recurrenceId)
        guard let event = events[key] else { throw MVError.detail("Event not found", statusCode: 404) }
        let start = CalendarFixture.instant(
            "\(recurrenceId.prefix(4))-\(recurrenceId.dropFirst(4).prefix(2))-\(recurrenceId.dropFirst(6).prefix(2))T"
                + "\(recurrenceId.dropFirst(9).prefix(2)):\(recurrenceId.dropFirst(11).prefix(2)):00Z")
        return event.with(
            start: start, end: start.addingTimeInterval(event.dtend.timeIntervalSince(event.dtstart)),
            isException: false, mailed: EventMailOut())
    }
}

extension EventInstance {
    func with(start: Date, end: Date, isException: Bool, mailed: EventMailOut?) -> EventInstance {
        EventInstance(
            objectId: objectId, recurrenceId: recurrenceId, calendarId: calendarId, uid: uid, summary: summary,
            dtstart: start, dtend: end, tz: tz, allDay: allDay, location: location, description: description,
            status: status, sequence: sequence + 1, rrule: rrule, organizer: organizer, attendees: attendees,
            partstat: partstat, isRecurring: isRecurring, isException: isException, pending: false,
            syncError: syncError, ownReply: ownReply, sourceMessageId: sourceMessageId, readOnly: readOnly,
            reminders: reminders, transparency: transparency, url: url, reminds: reminds, mailed: mailed)
    }
}

@MainActor
final class CalendarGridTests: XCTestCase {
    private let berlin = CalendarFixture.berlin
    private let today = CalendarFixture.day("2026-12-21")

    private func makeStore(_ events: [EventInstance] = CalendarFixture.standardEvents()) async -> MVCalendarStore {
        await makeStoreAndServer(events).store
    }

    private func makeStoreAndServer(_ events: [EventInstance] = CalendarFixture.standardEvents()) async -> (
        store: MVCalendarStore, server: FakeCalendarServer
    ) {
        let server = FakeCalendarServer(
            events: events, calendars: CalendarFixture.calendars(), timeZone: CalendarFixture.berlin)
        let store = MVCalendarStore(
            backend: server, storage: MVMemoryCalendarStorage(), clock: CalendarFixture.clock,
            now: { CalendarFixture.now }, saveDelay: .milliseconds(1))
        await store.load()
        await store.settle()
        return (store, server)
    }

    private func page(
        _ store: MVCalendarStore, from day: MVCalendarDay, columns: Int, drag: MVCalendarDragPreview? = nil
    )
        -> MVCalendarGridPage
    {
        MVCalendarGridBuilder.page(
            firstDay: day, columns: columns, input: MVCalendarGridInput(store: store, drag: drag))
    }

    private func defaults() -> UserDefaults {
        let name = "calendar-grid-tests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    // MARK: - The view menu, the remembered view, the kept day

    func testTheListIsTheDefaultAndTheChosenViewIsRememberedOnThisPhone() async {
        let store = await makeStore()
        let defaults = defaults()
        let choice = MVCalendarViewChoice(defaults: defaults)
        XCTAssertEqual(choice.current, .list)

        choice.select(.week, store: store)
        XCTAssertEqual(choice.current, .week)
        // A later screen, or the next start of the app, opens in the view chosen last.
        XCTAssertEqual(MVCalendarViewChoice(defaults: defaults).current, .week)
    }

    func testSwitchingViewsKeepsTheDayAndTheListOpensOnIt() async {
        let store = await makeStore()
        let choice = MVCalendarViewChoice(defaults: defaults())
        let day = CalendarFixture.day("2027-01-13")

        choice.select(.day, store: store)
        store.open(day)
        choice.select(.week, store: store)
        XCTAssertEqual(store.selectedDay, day)
        XCTAssertEqual(
            MVCalendarView.week.firstDay(selected: store.selectedDay, firstWeekday: .monday),
            CalendarFixture.day("2027-01-11"))

        store.cancelJump()
        choice.select(.list, store: store)
        XCTAssertEqual(store.selectedDay, day)
        // The List owes a jump to the day the grid showed, and lists it even if it were free.
        XCTAssertEqual(store.jump?.day, day)
        XCTAssertEqual(store.tappedDay, day)
    }

    func testADayTappedInTheMonthOpensInListOrDayWhicheverWasUsedLast() async {
        let store = await makeStore()
        let choice = MVCalendarViewChoice(defaults: defaults())
        let day = CalendarFixture.day("2026-12-23")

        choice.select(.month, store: store)
        choice.open(day, store: store)
        XCTAssertEqual(choice.current, .list)
        XCTAssertEqual(store.selectedDay, day)

        choice.select(.day, store: store)
        choice.select(.month, store: store)
        choice.open(CalendarFixture.day("2026-12-28"), store: store)
        XCTAssertEqual(choice.current, .day)
        XCTAssertEqual(store.selectedDay, CalendarFixture.day("2026-12-28"))
    }

    func testTheInvitationCountFollowsTheLiveEvent() async {
        let store = await makeStore()
        store.apply([.calendarInvitationsChanged(count: 7)])
        XCTAssertEqual(store.invitationsLine, "7 invitations wait for you")
    }

    // MARK: - What each column draws

    func testAWeekStartsOnThePhonesFirstWeekdayAndOnlyTodayHasTheNowLine() async {
        let store = await makeStore()
        let first = MVCalendarView.week.firstDay(selected: today, firstWeekday: .sunday)
        XCTAssertEqual(first, CalendarFixture.day("2026-12-20"))
        let week = page(store, from: first, columns: 7)
        XCTAssertEqual(week.days.count, 7)
        XCTAssertEqual(week.columns.filter(\.isToday).map(\.day), [today])
        XCTAssertEqual(week.columns.compactMap(\.nowMinute), [14 * 60 + 2])
        XCTAssertEqual(week.nowText, "14:02")

        let nextWeek = page(store, from: first.adding(days: 7), columns: 7)
        XCTAssertNil(nextWeek.nowText)
        XCTAssertTrue(nextWeek.columns.allSatisfy { $0.nowMinute == nil })
    }

    /// A finger just above or below a short event takes it; farther off it takes nothing, and
    /// between two events it takes the nearer one. A block under the finger always wins.
    func testAFingerBesideAShortEventTakesItAndTheNearerOfTwo() async {
        let store = await makeStore([
            CalendarFixture.timed(60, "Call", "2026-12-23T11:00", "2026-12-23T11:15"),
            CalendarFixture.timed(61, "Tea", "2026-12-23T11:45", "2026-12-23T12:00"),
        ])
        let day = page(store, from: CalendarFixture.day("2026-12-23"), columns: 1).columns[0]
        let geometry = MVCalendarGridGeometry()
        func near(_ minute: Double) -> String? {
            geometry.blockNear(in: day, x: 20, minute: minute, columnWidth: 340)?.title
        }
        XCTAssertEqual(near(11 * 60 + 5), "Call")
        XCTAssertEqual(near(10 * 60 + 50), "Call", "8 pt above")
        XCTAssertEqual(near(11 * 60 + 22), "Call", "nearer Call than Tea")
        XCTAssertEqual(near(11 * 60 + 38), "Tea", "nearer Tea than Call")
        XCTAssertNil(near(10 * 60 + 40), "16 pt above is not near")
    }

    func testOverlappingEventsShareTheColumnAndWhatIsOverTodayIsDimmed() async {
        let events =
            CalendarFixture.standardEvents() + [
                CalendarFixture.timed(6, "Quarterly planning", "2026-12-21T15:30", "2026-12-21T16:30")
            ]
        let store = await makeStore(events)
        let day = page(store, from: today, columns: 1).columns[0]
        let byTitle = Dictionary(day.blocks.map { ($0.title, $0) }, uniquingKeysWith: { first, _ in first })

        // A finger on the right half at 16:00 takes the invitation, on the left at 15:10 the Dentist.
        let geometry = MVCalendarGridGeometry()
        XCTAssertEqual(geometry.block(in: day, x: 300, minute: 960, columnWidth: 340)?.title, "Quarterly planning")
        XCTAssertEqual(geometry.block(in: day, x: 20, minute: 910, columnWidth: 340)?.title, "Dentist")
        XCTAssertNil(geometry.block(in: day, x: 20, minute: 600, columnWidth: 340))
        XCTAssertEqual(byTitle["Dentist"]?.columns, 2)
        XCTAssertEqual(byTitle["Quarterly planning"]?.column, 1)
        XCTAssertEqual(byTitle["Standup"]?.columns, 1)
        XCTAssertEqual(byTitle["Standup"]?.isDimmed, true)
        XCTAssertEqual(byTitle["1:1 with Mira"]?.isDimmed, false)
        XCTAssertEqual(byTitle["Dentist"]?.startMinute, 15 * 60)
        XCTAssertEqual(byTitle["Dentist"]?.endMinute, 15 * 60 + 45)
        XCTAssertEqual(byTitle["Dentist"]?.accessibilityLabel, "Dentist, 15:00 to 15:45, Personal")
        // A short event is drawn tall enough for its title.
        XCTAssertEqual(byTitle["Standup"]?.endMinute, 9 * 60 + MVCalendarGridBlock.minimumMinutes)
    }

    func testAnEventCrossingMidnightIsCutPerColumnAndItsWholeDaysSitInTheAllDayRow() async {
        let events = [
            CalendarFixture.timed(7, "Night train", "2026-12-22T22:30", "2026-12-24T06:00"),
            CalendarFixture.event(
                8, "Conference", start: CalendarFixture.instant("2026-12-22T00:00:00Z"),
                end: CalendarFixture.instant("2026-12-24T00:00:00Z"), allDay: true),
        ]
        let store = await makeStore(events)
        let three = page(store, from: CalendarFixture.day("2026-12-22"), columns: 3)

        let first = three.columns[0].blocks.first { $0.title == "Night train" }
        let last = three.columns[2].blocks.first { $0.title == "Night train" }
        XCTAssertEqual(first?.startMinute, 22 * 60 + 30)
        XCTAssertEqual(first?.endMinute, 1440)
        XCTAssertEqual(last?.startMinute, 0)
        XCTAssertEqual(last?.endMinute, 6 * 60)
        XCTAssertTrue(three.columns[1].blocks.isEmpty)

        let train = three.allDay.first { $0.title == "Night train" }
        XCTAssertEqual(train.map { [$0.startColumn, $0.endColumn] }, [1, 1])
        let conference = three.allDay.first { $0.title == "Conference" }
        XCTAssertEqual(conference.map { [$0.startColumn, $0.endColumn] }, [0, 1])
    }

    // MARK: - The all-day area

    /// Midnight UTC of `day` to midnight UTC `days` later: an all-day event on the wire.
    private func allDay(
        _ n: Int, _ title: String, _ day: String, days: Int = 1, calendar: UUID = CalendarFixture.personal,
        rrule: String? = nil
    ) -> EventInstance {
        let start = CalendarFixture.instant("\(day)T00:00:00Z")
        return CalendarFixture.event(
            n, title, start: start, end: start.addingTimeInterval(TimeInterval(days) * 86_400), calendar: calendar,
            allDay: true, rrule: rrule)
    }

    func testADayFullOfAllDayEventsShowsEveryOneAndTheirOrder() async {
        // Six on Wednesday the 23rd, entered in no particular order: a birthday, two Work events,
        // two Personal ones of which one runs three days, and a Work event over two days.
        let store = await makeStore([
            allDay(20, "Payday", "2026-12-23", rrule: "FREQ=MONTHLY"),
            allDay(21, "No meetings", "2026-12-23", calendar: CalendarFixture.work),
            allDay(22, "Archive day", "2026-12-23", calendar: CalendarFixture.work),
            allDay(23, "Vacation", "2026-12-23", days: 3),
            allDay(24, "Stand-in for Mira", "2026-12-23", days: 2, calendar: CalendarFixture.work),
        ])
        store.setBirthdays(from: [
            ContactResponse(
                id: CalendarFixture.id(90), addressbookId: CalendarFixture.id(500), addressbookName: "Personal",
                readOnly: false, summary: "Clara Neumann", birthday: "1992-12-23",
                name: ContactNameIO(given: "Clara", family: "Neumann"))
        ])
        let wednesday = CalendarFixture.day("2026-12-23")
        for columns in [1, 3] {
            let page = page(store, from: wednesday, columns: columns)
            // Nothing is folded away: every event has a pill, each in a lane of its own. The
            // events over several days come first, longest first, then the day's own events by
            // calendar (Personal before Work, as the calendars are listed) and by title, and the
            // birthday last.
            XCTAssertEqual(
                page.allDay.sorted { $0.lane < $1.lane }.map(\.title),
                [
                    "Vacation", "Stand-in for Mira", "Payday", "Archive day", "No meetings",
                    "Clara Neumann’s birthday",
                ], "\(columns) columns")
            XCTAssertEqual(page.allDayLaneCount, 6)
            XCTAssertEqual(page.allDay.first { $0.title == "Payday" }?.repeats, true)
            XCTAssertEqual(page.allDay.first { $0.isBirthday }?.title, "Clara Neumann’s birthday")
        }
    }

    func testAnEventOverSeveralDaysKeepsOneLaneAcrossThemAboveEachDaysOwn() async {
        // Tuesday holds two of its own, Wednesday one of its own and a two-day stand-in that
        // starts there, Thursday the stand-in's second day and one of its own.
        let store = await makeStore([
            allDay(20, "Recycling", "2026-12-22"),
            allDay(21, "School closed", "2026-12-22"),
            allDay(22, "Payday", "2026-12-23"),
            allDay(23, "Stand-in for Mira", "2026-12-23", days: 2, calendar: CalendarFixture.work),
            allDay(24, "Bike service", "2026-12-24"),
        ])
        let three = page(store, from: CalendarFixture.day("2026-12-22"), columns: 3)
        let standIn = three.allDay.filter { $0.title == "Stand-in for Mira" }
        // One pill across both its days, not one per day, in the lane above Wednesday's and
        // Thursday's own events.
        XCTAssertEqual(standIn.map { [$0.startColumn, $0.endColumn] }, [[1, 2]])
        let lane = try? XCTUnwrap(standIn.first?.lane)
        for title in ["Payday", "Bike service"] {
            XCTAssertGreaterThan(three.allDay.first { $0.title == title }?.lane ?? -1, lane ?? .max, title)
        }
        // Every pill of a lane is apart from the others in that lane.
        for item in three.allDay {
            let overlapping = three.allDay.filter {
                $0.lane == item.lane && $0.key != item.key && $0.startColumn <= item.endColumn
                    && item.startColumn <= $0.endColumn
            }
            XCTAssertTrue(overlapping.isEmpty, item.title)
        }
        XCTAssertEqual(three.allDay.count, 5)
    }

    func testEveryPillStaysWithinTheColumnsItCoversInEveryView() async {
        let store = await makeStore([
            allDay(20, "No meetings whatsoever, all day long", "2026-12-21"),
            allDay(21, "Vacation", "2026-12-22", days: 3),
            allDay(22, "Stand-in for Mira", "2026-12-23", days: 2, calendar: CalendarFixture.work),
            allDay(23, "Recycling pickup", "2026-12-23"),
            allDay(24, "Payday", "2026-12-23", rrule: "FREQ=MONTHLY"),
            allDay(25, "Pick up the bike", "2026-12-24"),
            allDay(26, "Ada's farewell", "2026-12-24", calendar: CalendarFixture.work),
        ])
        // Week on a phone (seven columns of about 47 points), 3 Days, Day, and a column narrower
        // than any title.
        for (columns, columnWidth) in [(7, 47.0), (3, 109.0), (1, 330.0), (7, 3.0)] {
            let page = page(store, from: today, columns: columns)
            XCTAssertFalse(page.allDay.isEmpty)
            for item in page.allDay {
                let frame = item.frame(columnWidth: columnWidth, rowHeight: 25, gap: 2)
                let label = "\(item.title), \(columns) columns of \(columnWidth)"
                XCTAssertGreaterThanOrEqual(frame.x, columnWidth * Double(item.startColumn), label)
                XCTAssertLessThanOrEqual(frame.x + frame.width, columnWidth * Double(item.endColumn + 1), label)
                XCTAssertGreaterThanOrEqual(frame.width, 0, label)
                XCTAssertEqual(frame.y, 25 * Double(item.lane), label)
                XCTAssertEqual(frame.height, 23, label)
                // Two pills of one lane never share a point.
                for other in page.allDay where other.lane == item.lane && other.key != item.key {
                    let next = other.frame(columnWidth: columnWidth, rowHeight: 25, gap: 2)
                    XCTAssertTrue(
                        frame.x + frame.width <= next.x || next.x + next.width <= frame.x,
                        "\(label) against \(other.title)")
                }
            }
        }
    }

    func testTheAllDayAreaShowsUpToThreeRowsAndAHalfAndChangesHeightOnlyWhenThePageTurns() {
        XCTAssertEqual(MVCalendarAllDayArea.rows(lanes: 0), 0)
        XCTAssertEqual(MVCalendarAllDayArea.rows(lanes: 2), 2)
        XCTAssertEqual(MVCalendarAllDayArea.rows(lanes: 3), 3)
        // More than three: three and a half, the cut row telling there is more to scroll to.
        XCTAssertEqual(MVCalendarAllDayArea.rows(lanes: 4), 3.5)
        XCTAssertEqual(MVCalendarAllDayArea.rows(lanes: 9), 3.5)

        var area = MVCalendarAllDayArea()
        XCTAssertTrue(area.pageTurned(lanes: 2))
        XCTAssertEqual(area.rows, 2)
        // While the page is read: an event removed leaves the height, one more lane grows it once.
        XCTAssertFalse(area.contentChanged(lanes: 1))
        XCTAssertEqual(area.rows, 2)
        XCTAssertTrue(area.contentChanged(lanes: 3))
        XCTAssertEqual(area.rows, 3)
        XCTAssertFalse(area.contentChanged(lanes: 3))
        // Turning the page takes the new page's height, smaller too, and none for a page without.
        XCTAssertTrue(area.pageTurned(lanes: 6))
        XCTAssertEqual(area.rows, 3.5)
        XCTAssertTrue(area.pageTurned(lanes: 0))
        XCTAssertEqual(area.rows, 0)
        XCTAssertFalse(area.pageTurned(lanes: 0))
    }

    func testTheLooksOfAnInvitationTentativeFreeAndAnEventWaitingOnThePhone() async {
        let mira = EventOrganizer(email: "mira@example.com", cn: "Mira Klein")
        let events = [
            CalendarFixture.event(
                30, "Planning", start: CalendarFixture.local("2026-12-23T10:00"),
                end: CalendarFixture.local("2026-12-23T11:00"), calendar: CalendarFixture.work, organizer: mira,
                partstat: .needsAction),
            CalendarFixture.event(
                31, "Book club", start: CalendarFixture.local("2026-12-23T12:00"),
                end: CalendarFixture.local("2026-12-23T13:00"), organizer: mira, partstat: .tentative),
            CalendarFixture.event(
                32, "Renew passport", start: CalendarFixture.local("2026-12-23T14:00"),
                end: CalendarFixture.local("2026-12-23T14:30"), transparency: .transparent),
        ]
        let store = await makeStore(events)
        let blocks = page(store, from: CalendarFixture.day("2026-12-23"), columns: 1).columns[0].blocks
        let style = Dictionary(blocks.map { ($0.title, $0.style) }, uniquingKeysWith: { first, _ in first })
        XCTAssertEqual(style["Planning"], .outlined)
        XCTAssertEqual(style["Book club"], .striped)
        XCTAssertEqual(style["Renew passport"], .free)
        XCTAssertEqual(blocks.first { $0.title == "Planning" }?.detail, "Mira Klein invited you")

        let queued = MVQueuedEvent(
            uid: "q1", calendarId: CalendarFixture.personal, summary: "Call the landlord",
            times: CalendarTimeRules.createTimed(
                start: MVWallClock(day: today, hour: 20, minute: 30), end: MVWallClock(day: today, hour: 21, minute: 0),
                timeZone: berlin),
            allDay: false, start: CalendarFixture.local("2026-12-21T20:30"),
            end: CalendarFixture.local("2026-12-21T21:00"), createdAt: CalendarFixture.now)
        await store.enqueue(queued)
        let waiting = page(store, from: today, columns: 1).columns[0].blocks.first { $0.title == "Call the landlord" }
        // Waiting to be saved is not "over": drawn at full strength, saying it is on the phone only.
        XCTAssertEqual(waiting?.isDimmed, false)
        XCTAssertEqual(waiting?.isQueued, true)
        XCTAssertEqual(waiting?.detail, "Not sent yet")
    }

    func testADayWhoseMonthIsNotKnownIsNeverDrawnFree() async {
        let store = await makeStore()
        let march = page(store, from: CalendarFixture.day("2027-03-10"), columns: 1).columns[0]
        XCTAssertNotEqual(march.known, .known)
        XCTAssertTrue(march.blocks.isEmpty)
        XCTAssertEqual(march.unknownText, "Loading March…")

        store.show(months: [CalendarFixture.month(2027, 3)])
        await store.settle()
        XCTAssertEqual(page(store, from: CalendarFixture.day("2027-03-10"), columns: 1).columns[0].known, .known)
    }

    func testAGridFarBeyondTheListsEdgeMovesTheSpanAndReadsItsMonths() async {
        let store = await makeStore()
        let far = CalendarFixture.month(2031, 5)
        store.show(months: [far])
        await store.settle()
        XCTAssertTrue(store.span.contains(far))
        XCTAssertTrue(store.cache.isKnown(far))
    }

    /// Above 3 Days and Week, and above Day while the strip heads it, a birthday is the cake beside
    /// its day's number and leaves the all-day area, where it was the last item and the first a
    /// full day hides; Day on a short window has no header and keeps it.
    func testABirthdayStandsInTheDayHeaderAndLeavesTheAllDayAreaWhereAHeaderShowsIt() async {
        let holiday = CalendarFixture.event(
            63, "Public holiday", start: CalendarFixture.instant("2026-12-23T00:00:00Z"),
            end: CalendarFixture.instant("2026-12-24T00:00:00Z"), allDay: true)
        let store = await makeStore([holiday])
        store.setBirthdays(from: [
            ContactResponse(
                id: CalendarFixture.id(91), addressbookId: CalendarFixture.id(500), addressbookName: "Personal",
                readOnly: false, summary: "Jonas Albrecht", birthday: "1988-12-23",
                name: ContactNameIO(given: "Jonas", family: "Albrecht"))
        ])
        for (view, short, inHeader) in [
            (MVCalendarView.week, false, true), (.week, true, true), (.threeDays, true, true), (.day, false, true),
            (.day, true, false), (.list, false, false), (.month, false, false),
        ] {
            XCTAssertEqual(
                MVCalendarChrome(view: view, isShort: short).birthdaysInDayHeaders, inHeader, "\(view) short \(short)")
        }
        let input = MVCalendarGridInput(store: store, birthdaysInHeaders: true)
        let page = MVCalendarGridBuilder.page(firstDay: today, columns: 3, input: input)
        XCTAssertEqual(page.allDay.map(\.title), ["Public holiday"], "the birthday left the area")
        XCTAssertEqual(page.allDayLaneCount, 1, "and takes no lane")
        let birthday = CalendarFixture.day("2026-12-23")
        let kept = MVCalendarGridBuilder.page(firstDay: birthday, columns: 1, input: MVCalendarGridInput(store: store))
        XCTAssertEqual(kept.allDay.map(\.title), ["Public holiday", "Jonas Albrecht’s birthday"])
        let header = store.strip.week(containing: birthday).days.first { $0.day == birthday }
        XCTAssertEqual(header?.birthdays.map(\.title), ["Jonas Albrecht’s birthday"])
        XCTAssertEqual(
            header?.birthdays.first.map { store.destination(for: $0.key) }, .person(.contact(CalendarFixture.id(91))))
    }

    func testABirthdayIsDrawnInEveryViewAndNothingTakesALaneItCannotDraw() async {
        let store = await makeStore()
        store.setBirthdays(from: [
            ContactResponse(
                id: CalendarFixture.id(90), addressbookId: CalendarFixture.id(500), addressbookName: "Personal",
                readOnly: false, summary: "Clara Neumann", birthday: "1992-12-21",
                name: ContactNameIO(given: "Clara", family: "Neumann"))
        ])
        let title = "Clara Neumann’s birthday"
        for columns in [1, 3, 7] {
            let first = columns == 7 ? CalendarFixture.day("2026-12-20") : today
            let row = page(store, from: first, columns: columns).allDay
            XCTAssertEqual(row.map(\.title), [title], "\(columns) columns")
            XCTAssertEqual(row.first?.colorHex, MVBirthdayCalendar.colorHex)
            XCTAssertEqual(row.first?.style, .free, "Free, as the List draws it")
        }
        let index = MVCalendarMonthIndex(around: today, firstWeekday: .monday)
        let week = MVCalendarMonthBuilder.week(
            index.week(of: today), in: index, focus: CalendarFixture.month(2026, 12),
            input: MVCalendarGridInput(store: store))
        XCTAssertEqual(week.items.first { $0.title == title }?.isFilled, false, "one day: a chip")
        XCTAssertEqual(week.items.first { $0.title == title }?.style, .free)
        // A tap on it opens the person, not an event.
        let key = try? XCTUnwrap(page(store, from: today, columns: 1).allDay.first?.key)
        XCTAssertEqual(key.map(store.destination), .person(.contact(CalendarFixture.id(90))))

        // An entry with nothing to draw it from (here: a key no event, queue or birthday has)
        // takes no lane and no column, and is not counted.
        var input = MVCalendarGridInput(store: store)
        let ghost = MVCalendarOccurrence(
            key: MVEventKey(objectId: "gone", recurrenceId: nil), start: CalendarFixture.local("2026-12-21T15:00"),
            end: CalendarFixture.local("2026-12-21T15:30"), allDay: false)
        let allDayGhost = MVCalendarOccurrence(
            key: MVEventKey(objectId: "gone-all-day", recurrenceId: nil),
            start: CalendarFixture.instant("2026-12-21T00:00:00Z"),
            end: CalendarFixture.instant("2026-12-22T00:00:00Z"),
            allDay: true)
        for (day, entries) in MVCalendarDays.bucket([ghost, allDayGhost], timeZone: berlin) {
            input.days[day, default: []].append(contentsOf: entries)
        }
        let day = MVCalendarGridBuilder.page(firstDay: today, columns: 1, input: input)
        XCTAssertEqual(day.allDay.map(\.title), [title])
        XCTAssertEqual(day.allDayLaneCount, 1)
        XCTAssertEqual(day.columns[0].blocks.first { $0.title == "Dentist" }?.columns, 1)
        let month = MVCalendarMonthBuilder.week(
            index.week(of: today), in: index, focus: CalendarFixture.month(2026, 12), input: input)
        XCTAssertEqual(month.days[0].more, 0)
        XCTAssertEqual(month.days[0].accessibilityLabel, "Monday 21 December, today, 4 events")
    }

    func testAPillOverDaysBeyondThePageSaysItRunsOn() async {
        let events = [
            CalendarFixture.event(
                20, "Conference", start: CalendarFixture.instant("2026-12-20T00:00:00Z"),
                end: CalendarFixture.instant("2026-12-24T00:00:00Z"), allDay: true),
            CalendarFixture.event(
                21, "Holiday", start: CalendarFixture.instant("2026-12-21T00:00:00Z"),
                end: CalendarFixture.instant("2026-12-22T00:00:00Z"), allDay: true),
        ]
        let store = await makeStore(events)
        let day = page(store, from: today, columns: 1)
        XCTAssertEqual(day.allDay.map(\.title), ["Conference", "Holiday"])
        XCTAssertEqual(
            day.allDay.first { $0.title == "Conference" }.map { [$0.continuesBefore, $0.continuesAfter] },
            [true, true])
        let three = page(store, from: today, columns: 3)
        XCTAssertEqual(
            three.allDay.first { $0.title == "Conference" }.map { [$0.continuesBefore, $0.continuesAfter] },
            [true, false])
    }

    func testDaysNotKnownSayItOnceAcrossThePage() async {
        let store = await makeStore()
        // A week from the last days of March into April, neither of them read yet.
        let week = page(store, from: CalendarFixture.day("2027-03-28"), columns: 7)
        XCTAssertEqual(week.unknownRuns.count, 2, "March and April are not known, each said once")
        XCTAssertEqual(week.unknownRuns.map(\.startColumn), [0, 4])
        XCTAssertEqual(week.unknownRuns.map(\.endColumn), [3, 6])
    }

    func testInMonthAnOvernightEventShorterThanADayIsAChipOnItsFirstDay() async {
        let events = [
            CalendarFixture.timed(7, "Late dentist", "2026-12-22T23:40", "2026-12-23T00:25"),
            CalendarFixture.timed(8, "Night train", "2026-12-22T22:30", "2026-12-24T06:00"),
        ]
        let store = await makeStore(events)
        let index = MVCalendarMonthIndex(around: today, firstWeekday: .monday)
        let week = MVCalendarMonthBuilder.week(
            index.week(of: today), in: index, focus: CalendarFixture.month(2026, 12),
            input: MVCalendarGridInput(store: store))
        let dentist = week.items.first { $0.title == "Late dentist" }
        XCTAssertEqual(dentist.map { [$0.startColumn, $0.endColumn] }, [1, 1])
        XCTAssertEqual(dentist?.isFilled, false)
        XCTAssertEqual(week.items.first { $0.title == "Night train" }?.isFilled, true)
        XCTAssertEqual(week.days[2].accessibilityLabel, "Wednesday 23 December, 1 event")
    }

    func testAMonthWeekWithFewerLanesCountsWhatItDoesNotShow() async {
        let store = await makeStore()
        let index = MVCalendarMonthIndex(around: today, firstWeekday: .monday)
        let input = MVCalendarGridInput(store: store)
        let full = MVCalendarMonthBuilder.week(
            index.week(of: today), in: index, focus: CalendarFixture.month(2026, 12), input: input)
        let two = MVCalendarMonthBuilder.week(
            index.week(of: today), in: index, focus: CalendarFixture.month(2026, 12), input: input, lanes: 2)
        XCTAssertEqual(full.days[0].more, 0, "today's four events fit four lanes")
        XCTAssertLessThan(two.items.map(\.lane).max() ?? 0, 2)
        XCTAssertGreaterThan(two.days[0].more, 0, "what two lanes cannot show of today's four is counted")
    }

    func testInMonthTheFirstOfAMonthNamesItsMonth() async {
        let store = await makeStore()
        let index = MVCalendarMonthIndex(around: today, firstWeekday: .monday)
        // The week of 28 December 2026 to 3 January 2027.
        let week = MVCalendarMonthBuilder.week(
            index.week(of: CalendarFixture.day("2027-01-01")), in: index, focus: CalendarFixture.month(2026, 12),
            input: MVCalendarGridInput(store: store))
        XCTAssertEqual(week.days.map(\.numberText), ["28", "29", "30", "31", "1 Jan", "2", "3"])
    }

    // MARK: - Geometry

    func testTheGridOpensWithAMinuteAThirdDownWhatIsVisible() async {
        let geometry = MVCalendarGridGeometry()
        XCTAssertEqual(geometry.minute(y: geometry.y(minute: 615)), 615, accuracy: 0.0001)
        let offset = geometry.openingOffset(minute: 480, viewportHeight: 600, topInset: 0, bottomInset: 90)
        // 08:00 a third down the 510 points the slot leaves visible would put the edge inside 04:00;
        // the grid opens at 04:00 instead, 08:00 a little lower.
        XCTAssertEqual(geometry.minute(y: offset + MVCalendarGridGeometry.edgePadding), 4 * 60, accuracy: 0.0001)
        // Late in the day the grid cannot scroll past its end.
        let late = geometry.openingOffset(minute: 1430, viewportHeight: 600, topInset: 0, bottomInset: 90)
        XCTAssertLessThanOrEqual(late, geometry.contentHeight + 90 - 600)
        XCTAssertEqual(geometry.column(x: 130, width: 350, columns: 7), 2)
        XCTAssertEqual(geometry.column(x: 400, width: 350, columns: 7), 6)
    }

    func testAnotherDayOpensAnHourAboveItsFirstEventAndTodayOnNow() async {
        let store = await makeStore()
        let geometry = MVCalendarGridGeometry()
        // The Haircut at 17:30 is the first timed event of its page: 16:00 stands at the top,
        // its label whole under the edge.
        let haircut = page(store, from: CalendarFixture.day("2027-01-12"), columns: 3)
        let opened = geometry.openingOffset(for: haircut, viewportHeight: 400, bottomInset: 90)
        XCTAssertEqual(geometry.minute(y: opened + MVCalendarGridGeometry.edgePadding), 16 * 60, accuracy: 0.0001)
        // A free day opens on the morning, not the night.
        let free = page(store, from: CalendarFixture.day("2026-12-22"), columns: 1)
        XCTAssertEqual(MVCalendarGridGeometry.topMinute(of: free), 7 * 60)
        // Today keeps the time now a third down.
        let today = page(store, from: CalendarFixture.day("2026-12-21"), columns: 1)
        XCTAssertEqual(
            geometry.openingOffset(for: today, viewportHeight: 600, bottomInset: 90),
            geometry.openingOffset(minute: 14 * 60 + 2, viewportHeight: 600, topInset: 0, bottomInset: 90))
    }

    func testAnEventBroughtIntoViewStandsAnHourBelowTheTopWithRoomAroundIt() async {
        let store = await makeStore()
        let geometry = MVCalendarGridGeometry()
        let haircut = MVEventKey(objectId: CalendarFixture.id(4).uuidString.lowercased(), recurrenceId: nil)
        let day = page(store, from: CalendarFixture.day("2027-01-13"), columns: 1)

        // The Haircut at 17:30 below the morning a page shows: the hour before it, 16:00, at the
        // top, its label whole.
        guard
            case .scroll(let offset) = geometry.reveal(
                haircut, on: day, from: 0, viewportHeight: 400, bottomInset: 90)
        else { return XCTFail("the grid did not move to the event") }
        XCTAssertEqual(geometry.minute(y: offset + MVCalendarGridGeometry.edgePadding), 16 * 60, accuracy: 0.0001)
        XCTAssertEqual(
            geometry.reveal(haircut, on: day, from: offset, viewportHeight: 400, bottomInset: 90), .inView,
            "once there, nothing moves")
        // Shown already with room above and below: the hours stay where the reader has them.
        XCTAssertEqual(
            geometry.reveal(haircut, on: day, from: offset - 60, viewportHeight: 400, bottomInset: 90), .inView)
        // Shown at the very bottom edge: room below it is wanted.
        let atTheEdge = geometry.y(minute: 18 * 60 + 15) - 310
        XCTAssertNotEqual(
            geometry.reveal(haircut, on: day, from: atTheEdge, viewportHeight: 400, bottomInset: 90), .inView)
        // An event the page does not draw once its day is known (a hidden calendar): nothing to wait for.
        let hidden = MVEventKey(objectId: CalendarFixture.id(77).uuidString.lowercased(), recurrenceId: nil)
        XCTAssertEqual(geometry.reveal(hidden, on: day, from: 0, viewportHeight: 400, bottomInset: 90), .inView)
    }

    /// The edge where a grid opens is always an hour: its label whole, and no block that hour
    /// started cut through its title, whatever the viewport (the header grows at large text) and
    /// wherever the minute meant a third down falls; the minute stays in sight.
    func testTheGridAlwaysOpensAtAnHourWithTheMinuteInSight() {
        let geometry = MVCalendarGridGeometry()
        for viewport in [400.0, 510.67, 600, 700] {
            for minute in stride(from: 0, through: 1439, by: 7) {
                let offset = geometry.openingOffset(
                    minute: minute, viewportHeight: viewport, topInset: 0, bottomInset: 104)
                let y = geometry.y(minute: Double(minute))
                let highest = geometry.contentHeight + 104 - viewport
                // Only at the very end of the day, where the grid cannot scroll further, may the
                // edge stay inside an hour.
                if offset < highest - MVCalendarGridGeometry.hourHeight {
                    let top = geometry.minute(y: offset + MVCalendarGridGeometry.edgePadding)
                    XCTAssertEqual(
                        top.truncatingRemainder(dividingBy: 60), 0, accuracy: 0.0001, "\(viewport) \(minute)")
                }
                XCTAssertTrue(y >= offset && y <= offset + viewport - 104, "\(minute) out of sight in \(viewport)")
            }
        }
        // The case of the large-text Week: now at 14:02 in a 510.67 point viewport put the edge 10
        // points into 11:00, cutting its label and the 11:00 blocks' titles.
        let large = geometry.openingOffset(minute: 14 * 60 + 2, viewportHeight: 510.67, topInset: 0, bottomInset: 104)
        XCTAssertEqual(geometry.minute(y: large + MVCalendarGridGeometry.edgePadding), 11 * 60, accuracy: 0.0001)
    }

    func testOnlyWholeTitleLinesAreDrawnInABlock() {
        // A 45-minute block (36 points, one less drawn) holds two lines of 13.13 under its top room.
        XCTAssertEqual(MVCalendarBlockTitle.linesThatFit(blockHeight: 35, lineHeight: 13.13), 2)
        // 30 minutes: "Call / plumb" had its second line cut; one whole line fits.
        XCTAssertEqual(MVCalendarBlockTitle.linesThatFit(blockHeight: 23, lineHeight: 13.13), 1)
        // A line exactly as tall as the room fits; a hair taller does not.
        XCTAssertEqual(MVCalendarBlockTitle.linesThatFit(blockHeight: 2 * 13 + 2, lineHeight: 13), 2)
        XCTAssertEqual(MVCalendarBlockTitle.linesThatFit(blockHeight: 2 * 13 + 2, lineHeight: 13.1), 1)
        // At large text an hour block holds two lines of 17.9, not the third that was cut.
        XCTAssertEqual(MVCalendarBlockTitle.linesThatFit(blockHeight: 47, lineHeight: 17.9), 2)
        // The shortest block keeps its one line whole, centred instead of under the room above.
        XCTAssertEqual(MVCalendarBlockTitle.linesThatFit(blockHeight: 15, lineHeight: 14.3), 1)
        XCTAssertEqual(MVCalendarBlockTitle.topPadding(blockHeight: 15, lineHeight: 14.3), 0.35, accuracy: 0.0001)
        XCTAssertEqual(MVCalendarBlockTitle.topPadding(blockHeight: 47, lineHeight: 14.3), 2)
        XCTAssertEqual(MVCalendarBlockTitle.linesThatFit(blockHeight: 15, lineHeight: 17.9), 0, "nothing cut")
    }

    func testTheTodayArrowPointsWhereTodayIs() {
        let today = CalendarFixture.day("2026-12-21")
        let nextWeek = MVTodayDirection.of(
            today, first: CalendarFixture.day("2026-12-28"), last: CalendarFixture.day("2027-01-03"))
        XCTAssertEqual(nextWeek, .earlier)
        XCTAssertEqual(nextWeek.symbol(in: .week), "chevron.left")
        XCTAssertEqual(nextWeek.symbol(in: .list), "chevron.up")
        let lastMonth = MVTodayDirection.of(
            today, first: CalendarFixture.day("2026-11-01"), last: CalendarFixture.day("2026-11-30"))
        XCTAssertEqual(lastMonth.symbol(in: .day), "chevron.right")
        XCTAssertEqual(lastMonth.symbol(in: .month), "chevron.down")
        XCTAssertNil(MVTodayDirection.of(today, first: today, last: today).symbol(in: .threeDays))
    }

    func testHourLabelsFollowThePhonesClock() async {
        XCTAssertEqual(CalendarFixture.clock.hourLabel(8), "08:00")
        let twelve = MVCalendarClock(timeZone: berlin, uses24Hour: false, firstWeekday: .sunday)
        XCTAssertEqual(twelve.hourLabel(0), "12 AM")
        XCTAssertEqual(twelve.hourLabel(8), "8 AM")
        XCTAssertEqual(twelve.hourLabel(12), "Noon")
        XCTAssertEqual(twelve.hourLabel(15), "3 PM")
    }

    // MARK: - Dragging

    func testADragSnapsToQuarterHoursKeepsTheLengthAndHoldsTheEventWhereItWasTaken() async {
        let start = CalendarFixture.local("2026-12-21T15:00")
        let end = CalendarFixture.local("2026-12-21T15:45")
        // Taken 30 minutes below its top.
        let drag = MVCalendarDrag(
            key: MVEventKey(objectId: "a", recurrenceId: nil), start: start, end: end, day: today, minute: 930,
            timeZone: berlin)

        let still = drag.proposal(day: today, minute: 935, timeZone: berlin)
        XCTAssertTrue(still.isUnchanged)
        XCTAssertEqual(still.start, start)

        let moved = drag.proposal(day: today, minute: 1037, timeZone: berlin)
        XCTAssertEqual(moved.start, CalendarFixture.local("2026-12-21T16:45"))
        XCTAssertEqual(moved.end, CalendarFixture.local("2026-12-21T17:30"))
        XCTAssertFalse(moved.isUnchanged)
        XCTAssertNotEqual(moved.step, still.step)
        XCTAssertEqual(drag.proposal(day: today, minute: 1040, timeZone: berlin).step, moved.step)

        let nextDay = drag.proposal(day: today.adding(days: 2), minute: 960, timeZone: berlin)
        XCTAssertEqual(nextDay.start, CalendarFixture.local("2026-12-23T15:30"))

        // The event stays inside the day under the finger: a 45-minute event starts no later
        // than 23:15, so it can never be dropped into one that runs past midnight.
        XCTAssertEqual(
            drag.proposal(day: today, minute: 5, timeZone: berlin).start, CalendarFixture.local("2026-12-21T00:00"))
        let late = drag.proposal(day: today, minute: 1500, timeZone: berlin)
        XCTAssertEqual(late.start, CalendarFixture.local("2026-12-21T23:15"))
        XCTAssertEqual(late.end, CalendarFixture.local("2026-12-22T00:00"))
    }

    func testAnEventOffTheQuarterHourStaysPutUntilTheFingerMovesAStep() async {
        let start = CalendarFixture.local("2026-12-23T08:12")
        let drag = MVCalendarDrag(
            key: MVEventKey(objectId: "t", recurrenceId: nil), start: start,
            end: CalendarFixture.local("2026-12-23T10:47"), day: CalendarFixture.day("2026-12-23"), minute: 500,
            timeZone: berlin)
        XCTAssertEqual(
            drag.proposal(day: CalendarFixture.day("2026-12-23"), minute: 503, timeZone: berlin).start, start)
        XCTAssertEqual(
            drag.proposal(day: CalendarFixture.day("2026-12-23"), minute: 515, timeZone: berlin).start,
            CalendarFixture.local("2026-12-23T08:30"))
    }

    func testTheLiftedEventIsDrawnWhereItWouldLandWithItsNewTimesAndAFadedOriginal() async {
        let store = await makeStore()
        let dentist = store.days[today]!.first {
            $0.occurrence.key.objectId == CalendarFixture.id(3).uuidString.lowercased()
        }!
        let preview = MVCalendarDragPreview(
            key: dentist.occurrence.key, start: CalendarFixture.local("2026-12-21T16:45"),
            end: CalendarFixture.local("2026-12-21T17:30"))
        let blocks = page(store, from: today, columns: 1, drag: preview).columns[0].blocks.filter {
            $0.title == "Dentist"
        }
        XCTAssertEqual(blocks.map(\.phase), [.ghost, .lifted])
        XCTAssertEqual(blocks.last?.startMinute, 16 * 60 + 45)
        XCTAssertEqual(blocks.last?.detail, "16:45 – 17:30")
        XCTAssertEqual(blocks.last?.columns, 1)
        XCTAssertNotEqual(blocks[0].id, blocks[1].id)
    }

    func testWhatLiftsAndTheSentenceForWhatDoesNot() async {
        let store = await makeStore()
        let rules = store.drawRules
        let entry = store.days[today]!.first {
            $0.occurrence.key.objectId == CalendarFixture.id(3).uuidString.lowercased()
        }!
        let dentist = store.event(entry.occurrence.key)!
        func decide(_ event: EventInstance?, queued: Bool = false, saving: Bool = false) -> MVCalendarLift {
            MVCalendarLift.decide(entry, event: event, isQueued: queued, isSaving: saving, rules: rules)
        }
        XCTAssertEqual(decide(dentist), .lift)
        XCTAssertEqual(decide(dentist, queued: true), .refuse("It can be moved once it is saved"))
        XCTAssertEqual(decide(dentist, saving: true), .refuse("Dentist is still being saved"))

        func variant(
            organizer: EventOrganizer? = nil, attendees: [EventAttendee] = [], rrule: String? = nil,
            readOnly: Bool = false, calendar: UUID = CalendarFixture.personal
        ) -> EventInstance {
            EventInstance(
                objectId: dentist.objectId, recurrenceId: rrule == nil ? nil : "20261221T140000Z", calendarId: calendar,
                uid: dentist.uid, summary: "Dentist", dtstart: dentist.dtstart, dtend: dentist.dtend, tz: dentist.tz,
                allDay: false, location: nil, description: nil, status: .confirmed, sequence: 0, rrule: rrule,
                organizer: organizer, attendees: attendees, partstat: nil, isRecurring: rrule != nil,
                isException: false, pending: false, syncError: nil, ownReply: nil, sourceMessageId: nil,
                readOnly: readOnly, transparency: .opaque)
        }
        let sam = EventOrganizer(email: "sam@example.com", cn: "Sam")
        let mira = EventAttendee(email: "mira@example.com", cn: "Mira", partstat: .accepted, role: .reqParticipant)
        XCTAssertEqual(decide(variant(readOnly: true)), .refuse("This calendar is read-only"))
        XCTAssertEqual(
            decide(variant(organizer: EventOrganizer(email: "ada@example.com", cn: nil))),
            .refuse("Only the organizer can move this"))
        // A series and an own meeting with guests lift; the drop asks first.
        XCTAssertEqual(decide(variant(rrule: "FREQ=WEEKLY")), .lift)
        XCTAssertEqual(decide(variant(organizer: sam, attendees: [mira], calendar: CalendarFixture.work)), .lift)
    }

    func testAnEventThatFitsADayKeepsFittingAndOneOverMidnightLiftsFromEitherPart() async {
        let store = await makeStore([
            CalendarFixture.timed(70, "Late show", "2026-12-21T23:30", "2026-12-22T00:30"),
            CalendarFixture.timed(71, "Long flight", "2026-12-21T22:00", "2026-12-23T06:00"),
        ])
        let rules = store.drawRules
        func entry(_ n: Int, on day: MVCalendarDay) -> MVCalendarDayEntry? {
            store.days[day]?.first { $0.occurrence.key.objectId == CalendarFixture.id(n).uuidString.lowercased() }
        }
        let tomorrow = today.adding(days: 1)
        let show = store.event(entry(70, on: today)!.occurrence.key)
        for day in [today, tomorrow] {
            XCTAssertEqual(
                MVCalendarLift.decide(entry(70, on: day)!, event: show, isQueued: false, isSaving: false, rules: rules),
                .lift, "from \(day)")
        }
        XCTAssertEqual(
            MVCalendarLift.decide(
                entry(71, on: today)!, event: store.event(entry(71, on: today)!.occurrence.key), isQueued: false,
                isSaving: false, rules: rules),
            .refuse("Events over a whole day or several days cannot be moved by dragging. Open one to change its time.")
        )

        // Taken from its second part at 00:10 and let go there: nothing moves.
        let drag = MVCalendarDrag(
            key: show!.id, start: show!.dtstart, end: show!.dtend, day: tomorrow, minute: 10, timeZone: berlin)
        XCTAssertTrue(drag.proposal(day: tomorrow, minute: 12, timeZone: berlin).isUnchanged)
        // It was over midnight before, so it may stay so: dragged later it starts at 23:45 at most.
        XCTAssertEqual(
            drag.proposal(day: today, minute: 1500, timeZone: berlin).start, CalendarFixture.local("2026-12-21T23:45"))
        // Taken from its second part and dragged into the first day's column, it lands there.
        XCTAssertEqual(
            drag.proposal(day: today, minute: 1390, timeZone: berlin).start, CalendarFixture.local("2026-12-21T22:30"))
    }

    func testLiftingWithoutAConnectionIsRefusedAtTheLift() async {
        let store = await makeStore()
        let entry = store.days[today]!.first {
            $0.occurrence.key.objectId == CalendarFixture.id(3).uuidString.lowercased()
        }!
        let dentist = store.event(entry.occurrence.key)
        for reachability in [MVReachability.offline, .serverUnreachable] {
            XCTAssertEqual(
                MVCalendarLift.decide(
                    entry, event: dentist, isQueued: false, isSaving: false, rules: store.drawRules,
                    reachability: reachability),
                .refuse("Moving needs a connection"))
        }
    }

    func testTheHourColumnShowsWhereAMovingEventStartsAndEndsAndNothingOverlaps() {
        let clock = CalendarFixture.clock
        let moving = MVCalendarDragPreview(
            key: MVEventKey(objectId: "a", recurrenceId: nil), start: CalendarFixture.local("2026-12-21T14:15"),
            end: CalendarFixture.local("2026-12-21T15:00"))
        let labels = MVCalendarGridBuilder.gutterLabels(
            clock: clock, now: CalendarFixture.now, showsNow: true, moving: moving)
        let moved = labels.filter { $0.kind == .moving }
        XCTAssertEqual(moved.map(\.text), ["14:15", "15:00"])
        // The time now (14:02) and the hours 14:00 and 15:00 give way to the moving edges.
        XCTAssertFalse(labels.contains { $0.kind == .now })
        XCTAssertFalse(labels.contains { $0.kind == .hour && [840, 900].contains($0.minute) })
        let sorted = labels.map(\.minute).sorted()
        XCTAssertTrue(zip(sorted, sorted.dropFirst()).allSatisfy { $1 - $0 > 15 }, "\(sorted)")

        // A short event shows its start only; without a move the hour labels are all there but
        // the one the time now would sit on.
        let short = MVCalendarDragPreview(
            key: moving.key, start: CalendarFixture.local("2026-12-21T18:00"),
            end: CalendarFixture.local("2026-12-21T18:20"))
        XCTAssertEqual(
            MVCalendarGridBuilder.gutterLabels(clock: clock, now: CalendarFixture.now, showsNow: true, moving: short)
                .filter { $0.kind == .moving }.map(\.text), ["18:00"])
        let still = MVCalendarGridBuilder.gutterLabels(
            clock: clock, now: CalendarFixture.now, showsNow: true, moving: nil)
        XCTAssertEqual(still.filter { $0.kind == .hour }.count, 24)
        XCTAssertEqual(still.first { $0.kind == .now }?.text, "14:02")
    }

    // MARK: - Saving a move, and Undo

    func testTheDropSendsOnlyTheNewTimesAsInstantsAndMailsNobody() async throws {
        let dentist = CalendarFixture.timed(3, "Dentist", "2026-12-21T15:00", "2026-12-21T15:45")
        let plan = MVCalendarMovePlan(
            dentist, start: CalendarFixture.local("2026-12-21T16:45"), end: CalendarFixture.local("2026-12-21T17:30"),
            timeZone: berlin)
        let body = try JSONSerialization.jsonObject(with: JSONEncoder().encode(plan.request)) as? [String: Any]
        XCTAssertEqual(body?["dtstart"] as? String, "2026-12-21T15:45:00Z")
        XCTAssertEqual(body?["dtend"] as? String, "2026-12-21T16:30:00Z")
        XCTAssertEqual(body?["notify"] as? Bool, false)
        XCTAssertNil(body?["scope"])
        XCTAssertEqual(Set(body?.keys.map { $0 } ?? []), ["dtstart", "dtend", "notify"])
        XCTAssertEqual(
            plan.undo,
            .patch(
                objectId: dentist.objectId,
                MVCalendarMovePlan.request(
                    dentist, start: dentist.dtstart, end: dentist.dtend, timeZone: berlin, notify: false)))
    }

    func testUndoOfAnOccurrenceRevertsOnlyWhenItFollowedItsSeriesBefore() async throws {
        let occurrence = CalendarFixture.event(
            40, "Standup", start: CalendarFixture.local("2026-12-21T09:00"),
            end: CalendarFixture.local("2026-12-21T09:15"), recurrence: "20261221T080000Z", rrule: "FREQ=DAILY")
        let plan = MVCalendarMovePlan(
            occurrence, start: CalendarFixture.local("2026-12-21T10:00"),
            end: CalendarFixture.local("2026-12-21T10:15"),
            timeZone: berlin)
        XCTAssertEqual(plan.request.scope, .this)
        XCTAssertEqual(plan.request.recurrenceId, "20261221T080000Z")
        XCTAssertEqual(plan.undo, .revert(objectId: occurrence.objectId, recurrenceId: "20261221T080000Z"))

        // Already changed on its own (renamed, moved before): its earlier change survives the Undo.
        let exception = occurrence.with(
            start: occurrence.dtstart, end: occurrence.dtend, isException: true, mailed: nil)
        guard case .patch(_, let back) = MVCalendarUndo(before: exception, timeZone: berlin) else {
            return XCTFail("an exception is put back by its times")
        }
        XCTAssertEqual(back.dtstart, "2026-12-21T08:00:00Z")
        XCTAssertEqual(back.scope, .this)
        XCTAssertEqual(back.notify, false)
    }

    func testADropDrawsWhereItWasDroppedSavesAndOffersUndoThatPutsItBack() async throws {
        let (store, server) = await makeStoreAndServer()
        let key = MVEventKey(objectId: CalendarFixture.id(3).uuidString.lowercased(), recurrenceId: nil)
        let dentist = try XCTUnwrap(store.event(key))
        let moves = MVCalendarMoveStore(store: store, backend: FakeMoveServer([]))
        let at = CalendarFixture.local("2026-12-21T16:45")
        let until = CalendarFixture.local("2026-12-21T17:30")
        // An own event without guests, not of a series: nothing to ask.
        XCTAssertNil(moves.question(for: dentist, start: at, end: until))

        let outcome = await moves.move(dentist, start: at, end: until)
        XCTAssertEqual(outcome.message, "Dentist moved to 16:45")
        XCTAssertFalse(outcome.failed)
        let record = try XCTUnwrap(outcome.undo)
        XCTAssertTrue(moves.placed.isEmpty)
        XCTAssertEqual(store.event(key)?.dtstart, at)
        let block = page(store, from: today, columns: 1).columns[0].blocks.first { $0.title == "Dentist" }
        XCTAssertEqual(block?.startMinute, 16 * 60 + 45)

        let undone = await moves.undo(record)
        XCTAssertEqual(undone.message, "Dentist is back at 15:00")
        XCTAssertEqual(store.event(key)?.dtstart, CalendarFixture.local("2026-12-21T15:00"))
        let updates = await server.updates
        XCTAssertEqual(updates.map(\.1.dtstart), ["2026-12-21T15:45:00Z", "2026-12-21T14:00:00Z"])
        XCTAssertEqual(updates.map(\.1.notify), [false, false])
        XCTAssertTrue(moves.undoable.isEmpty)
    }

    func testAMoveOfAnOccurrenceIsUndoneThroughRevert() async throws {
        let occurrence = CalendarFixture.event(
            40, "Focus", start: CalendarFixture.local("2026-12-22T09:00"),
            end: CalendarFixture.local("2026-12-22T10:00"), recurrence: "20261222T080000Z", rrule: "FREQ=DAILY")
        let store = await makeStore([occurrence])
        let server = FakeMoveServer([occurrence])
        let moves = MVCalendarMoveStore(store: store, backend: server)

        let moved = await moves.move(
            occurrence, start: CalendarFixture.local("2026-12-23T11:00"), end: CalendarFixture.local("2026-12-23T12:00")
        )
        XCTAssertEqual(store.event(occurrence.id)?.isException, true)
        await store.settle()
        let record = try XCTUnwrap(moved.undo)
        let outcome = await moves.undo(record)
        XCTAssertEqual(outcome.message, "Focus is back at Tue 22 Dec, 09:00")
        let reverts = await server.reverts
        XCTAssertEqual(reverts.map(\.1), ["20261222T080000Z"])
        XCTAssertEqual(reverts.map(\.2), [false])
        XCTAssertEqual(store.event(occurrence.id)?.isException, false)
    }

    func testADropOfASeriesAsksWhichEventsAndMovingThemAllShiftsTheSeriesOwnStart() async throws {
        let master = CalendarFixture.event(
            41, "Focus", start: CalendarFixture.local("2026-12-14T09:00"),
            end: CalendarFixture.local("2026-12-14T10:00"), rrule: "FREQ=DAILY")
        let occurrence = CalendarFixture.event(
            41, "Focus", start: CalendarFixture.local("2026-12-22T09:00"),
            end: CalendarFixture.local("2026-12-22T10:00"), recurrence: "20261222T080000Z", rrule: "FREQ=DAILY")
        let (store, server) = await makeStoreAndServer([occurrence, master])
        let moves = MVCalendarMoveStore(store: store, backend: FakeMoveServer([]))
        let at = CalendarFixture.local("2026-12-22T10:30")
        let until = CalendarFixture.local("2026-12-22T11:30")

        let question = try XCTUnwrap(moves.question(for: occurrence, start: at, end: until))
        XCTAssertEqual(question.title, "Move Focus?", "the title says what the hand just did")
        XCTAssertNotNil(question.scope)
        XCTAssertNil(question.mail)
        // Drawn where it was dropped while the question is open; Cancel puts it back.
        XCTAssertNotNil(moves.placed[occurrence.id])
        moves.withdraw(occurrence.id)
        XCTAssertTrue(moves.placed.isEmpty)

        // The sheet's switch state is on by default even where no switch was shown: the answer
        // still mails nobody.
        _ = await moves.move(occurrence, start: at, end: until, answering: question, mail: true, wholeSeries: true)
        let sent = await server.updates.last?.1
        XCTAssertEqual(sent?.notify, false, "a question without a mail switch mails nobody")
        XCTAssertEqual(sent?.scope, .all)
        XCTAssertNil(sent?.recurrenceId)
        // The series' own first event moves by the same hour and a half.
        XCTAssertEqual(sent?.dtstart, "2026-12-14T09:30:00Z")
        XCTAssertEqual(sent?.dtend, "2026-12-14T10:30:00Z")
        guard case .patch(_, let back) = moves.undoable[occurrence.id]?.undo else {
            return XCTFail("a series is put back by its times")
        }
        XCTAssertEqual(back.dtstart, "2026-12-14T08:00:00Z")
        XCTAssertEqual(back.scope, .all)
    }

    func testAMoveThatMailedOffersNoUndoAndSaysWhoWasTold() async throws {
        let (store, server) = await makeStoreAndServer()
        let dentist = try XCTUnwrap(
            store.event(MVEventKey(objectId: CalendarFixture.id(3).uuidString.lowercased(), recurrenceId: nil)))
        await server.setMailed(EventMailOut(updated: ["a@example.com", "b@example.com", "c@example.com"]))
        let moves = MVCalendarMoveStore(store: store, backend: FakeMoveServer([]))
        let outcome = await moves.move(
            dentist, start: CalendarFixture.local("2026-12-21T16:45"), end: CalendarFixture.local("2026-12-21T17:30"),
            mail: true)
        XCTAssertEqual(outcome.message, "Dentist moved to 16:45, 3 guests told")
        XCTAssertFalse(outcome.offersUndo)
        XCTAssertTrue(moves.undoable.isEmpty)
        let notify = await server.updates.last?.1.notify
        XCTAssertEqual(notify, true)
    }

    func testAFailedMovePutsTheEventBackAndSaysWhereItStays() async throws {
        let (store, server) = await makeStoreAndServer()
        let key = MVEventKey(objectId: CalendarFixture.id(3).uuidString.lowercased(), recurrenceId: nil)
        let dentist = try XCTUnwrap(store.event(key))
        let moves = MVCalendarMoveStore(store: store, backend: FakeMoveServer([]))

        await server.setWriteFailure(URLError(.notConnectedToInternet))
        let offline = await moves.move(
            dentist, start: CalendarFixture.local("2026-12-21T16:45"), end: CalendarFixture.local("2026-12-21T17:30"))
        XCTAssertEqual(offline.message, "Dentist was not moved: there is no connection. It stays at 15:00.")
        XCTAssertTrue(offline.failed)
        XCTAssertTrue(moves.placed.isEmpty)
        XCTAssertEqual(store.event(key)?.dtstart, dentist.dtstart)

        await server.setWriteFailure(MVError.detail("This calendar is read-only", statusCode: 400))
        let refused = await moves.move(
            dentist, start: CalendarFixture.local("2026-12-22T09:00"), end: CalendarFixture.local("2026-12-22T09:45"))
        XCTAssertEqual(refused.message, "Dentist was not moved: This calendar is read-only. It stays at 15:00.")
        XCTAssertTrue(moves.undoable.isEmpty)
    }

    func testEachToastsUndoTakesBackItsOwnMoveAndNotAnotherOne() async throws {
        let events = CalendarFixture.standardEvents()
        let (store, _) = await makeStoreAndServer(events)
        let dentist = try XCTUnwrap(
            store.event(MVEventKey(objectId: CalendarFixture.id(3).uuidString.lowercased(), recurrenceId: nil)))
        let mira = try XCTUnwrap(
            store.event(MVEventKey(objectId: CalendarFixture.id(2).uuidString.lowercased(), recurrenceId: nil)))
        let moves = MVCalendarMoveStore(store: store, backend: FakeMoveServer([]))

        let first = await moves.move(
            dentist, start: CalendarFixture.local("2026-12-21T16:45"), end: CalendarFixture.local("2026-12-21T17:30"))
        let second = await moves.move(
            mira, start: CalendarFixture.local("2026-12-21T18:00"), end: CalendarFixture.local("2026-12-21T19:00"))
        // The first toast's Undo takes back the Dentist, not the move made after it.
        let back = await moves.undo(try XCTUnwrap(first.undo))
        XCTAssertEqual(back.message, "Dentist is back at 15:00")
        XCTAssertEqual(store.event(mira.id)?.dtstart, CalendarFixture.local("2026-12-21T18:00"))
        XCTAssertNotNil(second.undo)
        XCTAssertNotNil(moves.undoable[mira.id])

        // Moved again since its toast: that toast's Undo does nothing and says why.
        let again = try XCTUnwrap(store.event(dentist.id))
        let third = await moves.move(
            again, start: CalendarFixture.local("2026-12-21T10:00"), end: CalendarFixture.local("2026-12-21T10:45"))
        let fourth = await moves.move(
            try XCTUnwrap(store.event(dentist.id)), start: CalendarFixture.local("2026-12-21T11:00"),
            end: CalendarFixture.local("2026-12-21T11:45"))
        let stale = await moves.undo(try XCTUnwrap(third.undo))
        XCTAssertTrue(stale.failed)
        XCTAssertEqual(stale.message, "Dentist was moved again since. Open it to change its time.")
        XCTAssertEqual(store.event(dentist.id)?.dtstart, CalendarFixture.local("2026-12-21T11:00"))
        XCTAssertNotNil(fourth.undo)
    }

    func testADropWithMailChosenThatMailedNobodySaysSo() async throws {
        let (store, _) = await makeStoreAndServer()
        let dentist = try XCTUnwrap(
            store.event(MVEventKey(objectId: CalendarFixture.id(3).uuidString.lowercased(), recurrenceId: nil)))
        let moves = MVCalendarMoveStore(store: store, backend: FakeMoveServer([]))
        let outcome = await moves.move(
            dentist, start: CalendarFixture.local("2026-12-21T16:45"), end: CalendarFixture.local("2026-12-21T17:30"),
            mail: true)
        XCTAssertEqual(outcome.message, "Dentist moved to 16:45. The guests were not mailed.")
        XCTAssertTrue(outcome.offersUndo)
    }

    // MARK: - Titles in Week's narrow columns

    func testANarrowBlockBreaksAtSpacesAndCutsAWordLongerThanALineWithNothingAfterIt() {
        func lines(_ title: String, _ letters: Int, _ maxLines: Int = 1) -> [String] {
            MVCalendarBlockTitle.lines(title, lettersPerLine: letters, maxLines: maxLines)
        }
        XCTAssertEqual(lines("Team lunch", 6, 3), ["Team", "lunch"])
        XCTAssertEqual(lines("1:1 with Mira", 6, 3), ["1:1", "with", "Mira"])
        XCTAssertEqual(lines("Go to the gym", 6, 3), ["Go to", "the", "gym"])
        XCTAssertEqual(lines("Go to the gym", 6, 2), ["Go to", "the"], "never more lines than the block holds")
        // Where the block has no line for the rest of a word longer than a line, the word is cut at
        // the line's end, and nothing of it, or after it, goes on: no line starts with a stub.
        XCTAssertEqual(lines("Haircut", 6), ["Haircu"])
        XCTAssertEqual(lines("Parents' visit", 6), ["Parent"])
        XCTAssertEqual(lines("Go bouldering", 6, 2), ["Go", "boulde"])
        XCTAssertEqual(lines("Design review: navigation", 6, 2), ["Design", "review"])
        XCTAssertEqual(lines("Haircut", 7), ["Haircut"])
        XCTAssertEqual(lines("Tea", 3), ["Tea"])
        XCTAssertEqual(lines("Team lunch", 6, 0), [])
        XCTAssertEqual(MVCalendarBlockTitle.lettersPerLine(width: 38, letterWidth: 6.2), 6)
        XCTAssertEqual(MVCalendarBlockTitle.lettersPerLine(width: 0, letterWidth: 6.2), 0)
    }

    func testAWordLongerThanALineRunsOnEvenlyWhereTheBlockHasTheLines() {
        func lines(_ title: String, _ letters: Int, _ maxLines: Int) -> [String] {
            MVCalendarBlockTitle.lines(title, lettersPerLine: letters, maxLines: maxLines)
        }
        XCTAssertEqual(lines("Bouldering", 5, 5), ["Bould", "ering"])
        XCTAssertEqual(lines("Haircut", 6, 2), ["Hair", "cut"], "never a one-letter remainder")
        XCTAssertEqual(lines("Parents' visit", 6, 4), ["Pare", "nts'", "visit"], "the title goes on after it")
        XCTAssertEqual(lines("Go bouldering", 6, 3), ["Go", "bould", "ering"])
        XCTAssertEqual(lines("Go bouldering", 6, 2), ["Go", "boulde"], "the whole word or nothing of its rest")
        XCTAssertEqual(lines("Physiotherapy", 4, 4), ["Phys", "iot", "her", "apy"], "the longer pieces first")
    }

    func testABlockTooNarrowForThreeLettersShowsTheTitlesFirstLetter() {
        XCTAssertEqual(MVCalendarBlockTitle.lines("Quarterly planning", lettersPerLine: 2, maxLines: 3), ["Q"])
        XCTAssertEqual(MVCalendarBlockTitle.lines("  zoom call", lettersPerLine: 1, maxLines: 1), ["z"])
        XCTAssertEqual(MVCalendarBlockTitle.lines("Quarterly planning", lettersPerLine: 0, maxLines: 3), [])
        XCTAssertEqual(MVCalendarBlockTitle.lines("Quarterly planning", lettersPerLine: 2, maxLines: 0), [])
    }

    // MARK: - Opening a day from another view

    func testADayOpenedFromWeekOrMonthKeepsTheChosenViewAndHasAWayBack() async {
        let store = await makeStore()
        let defaults = defaults()
        let choice = MVCalendarViewChoice(defaults: defaults)
        choice.select(.week, store: store)

        let thursday = CalendarFixture.day("2026-12-24")
        choice.open(thursday, in: .day, store: store)
        XCTAssertEqual(choice.current, .day)
        XCTAssertEqual(choice.backTitle, "Week")
        // The next start of the app opens in the view chosen, not the day stepped into.
        XCTAssertEqual(MVCalendarViewChoice(defaults: defaults).current, .week)
        choice.back(store: store)
        XCTAssertEqual(choice.current, .week)
        XCTAssertEqual(store.selectedDay, thursday)
        XCTAssertNil(choice.backTitle)

        choice.select(.month, store: store)
        choice.open(CalendarFixture.day("2027-01-13"), store: store)
        XCTAssertEqual(choice.current, .list)
        // The way back names the view, not the month: the title beside it names the month.
        XCTAssertEqual(choice.backTitle, "Month")
        choice.back(store: store)
        XCTAssertEqual(choice.current, .month)
        XCTAssertEqual(MVCalendarViewChoice(defaults: defaults).current, .month)

        // Choosing from the menu ends the step: no way back is offered.
        choice.open(today, in: .day, store: store)
        choice.select(.threeDays, store: store)
        XCTAssertNil(choice.drillDown)
    }

    // MARK: - Month

    /// The month named is the one the reader looks at: on opening the selected day's, never the
    /// next month's because a week near the top ends in it; once the reader scrolls, the month
    /// holding most of the row a third down.
    func testMonthNamesTheDayOpenedThenTheMonthMostOfTheDecidingWeekBelongsTo() {
        let index = MVCalendarMonthIndex(around: CalendarFixture.day("2026-12-23"), firstWeekday: .sunday)
        let december = CalendarFixture.month(2026, 12)
        let january = CalendarFixture.month(2027, 1)
        let todaysWeek = index.week(of: CalendarFixture.day("2026-12-23"))
        // Sunday 27 December to Saturday 2 January: four days of December.
        XCTAssertEqual(MVCalendarMonthBuilder.month(ofWeek: todaysWeek + 1, in: index), december)
        // Sunday 3 to Saturday 9 January.
        XCTAssertEqual(MVCalendarMonthBuilder.month(ofWeek: todaysWeek + 2, in: index), january)
        // Large text: three rows, today's week on top, the deciding row the one that ends in
        // January.
        XCTAssertEqual(
            MVCalendarMonthBuilder.monthInView(firstVisibleWeek: todaysWeek, visibleRows: 3, held: nil, in: index),
            december)
        // Opened on 1 January, whose week is mostly December: January until the reader scrolls.
        XCTAssertEqual(
            MVCalendarMonthBuilder.monthInView(
                firstVisibleWeek: todaysWeek, visibleRows: 5, held: january, in: index),
            january)
        XCTAssertEqual(
            MVCalendarMonthBuilder.monthInView(firstVisibleWeek: todaysWeek, visibleRows: 5, held: nil, in: index),
            december)
    }

    func testInMonthOnlyWhatSpansSeveralDaysIsASolidBarAndAnAllDayEventOfOneDayIsTinted() async {
        let payday = CalendarFixture.event(
            61, "Payday", start: CalendarFixture.instant("2026-12-23T00:00:00Z"),
            end: CalendarFixture.instant("2026-12-24T00:00:00Z"), allDay: true)
        // Sunday 27 December to Monday 28: in the next week's row only its Monday is left.
        let trip = CalendarFixture.event(
            62, "Ski trip", start: CalendarFixture.instant("2026-12-27T00:00:00Z"),
            end: CalendarFixture.instant("2026-12-29T00:00:00Z"), allDay: true)
        let store = await makeStore([payday, trip])
        let index = MVCalendarMonthIndex(around: today, firstWeekday: .monday)
        let input = MVCalendarGridInput(store: store)
        let row = index.week(of: today)
        let week = MVCalendarMonthBuilder.week(row, in: index, focus: CalendarFixture.month(2026, 12), input: input)
        XCTAssertEqual(week.items.first { $0.title == "Payday" }?.isFilled, false)
        XCTAssertEqual(week.items.first { $0.title == "Payday" }?.style, .solid, "tinted with its edge, as the grids")
        XCTAssertEqual(week.items.first { $0.title == "Ski trip" }?.isFilled, true)
        let next = MVCalendarMonthBuilder.week(
            row + 1, in: index, focus: CalendarFixture.month(2026, 12), input: input)
        let rest = next.items.first { $0.title == "Ski trip" }
        XCTAssertEqual(rest.map { [$0.startColumn, $0.endColumn] }, [0, 0])
        XCTAssertEqual(rest?.isFilled, true, "a bar across days stays one even where a week cuts it to one")
    }

    func testAWeekRowHoldsFourTitlesADayThenSaysHowManyMore() async {
        let busy = (0..<6).map { n in
            CalendarFixture.timed(50 + n, "Busy \(n)", "2026-12-23T0\(n + 1):00", "2026-12-23T0\(n + 1):30")
        }
        let span = CalendarFixture.event(
            60, "Christmas", start: CalendarFixture.instant("2026-12-24T00:00:00Z"),
            end: CalendarFixture.instant("2026-12-27T00:00:00Z"), allDay: true)
        let store = await makeStore(busy + [span])
        let index = MVCalendarMonthIndex(around: today, firstWeekday: .monday)
        let row = index.week(of: today)
        XCTAssertEqual(index.weekStart(row), today)
        XCTAssertEqual(index.week(of: CalendarFixture.day("2026-12-27")), row)

        let week = MVCalendarMonthBuilder.week(
            row, in: index, focus: CalendarFixture.month(2026, 12), input: MVCalendarGridInput(store: store))
        XCTAssertEqual(week.number, 52)
        XCTAssertEqual(week.days[2].more, 2)
        XCTAssertEqual(week.items.filter { $0.startColumn == 2 }.count, 4)
        let christmas = week.items.first { $0.title == "Christmas" }
        XCTAssertEqual(christmas.map { [$0.startColumn, $0.endColumn] }, [3, 5])
        XCTAssertEqual(christmas?.isFilled, true)
        XCTAssertEqual(week.items.first { $0.title == "Busy 0" }?.isFilled, false)
        XCTAssertEqual(week.days.filter(\.isToday).map(\.day), [today])
        XCTAssertEqual(week.days[2].accessibilityLabel, "Wednesday 23 December, 6 events")

        let january = MVCalendarMonthBuilder.week(
            index.week(of: CalendarFixture.day("2027-03-01")), in: index, focus: CalendarFixture.month(2027, 3),
            input: MVCalendarGridInput(store: store))
        XCTAssertTrue(january.days.allSatisfy(\.isNotKnown))
        XCTAssertEqual(
            MVCalendarMonthBuilder.months(weeks: row...(row + 1), in: index),
            [CalendarFixture.month(2026, 12), CalendarFixture.month(2027, 1)])
        // Monday 28 December to Sunday 3 January: four days of December.
        XCTAssertEqual(MVCalendarMonthBuilder.month(ofWeek: row + 1, in: index), CalendarFixture.month(2026, 12))
    }
}
