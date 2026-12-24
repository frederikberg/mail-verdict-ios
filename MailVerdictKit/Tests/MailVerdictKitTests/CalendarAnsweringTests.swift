import XCTest

@testable import MailVerdictKit

/// The writes of the person's own side, recorded, answered the way the server answers them: an
/// answer sets the person's answer on the server's copy, a change of reminders, Busy or Free or the
/// calendar sets that field.
actor FakeCalendarWrites: MVCalendarWriteBackend {
    let server: FakeCalendarServer
    private(set) var responds: [(UUID, RespondRequest)] = []
    private(set) var updates: [(UUID, EventUpdateRequest)] = []
    private(set) var calendarUpdates: [(UUID, CalendarUpdateRequest)] = []
    var failure: Error?
    /// How long a calendar's change takes to be answered.
    var calendarDelay: Duration?

    init(server: FakeCalendarServer) { self.server = server }

    func setFailure(_ error: Error?) { failure = error }
    func setCalendarDelay(_ delay: Duration?) { calendarDelay = delay }

    func respondToEvent(objectId: UUID, _ request: RespondRequest) async throws -> EventInstance {
        responds.append((objectId, request))
        if let failure { throw failure }
        let partstat = MVPartstat(rawValue: request.partstat.rawValue)!
        return try await rewrite(objectId) { event in
            copy(
                event, partstat: partstat,
                ownReply: request.sendReply
                    ? OwnReply(
                        partstat: partstat, outboxId: CalendarFixture.id(77), outboxStatus: "pending", error: nil,
                        updatedAt: CalendarFixture.now) : event.ownReply,
                reminders: request.reminders ?? event.reminders)
        }
    }

    func updateEvent(objectId: UUID, _ request: EventUpdateRequest) async throws -> EventInstance {
        updates.append((objectId, request))
        if let failure { throw failure }
        return try await rewrite(objectId) { event in
            copy(
                event, reminders: request.reminders ?? event.reminders,
                transparency: request.transparency ?? event.transparency,
                calendarId: request.calendarId ?? event.calendarId)
        }
    }

    func updateCalendar(id: UUID, _ request: CalendarUpdateRequest) async throws -> MVCalendar {
        calendarUpdates.append((id, request))
        if let calendarDelay { try? await Task.sleep(for: calendarDelay) }
        if let failure { throw failure }
        let current = try await server.calendars().first { $0.id == id }!
        return MVCalendar(
            id: id, davAccountId: current.davAccountId, davAccountName: current.davAccountName,
            displayName: request.displayName ?? current.displayName, color: current.color,
            colorOverride: request.colorOverride ?? current.colorOverride,
            isVisible: request.isVisible ?? current.isVisible, isEnabled: request.isEnabled ?? current.isEnabled,
            readOnly: current.readOnly, identityId: current.identityId, intake: current.intake,
            holdsEvents: current.holdsEvents, syncError: nil, initialSyncDone: true, totalCount: 0,
            defaultReminderMinutes: current.defaultReminderMinutes, remindersEnabled: current.remindersEnabled,
            resolvedDefaultReminderMinutes: current.resolvedDefaultReminderMinutes,
            notifyReminders: request.notifyReminders.map { $0 ?? true } ?? current.notifyReminders)
    }

    func createCalendar(_ request: CalendarCreateRequest) async throws -> MVCalendar {
        throw URLError(.notConnectedToInternet)
    }

    func getCalendarSettings() async throws -> MVCalendarSettings {
        MVCalendarSettings(
            defaultEventDurationMinutes: 30, defaultCalendarId: CalendarFixture.personal, defaultReminderMinutes: 15)
    }

    func listDavAccounts() async throws -> [DavAccountResponse] { [] }

    /// Every stored instance of the object changed; the answer is the first, as a write of a
    /// series answers with the series.
    private func rewrite(_ objectId: UUID, _ change: (EventInstance) -> EventInstance) async throws -> EventInstance {
        let all = await server.events
        let changed = all.map { $0.objectId == objectId ? change($0) : $0 }
        await server.setEvents(changed)
        guard let first = changed.first(where: { $0.objectId == objectId }) else {
            throw MVError.detail("Event not found", statusCode: 404)
        }
        return first
    }
}

/// A copy of an event with the person's side changed.
func copy(
    _ event: EventInstance, partstat: MVPartstat? = nil, ownReply: OwnReply? = nil, reminders: [EventReminder]? = nil,
    transparency: MVEventTransparency? = nil, calendarId: UUID? = nil, overlaps: [EventOverlap]? = nil,
    sourceMessageId: UUID? = nil
) -> EventInstance {
    EventInstance(
        objectId: event.objectId, recurrenceId: event.recurrenceId, calendarId: calendarId ?? event.calendarId,
        uid: event.uid, summary: event.summary, dtstart: event.dtstart, dtend: event.dtend, tz: event.tz,
        allDay: event.allDay, location: event.location, description: event.description, status: event.status,
        sequence: event.sequence, rrule: event.rrule, organizer: event.organizer, attendees: event.attendees,
        partstat: partstat ?? event.partstat, isRecurring: event.isRecurring, isException: event.isException,
        pending: event.pending, syncError: event.syncError, ownReply: ownReply ?? event.ownReply,
        sourceMessageId: sourceMessageId ?? event.sourceMessageId, readOnly: event.readOnly,
        reminders: reminders ?? event.reminders, transparency: transparency ?? event.transparency, url: event.url,
        reminds: event.reminds, overlaps: overlaps ?? event.overlaps)
}

@MainActor
final class CalendarAnsweringTests: XCTestCase {
    private let mira = EventOrganizer(email: "mira.klein@example.com", cn: "Mira Klein")

    /// Tomorrow 15:30, from Mira, in Work (which answers as sam@example.com), not answered.
    private func invitation(
        allDay: Bool = false, rrule: String? = nil, reminders: [EventReminder] = []
    ) -> EventInstance {
        let start = allDay ? CalendarFixture.instant("2026-12-28T00:00:00Z") : CalendarFixture.local("2026-12-22T15:30")
        let end = allDay ? CalendarFixture.instant("2026-12-29T00:00:00Z") : CalendarFixture.local("2026-12-22T16:30")
        let base = CalendarFixture.event(
            40, "Quarterly planning", start: start, end: end, calendar: CalendarFixture.work, allDay: allDay,
            recurrence: rrule == nil ? nil : "20261222T143000Z", rrule: rrule, organizer: mira,
            partstat: .needsAction)
        return copy(base, reminders: reminders, sourceMessageId: CalendarFixture.id(41))
    }

    private func workCalendar(defaultMinutes: Int?) -> MVCalendar {
        MVCalendar(
            id: CalendarFixture.work, davAccountId: CalendarFixture.work, davAccountName: "Home", displayName: "Work",
            color: "#2563eb", colorOverride: nil, isVisible: true, isEnabled: true, readOnly: false,
            identityId: CalendarFixture.identity, intake: .none, holdsEvents: true, syncError: nil,
            initialSyncDone: true, totalCount: 0, defaultReminderMinutes: defaultMinutes, remindersEnabled: nil,
            resolvedDefaultReminderMinutes: defaultMinutes)
    }

    private func model(
        _ event: EventInstance, reply: RespondRequest.Reply = .accepted, defaultMinutes: Int? = 15
    ) -> MVReplyConfirmationModel {
        MVReplyConfirmationModel(
            event: event, calendar: workCalendar(defaultMinutes: defaultMinutes),
            calendars: CalendarFixture.calendars(),
            fromAddress: "sam@example.com", reply: reply,
            mail: MVInvitationMail.MailState(
                messageId: CalendarFixture.id(41), accountId: CalendarFixture.id(9), isSeen: false),
            now: CalendarFixture.now, clock: CalendarFixture.clock)
    }

    // MARK: - The reminder an answer carries

    func testAnAcceptedMeetingRemindsByTheEventsOwnElseTheCalendarsUsualElseNone() async {
        let calendar = workCalendar(defaultMinutes: 15)
        let own = [EventReminder(offsetMinutes: -60)]
        XCTAssertEqual(
            MVReplyConfirmationModel.initialReminder(
                event: invitation(reminders: own), calendar: calendar, reply: .accepted),
            .asInvitation(own))
        XCTAssertEqual(
            MVReplyConfirmationModel.initialReminder(event: invitation(), calendar: calendar, reply: .tentative),
            .offset(-15))
        // The usual reminder counts minutes before the start: for an all-day event the evening before.
        XCTAssertEqual(
            MVReplyConfirmationModel.initialReminder(
                event: invitation(allDay: true), calendar: calendar, reply: .accepted),
            MVReplyConfirmationModel.ReminderChoice.none)
        XCTAssertEqual(
            MVReplyConfirmationModel.initialReminder(
                event: invitation(), calendar: workCalendar(defaultMinutes: nil), reply: .accepted),
            MVReplyConfirmationModel.ReminderChoice.none)
        XCTAssertNil(
            MVReplyConfirmationModel.initialReminder(event: invitation(), calendar: calendar, reply: .declined))
    }

    func testAnAllDayInvitationIsOfferedOnlyTheAllDayPresets() async {
        let titles = model(invitation(allDay: true)).reminderOptions.map(\.title)
        XCTAssertEqual(
            titles,
            [
                "On the day at 09:00", "The day before at 18:00", "2 days before at 09:00", "1 week before at 09:00",
                "None",
            ])
    }

    // MARK: - The request

    func testTheAnswerGoesToTheSeriesOrTheOccurrenceWithTheChosenReminderAndNote() async {
        let series = invitation(rrule: "FREQ=MONTHLY;INTERVAL=3")
        let whole = model(series).request(
            identityId: CalendarFixture.identity, note: "  See you there \n", reminder: .offset(-15), sendReply: true,
            wholeSeries: true)
        XCTAssertNil(whole.recurrenceId)
        XCTAssertEqual(whole.reminders, [EventReminder(offsetMinutes: -15)])
        XCTAssertEqual(whole.comment, "See you there")
        XCTAssertTrue(whole.sendReply)

        let one = model(series).request(
            identityId: CalendarFixture.identity, note: " ", reminder: .offset(-15), sendReply: false,
            wholeSeries: false)
        XCTAssertEqual(one.recurrenceId, "20261222T143000Z")
        XCTAssertNil(one.comment)
        XCTAssertFalse(one.sendReply)
    }

    /// An answer that tells nobody carries no note: it would reach nobody.
    func testANoteTravelsOnlyInAReplyThatIsMailed() async {
        let silent = model(invitation()).request(
            identityId: CalendarFixture.identity, note: "Running late", reminder: nil, sendReply: false,
            wholeSeries: true)
        XCTAssertNil(silent.comment)
        XCTAssertFalse(silent.sendReply)
    }

    /// The confirmation names the event it answers, and its reminder row says "Keep" once the
    /// person has answered: the reminders may then be their own.
    func testTheConfirmationNamesTheEventAndAnAnsweredOnesRemindersAreKept() async {
        let asked = model(invitation(rrule: "FREQ=MONTHLY;INTERVAL=3", reminders: [EventReminder(offsetMinutes: -15)]))
        XCTAssertEqual(asked.eventTitle, "Quarterly planning")
        XCTAssertEqual(asked.eventWhen, "Tue 22 Dec · 15:30 – 16:30")
        XCTAssertTrue(asked.offersSeriesChoice)
        XCTAssertNil(asked.scopeLine)
        XCTAssertEqual(asked.reminderOptions.first?.title, "As in the invitation: 15 min before")

        let changing = MVReplyConfirmationModel(
            event: copy(invitation(reminders: [EventReminder(offsetMinutes: -15)]), partstat: .accepted),
            calendar: workCalendar(defaultMinutes: 15), calendars: CalendarFixture.calendars(),
            fromAddress: "sam@example.com", reply: .tentative, mail: nil, now: CalendarFixture.now,
            clock: CalendarFixture.clock)
        XCTAssertEqual(changing.reminderOptions.first?.title, "Keep: 15 min before")
    }

    /// Mailing the answer on record says which answer goes out and asks nothing the answer
    /// already settled: no scope switch (a line says which events it is for), no reminder, no
    /// mail to mark read, one button.
    func testMailingTheAnswerOnRecordNamesItAndAsksNothingAgain() async {
        let answered = copy(
            invitation(rrule: "FREQ=MONTHLY;INTERVAL=3", reminders: [EventReminder(offsetMinutes: -15)]),
            partstat: .accepted)
        func record(_ purpose: MVReplyConfirmationModel.Purpose, wholeSeries: Bool) -> MVReplyConfirmationModel {
            MVReplyConfirmationModel(
                event: answered, calendar: workCalendar(defaultMinutes: 15), calendars: CalendarFixture.calendars(),
                fromAddress: "sam@example.com", reply: .accepted,
                mail: MVInvitationMail.MailState(
                    messageId: CalendarFixture.id(41), accountId: CalendarFixture.id(9), isSeen: false),
                now: CalendarFixture.now, clock: CalendarFixture.clock, purpose: purpose, wholeSeries: wholeSeries)
        }
        let again = record(.sendAgain, wholeSeries: true)
        XCTAssertEqual(again.title, "Send again?")
        XCTAssertEqual(again.recordLine, "Accepted · to Mira Klein")
        XCTAssertEqual(again.scopeLine, "For the whole series")
        XCTAssertFalse(again.offersSeriesChoice)
        XCTAssertTrue(again.reminderOptions.isEmpty)
        XCTAssertNil(again.reminder)
        XCTAssertFalse(again.offersMarkRead)
        XCTAssertNil(again.silentTitle, "an answer mailed again has nobody to keep it from")
        XCTAssertEqual(again.recipient, "Mira Klein")
        let request = again.request(
            identityId: CalendarFixture.identity, note: "", reminder: again.reminder, sendReply: true,
            wholeSeries: true)
        XCTAssertNil(request.reminders, "the reminders stay as they are")
        XCTAssertNil(request.recurrenceId)

        let late = record(.sendLate, wholeSeries: false)
        XCTAssertEqual(late.title, "Send your answer?")
        XCTAssertEqual(late.recordLine, "Accepted · to Mira Klein")
        XCTAssertEqual(late.scopeLine, "For this event, Tue 22 Dec")
    }

    func testTheInvitationsOwnRemindersAreLeftAloneAndNoneClearsOnlyWhatIsThere() async {
        let own = invitation(reminders: [EventReminder(offsetMinutes: -60)])
        XCTAssertNil(
            model(own).request(
                identityId: CalendarFixture.identity, note: "", reminder: .asInvitation(own.reminders), sendReply: true,
                wholeSeries: true
            )
            .reminders)
        XCTAssertEqual(
            model(own).request(
                identityId: CalendarFixture.identity, note: "", reminder: MVReplyConfirmationModel.ReminderChoice.none,
                sendReply: true, wholeSeries: true
            )
            .reminders, [])
        XCTAssertNil(
            model(invitation()).request(
                identityId: CalendarFixture.identity, note: "", reminder: MVReplyConfirmationModel.ReminderChoice.none,
                sendReply: true, wholeSeries: true
            ).reminders)
    }

    func testTheRespondBodyCarriesTheRemindersOnlyWhenChosen() async throws {
        let body =
            try JSONSerialization.jsonObject(
                with: JSONEncoder.mvDefault.encode(
                    RespondRequest(identityId: CalendarFixture.identity, partstat: .declined, sendReply: false)))
            as? [String: Any]
        XCTAssertNil(body?["reminders"], "no reminders key: the server leaves the event's own")
        XCTAssertEqual(body?["send_reply"] as? Bool, false)
    }

    // MARK: - Answering from the page

    private func stores(_ events: [EventInstance], server given: FakeCalendarServer? = nil) async -> (
        MVEventOwnSideStore, FakeCalendarWrites, MVCalendarStore
    ) {
        let server =
            given
            ?? FakeCalendarServer(
                events: events, calendars: CalendarFixture.calendars(), timeZone: CalendarFixture.berlin)
        let store = MVCalendarStore(
            backend: server, storage: MVMemoryCalendarStorage(), clock: CalendarFixture.clock,
            now: { CalendarFixture.now }, saveDelay: .milliseconds(1))
        await store.load()
        await store.settle()
        let page = MVEventPageStore(
            key: MVEventKey(events[0]), calendarStore: store, backend: server, now: { CalendarFixture.now })
        let writes = FakeCalendarWrites(server: server)
        return (MVEventOwnSideStore(page: page, backend: writes, mail: nil), writes, store)
    }

    func testTheReplyConfirmationSaysWhenThePhoneWillNotShowTheChosenReminder() async {
        let (ownSide, _, _) = await stores([invitation()])
        XCTAssertEqual(
            ownSide.reminderLine(for: .offset(-15), obstacle: .notificationsOff)?.lead,
            "This phone will not show the reminder:")
        XCTAssertEqual(
            ownSide.reminderLine(
                for: .asInvitation([EventReminder(offsetMinutes: -15), EventReminder(offsetMinutes: -60)]),
                obstacle: .notificationsOff)?.lead,
            "This phone will not show these reminders:")
        XCTAssertNil(
            ownSide.reminderLine(for: MVReplyConfirmationModel.ReminderChoice.none, obstacle: .notificationsOff))
        XCTAssertNil(ownSide.reminderLine(for: .asInvitation([]), obstacle: .offOnThisPhone))
        XCTAssertNil(ownSide.reminderLine(for: .offset(-15), obstacle: nil))
    }

    func testAnInvitationAsksFirstAndSendsTheChosenAnswerToTheOrganizer() async throws {
        let (ownSide, writes, store) = await stores([invitation()])
        let opened = await ownSide.answer(.accepted, wholeSeries: false)
        XCTAssertNil(opened)
        let asking = try XCTUnwrap(ownSide.asking, "the confirmation opens before anything is sent")
        XCTAssertEqual(asking.model.recipient, "Mira Klein")
        let sentBefore = await writes.responds.count
        XCTAssertEqual(sentBefore, 0)

        let taken = await ownSide.confirm(reminder: .offset(-15), sendReply: true, markRead: false)
        XCTAssertTrue(taken)
        XCTAssertNil(ownSide.asking, "the confirmation closes once the server took the answer")
        let sent = await writes.responds
        XCTAssertEqual(sent.count, 1)
        XCTAssertEqual(sent.first?.1.identityId, CalendarFixture.identity)
        XCTAssertEqual(sent.first?.1.partstat, .accepted)
        XCTAssertTrue(sent.first?.1.sendReply ?? false)
        // The page and the List show the server's answer.
        XCTAssertEqual(store.event(MVEventKey(invitation()))?.partstat, .accepted)
        XCTAssertEqual(ownSide.status?.text, "Sending to Mira Klein…")
    }

    func testADeclinedEventStaysStruckThroughUntilThePersonLeavesTheCalendar() async {
        let event = invitation()
        let (ownSide, _, store) = await stores([event])
        _ = await ownSide.answer(.declined, wholeSeries: true)
        await ownSide.confirm(reminder: nil, sendReply: true, markRead: false)

        func row() -> MVCalendarEventRow? {
            store.rows.lazy.compactMap { row -> MVCalendarEventRow? in
                if case .event(let item) = row, item.key == MVEventKey(event) { return item }
                return nil
            }.first
        }
        XCTAssertEqual(row()?.isStruck, true, "declined here: still drawn, struck through")

        XCTAssertTrue(MVCalendarStore.staysInCalendar(top: .calendarEvent(MVEventKey(event))))
        XCTAssertFalse(MVCalendarStore.staysInCalendar(top: .settings))
        store.leftCalendar()
        XCTAssertNil(row(), "after leaving, hidden like every declined event")
    }

    /// A refusal is read in the confirmation, which stays open with the note as typed; Cancel
    /// keeps the note too, and the next confirmation for the event opens with it.
    func testTheNoteSurvivesARefusalAndCancelAndLeavesOnlyWithTheReplyThatCarriedIt() async throws {
        let (ownSide, writes, store) = await stores([invitation()])
        await writes.setFailure(MVError.detail("This calendar is read-only", statusCode: 400))
        _ = await ownSide.answer(.accepted, wholeSeries: true)
        ownSide.note = "Running ten minutes late"
        let refused = await ownSide.confirm(reminder: nil, sendReply: true, markRead: false)
        XCTAssertFalse(refused)
        XCTAssertNotNil(ownSide.asking, "the confirmation stays where the answer was given")
        XCTAssertEqual(
            ownSide.confirmationFailure,
            "Not sent. This calendar is read-only. No answer can go out from here; write to the organizer by mail instead. Your note is still here."
        )
        XCTAssertEqual(ownSide.note, "Running ten minutes late")
        XCTAssertEqual(store.event(MVEventKey(invitation()))?.partstat, .needsAction)
        XCTAssertTrue(store.keptDeclined.isEmpty)

        ownSide.cancelConfirmation()
        XCTAssertNil(ownSide.asking)
        _ = await ownSide.answer(.tentative, wholeSeries: true)
        XCTAssertEqual(ownSide.note, "Running ten minutes late", "Cancel kept what was typed")
        XCTAssertNil(ownSide.confirmationFailure, "a fresh confirmation starts without the old refusal")

        await writes.setFailure(nil)
        let taken = await ownSide.confirm(reminder: nil, sendReply: true, markRead: false)
        XCTAssertTrue(taken)
        let sent = await writes.responds
        XCTAssertEqual(sent.last?.1.comment, "Running ten minutes late")
        XCTAssertEqual(ownSide.note, "", "sent: the next answer starts empty")
    }

    /// Send again opens the confirmation once more, with the note the first reply carried, so the
    /// organizer gets what was written and the person sees it before it goes.
    func testSendAgainOffersTheAnswerOnRecordWithTheNoteItCarried() async throws {
        let (ownSide, writes, _) = await stores([invitation()])
        _ = await ownSide.answer(.declined, wholeSeries: true)
        ownSide.note = "Away that week"
        await ownSide.confirm(reminder: nil, sendReply: true, markRead: false)

        ownSide.sendAgain()
        let again = try XCTUnwrap(ownSide.asking)
        XCTAssertEqual(again.model.purpose, .sendAgain)
        XCTAssertEqual(again.model.reply, .declined)
        XCTAssertEqual(again.model.recordLine, "Declined · to Mira Klein")
        XCTAssertEqual(ownSide.note, "Away that week")
        await ownSide.confirm(reminder: nil, sendReply: true, markRead: false)
        let sent = await writes.responds
        XCTAssertEqual(sent.count, 2)
        XCTAssertEqual(sent.last?.1.comment, "Away that week")
        XCTAssertEqual(sent.last?.1.partstat, .declined)
    }

    /// An answer that told nobody can be mailed afterwards: Send one opens the confirmation for
    /// the answer on record, and its reply carries the note and leaves the reminders alone.
    func testAnAnswerThatToldNobodyCanBeMailedAfterwards() async throws {
        let (ownSide, writes, _) = await stores([invitation(reminders: [EventReminder(offsetMinutes: -60)])])
        _ = await ownSide.answer(.accepted, wholeSeries: true)
        await ownSide.confirm(reminder: nil, sendReply: false, markRead: false)
        XCTAssertEqual(ownSide.status?.offersSendOne, true)

        ownSide.sendLate()
        let late = try XCTUnwrap(ownSide.asking)
        XCTAssertEqual(late.model.purpose, .sendLate)
        XCTAssertEqual(late.model.recordLine, "Accepted · to Mira Klein")
        ownSide.note = "Sorry, forgot to tell you"
        await ownSide.confirm(reminder: late.model.reminder, sendReply: true, markRead: false)
        let responds = await writes.responds
        let sent = try XCTUnwrap(responds.last?.1)
        XCTAssertTrue(sent.sendReply)
        XCTAssertEqual(sent.partstat, .accepted)
        XCTAssertEqual(sent.comment, "Sorry, forgot to tell you")
        XCTAssertNil(sent.reminders)
    }

    /// Offline nothing is sent: the confirmation stays with a line saying answering needs a
    /// connection, and the line under the bar offers no Send again.
    func testOfflineNothingIsSentAndNothingOffersToSendNow() async throws {
        let dead = OwnReply(
            partstat: .accepted, outboxId: CalendarFixture.id(77), outboxStatus: "dead", error: nil,
            updatedAt: CalendarFixture.now)
        let event = copy(invitation(), partstat: .accepted, ownReply: dead)
        let server = FakeCalendarServer(
            events: [event], calendars: CalendarFixture.calendars(), timeZone: CalendarFixture.berlin)
        let (ownSide, writes, _) = await stores([event], server: server)
        await server.setDown(true)
        await ownSide.page.refresh()
        XCTAssertTrue(ownSide.isOffline)
        XCTAssertEqual(ownSide.status?.offersSendAgain, false)
        XCTAssertEqual(ownSide.status?.tone, .waits)

        _ = await ownSide.answer(.declined, wholeSeries: true)
        ownSide.note = "Sorry"
        let taken = await ownSide.confirm(reminder: nil, sendReply: true, markRead: false)
        XCTAssertFalse(taken)
        XCTAssertEqual(ownSide.confirmationFailure, MVReplyConfirmationModel.needsConnection)
        let sent = await writes.responds
        XCTAssertTrue(sent.isEmpty)
        XCTAssertEqual(ownSide.note, "Sorry")
    }

    /// The bar, and with it the confirmation, waits until the calendar's address and identity are
    /// known; before that an answer cannot be given and nothing pretends it was.
    func testNothingCanBeAnsweredBeforeTheCalendarsAddressIsKnown() async {
        let event = invitation()
        let server = FakeCalendarServer(
            events: [event], calendars: CalendarFixture.calendars(), timeZone: CalendarFixture.berlin)
        let store = MVCalendarStore(
            backend: server, storage: MVMemoryCalendarStorage(), clock: CalendarFixture.clock,
            now: { CalendarFixture.now }, saveDelay: .milliseconds(1))
        let page = MVEventPageStore(
            key: MVEventKey(event), calendarStore: store, backend: server, now: { CalendarFixture.now })
        let ownSide = MVEventOwnSideStore(page: page, backend: FakeCalendarWrites(server: server), mail: nil)
        await page.refresh()
        XCTAssertNotNil(ownSide.event, "the event is on the page")
        XCTAssertFalse(ownSide.canAnswer, "its calendar's address is not read yet")

        await store.load()
        await store.settle()
        XCTAssertTrue(ownSide.canAnswer)
        _ = await ownSide.answer(.accepted, wholeSeries: true)
        XCTAssertNotNil(ownSide.asking)
    }

    // MARK: - The person's own side mails nobody

    func testEveryOwnSideChangeSendsOnlyItsOwnFieldAndASeriesChangesAsAWhole() async throws {
        let series = invitation(rrule: "FREQ=WEEKLY")
        let (ownSide, writes, store) = await stores([series])
        let reminded = await ownSide.setReminders([EventReminder(offsetMinutes: -30)])
        let freed = await ownSide.setFree(true)
        let moved = await ownSide.move(to: CalendarFixture.personal)
        XCTAssertNil(reminded)
        XCTAssertNil(freed)
        XCTAssertNil(moved)

        let sent = await writes.updates.map(\.1)
        XCTAssertEqual(sent.count, 3)
        for request in sent {
            // Nothing a guest sees: the server mails an update only for those.
            XCTAssertNil(request.summary)
            XCTAssertNil(request.dtstart)
            XCTAssertNil(request.dtend)
            XCTAssertNil(request.location)
            XCTAssertNil(request.description)
            XCTAssertNil(request.rrule)
            XCTAssertNil(request.url)
            XCTAssertEqual(request.scope, .all, "a series changes as a whole")
            XCTAssertNil(request.recurrenceId)
        }
        XCTAssertEqual(sent[0].reminders, [EventReminder(offsetMinutes: -30)])
        XCTAssertEqual(sent[1].transparency, .transparent)
        XCTAssertEqual(sent[2].calendarId, CalendarFixture.personal)
        XCTAssertEqual(store.event(MVEventKey(series))?.calendarId, CalendarFixture.personal)
    }

    func testAnUnchangedReminderListSendsNothing() async {
        let event = invitation(reminders: [EventReminder(offsetMinutes: -15)])
        let (ownSide, writes, _) = await stores([event])
        _ = await ownSide.setReminders([EventReminder(offsetMinutes: -15)])
        let sent = await writes.updates.count
        XCTAssertEqual(sent, 0)
    }

    func testCalendarPreferencesSendOnlyTheirOwnField() async throws {
        let server = FakeCalendarServer(
            events: [], calendars: CalendarFixture.calendars(), timeZone: CalendarFixture.berlin)
        let store = MVCalendarStore(
            backend: server, storage: MVMemoryCalendarStorage(), clock: CalendarFixture.clock,
            now: { CalendarFixture.now }, saveDelay: .milliseconds(1))
        await store.load()
        await store.settle()
        let writes = FakeCalendarWrites(server: server)
        let manage = MVCalendarManageStore(calendarStore: store, backend: writes)

        let toggled = await manage.toggleShown(CalendarFixture.work)
        XCTAssertNil(toggled)
        XCTAssertEqual(store.calendar(CalendarFixture.work)?.isVisible, false, "the sheet and the List follow at once")
        let muted = await manage.setNotifies(CalendarFixture.work, false)
        XCTAssertNil(muted)
        let renamed = await manage.rename(CalendarFixture.work, to: "  ")
        XCTAssertNil(renamed)

        let updates = await writes.calendarUpdates
        let encoded = try updates.map {
            try JSONSerialization.jsonObject(with: JSONEncoder.mvDefault.encode($0.1)) as? [String: Any]
        }
        XCTAssertEqual(encoded.count, 2, "an empty name renames nothing")
        XCTAssertEqual(encoded[0]?.keys.sorted(), ["is_visible"])
        XCTAssertEqual(encoded[1]?.keys.sorted(), ["notify_reminders"])
    }

    /// A tap on a calendar's circle moves it at once, before the server answers; a refusal puts it
    /// back and says what stays. A calendar following the general reminder says so in its value.
    func testACircleFlipsAtOnceAndGoesBackWithASentenceWhenRefused() async throws {
        let server = FakeCalendarServer(
            events: [], calendars: CalendarFixture.calendars(), timeZone: CalendarFixture.berlin)
        let store = MVCalendarStore(
            backend: server, storage: MVMemoryCalendarStorage(), clock: CalendarFixture.clock,
            now: { CalendarFixture.now }, saveDelay: .milliseconds(1))
        await store.load()
        await store.settle()
        let writes = FakeCalendarWrites(server: server)
        let manage = MVCalendarManageStore(calendarStore: store, backend: writes)
        await manage.load()
        XCTAssertEqual(manage.page(CalendarFixture.work)?.defaultReminderValue, "General (15 min)")

        await writes.setCalendarDelay(.milliseconds(300))
        await writes.setFailure(URLError(.notConnectedToInternet))
        let tap = Task { await manage.toggleShown(CalendarFixture.work) }
        for _ in 0..<100 where store.calendar(CalendarFixture.work)?.isVisible == true {
            try? await Task.sleep(for: .milliseconds(5))
        }
        let pending = await writes.calendarUpdates.count
        XCTAssertEqual(pending, 1)
        XCTAssertEqual(store.calendar(CalendarFixture.work)?.isVisible, false, "hidden on the tap, not on the answer")
        let refusal = await tap.value
        XCTAssertEqual(store.calendar(CalendarFixture.work)?.isVisible, true, "put back when refused")
        XCTAssertEqual(refusal?.hasSuffix("Work is still shown."), true, refusal ?? "no sentence")
    }

    /// Two calendars of one server answering as one address say it once, under the group, and
    /// the rows keep only what is their own.
    func testOneAddressForSeveralCalendarsIsSaidOnceUnderTheirServer() async {
        let home = CalendarFixture.id(500)
        func calendar(_ id: UUID, _ name: String) -> MVCalendar {
            MVCalendar(
                id: id, davAccountId: home, davAccountName: "Home server", displayName: name, color: "#2563eb",
                colorOverride: nil, isVisible: true, isEnabled: true, readOnly: false, identityId: nil, intake: .none,
                holdsEvents: true, syncError: nil, initialSyncDone: true, totalCount: 0, defaultReminderMinutes: nil,
                remindersEnabled: nil, resolvedDefaultReminderMinutes: nil)
        }
        let calendars = [
            calendar(CalendarFixture.personal, "Personal"), calendar(CalendarFixture.work, "Work"),
            calendar(CalendarFixture.id(501), "Climbing"),
        ]
        let links = CalendarLinksOut(
            baseRevision: 1,
            rows: [
                CalendarLinkRowOut(
                    identityId: CalendarFixture.identity, identityAddress: "sam@example.com",
                    accountId: CalendarFixture.identity, calendarIds: [CalendarFixture.personal, CalendarFixture.work],
                    receivesInvitationsCalendarId: CalendarFixture.work)
            ])
        let sheet = MVCalendarsSheet(
            calendars: calendars, links: links, newEventsGoTo: CalendarFixture.personal, servers: [],
            birthdaysShown: true)
        let group = sheet.groups.first
        XCTAssertEqual(group?.answersLine, "Personal and Work answer invitations as sam@example.com.")
        XCTAssertEqual(group?.rows.map(\.detail), ["New events go here", nil, nil])

        // One answering calendar is said once too, and a server whose account is its own name is
        // headed by the name alone.
        let one = CalendarLinksOut(
            baseRevision: 1,
            rows: [
                CalendarLinkRowOut(
                    identityId: CalendarFixture.identity, identityAddress: "alice@test.local",
                    accountId: CalendarFixture.identity, calendarIds: [CalendarFixture.personal],
                    receivesInvitationsCalendarId: CalendarFixture.personal)
            ])
        let alone = MVCalendarsSheet(
            calendars: calendars, links: one, newEventsGoTo: CalendarFixture.personal, servers: [],
            birthdaysShown: true
        ).groups.first
        XCTAssertEqual(alone?.answersLine, "Personal answers invitations as alice@test.local.")
        XCTAssertEqual(alone?.rows.first?.detail, "New events go here")
    }

    /// A colour picked over the server's can be taken back: the server's own swatch is ticked
    /// while nothing is picked, and picking it sends `null`.
    func testACalendarsColourGoesBackToTheServersOwn() async throws {
        let server = FakeCalendarServer(
            events: [], calendars: CalendarFixture.calendars(), timeZone: CalendarFixture.berlin)
        let store = MVCalendarStore(
            backend: server, storage: MVMemoryCalendarStorage(), clock: CalendarFixture.clock,
            now: { CalendarFixture.now }, saveDelay: .milliseconds(1))
        await store.load()
        await store.settle()
        let writes = FakeCalendarWrites(server: server)
        let manage = MVCalendarManageStore(calendarStore: store, backend: writes)
        XCTAssertEqual(manage.page(CalendarFixture.work)?.hasColorOverride, false)
        XCTAssertEqual(manage.page(CalendarFixture.work)?.serverColorHex, "#2563eb")

        _ = await manage.setColor(CalendarFixture.work, "#f97316")
        XCTAssertEqual(manage.page(CalendarFixture.work)?.hasColorOverride, true)
        XCTAssertEqual(manage.page(CalendarFixture.work)?.colorHex, "#f97316")
        XCTAssertEqual(manage.page(CalendarFixture.work)?.serverColorHex, "#2563eb", "the way back stays on offer")

        _ = await manage.setColor(CalendarFixture.work, nil)
        let updates = await writes.calendarUpdates
        let body = try JSONSerialization.jsonObject(with: JSONEncoder.mvDefault.encode(updates[1].1)) as? [String: Any]
        XCTAssertTrue(body?["color_override"] is NSNull, "null: the server's colour again")
        XCTAssertEqual(manage.page(CalendarFixture.work)?.hasColorOverride, false)
    }

    func testACalendarsInvitationFactsReadAsSentencesAndTheGeneralSettingIsSaidOnce() async {
        let server = FakeCalendarServer(
            events: [], calendars: CalendarFixture.calendars(), timeZone: CalendarFixture.berlin)
        let store = MVCalendarStore(
            backend: server, storage: MVMemoryCalendarStorage(), clock: CalendarFixture.clock,
            now: { CalendarFixture.now }, saveDelay: .milliseconds(1))
        await store.load()
        await store.settle()
        let page = MVCalendarManageStore(calendarStore: store, backend: FakeCalendarWrites(server: server))
            .page(CalendarFixture.work)
        XCTAssertEqual(
            page?.invitationLines,
            ["Replies go out from sam@example.com.", "New invitations land in this calendar."])
        XCTAssertNil(page?.defaultReminderLine, "following the general setting, the value alone says it")

        // Another calendar of the same address names where its invitations land.
        let shared = CalendarLinksOut(
            baseRevision: 1,
            rows: [
                CalendarLinkRowOut(
                    identityId: CalendarFixture.identity, identityAddress: "sam@example.com",
                    accountId: CalendarFixture.identity, calendarIds: [CalendarFixture.personal, CalendarFixture.work],
                    receivesInvitationsCalendarId: CalendarFixture.work)
            ])
        let calendars = CalendarFixture.calendars()
        let personal = try? XCTUnwrap(calendars.first { $0.id == CalendarFixture.personal })
        let other = personal.map {
            MVCalendarPageModel(calendar: $0, links: shared, settings: nil, calendars: calendars)
        }
        XCTAssertEqual(other?.invitationLines.last, "New invitations to sam@example.com land in Work.")
    }

    func testTheDefaultReminderFollowsTheGeneralSettingOrIsTheCalendarsOwn() async throws {
        func keys(_ value: MVCalendarPageModel.DefaultReminder) throws -> [String: Any] {
            try JSONSerialization.jsonObject(
                with: JSONEncoder.mvDefault.encode(MVCalendarPageModel.request(for: value)),
                options: [.fragmentsAllowed])
                as? [String: Any] ?? [:]
        }
        let general = try keys(.general)
        XCTAssertTrue(general["default_reminder_minutes"] is NSNull)
        XCTAssertTrue(general["reminders_enabled"] is NSNull)
        XCTAssertEqual(try keys(.none)["reminders_enabled"] as? Bool, false)
        XCTAssertEqual(try keys(.minutes(10))["default_reminder_minutes"] as? Int, 10)
    }

    // MARK: - What became of the reply

    func testTheLineUnderTheBarFollowsTheOutboxAndNamesWhoIsTold() async {
        func status(
            _ outbox: String?, replied: MVPartstat = .accepted, answer: MVPartstat = .accepted, silent: Bool = false,
            offline: Bool = false
        ) -> MVAnswerStatus? {
            let reply = outbox.map {
                OwnReply(
                    partstat: replied, outboxId: CalendarFixture.id(77), outboxStatus: $0, error: nil,
                    updatedAt: CalendarFixture.local("2026-12-21T14:03"))
            }
            return MVAnswerStatus.make(
                event: copy(invitation(), partstat: answer, ownReply: reply), sending: false, silent: silent,
                offline: offline, ownAddress: "sam@example.com", now: CalendarFixture.now,
                clock: CalendarFixture.clock)
        }
        XCTAssertEqual(status("sent")?.text, "Reply sent to Mira Klein 14:03")
        XCTAssertEqual(status("pending")?.text, "Sending to Mira Klein…")
        XCTAssertEqual(status("pending")?.rowNote, "sending")
        XCTAssertEqual(status("dead")?.text, "Your answer was not sent to Mira Klein.")
        XCTAssertEqual(status("dead")?.tone, .waits)
        XCTAssertEqual(status("dead")?.offersSendAgain, true)
        XCTAssertEqual(status("dead")?.rowNote, "not sent")
        XCTAssertEqual(status("dead", offline: true)?.offersSendAgain, false, "offline a tap could only fail")
        XCTAssertEqual(status(nil, silent: true)?.text, "Mira Klein was not told: no reply was mailed.")
        // A silent answer read again later: no flag of this page's, and still no reply on record.
        XCTAssertEqual(status(nil)?.text, "No reply to Mira Klein was mailed from MailVerdict.")
        // Where no reply went out, one can be mailed now; never offline, and never beside a
        // reply that went out or is on its way.
        XCTAssertEqual(status(nil)?.offersSendOne, true)
        XCTAssertEqual(status(nil, silent: true)?.offersSendOne, true)
        XCTAssertEqual(status(nil, offline: true)?.offersSendOne, false)
        XCTAssertEqual(status("sent")?.offersSendOne, false)
        XCTAssertEqual(status("dead")?.offersSendOne, false)
        XCTAssertEqual(
            status("sent", replied: .accepted, answer: .declined)?.text,
            "No reply was mailed for this answer: Mira Klein was last told “Accepted”.")
        XCTAssertNil(status(nil, answer: .needsAction), "nothing answered, nothing to say")
    }

    func testTheOverlapIsSaidAsTheServerNamedIt() async {
        let dentist = EventOverlap(
            objectId: CalendarFixture.id(3), recurrenceId: nil, summary: "Dentist",
            start: CalendarFixture.local("2026-12-21T15:00"), end: CalendarFixture.local("2026-12-21T15:45"),
            calendarId: CalendarFixture.personal)
        XCTAssertEqual(
            MVOverlapSentence.text(
                [dentist], calendars: CalendarFixture.calendars(), now: CalendarFixture.now,
                clock: CalendarFixture.clock),
            "Overlaps Dentist, 15:00 – 15:45 in Personal.")
        XCTAssertNil(
            MVOverlapSentence.text([], calendars: [], now: CalendarFixture.now, clock: CalendarFixture.clock))
    }

    // MARK: - The invitation count

    func testTheInvitationsEventSetsTheCount() async {
        let server = FakeCalendarServer(
            events: [], calendars: CalendarFixture.calendars(), timeZone: CalendarFixture.berlin)
        let store = MVCalendarStore(
            backend: server, storage: MVMemoryCalendarStorage(), clock: CalendarFixture.clock,
            now: { CalendarFixture.now }, saveDelay: .milliseconds(1))
        await store.load()
        await store.settle()
        store.apply([.calendarInvitationsChanged(count: 7)])
        XCTAssertEqual(store.invitationsLine, "7 invitations wait for you")
    }

    /// On a first start without a copy the count can land after the List drew its first rows: its
    /// line would push them down, so it waits for the List's next jump; the badge has the number.
    func testAFirstCountLandingAfterTheRowsWaitsForTheListToMove() async {
        let server = LateCountServer(
            FakeCalendarServer(events: [], calendars: CalendarFixture.calendars(), timeZone: CalendarFixture.berlin))
        let store = MVCalendarStore(
            backend: server, storage: MVMemoryCalendarStorage(), clock: CalendarFixture.clock,
            now: { CalendarFixture.now }, saveDelay: .milliseconds(1))
        await store.load()
        store.showSelectedDayOnce()
        for _ in 0..<400 where store.cache.months.isEmpty { try? await Task.sleep(for: .milliseconds(5)) }
        XCTAssertFalse(store.cache.months.isEmpty, "the List has its rows")

        await server.answer(3)
        for _ in 0..<400 where store.invitationCount == nil { try? await Task.sleep(for: .milliseconds(5)) }
        XCTAssertEqual(store.invitationCount, 3, "the badge and the menu have it")
        XCTAssertNil(store.invitationsLine, "no line drawn over rows already on screen")

        store.goToToday()
        XCTAssertEqual(store.invitationsLine, "3 invitations wait for you", "drawn with the List's next move")
    }

    /// A count the copy brought lands with the copy's rows: its line is there from the start.
    func testACountThatCameWithTheRowsIsDrawnAtOnce() async {
        let now = Date()
        let calendar = Calendar.current
        let store = MVCalendarStore(
            backend: MVCalendarFixtureBackend(behaviour: .unreachable, now: now, calendar: calendar),
            storage: MVMemoryCalendarStorage(
                copy: MVCalendarFixtureBackend.savedCopy(now: now, calendar: calendar, savedAgo: 900)),
            clock: MVCalendarClock(timeZone: calendar.timeZone, uses24Hour: true, firstWeekday: .monday),
            now: { now }, saveDelay: .milliseconds(1))
        await store.load()
        store.showSelectedDayOnce()
        await store.settle()
        XCTAssertEqual(store.invitationsLine, "4 invitations wait for you")
    }

    /// The Calendar tab's badge reads the count while the List has never been opened, and the
    /// saved months are not overwritten by the empty store meanwhile.
    func testTheCountFollowsTheServerBeforeTheListOpensAndLeavesTheCopyAlone() async {
        let server = FakeCalendarServer(
            events: [], calendars: CalendarFixture.calendars(), timeZone: CalendarFixture.berlin)
        let storage = MVMemoryCalendarStorage()
        let store = MVCalendarStore(
            backend: server, storage: storage, clock: CalendarFixture.clock,
            now: { CalendarFixture.now }, saveDelay: .milliseconds(1))
        store.refreshInvitationCount()
        for _ in 0..<200 where store.invitationCount == nil { try? await Task.sleep(for: .milliseconds(5)) }
        XCTAssertEqual(store.invitationCount, 2, "read without the List")

        store.apply([.calendarInvitationsChanged(count: 5)])
        XCTAssertEqual(store.invitationCount, 5)
        store.apply([.calendarInvitationsChanged(count: 0)])
        XCTAssertEqual(store.invitationCount, 0)
        store.apply([
            .calendarObjectChanged(
                MVCalendarObjectChange(
                    objectId: CalendarFixture.id(1), calendarId: CalendarFixture.personal, op: "update"))
        ])
        for _ in 0..<200 where store.invitationCount != 2 { try? await Task.sleep(for: .milliseconds(5)) }
        XCTAssertEqual(store.invitationCount, 2, "an answer elsewhere is read again")

        try? await Task.sleep(for: .milliseconds(30))
        let saves = await storage.copySaves
        XCTAssertEqual(saves, 0, "no copy is written before the saved one was read")
    }
}

/// A server whose invitation count is answered only when the test says so.
actor LateCountServer: MVCalendarBackend {
    let inner: FakeCalendarServer
    private var waiting: [CheckedContinuation<Int, Never>] = []
    private var count: Int?

    init(_ inner: FakeCalendarServer) { self.inner = inner }

    func answer(_ count: Int) {
        self.count = count
        for continuation in waiting { continuation.resume(returning: count) }
        waiting = []
    }

    func openInvitationCount() async throws -> Int? {
        if let count { return count }
        return await withCheckedContinuation { waiting.append($0) }
    }

    func calendars() async throws -> [MVCalendar] { try await inner.calendars() }
    func calendarLinks() async throws -> CalendarLinksOut { try await inner.calendarLinks() }
    func events(from: MVCalendarMonth, through: MVCalendarMonth, timeZone: TimeZone) async throws
        -> MVCalendarRangeAnswer
    {
        try await inner.events(from: from, through: through, timeZone: timeZone)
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
}
