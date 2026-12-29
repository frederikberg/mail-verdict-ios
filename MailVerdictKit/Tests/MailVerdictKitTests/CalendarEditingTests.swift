import XCTest

@testable import MailVerdictKit

/// The quick sheet, the full form and the one question before mail goes out, against a fake
/// server: what each sends, what each keeps of the person's typing, and when each asks first.
/// Read on Monday 21 December 2026, 14:02 in Berlin.
@MainActor
final class CalendarEditingTests: XCTestCase {
    private static let organizer = EventOrganizer(email: "sam@example.com", cn: "Sam Berger")

    private static func guest(_ name: String, _ email: String) -> EventAttendee {
        EventAttendee(email: email, cn: name, partstat: .needsAction, role: .reqParticipant)
    }

    /// Personal (no address, default reminder 30 min before) and Work (answers as sam@, 15 min).
    private static func calendars(workReminds: Bool? = nil, withAnotherAccount: Bool = false) -> [MVCalendar] {
        func calendar(
            _ id: UUID, _ name: String, identity: UUID?, reminder: Int?, reminds: Bool?,
            account: UUID = CalendarFixture.id(600)
        ) -> MVCalendar {
            MVCalendar(
                id: id, davAccountId: account, davAccountName: "Home", displayName: name, color: "#2563eb",
                colorOverride: nil, isVisible: true, isEnabled: true, readOnly: false, identityId: identity,
                intake: .none, holdsEvents: true, syncError: nil, initialSyncDone: true, totalCount: 0,
                defaultReminderMinutes: reminder, remindersEnabled: true, resolvedDefaultReminderMinutes: reminder,
                notifyReminders: reminds)
        }
        return [
            calendar(CalendarFixture.personal, "Personal", identity: nil, reminder: 30, reminds: nil),
            calendar(
                CalendarFixture.work, "Work", identity: CalendarFixture.identity, reminder: 15, reminds: workReminds),
        ]
            + (withAnotherAccount
                ? [
                    calendar(
                        CalendarFixture.id(601), "Club", identity: nil, reminder: nil, reminds: nil,
                        account: CalendarFixture.id(602))
                ] : [])
    }

    private func server(_ events: [EventInstance] = []) -> FakeCalendarServer {
        FakeCalendarServer(events: events, calendars: Self.calendars(), timeZone: CalendarFixture.berlin)
    }

    private func calendarStore(
        _ server: FakeCalendarServer, storage: MVMemoryCalendarStorage = MVMemoryCalendarStorage()
    ) async -> MVCalendarStore {
        let store = MVCalendarStore(
            backend: server, storage: storage, clock: CalendarFixture.clock,
            now: { CalendarFixture.now }, saveDelay: .milliseconds(1))
        await store.load()
        await store.settle()
        return store
    }

    private func quick(
        _ store: MVCalendarStore, drafts: MVMemoryEventDrafts = MVMemoryEventDrafts(),
        context: MVQuickEventStore.Context = .init()
    ) async -> MVQuickEventStore {
        let sheet = MVQuickEventStore(
            context: context, calendarStore: store, drafts: drafts, now: { CalendarFixture.now },
            draftDelay: .milliseconds(1))
        await sheet.open()
        return sheet
    }

    private func form(
        _ store: MVCalendarStore, _ mode: MVEventFormStore.Mode, drafts: MVMemoryEventDrafts = MVMemoryEventDrafts(),
        now: Date = CalendarFixture.now
    ) async -> MVEventFormStore {
        let form = MVEventFormStore(
            mode: mode, calendarStore: store, drafts: drafts, now: { now }, draftDelay: .milliseconds(1))
        await form.open()
        return form
    }

    // MARK: - Which calendars are offered

    /// The server refuses to move an event to another calendar account, so it is not offered. A new event
    /// can go anywhere.
    func testAnEventIsOfferedOnlyCalendarsOfItsOwnAccount() async {
        let store = await calendarStore(
            FakeCalendarServer(
                events: [Self.dentist()], calendars: Self.calendars(withAnotherAccount: true),
                timeZone: CalendarFixture.berlin))
        let editor = await form(store, .edit(Self.dentist().id))
        XCTAssertEqual(editor.calendarChoices.map(\.displayName), ["Personal", "Work"])
        let new = await form(store, .new(prefill: editor.form))
        XCTAssertEqual(new.calendarChoices.map(\.displayName), ["Personal", "Work", "Club"])
    }

    // MARK: - The quick sheet

    func testDefaultsAreTheSelectedDayAllDayTheLastCalendarAndNoReminderWithoutATime() async {
        let store = await calendarStore(server())
        store.calendarPicked(CalendarFixture.personal)
        let sheet = await quick(store, context: .init(day: CalendarFixture.day("2026-12-22")))
        sheet.setLine("Lunch with Lena")

        let form = sheet.form
        XCTAssertTrue(form.allDay, "no time typed is an all-day event, never an invented time")
        XCTAssertEqual(form.startDay, CalendarFixture.day("2026-12-22"))
        XCTAssertEqual(form.calendarId, CalendarFixture.personal, "the calendar used last on this phone")
        XCTAssertEqual(form.reminders, [], "an all-day event gets no reminder by default")
        XCTAssertEqual(sheet.placeholder, "New event on Tue 22 Dec")
        let day = sheet.chips.first { $0.chip == .day }
        XCTAssertEqual(day?.isAmber, true, "a selected day that is not today is pointed out")

        sheet.setLine("Lunch with Lena 12:30")
        XCTAssertFalse(sheet.form.allDay)
        XCTAssertEqual(sheet.form.lengthMinutes, 60, "the person's own default length")
        XCTAssertEqual(sheet.form.reminders, [MVEventForm.Reminder(offsetMinutes: -30)], "the calendar's own default")
    }

    func testRemindersBeingSetSayWhatKeepsThemFromShowingOnThisPhone() async {
        let server = FakeCalendarServer(
            events: [], calendars: Self.calendars(workReminds: false), timeZone: CalendarFixture.berlin)
        let store = await calendarStore(server)
        let sheet = await quick(store)
        sheet.setLine("Call 15:00")
        XCTAssertEqual(sheet.form.calendarId, CalendarFixture.work)
        XCTAssertEqual(sheet.reminderLine(nil)?.lead, "Reminders are off for the Work calendar.")
        XCTAssertEqual(
            sheet.reminderLine(.notificationsOff)?.lead, "This phone will not show the reminder:",
            "the phone's own reason first")
        sheet.pickCalendar(CalendarFixture.personal)
        XCTAssertNil(sheet.reminderLine(nil), "the calendar it goes to now reminds")
        sheet.pickReminders([])
        XCTAssertNil(sheet.reminderLine(.notificationsOff), "nothing set, nothing said")

        let prefill = MVEventForm(
            title: "Workshop", allDay: false, startDay: CalendarFixture.day("2026-12-22"), startMinute: 10 * 60,
            endDay: CalendarFixture.day("2026-12-22"), endMinute: 11 * 60, calendarId: CalendarFixture.work)
        let editor = await form(store, .new(prefill: prefill))
        XCTAssertNil(editor.reminderLine(.offOnThisPhone), "no reminder yet")
        editor.update {
            $0.reminders = [MVEventForm.Reminder(offsetMinutes: -15), MVEventForm.Reminder(offsetMinutes: -60)]
        }
        XCTAssertEqual(editor.reminderLine(nil)?.lead, "Reminders are off for the Work calendar.")
        XCTAssertEqual(editor.reminderLine(.notificationsOff)?.lead, "This phone will not show these reminders:")
        editor.update { $0.calendarId = CalendarFixture.personal }
        XCTAssertNil(editor.reminderLine(nil))
    }

    func testWithoutALastCalendarTheDefaultCalendarIsUsed() async {
        let store = await calendarStore(server())
        let sheet = await quick(store)
        sheet.setLine("Call 15:00")
        XCTAssertEqual(sheet.form.calendarId, CalendarFixture.work, "the server's default calendar")
    }

    func testReturnAddsTheEventEmptiesTheLineAndKeepsTheDayItOpenedWith() async {
        let server = server()
        let store = await calendarStore(server)
        let drafts = MVMemoryEventDrafts()
        let sheet = await quick(store, drafts: drafts, context: .init(day: CalendarFixture.day("2026-12-22")))

        sheet.setLine("Lunch with Lena tomorrow 12:30")
        await sheet.add()
        sheet.setLine("Dentist")
        await sheet.add()

        let creates = await server.creates
        XCTAssertEqual(creates.map(\.summary), ["Lunch with Lena", "Dentist"])
        XCTAssertEqual(creates[0].dtstart, "2026-12-22T12:30:00", "tomorrow, read on the day it was typed")
        XCTAssertEqual(creates[1].dtstart, "2026-12-22T00:00:00Z", "the next line still defaults to the opened day")
        XCTAssertEqual(Set(creates.compactMap(\.uid)).count, 2, "each add is its own event")
        XCTAssertEqual(sheet.line, "")
        XCTAssertEqual(sheet.added?.message, "Added: Dentist, Tue 22 Dec")
        XCTAssertEqual(sheet.placeholder, "New event on Tue 22 Dec")
        XCTAssertNil(sheet.question)
        XCTAssertTrue(store.cache.events.values.contains { $0.summary == "Dentist" }, "the List shows it at once")
        let kept = await drafts.loadQuick()
        XCTAssertNil(kept.current, "nothing is left to restore once the server has the event")
    }

    func testAtTheListsEndTheTitleNamesTheSelectedDaysMonth() async {
        let store = await calendarStore(server())
        store.open(CalendarFixture.day("2026-12-30"))
        await store.settle()
        store.cancelJump()
        let november = CalendarFixture.month(2026, 11)
        XCTAssertEqual(store.listMonthInView(top: november), november, "mid-List the top row names the month")
        XCTAssertEqual(
            store.listMonthInView(top: november, selectedShownAtEnd: true), CalendarFixture.month(2026, 12),
            "a day in the last screenful never reaches the top: the title names its month")
    }

    func testAnAddSelectsItsDayAndShowsItsRowUnderItsDayHeading() async throws {
        let store = await calendarStore(server())
        let sheet = await quick(store, context: .init(day: CalendarFixture.day("2026-12-21")))
        sheet.setLine("Lunch with Lena tomorrow 12:30")
        await sheet.add()

        let added = try XCTUnwrap(sheet.added?.key)
        XCTAssertEqual(store.selectedDay, CalendarFixture.day("2026-12-22"), "the strip goes to the event's day")
        let jump = try XCTUnwrap(store.jump)
        XCTAssertEqual(jump.reveal, added)
        XCTAssertEqual(jump.day, CalendarFixture.day("2026-12-22"))
        XCTAssertEqual(
            store.listMonthInView(top: CalendarFixture.month(2026, 11)), CalendarFixture.month(2026, 12),
            "until the List has moved, the title names the selected day's month, not the old top row's")
        sheet.setLine("Dentist")
        XCTAssertEqual(sheet.form.startDay, CalendarFixture.day("2026-12-22"), "the next line starts on the day used")

        // The day's heading comes to the top with the row under it, from above and from below
        // alike; once there nothing moves. A keyboard inset larger than the List itself (the
        // sheet's keyboard reaching the screen under it) leaves no room for the heading: the row
        // itself comes to the top.
        let heights = Dictionary(uniqueKeysWithValues: MVCalendarRowKind.allCases.map { ($0, 44.0) })
        let rows = store.rows
        let index = try XCTUnwrap(
            rows.firstIndex { row in
                if case .event(let event) = row { return event.key == added }
                return false
            })
        let heading = try XCTUnwrap(
            rows.firstIndex { row in
                if case .dayHeader(let header) = row { return header.day == CalendarFixture.day("2026-12-22") }
                return false
            })
        XCTAssertLessThan(heading, index)
        for (bottomInset, landing) in [(80.0, heading), (560.0, index)] {
            let geometry = MVCalendarListGeometry(heights: heights, bottomInset: bottomInset, viewportHeight: 400)
            let tops = geometry.tops(rows)
            let fromAbove = try XCTUnwrap(
                geometry.offsetY(revealing: added, in: rows, from: max(tops[index] - 2000, 0)))
            XCTAssertEqual(fromAbove, tops[landing], accuracy: 0.001, "inset \(bottomInset)")
            XCTAssertEqual(geometry.offsetY(revealing: added, in: rows, from: fromAbove), fromAbove)
            let fromBelow = try XCTUnwrap(geometry.offsetY(revealing: added, in: rows, from: tops[index] + 100))
            XCTAssertEqual(fromBelow, tops[landing], accuracy: 0.001)
        }
    }

    func testShowInCalendarSelectsTheEventsDayFromFarAwayAndListsIt() async throws {
        let store = await calendarStore(server())
        let far = CalendarFixture.day("2029-03-10")
        store.open(far)
        XCTAssertEqual(store.span.centre, far.calendarMonth, "the List was moved two years away")
        let haircut = MVEventKey(objectId: CalendarFixture.id(4).uuidString.lowercased(), recurrenceId: nil)

        store.show(haircut, on: CalendarFixture.day("2027-01-13"))
        XCTAssertEqual(store.selectedDay, CalendarFixture.day("2027-01-13"))
        XCTAssertEqual(store.tappedDay, CalendarFixture.day("2027-01-13"))
        XCTAssertTrue(store.span.contains(CalendarFixture.day("2027-01-13")), "the List's months are the event's")
        XCTAssertEqual(store.jump?.reveal, haircut)
        XCTAssertEqual(store.strip.selectedDay, store.selectedDay, "the strip draws the day the List goes to")
    }

    func testFromAMailOrAPersonTheSheetOpensWithTheSubjectOrTheirNameAndKeepsTheMail() async throws {
        let server = server()
        let store = await calendarStore(server)
        let mail = UUID()
        let fromMail = await quick(
            store, context: .init(.from(subject: "Re: AW: Climbing on Saturday?", messageId: mail)))
        XCTAssertEqual(fromMail.line, "Climbing on Saturday?")
        fromMail.setLine("Climbing on Saturday? 10:00")
        await fromMail.add()
        let sent = await server.creates.last
        XCTAssertEqual(sent?.sourceMessageId, mail)

        let lena = await quick(
            store, context: .init(MVNewEventRequest(personName: "Lena Hofmann", personEmail: "lena@example.com")))
        XCTAssertEqual(lena.line, "with Lena")
        XCTAssertEqual(lena.preview?.uninvited, "Lena Hofmann is not a guest")
        let nameOnly = await quick(store, context: .init(MVNewEventRequest(personName: "Lena Hofmann")))
        XCTAssertEqual(nameOnly.line, "with Lena")
        XCTAssertNil(nameOnly.preview?.uninvited, "without an address there is no one to invite")
    }

    func testAnEmptyTitleIsNeverSaved() async {
        let server = server()
        let sheet = await quick(await calendarStore(server))
        sheet.setLine("tomorrow 12:30")
        await sheet.add()
        let creates = await server.creates
        XCTAssertTrue(creates.isEmpty)
        XCTAssertTrue(sheet.titleMissing)
        XCTAssertEqual(sheet.placeholder, "Give it a title")
        XCTAssertEqual(sheet.line, "tomorrow 12:30", "what was typed stays")
    }

    func testTheLineSurvivesClosingTheSheetAndAServerRefusal() async {
        let server = server()
        let store = await calendarStore(server)
        let drafts = MVMemoryEventDrafts()
        let first = await quick(store, drafts: drafts)
        first.setLine("Call plumber fri")
        await first.flushDraft()

        let reopened = await quick(store, drafts: drafts)
        XCTAssertEqual(reopened.line, "Call plumber fri")

        await server.setCreateFailure(MVError.detail("This calendar is read-only", statusCode: 400))
        await reopened.add()
        XCTAssertEqual(reopened.line, "Call plumber fri", "a refusal empties nothing")
        XCTAssertEqual(reopened.notice, "Not added: This calendar is read-only. What you typed is kept.")
        let kept = await drafts.loadQuick()
        XCTAssertEqual(kept.current?.line, "Call plumber fri")
    }

    func testWhatIsTypedBeforeAKeptDraftArrivesStaysAndTheDraftIsOffered() async {
        let store = await calendarStore(server())
        let drafts = MVMemoryEventDrafts()
        let first = await quick(store, drafts: drafts)
        first.setLine("Call plumber fri")
        await first.flushDraft()

        // The keyboard is up before the kept draft is read: typing lands in the line first.
        let sheet = MVQuickEventStore(
            context: .init(), calendarStore: store, drafts: drafts, now: { CalendarFixture.now },
            draftDelay: .milliseconds(1))
        sheet.setLine("Dentist")
        await sheet.open()
        XCTAssertEqual(sheet.line, "Dentist", "the draft never replaces what was typed")
        XCTAssertEqual(sheet.earlierDraft?.line, "Call plumber fri", "the draft is offered, not lost")

        await sheet.flushDraft()
        let kept = await drafts.loadQuick()
        XCTAssertEqual(kept.current?.line, "Dentist")
        XCTAssertEqual(kept.earlier.map(\.line), ["Call plumber fri"])
    }

    func testAContextSetsAKeptDraftAsideAndOffersItInsteadOfLosingIt() async {
        let store = await calendarStore(server())
        let drafts = MVMemoryEventDrafts()
        let first = await quick(store, drafts: drafts)
        first.setLine("Call plumber fri")
        await first.flushDraft()

        let lena = MVEventForm.Guest(email: "lena@example.com", name: "Lena Hofmann")
        let withLena = await quick(store, drafts: drafts, context: .init(person: lena))
        XCTAssertEqual(withLena.line, "with Lena")
        XCTAssertEqual(withLena.earlierDraft?.line, "Call plumber fri")
        XCTAssertEqual(withLena.preview?.uninvited, "Lena Hofmann is not a guest", "her name invites nobody")
        XCTAssertEqual(withLena.form.guests, [])

        withLena.useEarlierDraft()
        XCTAssertEqual(withLena.line, "Call plumber fri")
    }

    func testOfflineAnEventWithoutGuestsIsQueuedAndOneWithGuestsIsKeptAsADraft() async {
        let server = server()
        let store = await calendarStore(server)
        await server.setDown(true)
        let sheet = await quick(store)

        sheet.setLine("Collect parcel 18:00")
        await sheet.add()
        XCTAssertEqual(store.queue.map(\.summary), ["Collect parcel"])
        XCTAssertEqual(
            sheet.added?.message.hasPrefix("Saved on this phone, waiting for a connection: Collect parcel, "), true,
            "the waiting add is named as the Added it turns into")
        XCTAssertEqual(sheet.line, "")

        sheet.setLine("Workshop 10:00 /work")
        sheet.setGuests([MVEventForm.Guest(email: "ben@example.com", name: "Ben Fischer")])
        await sheet.add()
        XCTAssertEqual(sheet.question?.kind, .sendInvitations)
        await sheet.answer(mail: true)
        XCTAssertEqual(store.queue.count, 1, "an invitation is never queued to go out hours later")
        XCTAssertEqual(sheet.notice, "Invitations can only be sent with a connection. Your event is kept as a draft.")
        XCTAssertEqual(sheet.line, "Workshop 10:00 /work")
    }

    /// Three things for tomorrow name the day once: after an add the next line starts on its day.
    func testTheNextLineStartsOnTheDayJustUsed() async {
        let sheet = await quick(await calendarStore(server()))
        let today = sheet.form.startDay
        sheet.setLine("Lunch tomorrow 12:30")
        let tomorrow = sheet.form.startDay
        XCTAssertNotEqual(tomorrow, today)
        await sheet.add()
        sheet.setLine("Call the landlord 15:00")
        XCTAssertEqual(sheet.form.startDay, tomorrow)
    }

    /// An add kept on this phone says so only while it waits: once the queue has sent it, the line
    /// says it was added, and Undo takes back the server's copy.
    func testAQueuedAddSaysAddedOnceSentAndUndoTakesBackTheServersCopy() async {
        let server = server()
        let store = await calendarStore(server)
        await server.setDown(true)
        let sheet = await quick(store)
        sheet.setLine("Collect parcel 18:00")
        await sheet.add()
        XCTAssertEqual(sheet.addedMessage?.hasPrefix("Saved on this phone, waiting for a connection"), true)

        await server.setDown(false)
        await store.flushQueue().value
        XCTAssertTrue(store.queue.isEmpty)
        XCTAssertEqual(sheet.addedMessage?.hasPrefix("Added: Collect parcel, "), true, sheet.addedMessage ?? "nil")
        XCTAssertTrue(sheet.canUndo)

        await sheet.undo()
        let deletes = await server.deletes
        XCTAssertEqual(deletes.count, 1, "the delivered event is deleted, not a queue entry that is gone")
        XCTAssertEqual(sheet.line, "Collect parcel 18:00")
    }

    func testGuestsTurnReturnIntoTheQuestionAndSaveWithoutSendingMailsNobody() async {
        let server = server()
        let sheet = await quick(await calendarStore(server))
        sheet.setLine("Workshop tomorrow 10:00 /work")
        sheet.setGuests([MVEventForm.Guest(email: "ben@example.com", name: "Ben Fischer")])

        await sheet.add()
        let beforeAnswer = await server.creates
        XCTAssertTrue(beforeAnswer.isEmpty, "nothing goes out before the person answers")
        XCTAssertEqual(
            sheet.question?.message,
            "An invitation is mailed to ben@example.com from sam@example.com. It is sent at once and cannot be recalled."
        )

        await sheet.answer(mail: false)
        let creates = await server.creates
        XCTAssertEqual(creates.first?.attendees?.map(\.email), ["ben@example.com"], "the guest stays on the event")
        XCTAssertEqual(creates.first?.notify, false)
    }

    func testTakingAReadingBackLeavesItAsTitleText() async {
        let sheet = await quick(await calendarStore(server()))
        sheet.setLine("Dinner fri sat")
        XCTAssertEqual(sheet.form.startDay, CalendarFixture.day("2026-12-26"))
        let parts = sheet.preview?.when ?? []
        XCTAssertEqual(parts.first?.takeBack, "sat")

        sheet.takeBack("sat")
        XCTAssertEqual(sheet.form.startDay, CalendarFixture.day("2026-12-25"))
        XCTAssertEqual(sheet.form.title, "Dinner sat")
    }

    func testAPickedChipReplacesTheTypedValueInTheLine() async {
        let sheet = await quick(await calendarStore(server()))
        sheet.setLine("Dentist wed 15:00")
        sheet.pickTime(minute: 16 * 60 + 30)
        XCTAssertEqual(sheet.line, "Dentist wed")
        XCTAssertEqual(sheet.form.startMinute, 16 * 60 + 30)
        sheet.setLine("Dentist wed at 9")
        XCTAssertEqual(sheet.form.startMinute, 9 * 60, "a time typed after the pick is the newer one")
    }

    func testUndoRemovesTheAddedEventWithoutMailAndBringsTheLineBack() async {
        let server = server()
        let store = await calendarStore(server)
        let sheet = await quick(store)
        sheet.setLine("Lunch 12:30")
        await sheet.add()
        XCTAssertTrue(sheet.canUndo)

        await sheet.undo()
        let deletes = await server.deletes
        XCTAssertEqual(deletes.count, 1)
        XCTAssertEqual(deletes.first?.1?.notify, false)
        XCTAssertEqual(sheet.line, "Lunch 12:30")
        XCTAssertFalse(store.cache.events.values.contains { $0.summary == "Lunch" })
    }

    func testNoUndoIsOfferedAfterInvitationsWereMailed() async {
        let server = server()
        await server.setMailed(EventMailOut(invited: ["ben@example.com"]))
        let sheet = await quick(await calendarStore(server))
        sheet.setLine("Workshop 10:00 /work")
        sheet.setGuests([MVEventForm.Guest(email: "ben@example.com")])
        await sheet.add()
        await sheet.answer(mail: true)
        XCTAssertEqual(sheet.added?.canUndo, false)
        XCTAssertFalse(sheet.canUndo)
        await sheet.undo()
        let deletes = await server.deletes
        XCTAssertTrue(deletes.isEmpty)
    }

    func testAnAddFromTheFormIsSaidAsTheQuickSheetSaysItWithUndoAndIsBroughtIntoView() async throws {
        let server = server()
        let store = await calendarStore(server)
        let sheet = await quick(store)
        sheet.setLine("Gym tue 19:00")
        await sheet.add()
        let fromSheet = try XCTUnwrap(sheet.added?.message)

        let editor = await form(
            store,
            .new(
                prefill: MVEventForm(
                    title: "Gym", allDay: false, startDay: CalendarFixture.day("2026-12-29"), startMinute: 19 * 60,
                    endDay: CalendarFixture.day("2026-12-29"), endMinute: 20 * 60, calendarId: CalendarFixture.personal)
            ))
        let saved = await editor.save()
        let outcome = try XCTUnwrap(saved)
        XCTAssertEqual(fromSheet, "Added: Gym, Tue 22 Dec, 19:00")
        XCTAssertEqual(outcome.message, "Added: Gym, Tue 29 Dec, 19:00", "the sheet's words, for the form's event")
        XCTAssertTrue(outcome.canUndo, "nobody was mailed")
        XCTAssertEqual(store.selectedDay, CalendarFixture.day("2026-12-29"), "brought into view on its day")
        guard case .added(let key, _, _, _) = outcome else { return XCTFail("not an add: \(outcome)") }
        XCTAssertEqual(store.jump?.reveal, key)

        let failure = await MVEventFormStore.undo(outcome, in: store)
        XCTAssertNil(failure)
        let deletes = await server.deletes
        XCTAssertEqual(deletes.last?.1?.notify, false, "Undo tells nobody")
        XCTAssertNil(store.event(key), "the event leaves the List at once")
    }

    func testAFormAddThatMailedGuestsOffersNoUndo() async throws {
        let server = server()
        await server.setMailed(EventMailOut(invited: ["ben@example.com"]))
        let store = await calendarStore(server)
        var prefill = MVEventForm(
            title: "Workshop", allDay: false, startDay: CalendarFixture.day("2026-12-22"), startMinute: 10 * 60,
            endDay: CalendarFixture.day("2026-12-22"), endMinute: 11 * 60, calendarId: CalendarFixture.work)
        prefill.guests = [MVEventForm.Guest(email: "ben@example.com")]
        let editor = await form(store, .new(prefill: prefill))
        _ = await editor.save()
        let answered = await editor.answer(mail: true, wholeSeries: false)
        let outcome = try XCTUnwrap(answered)
        XCTAssertEqual(outcome.message, "Added and invited 1 guest: Workshop, Tue 22 Dec, 10:00")
        XCTAssertFalse(outcome.canUndo)
    }

    func testASlotPressedAndClosedWithoutWordsLeavesNoTimeForTheNextPlus() async {
        let store = await calendarStore(server())
        let drafts = MVMemoryEventDrafts()
        let slot = await quick(
            store, drafts: drafts, context: .init(day: CalendarFixture.day("2026-12-22"), minute: 18 * 60))
        XCTAssertFalse(slot.form.allDay, "the slot's time is in the sheet")
        await slot.flushDraft()

        let plus = await quick(store, drafts: drafts, context: .init(day: CalendarFixture.day("2026-12-21")))
        plus.setLine("Call mom")
        XCTAssertTrue(plus.form.allDay, "no 18:00 carried over from the slot")
        XCTAssertNil(plus.earlierDraft)
    }

    func testDiscardingTheFormMoreOpenedThrowsTheSheetsLineAwayFromStorageToo() async {
        let store = await calendarStore(server())
        let drafts = MVMemoryEventDrafts()
        let day = CalendarFixture.day("2026-12-22")
        let sheet = await quick(store, drafts: drafts, context: .init(day: day))
        sheet.setLine("Pottery class")
        await sheet.flushDraft()
        await sheet.formDiscarded()
        XCTAssertEqual(sheet.line, "")
        let next = await quick(store, drafts: drafts, context: .init(day: day))
        XCTAssertEqual(next.line, "", "the next sheet opens empty")
        XCTAssertNil(next.earlierDraft)
    }

    // MARK: - The full form

    private static func dentist(reminders: [EventReminder] = [EventReminder(offsetMinutes: -30)]) -> EventInstance {
        EventInstance(
            objectId: CalendarFixture.id(3), recurrenceId: nil, calendarId: CalendarFixture.personal,
            uid: "3@example.com", summary: "Dentist", dtstart: CalendarFixture.local("2026-12-23T15:00"),
            dtend: CalendarFixture.local("2026-12-23T15:45"), tz: "Europe/Berlin", allDay: false,
            location: "Praxis Dr. Weber", description: "Bring the card", status: .confirmed, sequence: 0, rrule: nil,
            organizer: nil, partstat: nil, isRecurring: false, isException: false, pending: false, syncError: nil,
            ownReply: nil, sourceMessageId: nil, readOnly: false, reminders: reminders, transparency: .opaque)
    }

    func testAnEditSendsOnlyWhatChangedAndClearsWithEmptyValues() async {
        let server = server([Self.dentist()])
        let store = await calendarStore(server)
        let editor = await form(store, .edit(Self.dentist().id))

        editor.update { $0.title = "Dentist (check-up)" }
        editor.update { $0.place = "" }
        editor.update { $0.reminders = [] }
        let outcome = await editor.save()

        let request = await server.updates.first?.1
        XCTAssertEqual(request?.summary, "Dentist (check-up)")
        XCTAssertEqual(request?.location, "", "a cleared place is sent empty; the server leaves nil alone")
        XCTAssertEqual(request?.reminders, [])
        XCTAssertNil(request?.dtstart, "untouched times are not written back")
        XCTAssertNil(request?.description)
        XCTAssertNil(request?.rrule)
        XCTAssertNil(request?.calendarId)
        XCTAssertEqual(outcome, .saved(key: Self.dentist().id, message: "Saved"))
    }

    func testARemovedReminderComesBackWithUndoWhereItStood() async {
        let reminders = [EventReminder(offsetMinutes: -60), EventReminder(offsetMinutes: -30)]
        let editor = await form(
            await calendarStore(server([Self.dentist(reminders: reminders)])), .edit(Self.dentist().id))
        editor.removeReminder(at: 0)
        XCTAssertEqual(editor.removal?.message, "Reminder removed")
        editor.update { $0.title = "Dentist (check-up)" }
        XCTAssertNil(editor.removal, "Undo is for the last change only")

        editor.removeReminder(at: 0)
        editor.undoRemoval()
        XCTAssertEqual(editor.form.reminders, [MVEventForm.Reminder(offsetMinutes: -30)])
        XCTAssertEqual(editor.form.title, "Dentist (check-up)", "what was changed since stays")
    }

    func testEndsBeforeStartsCannotBeSaved() async {
        let server = server([Self.dentist()])
        let editor = await form(await calendarStore(server), .edit(Self.dentist().id))
        editor.update { $0.setEnd(day: CalendarFixture.day("2026-12-23"), minute: 14 * 60) }
        XCTAssertEqual(editor.saveBlockReason, "Ends before it starts")
        let outcome = await editor.save()
        XCTAssertNil(outcome)
        let updates = await server.updates
        XCTAssertTrue(updates.isEmpty)
    }

    func testChangingStartsMovesEndsAndKeepsTheLength() async {
        let editor = await form(await calendarStore(server([Self.dentist()])), .edit(Self.dentist().id))
        editor.update { $0.setStart(day: CalendarFixture.day("2026-12-24"), minute: 9 * 60) }
        XCTAssertEqual(editor.form.end, MVWallClock(day: CalendarFixture.day("2026-12-24"), hour: 9, minute: 45))
    }

    func testARuleTheFormCannotShowIsKeptUntilAnotherIsPicked() async {
        var series = Self.dentist()
        series = EventInstance(
            objectId: series.objectId, recurrenceId: nil, calendarId: series.calendarId, uid: series.uid,
            summary: series.summary, dtstart: series.dtstart, dtend: series.dtend, tz: series.tz, allDay: false,
            location: nil, description: nil, status: .confirmed, sequence: 0,
            rrule: "FREQ=MONTHLY;BYSETPOS=-1;BYDAY=MO,TU", organizer: nil, partstat: nil, isRecurring: true,
            isException: false, pending: false, syncError: nil, ownReply: nil, sourceMessageId: nil, readOnly: false,
            transparency: .opaque)
        let server = server([series])
        let editor = await form(await calendarStore(server), .edit(series.id))
        XCTAssertTrue(editor.form.keepsUnknownRule(timeZone: CalendarFixture.berlin))

        editor.update { $0.title = "Dentist, again" }
        _ = await editor.save()
        let request = await server.updates.first?.1
        XCTAssertNil(request?.rrule, "the stored rule is left as it is")
        XCTAssertEqual(request?.summary, "Dentist, again")
    }

    func testARefusedSaveKeepsTheFormOpenWithTheServersReason() async {
        let server = server([Self.dentist()])
        await server.setWriteFailure(MVError.detail("This calendar is read-only", statusCode: 400))
        let editor = await form(await calendarStore(server), .edit(Self.dentist().id))
        editor.update { $0.title = "Dentist!" }
        let outcome = await editor.save()
        XCTAssertNil(outcome)
        XCTAssertEqual(editor.saveFailure, "Not saved: This calendar is read-only. Pick another calendar.")
        XCTAssertEqual(editor.form.title, "Dentist!")
    }

    func testAnEditOfAnEventDeletedElsewhereSaysSoKeepsTheTypingAndLeavesTheList() async {
        let server = server([Self.dentist()])
        let store = await calendarStore(server)
        await server.setWriteFailure(MVError.detail("Event not found", statusCode: 404))
        let editor = await form(store, .edit(Self.dentist().id))
        editor.update { $0.title = "Dentist, moved" }
        let outcome = await editor.save()
        XCTAssertNil(outcome)
        XCTAssertEqual(
            editor.saveFailure,
            "Not saved: this event is no longer on the server. What you typed stays in the form until you close it.")
        XCTAssertEqual(editor.form.title, "Dentist, moved")
        XCTAssertNil(store.event(Self.dentist().id), "the event leaves the List")
    }

    func testANewEventsDraftIsTheWholeFormAndComesBack() async {
        let store = await calendarStore(server())
        let drafts = MVMemoryEventDrafts()
        let prefill = MVEventForm(startDay: CalendarFixture.day("2026-12-22"))
        let first = await form(store, .new(prefill: prefill), drafts: drafts)
        first.update { $0.title = "Book club" }
        first.update { $0.notes = "Chapter 4" }
        await first.flushDraft()

        let reopened = await form(store, .new(prefill: prefill), drafts: drafts)
        XCTAssertEqual(reopened.form.title, "Book club")
        XCTAssertEqual(reopened.form.notes, "Chapter 4")
        XCTAssertEqual(reopened.restoredLine, "Restored what you had typed at 14:02.")
    }

    func testAnEditsDraftIsLaidOverTheEventAsItIsNowAndSaysWhenItChangedSince() async {
        let server = server([Self.dentist()])
        let store = await calendarStore(server)
        let drafts = MVMemoryEventDrafts()
        let first = await form(store, .edit(Self.dentist().id), drafts: drafts)
        first.update { $0.title = "Dentist, bring X-rays" }
        await first.flushDraft()

        // Elsewhere, the place changes; the draft holds only the title.
        let moved = EventInstance(
            objectId: Self.dentist().objectId, recurrenceId: nil, calendarId: CalendarFixture.personal,
            uid: "3@example.com", summary: "Dentist", dtstart: Self.dentist().dtstart, dtend: Self.dentist().dtend,
            tz: "Europe/Berlin", allDay: false, location: "Praxis Dr. Klein", description: "Bring the card",
            status: .confirmed, sequence: 1, rrule: nil, organizer: nil, partstat: nil, isRecurring: false,
            isException: false, pending: false, syncError: nil, ownReply: nil, sourceMessageId: nil, readOnly: false,
            reminders: [EventReminder(offsetMinutes: -30)], transparency: .opaque)
        store.take(moved)

        let later = CalendarFixture.now.addingTimeInterval(2 * 86400)
        let reopened = await form(store, .edit(Self.dentist().id), drafts: drafts, now: later)
        XCTAssertEqual(reopened.form.title, "Dentist, bring X-rays", "the person's change")
        XCTAssertEqual(reopened.form.place, "Praxis Dr. Klein", "the event as it is now, never last week's")
        XCTAssertEqual(
            reopened.restoredLine,
            "Restored your changes to the title from Mon 21 Dec, 14:02. The event changed since; your changes are laid over it."
        )
    }

    // MARK: - The one question

    private static func review(attendees: [EventAttendee], recurring: Bool) -> EventInstance {
        EventInstance(
            objectId: CalendarFixture.id(7), recurrenceId: recurring ? "20261221T100000Z" : nil,
            calendarId: CalendarFixture.work, uid: "7@example.com", summary: "Design review",
            dtstart: CalendarFixture.local("2026-12-21T11:00"), dtend: CalendarFixture.local("2026-12-21T12:30"),
            tz: "Europe/Berlin", allDay: false, location: nil, description: nil, status: .confirmed, sequence: 0,
            rrule: recurring ? "FREQ=WEEKLY;INTERVAL=2;BYDAY=MO" : nil,
            organizer: attendees.isEmpty ? nil : organizer, attendees: attendees, partstat: nil,
            isRecurring: recurring, isException: false, pending: false, syncError: nil, ownReply: nil,
            sourceMessageId: nil, readOnly: false, reminders: [EventReminder(offsetMinutes: -15)],
            transparency: .opaque)
    }

    private static let threeGuests = [
        guest("Sam Berger", "sam@example.com"), guest("Mira Klein", "mira.klein@example.com"),
        guest("Ben Fischer", "ben@example.com"), guest("Ada Lovelace", "ada@example.org"),
    ]

    private func question(for event: EventInstance, _ change: (inout MVEventForm) -> Void) async -> MVEventQuestion? {
        let editor = await form(await calendarStore(server([event])), .edit(event.id))
        editor.update(change)
        _ = await editor.save()
        return editor.question
    }

    func testWhichPartsTheQuestionShowsFollowsTheEvent() async {
        let single = Self.review(attendees: [], recurring: false)
        let rename: (inout MVEventForm) -> Void = { $0.title = "Design review 2" }
        let none = await question(for: single, rename)
        XCTAssertNil(none, "a single event without guests asks nothing")

        let seriesQuestion = await question(for: Self.review(attendees: [], recurring: true), rename)
        XCTAssertEqual(seriesQuestion?.scope?.thisLabel, "Only this event, 21 Dec")
        XCTAssertNil(seriesQuestion?.mail)
        XCTAssertEqual(seriesQuestion?.message, "Design review repeats every 2 weeks on Monday.")

        let guestsQuestion = await question(for: Self.review(attendees: Self.threeGuests, recurring: false), rename)
        XCTAssertNil(guestsQuestion?.scope)
        XCTAssertEqual(guestsQuestion?.mail?.switchTitle, "Tell the 3 guests by mail")
        XCTAssertEqual(guestsQuestion?.confirmTitle(mail: true, wholeSeries: false), "Save and mail 3 guests")
        XCTAssertEqual(guestsQuestion?.confirmTitle(mail: false, wholeSeries: false), "Save without mailing")

        let both = await question(for: Self.review(attendees: Self.threeGuests, recurring: true), rename)
        XCTAssertNotNil(both?.scope)
        XCTAssertNotNil(both?.mail)

        let listChanged = await question(for: Self.review(attendees: Self.threeGuests, recurring: true)) {
            $0.guests.removeAll { $0.email == "ben@example.com" }
            $0.guests.append(MVEventForm.Guest(email: "lena@example.com", name: "Lena Hofmann"))
        }
        XCTAssertNil(listChanged?.scope, "a guest list belongs to the whole series")
        XCTAssertNotNil(listChanged?.seriesNote, "and the question says so")
        XCTAssertEqual(
            listChanged?.mail?.lines,
            ["Lena Hofmann gets an invitation", "Ben Fischer gets a cancellation", "2 guests get an update"])
        XCTAssertEqual(listChanged?.confirmTitle(mail: true, wholeSeries: false), "Save all and mail 4 guests")

        let firstGuest = await question(for: single) { $0.guests = [MVEventForm.Guest(email: "lena@example.com")] }
        XCTAssertEqual(firstGuest?.kind, .sendInvitations, "the first guest of an event is invited, not updated")
    }

    func testAChangeOfOnlyThePersonsOwnSideAsksNothingAndMailsNobody() async {
        let event = Self.review(attendees: Self.threeGuests, recurring: true)
        let server = server([event])
        let editor = await form(await calendarStore(server), .edit(event.id))
        editor.update { $0.reminders = [MVEventForm.Reminder(offsetMinutes: -60)] }
        editor.update { $0.free = true }
        let outcome = await editor.save()
        XCTAssertNil(editor.question)
        XCTAssertNotNil(outcome)
        let request = await server.updates.first?.1
        XCTAssertEqual(request?.notify, false)
        XCTAssertEqual(request?.transparency, .transparent)
    }

    func testTheAnswerIsSentAsChosenAndTheToastSaysWhatTheServerMailed() async {
        let event = Self.review(attendees: Self.threeGuests, recurring: true)
        let server = server([event])
        let editor = await form(await calendarStore(server), .edit(event.id))
        editor.update { $0.setStart(day: CalendarFixture.day("2026-12-21"), minute: 12 * 60) }
        _ = await editor.save()
        XCTAssertNotNil(editor.question)

        await server.setMailed(EventMailOut(updated: ["mira.klein@example.com", "ben@example.com", "ada@example.org"]))
        let outcome = await editor.answer(mail: true, wholeSeries: false)
        let request = await server.updates.first?.1
        XCTAssertEqual(request?.notify, true)
        XCTAssertEqual(request?.scope, .this)
        XCTAssertEqual(request?.recurrenceId, "20261221T100000Z")
        XCTAssertEqual(request?.dtstart, "2026-12-21T11:00:00Z")
        guard case .saved(_, let message) = outcome else { return XCTFail("not saved: \(String(describing: outcome))") }
        XCTAssertEqual(message, "Moved, 3 guests told")
    }

    func testWithoutMailTheChangeSaysNothingAboutGuests() async {
        let event = Self.review(attendees: Self.threeGuests, recurring: false)
        let server = server([event])
        let editor = await form(await calendarStore(server), .edit(event.id))
        editor.update { $0.title = "Design review, round three" }
        _ = await editor.save()
        let outcome = await editor.answer(mail: false, wholeSeries: false)
        let request = await server.updates.first?.1
        XCTAssertEqual(request?.notify, false)
        XCTAssertNil(request?.scope)
        guard case .saved(_, let message) = outcome else { return XCTFail("not saved") }
        XCTAssertEqual(message, "Saved")
    }

    func testDeleteAlwaysAsksAndSendsTheScopeAndTheMailAsChosen() async {
        let event = Self.review(attendees: Self.threeGuests, recurring: true)
        let server = server([event])
        let store = await calendarStore(server)
        let page = MVEventPageStore(key: event.id, calendarStore: store, backend: server, now: { CalendarFixture.now })

        let question = page.deleteQuestion
        XCTAssertEqual(question?.kind, .delete)
        XCTAssertEqual(question?.mail?.detail, "A cancellation to Mira Klein, Ben Fischer, Ada Lovelace")
        XCTAssertEqual(question?.confirmTitle(mail: true, wholeSeries: false), "Delete and mail 3 guests")
        XCTAssertTrue(question?.isDestructive == true)

        let result = await page.delete(mail: false, wholeSeries: false)
        XCTAssertEqual(result, .deleted("Event deleted"))
        let request = await server.deletes.first?.1 ?? nil
        XCTAssertEqual(request?.scope, .this)
        XCTAssertEqual(request?.recurrenceId, "20261221T100000Z")
        XCTAssertEqual(request?.notify, false)
        XCTAssertNil(store.event(event.id), "it leaves the List at once")
    }

    func testDeleteAsksOnlyWhereItHasSomethingToAsk() async {
        let series = Self.review(attendees: [], recurring: true)
        let invited = Self.review(attendees: Self.threeGuests, recurring: false)
        let single = Self.review(attendees: [], recurring: false)
        for (event, asks) in [(series, true), (invited, true), (single, false)] {
            let store = await calendarStore(server([event]))
            let page = MVEventPageStore(
                key: event.id, calendarStore: store, backend: server(), now: { CalendarFixture.now })
            XCTAssertEqual(page.deletesWithUndo, !asks, event.summary + (event.isRecurring ? " series" : ""))
        }
    }

    /// A single event without guests leaves every view at once; the delete goes to the server only
    /// once Undo's time is over, and Undo before that sends nothing and draws it again.
    func testADeleteWithUndoIsSentOnlyAfterItsTimeAndUndoSendsNothing() async {
        let event = Self.review(attendees: [], recurring: false)
        let server = server([event])
        let store = await calendarStore(server)
        let page = MVEventPageStore(key: event.id, calendarStore: store, backend: server, now: { CalendarFixture.now })
        let day = MVWallClock(event.dtstart, in: store.clock.timeZone).day
        func drawn() -> Bool { store.days[day]?.contains { $0.occurrence.key == event.id } == true }
        XCTAssertTrue(drawn())

        let undone = page.deleteWithUndo(after: .seconds(30)) { _ in XCTFail("nothing was refused") }
        XCTAssertFalse(drawn(), "it leaves the views at once")
        undone?.undo()
        XCTAssertTrue(drawn(), "Undo draws it again")
        let afterUndo = await server.deletes
        XCTAssertTrue(afterUndo.isEmpty, "Undo sends nothing")

        let kept = page.deleteWithUndo(after: .milliseconds(20)) { _ in XCTFail("nothing was refused") }
        await kept?.sent?.value
        let sent = await server.deletes
        XCTAssertEqual(sent.count, 1)
        XCTAssertEqual(sent.first?.1?.notify, false)
        XCTAssertNil(store.event(event.id))
        XCTAssertFalse(drawn())
        XCTAssertTrue(store.heldDeletes.isEmpty)
    }

    /// A delete the server refuses after its Undo's time brings the event back and says why.
    func testARefusedDeleteWithUndoBringsTheEventBack() async {
        let event = Self.review(attendees: [], recurring: false)
        let server = server([event])
        let store = await calendarStore(server)
        let page = MVEventPageStore(key: event.id, calendarStore: store, backend: server, now: { CalendarFixture.now })
        await server.setDown(true)
        var said: String?
        let held = page.deleteWithUndo(after: .milliseconds(10)) { said = $0 }
        await held?.sent?.value
        XCTAssertNotNil(store.event(event.id))
        XCTAssertTrue(store.heldDeletes.isEmpty)
        XCTAssertEqual(said?.hasPrefix("Not deleted: \(event.summary)."), true, said ?? "nothing said")
    }

    /// Leaving the screen ends Undo: the held delete is sent at once, and an Undo after that
    /// changes nothing.
    func testAHeldDeleteIsSentWhenTheAppLeavesTheScreen() async {
        let event = Self.review(attendees: [], recurring: false)
        let server = server([event])
        let store = await calendarStore(server)
        let page = MVEventPageStore(key: event.id, calendarStore: store, backend: server, now: { CalendarFixture.now })
        var undoEnded = false
        let held = page.deleteWithUndo(after: .seconds(600), failed: { _ in XCTFail("nothing was refused") }) {
            undoEnded = true
        }

        let failures = await store.sendHeldDeletes()
        XCTAssertEqual(failures, [])
        let sent = await server.deletes
        XCTAssertEqual(sent.count, 1, "sent without waiting for Undo's time")
        XCTAssertTrue(undoEnded, "the Undo on screen is taken away")
        held?.undo()
        XCTAssertNil(store.event(event.id), "an Undo after the send brings nothing back")
        XCTAssertTrue(store.heldDeletes.isEmpty)
    }

    /// The app ended inside Undo's time (closed from the app switcher, or by the system): the next
    /// start never draws the event and sends its delete.
    func testAHeldDeleteSurvivesTheAppEndingAndIsSentOnTheNextStart() async throws {
        let event = Self.review(attendees: [], recurring: false)
        let server = server([event])
        let storage = MVMemoryCalendarStorage()
        let first = await calendarStore(server, storage: storage)
        let page = MVEventPageStore(key: event.id, calendarStore: first, backend: server, now: { CalendarFixture.now })
        _ = page.deleteWithUndo(after: .seconds(600)) { _ in XCTFail("nothing was refused") }
        var written: [MVHeldDelete] = []
        for _ in 0..<200 {
            written = await storage.loadHeldDeletes()
            if !written.isEmpty { break }
            try await Task.sleep(for: .milliseconds(5))
        }
        XCTAssertEqual(written.map(\.key), [event.id], "kept on the phone before its time is over")

        // The next start: a new store over what the phone kept.
        let next = MVCalendarStore(
            backend: server, storage: storage, clock: CalendarFixture.clock, now: { CalendarFixture.now },
            saveDelay: .milliseconds(1))
        await next.load()
        let day = MVWallClock(event.dtstart, in: next.clock.timeZone).day
        XCTAssertFalse(next.days[day]?.contains { $0.occurrence.key == event.id } == true, "never drawn again")
        let beforeSend = await server.deletes
        XCTAssertTrue(beforeSend.isEmpty)

        let failures = await next.sendLeftoverDeletes()
        XCTAssertEqual(failures, [])
        let sent = await server.deletes
        XCTAssertEqual(sent.count, 1)
        XCTAssertEqual(sent.first?.1?.notify, false, "a delete with Undo mails nobody")
        let left = await storage.loadHeldDeletes()
        XCTAssertTrue(left.isEmpty, "sent once, never again")
    }

    /// Coming back to the screen sends only what an earlier run left: a delete whose Undo still
    /// stands keeps it.
    func testComingBackLeavesAStandingUndoAlone() async {
        let event = Self.review(attendees: [], recurring: false)
        let server = server([event])
        let store = await calendarStore(server)
        let page = MVEventPageStore(key: event.id, calendarStore: store, backend: server, now: { CalendarFixture.now })
        let held = page.deleteWithUndo(after: .seconds(600)) { _ in XCTFail("nothing was refused") }
        _ = await store.sendLeftoverDeletes()
        let sent = await server.deletes
        XCTAssertTrue(sent.isEmpty)
        held?.undo()
        XCTAssertNotNil(store.event(event.id))
        XCTAssertTrue(store.heldDeletes.isEmpty)
    }

    // MARK: - Nobody else's calendar or inbox is touched unasked

    func testAChangeFromOneOccurrenceThatReachesTheWholeSeriesAlwaysAsksAndSaysSo() async {
        let series = Self.review(attendees: [], recurring: true)
        let server = server([series])
        let editor = await form(await calendarStore(server), .edit(series.id))
        editor.update { $0.rrule = nil }
        _ = await editor.save()

        let updatesBefore = await server.updates
        XCTAssertTrue(updatesBefore.isEmpty, "Repeat: Never on one occurrence is not saved without asking")
        let asked = editor.question
        XCTAssertNotNil(asked)
        XCTAssertNil(asked?.scope, "there is nothing to choose: the rule belongs to every event")
        XCTAssertTrue(asked?.seriesNote?.contains("only the first event of the series stays") == true)
        XCTAssertEqual(asked?.confirmTitle(mail: true, wholeSeries: false), "Save for all events")

        _ = await editor.answer(mail: true, wholeSeries: false)
        let request = await server.updates.first?.1
        XCTAssertEqual(request?.scope, .all)
        XCTAssertEqual(request?.rrule, "")
        XCTAssertEqual(request?.notify, false, "no mail switch was shown, so nobody is mailed")

        let moved = await question(for: series) { $0.calendarId = CalendarFixture.personal }
        XCTAssertNotNil(moved?.seriesNote, "moving one occurrence's calendar moves the series, so it asks")
        XCTAssertNil(moved?.mail, "and mails nobody: the calendar is the person's own side")
    }

    func testANewTimeTogetherWithASeriesWideChangeSaysItReachesEveryEvent() async {
        let asked = await question(for: Self.review(attendees: Self.threeGuests, recurring: true)) {
            $0.setStart(day: $0.startDay, minute: 12 * 60)
            $0.guests.append(MVEventForm.Guest(email: "lena@example.com", name: "Lena Hofmann"))
        }
        XCTAssertTrue(asked?.seriesNote?.contains("the new time applies to every event too") == true)
        XCTAssertEqual(asked?.change, "Moves to Mon 21 Dec, 12:00 – 13:30")
        XCTAssertNotNil(asked?.mail)
    }

    func testASaveThatAskedNothingTellsTheServerToMailNobody() async {
        // The phone's copy has no guests; the server's may have, from another device.
        let single = Self.review(attendees: [], recurring: false)
        let server = server([single])
        let editor = await form(await calendarStore(server), .edit(single.id))
        editor.update { $0.title = "Design review, moved online" }
        _ = await editor.save()
        XCTAssertNil(editor.question)
        let request = await server.updates.first?.1
        XCTAssertEqual(request?.notify, false, "never left to the server's default, which mails")

        let creator = await form(
            await calendarStore(server),
            .new(prefill: MVEventForm(title: "Gym", startDay: CalendarFixture.day("2026-12-21"))))
        _ = await creator.save()
        let create = await server.creates.first
        XCTAssertEqual(create?.notify, false)

        let scopeOnly = Self.review(attendees: [], recurring: true)
        let seriesServer = self.server([scopeOnly])
        let seriesEditor = await form(await calendarStore(seriesServer), .edit(scopeOnly.id))
        seriesEditor.update { $0.title = "Design review 2" }
        _ = await seriesEditor.save()
        XCTAssertNil(seriesEditor.question?.mail)
        _ = await seriesEditor.answer(mail: true, wholeSeries: false)
        let scoped = await seriesServer.updates.first?.1
        XCTAssertEqual(scoped?.notify, false, "a question without a mail switch mails nobody")
    }

    /// A sheet opened from a mail and carried on into the full form by More still links the event
    /// to that mail.
    func testMoreKeepsTheMailTheSheetCameFrom() async {
        let server = server()
        let store = await calendarStore(server)
        let mail = CalendarFixture.id(90)
        let sheet = await quick(store, context: .init(title: "Dentist", sourceMessageId: mail))
        sheet.setLine("Dentist tomorrow 15:00")
        let editor = await form(store, .new(prefill: sheet.prefill))
        _ = await editor.save()
        let create = await server.creates.first
        XCTAssertEqual(create?.sourceMessageId, mail)
    }

    func testMailChosenAndNobodyMailedIsSaidSo() async {
        let event = Self.review(attendees: Self.threeGuests, recurring: false)
        let server = server([event])
        await server.setMailed(EventMailOut())
        let editor = await form(await calendarStore(server), .edit(event.id))
        editor.update { $0.title = "Design review, round three" }
        _ = await editor.save()
        let outcome = await editor.answer(mail: true, wholeSeries: false)
        guard case .saved(_, let message) = outcome else { return XCTFail("not saved") }
        XCTAssertEqual(message, "Saved. The guests were not mailed.")
    }

    func testACalendarWithoutASendingAddressOffersNoMailSwitch() async {
        var event = Self.review(attendees: Self.threeGuests, recurring: false)
        event = EventInstance(
            objectId: event.objectId, recurrenceId: nil, calendarId: CalendarFixture.personal, uid: event.uid,
            summary: event.summary, dtstart: event.dtstart, dtend: event.dtend, tz: event.tz, allDay: false,
            location: nil, description: nil, status: .confirmed, sequence: 0, rrule: nil, organizer: nil,
            attendees: Self.threeGuests, partstat: nil, isRecurring: false, isException: false, pending: false,
            syncError: nil, ownReply: nil, sourceMessageId: nil, readOnly: false, transparency: .opaque)
        let server = server([event])
        let editor = await form(await calendarStore(server), .edit(event.id))
        editor.update { $0.title = "Design review, round three" }
        _ = await editor.save()
        XCTAssertNil(editor.question?.mail, "a switch would promise mail that cannot go")
        XCTAssertNotNil(editor.question?.mailNote)
        _ = await editor.answer(mail: true, wholeSeries: false)
        let request = await server.updates.first?.1
        XCTAssertEqual(request?.notify, false)
    }

    func testTheDeleteMessageSaysWhoTheServerSentACancellationTo() async {
        let event = Self.review(attendees: Self.threeGuests, recurring: false)
        let server = server([event])
        let store = await calendarStore(server)
        await server.setMailed(EventMailOut(cancelled: ["mira.klein@example.com", "ben@example.com"]))
        let page = MVEventPageStore(key: event.id, calendarStore: store, backend: server, now: { CalendarFixture.now })
        let told = await page.delete(mail: true, wholeSeries: false)
        XCTAssertEqual(told, .deleted("Event deleted, 2 guests told"), "the server's count, not the three asked")

        let second = Self.review(attendees: Self.threeGuests, recurring: true)
        let silentServer = self.server([second])
        await silentServer.setMailed(EventMailOut())
        let silentPage = MVEventPageStore(
            key: second.id, calendarStore: await calendarStore(silentServer), backend: silentServer,
            now: { CalendarFixture.now })
        let none = await silentPage.delete(mail: true, wholeSeries: true)
        XCTAssertEqual(none, .deleted("Event deleted. The guests were not mailed."))
    }

    // MARK: - Nothing typed is lost

    func testTypingDuringASlowAddStaysInTheLine() async {
        let server = server()
        await server.setCreateDelay(.milliseconds(200))
        let sheet = await quick(await calendarStore(server))
        sheet.setLine("Dentist wed 15:00")
        let adding = Task { await sheet.add() }
        try? await Task.sleep(for: .milliseconds(50))
        sheet.setLine("Dentist wed 15:00 Lunch fri")
        await adding.value
        let creates = await server.creates
        XCTAssertEqual(creates.map(\.summary), ["Dentist"])
        XCTAssertEqual(sheet.line, "Lunch fri", "the next line, typed while the first was on its way")

        sheet.setLine("Call Ben")
        let second = Task { await sheet.add() }
        try? await Task.sleep(for: .milliseconds(50))
        sheet.setLine("Something else entirely")
        await second.value
        XCTAssertEqual(sheet.line, "Something else entirely")
    }

    func testGuestsPickedReachTheEventAtOnceAndDoneKeepsATypedAddress() async {
        var seen: [[MVEventForm.Guest]] = []
        let picker = MVGuestPicker(guests: []) { seen.append($0) }
        picker.add(MVEventForm.Guest(email: "lena@example.com", name: "Lena Hofmann"))
        XCTAssertEqual(seen.last?.map(\.email), ["lena@example.com"], "Back after this keeps Lena")

        picker.remove(MVEventForm.Guest(email: "lena@example.com"))
        XCTAssertEqual(seen.last, [])
        picker.undoRemoval()
        XCTAssertEqual(seen.last?.map(\.email), ["lena@example.com"])

        XCTAssertTrue(picker.finish(query: " ben@example.com ", known: []))
        XCTAssertEqual(seen.last?.map(\.email), ["lena@example.com", "ben@example.com"])
        XCTAssertFalse(picker.finish(query: "Ben Fisch", known: []), "a name is no address")
    }

    func testDiscardingTheRestoredDraftCanBeUndoneAndKeepsItUntilTheFormCloses() async {
        let server = server([Self.dentist()])
        let store = await calendarStore(server)
        let drafts = MVMemoryEventDrafts()
        let first = await form(store, .edit(Self.dentist().id), drafts: drafts)
        first.update { $0.notes = "Ask about the crown" }
        await first.flushDraft()

        let reopened = await form(store, .edit(Self.dentist().id), drafts: drafts)
        reopened.discardRestored()
        XCTAssertEqual(reopened.form.notes, "Bring the card")
        await reopened.flushDraft()
        let kept = await drafts.load(.edit(Self.dentist().id))
        XCTAssertNotNil(kept, "a slip costs nothing, even if the app leaves now")

        reopened.undoRemoval()
        XCTAssertEqual(reopened.form.notes, "Ask about the crown")
        XCTAssertNotNil(reopened.restoredLine)
    }

    func testMoreWithTheSameLineAfterTheAppWasEndedBringsBackEverythingTyped() async {
        let store = await calendarStore(server())
        let drafts = MVMemoryEventDrafts()
        let prefill = MVEventForm(title: "Pottery class", startDay: CalendarFixture.day("2026-12-22"))
        let first = await form(store, .new(prefill: prefill), drafts: drafts)
        first.update {
            $0.place = "Old mill"
            $0.allDay = false
            $0.startMinute = 18 * 60
        }
        await first.flushDraft()

        // The app ends; the quick sheet's line opens More again.
        let again = await form(store, .new(prefill: prefill), drafts: drafts)
        XCTAssertEqual(again.form.place, "Old mill")
        XCTAssertFalse(again.form.allDay)
        XCTAssertEqual(again.form.startMinute, 18 * 60)
        XCTAssertTrue(again.restoredLine?.hasPrefix("Restored what you had typed") == true, again.restoredLine ?? "")
        XCTAssertNil(again.earlierDraftTitle, "no earlier draft offered for what is already in the form")
    }

    func testMoreShowsTheLineJustTypedAndOffersTheOlderDraft() async {
        let store = await calendarStore(server())
        let drafts = MVMemoryEventDrafts()
        let older = await form(
            store, .new(prefill: MVEventForm(startDay: CalendarFixture.day("2026-12-21"))), drafts: drafts)
        older.update { $0.title = "Book club" }
        await older.flushDraft()

        let prefill = MVEventForm(title: "Lunch with Lena", startDay: CalendarFixture.day("2026-12-22"))
        let more = await form(store, .new(prefill: prefill), drafts: drafts)
        XCTAssertEqual(more.form.title, "Lunch with Lena")
        XCTAssertEqual(more.earlierDraftTitle, "Book club")
        await more.flushDraft()
        let aside = await drafts.loadSetAside()
        XCTAssertEqual(aside.count, 1, "the older draft is not overwritten by the new form's")

        // Its x puts the earlier draft away, and Undo brings it back.
        await more.dismissEarlierDraft()
        XCTAssertNil(more.earlierDraftTitle)
        let afterDismiss = await drafts.loadSetAside()
        XCTAssertTrue(afterDismiss.isEmpty)
        await more.undoDismissEarlier()
        XCTAssertEqual(more.earlierDraftTitle, "Book club")
        XCTAssertNil(more.dismissedEarlier)

        // Used, it is not offered again: the line the form was opened with is still where it came
        // from, so it is no draft of its own.
        await more.useEarlierDraft()
        XCTAssertEqual(more.form.title, "Book club")
        XCTAssertNil(more.earlierDraftTitle)

        // What the person typed in this form is kept in turn, never dropped.
        let typed = await form(store, .new(prefill: prefill), drafts: drafts)
        await typed.flushDraft()
        typed.update { $0.place = "Pizzeria Roma" }
        await typed.useEarlierDraft()
        XCTAssertEqual(typed.earlierDraftTitle, "Lunch with Lena")
    }

    func testUndoAfterAnAddBringsBackTheChoicesAndNeverOverwritesANewLine() async {
        let server = server()
        let sheet = await quick(await calendarStore(server))
        sheet.setLine("Lunch")
        sheet.pickTime(minute: 13 * 60)
        await sheet.add()
        await sheet.undo()
        XCTAssertEqual(sheet.line, "Lunch")
        XCTAssertEqual(sheet.form.startMinute, 13 * 60, "the time picked on the wheel comes back too")

        await sheet.add()
        sheet.setLine("Dinner")
        await sheet.undo()
        XCTAssertEqual(sheet.line, "Dinner", "the line being typed stays")
        XCTAssertEqual(sheet.earlierDraft?.line, "Lunch", "the undone event is offered, not lost")
    }

    func testOpeningTheTimeWheelOnAnAllDayEventMakesWhatItShowsTheTime() async {
        let sheet = await quick(await calendarStore(server()))
        sheet.setLine("Dentist wed")
        XCTAssertTrue(sheet.form.allDay)
        sheet.toggleChip(.time)
        XCTAssertFalse(sheet.form.allDay)
        XCTAssertEqual(sheet.form.startMinute, sheet.timeWheelMinute)
    }

    func testReturnInTheTitleConfirmsIt() async {
        let editor = await form(await calendarStore(server([Self.dentist()])), .edit(Self.dentist().id))
        XCTAssertTrue(editor.setTitle("Dentist\n"))
        XCTAssertEqual(editor.form.title, "Dentist")
    }

    func testSwitchingAnEditToAllDayFitsATimedReminderAndOffersUndo() async {
        let editor = await form(await calendarStore(server([Self.dentist()])), .edit(Self.dentist().id))
        editor.setAllDay(true)
        XCTAssertEqual(editor.form.reminders, [MVEventForm.Reminder(offsetMinutes: 9 * 60)])
        XCTAssertNotNil(editor.removal)
        editor.undoRemoval()
        XCTAssertEqual(editor.form.reminders, [MVEventForm.Reminder(offsetMinutes: -30)])
        XCTAssertTrue(editor.form.allDay)
    }
}
