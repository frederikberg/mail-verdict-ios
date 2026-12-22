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

    init(server: FakeCalendarServer) { self.server = server }

    func setFailure(_ error: Error?) { failure = error }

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
        _ event: EventInstance, reply: RespondRequest.Reply = .accepted, wholeSeries: Bool = true,
        defaultMinutes: Int? = 15
    ) -> MVReplyConfirmationModel {
        MVReplyConfirmationModel(
            event: event, calendar: workCalendar(defaultMinutes: defaultMinutes),
            calendars: CalendarFixture.calendars(),
            fromAddress: "sam@example.com", reply: reply, wholeSeries: wholeSeries,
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
            identityId: CalendarFixture.identity, note: "  See you there \n", reminder: .offset(-15), sendReply: true)
        XCTAssertNil(whole.recurrenceId)
        XCTAssertEqual(whole.reminders, [EventReminder(offsetMinutes: -15)])
        XCTAssertEqual(whole.comment, "See you there")
        XCTAssertTrue(whole.sendReply)

        let one = model(series, wholeSeries: false).request(
            identityId: CalendarFixture.identity, note: " ", reminder: .offset(-15), sendReply: false)
        XCTAssertEqual(one.recurrenceId, "20261222T143000Z")
        XCTAssertNil(one.comment)
        XCTAssertFalse(one.sendReply)
    }

    func testTheInvitationsOwnRemindersAreLeftAloneAndNoneClearsOnlyWhatIsThere() async {
        let own = invitation(reminders: [EventReminder(offsetMinutes: -60)])
        XCTAssertNil(
            model(own).request(
                identityId: CalendarFixture.identity, note: "", reminder: .asInvitation(own.reminders), sendReply: true
            )
            .reminders)
        XCTAssertEqual(
            model(own).request(
                identityId: CalendarFixture.identity, note: "", reminder: MVReplyConfirmationModel.ReminderChoice.none,
                sendReply: true
            )
            .reminders, [])
        XCTAssertNil(
            model(invitation()).request(
                identityId: CalendarFixture.identity, note: "", reminder: MVReplyConfirmationModel.ReminderChoice.none,
                sendReply: true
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

    private func stores(_ events: [EventInstance]) async -> (MVEventOwnSideStore, FakeCalendarWrites, MVCalendarStore) {
        let server = FakeCalendarServer(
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

    func testAnInvitationAsksFirstAndSendsTheChosenAnswerToTheOrganizer() async throws {
        let (ownSide, writes, store) = await stores([invitation()])
        let opened = await ownSide.answer(.accepted, wholeSeries: false)
        XCTAssertNil(opened)
        let asking = try XCTUnwrap(ownSide.asking, "the confirmation opens before anything is sent")
        XCTAssertEqual(asking.model.recipient, "Mira Klein")
        let sentBefore = await writes.responds.count
        XCTAssertEqual(sentBefore, 0)

        let failure = await ownSide.confirm(
            ownSide.asking!, note: "", reminder: .offset(-15), sendReply: true, markRead: false)
        XCTAssertNil(failure)
        let sent = await writes.responds
        XCTAssertEqual(sent.count, 1)
        XCTAssertEqual(sent.first?.1.identityId, CalendarFixture.identity)
        XCTAssertEqual(sent.first?.1.partstat, .accepted)
        XCTAssertTrue(sent.first?.1.sendReply ?? false)
        // The page and the List show the server's answer.
        XCTAssertEqual(store.event(MVEventKey(invitation()))?.partstat, .accepted)
        XCTAssertEqual(ownSide.status?.text, "Sending…")
    }

    func testADeclinedEventStaysStruckThroughUntilThePersonLeavesTheCalendar() async {
        let event = invitation()
        let (ownSide, _, store) = await stores([event])
        _ = await ownSide.answer(.declined, wholeSeries: true)
        _ = await ownSide.confirm(ownSide.asking!, note: "", reminder: nil, sendReply: true, markRead: false)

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

    func testAnAnswerTheServerRefusesSaysWhyAndChangesNothing() async {
        let (ownSide, writes, store) = await stores([invitation()])
        await writes.setFailure(MVError.detail("This calendar is read-only", statusCode: 400))
        _ = await ownSide.answer(.accepted, wholeSeries: true)
        let failure = await ownSide.confirm(ownSide.asking!, note: "", reminder: nil, sendReply: true, markRead: false)
        XCTAssertEqual(failure, "This calendar is read-only")
        XCTAssertEqual(store.event(MVEventKey(invitation()))?.partstat, .needsAction)
        XCTAssertTrue(store.keptDeclined.isEmpty)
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

    func testTheLineUnderTheBarFollowsTheOutbox() async {
        func status(_ outbox: String?, silent: Bool = false) -> MVAnswerStatus? {
            let reply = outbox.map {
                OwnReply(
                    partstat: .accepted, outboxId: CalendarFixture.id(77), outboxStatus: $0, error: nil,
                    updatedAt: CalendarFixture.local("2026-12-21T14:03"))
            }
            return MVAnswerStatus.make(
                event: copy(invitation(), partstat: .accepted, ownReply: reply), sending: false, silent: silent,
                now: CalendarFixture.now, clock: CalendarFixture.clock)
        }
        XCTAssertEqual(status("sent")?.text, "Reply sent 14:03")
        XCTAssertEqual(status("pending")?.text, "Sending…")
        XCTAssertEqual(status("dead")?.tone, .waits)
        XCTAssertEqual(status("dead")?.offersSendAgain, true)
        XCTAssertEqual(status(nil, silent: true)?.text, "The organizer was not told")
        XCTAssertNil(status(nil), "an answer given elsewhere says nothing about its mail")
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
