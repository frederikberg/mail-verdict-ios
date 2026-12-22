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
    private static func calendars() -> [MVCalendar] {
        func calendar(_ id: UUID, _ name: String, identity: UUID?, reminder: Int?) -> MVCalendar {
            MVCalendar(
                id: id, davAccountId: id, davAccountName: "Home", displayName: name, color: "#2563eb",
                colorOverride: nil, isVisible: true, isEnabled: true, readOnly: false, identityId: identity,
                intake: .none, holdsEvents: true, syncError: nil, initialSyncDone: true, totalCount: 0,
                defaultReminderMinutes: reminder, remindersEnabled: true, resolvedDefaultReminderMinutes: reminder)
        }
        return [
            calendar(CalendarFixture.personal, "Personal", identity: nil, reminder: 30),
            calendar(CalendarFixture.work, "Work", identity: CalendarFixture.identity, reminder: 15),
        ]
    }

    private func server(_ events: [EventInstance] = []) -> FakeCalendarServer {
        FakeCalendarServer(events: events, calendars: Self.calendars(), timeZone: CalendarFixture.berlin)
    }

    private func calendarStore(_ server: FakeCalendarServer) async -> MVCalendarStore {
        let store = MVCalendarStore(
            backend: server, storage: MVMemoryCalendarStorage(), clock: CalendarFixture.clock,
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

    // MARK: - The quick sheet

    func testDefaultsAreTheSelectedDayAllDayTheLastCalendarAndNoReminderWithoutATime() async {
        let store = await calendarStore(server())
        let drafts = MVMemoryEventDrafts(lastCalendarId: CalendarFixture.personal)
        let sheet = await quick(store, drafts: drafts, context: .init(day: CalendarFixture.day("2026-12-22")))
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
        XCTAssertEqual(withLena.preview?.uninvited, "Lena Hofmann gets no invitation", "her name invites nobody")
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
        XCTAssertEqual(sheet.added?.message, "Saved on this phone, waiting for a connection")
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
        XCTAssertTrue(sheet.canUndo(at: CalendarFixture.now))
        XCTAssertFalse(sheet.canUndo(at: CalendarFixture.now.addingTimeInterval(7)))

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
        await sheet.undo()
        let deletes = await server.deletes
        XCTAssertTrue(deletes.isEmpty)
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
        XCTAssertEqual(editor.saveFailure, "Not saved: This calendar is read-only")
        XCTAssertEqual(editor.form.title, "Dentist!")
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
            "Restored what you had typed on Mon 21 Dec, 14:02. The event changed since; your changes are laid over it.")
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
        XCTAssertEqual(
            listChanged?.mail?.lines,
            ["Lena Hofmann gets an invitation", "Ben Fischer gets a cancellation", "2 guests get an update"])
        XCTAssertEqual(listChanged?.confirmTitle(mail: true, wholeSeries: true), "Save and mail 4 guests")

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

    func testASingleEventWithoutGuestsStillAsksBeforeDeleting() async {
        let event = Self.review(attendees: [], recurring: false)
        let store = await calendarStore(server([event]))
        let page = MVEventPageStore(
            key: event.id, calendarStore: store, backend: server(), now: { CalendarFixture.now })
        XCTAssertEqual(page.deleteQuestion?.title, "Delete this event?")
        XCTAssertEqual(page.deleteQuestion?.confirmTitle(mail: false, wholeSeries: false), "Delete event")
    }
}
