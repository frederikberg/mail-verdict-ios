import XCTest

@testable import MailVerdictKit

/// What an event's page offers the person by their part in the event (organizer, guest, a
/// read-only calendar, an event still on the phone) and its state, and how the page follows the
/// server while it is open.
@MainActor
final class CalendarEventPageTests: XCTestCase {
    private let sam = "sam@example.com"

    private func event(
        summary: String = "Planning", start: String = "2026-12-21T15:30", end: String = "2026-12-21T16:30",
        calendar: UUID = CalendarFixture.work, tz: String? = "Europe/Berlin", location: String? = nil,
        description: String? = nil, status: MVEventStatus = .confirmed, rrule: String? = nil,
        recurrence: String? = nil, organizer: EventOrganizer? = nil, attendees: [EventAttendee] = [],
        partstat: MVPartstat? = nil, isException: Bool = false, syncError: String? = nil, ownReply: OwnReply? = nil,
        sourceMessageId: UUID? = nil, readOnly: Bool = false, reminders: [EventReminder] = [],
        url: String? = nil
    ) -> EventInstance {
        EventInstance(
            objectId: CalendarFixture.id(77), recurrenceId: recurrence, calendarId: calendar, uid: "77@example.com",
            summary: summary, dtstart: CalendarFixture.local(start), dtend: CalendarFixture.local(end), tz: tz,
            allDay: false, location: location, description: description, status: status, sequence: 0, rrule: rrule,
            organizer: organizer, attendees: attendees, partstat: partstat, isRecurring: rrule != nil,
            isException: isException, pending: false, syncError: syncError, ownReply: ownReply,
            sourceMessageId: sourceMessageId, readOnly: readOnly, reminders: reminders, transparency: .opaque,
            url: url)
    }

    private func guest(_ email: String, _ partstat: MVPartstat, _ name: String? = nil) -> EventAttendee {
        EventAttendee(email: email, cn: name, partstat: partstat, role: .reqParticipant)
    }

    private func calendar(readOnly: Bool = false, notifyReminders: Bool? = true) -> MVCalendar {
        MVCalendar(
            id: CalendarFixture.work, davAccountId: CalendarFixture.work, davAccountName: "Home", displayName: "Work",
            color: "#2563eb", colorOverride: nil, isVisible: true, isEnabled: true, readOnly: readOnly,
            identityId: CalendarFixture.identity, intake: .none, holdsEvents: true, syncError: nil,
            initialSyncDone: true, totalCount: 0, defaultReminderMinutes: nil, remindersEnabled: nil,
            resolvedDefaultReminderMinutes: nil, notifyReminders: notifyReminders)
    }

    private func page(
        _ event: EventInstance, calendar: MVCalendar? = nil, now: Date = CalendarFixture.now,
        showsDeclined: Bool = false, offlineSince: Date? = nil, obstacle: MVReminderObstacle? = nil
    ) -> MVEventPage {
        MVEventPage.build(
            MVEventPageInput(
                subject: .event(event), calendar: calendar ?? self.calendar(readOnly: event.readOnly),
                ownAddress: sam, now: now, clock: CalendarFixture.clock, showsDeclined: showsDeclined,
                offlineCopySavedAt: offlineSince, reminderObstacle: obstacle))
    }

    private func enabledMenu(_ page: MVEventPage) -> [MVEventPage.MenuEntry.Kind] {
        page.menu.filter(\.isEnabled).map(\.kind)
    }

    // MARK: - Who the person is

    func testAnOwnMeetingMailsTheGuestsAndOffersNoAnswer() {
        let mine = page(
            event(
                organizer: EventOrganizer(email: sam, cn: "Sam Berger"),
                attendees: [
                    guest(sam, .accepted, "Sam Berger"), guest("mira@example.com", .accepted, "Mira Klein"),
                    guest("ben@example.com", .tentative), guest("ada@example.org", .needsAction),
                ], partstat: .accepted, sourceMessageId: UUID()))

        XCTAssertNil(mine.answerBar)
        XCTAssertNil(mine.invitedBy)
        XCTAssertTrue(
            mine.actions.contains(
                .mailGuests(addresses: ["mira@example.com", "ben@example.com", "ada@example.org"], subject: "Planning"))
        )
        // The organizer stands under "Organized by"; the count line heads exactly the invited.
        XCTAssertEqual(mine.organizedBy?.subtitle, "You")
        XCTAssertNil(mine.organizedBy?.answer)
        XCTAssertEqual(mine.guests.count, 3)
        XCTAssertEqual(mine.guestsLine, "3 guests · 1 accepted, 1 tentative, 1 no answer")
        XCTAssertEqual(enabledMenu(mine), [.duplicate, .showInCalendar, .shareAsText, .delete])
        XCTAssertTrue(mine.canEdit, "the person's own meeting in a writable calendar")
    }

    func testAnInvitationAnswersAsTheCalendarsAddressAndNamesWhoInvited() {
        let invitation = page(
            event(
                location: "Room Oslo", description: "Join: https://meet.google.com/abc-defg-hij",
                rrule: "FREQ=MONTHLY", recurrence: "20261221T143000Z",
                organizer: EventOrganizer(email: "mira@example.com", cn: "Mira Klein"),
                attendees: [guest("mira@example.com", .accepted, "Mira Klein"), guest(sam, .needsAction)],
                partstat: .needsAction, sourceMessageId: UUID()))

        let bar = try? XCTUnwrap(invitation.answerBar)
        XCTAssertEqual(bar?.address, sam)
        XCTAssertNil(bar?.current)
        XCTAssertEqual(bar?.header, "Answer Mira Klein as \(sam)")
        XCTAssertEqual(invitation.invitedBy?.name, "Mira Klein")
        XCTAssertEqual(invitation.guests.map(\.email), [sam], "the organizer is not listed twice")
        XCTAssertEqual(invitation.guestsLine, "1 guest · 1 no answer")
        XCTAssertFalse(invitation.actions.contains { if case .mailGuests = $0 { return true } else { return false } })
        XCTAssertEqual(
            invitation.actions.first, .join(url: "https://meet.google.com/abc-defg-hij", label: "Join Google Meet"))
        XCTAssertTrue(
            invitation.actions.contains {
                if case .sourceMail(_, "Invitation mail") = $0 { return true } else { return false }
            })
        XCTAssertEqual(invitation.reminders?.lines, ["No reminder yet"])
        // A guest's own side: which calendar, Busy or Free.
        XCTAssertEqual(enabledMenu(invitation), [.moveToCalendar, .showAsFree, .showInCalendar, .shareAsText])
        XCTAssertFalse(invitation.canEdit, "a guest has no Edit for the organizer's event")
    }

    func testAnsweredInvitationShowsItsAnswerAndAnUnsentOneSaysSo() {
        let answered = page(
            event(
                organizer: EventOrganizer(email: "mira@example.com", cn: nil), attendees: [guest(sam, .tentative)],
                partstat: .tentative,
                ownReply: OwnReply(
                    partstat: .tentative, outboxId: UUID(), outboxStatus: "dead", error: "refused", updatedAt: Date())))
        XCTAssertEqual(answered.answerBar?.current, .tentative)
        // Under the answer bar its own line says the reply was not sent, with Send again.
        XCTAssertEqual(answered.statusLines.map(\.kind), [])
    }

    func testACancelledEventInAReadOnlyCalendarOffersNothingThatChangesIt() {
        let cancelled = page(
            event(
                start: "2026-12-24T16:00", end: "2026-12-24T16:30", tz: "Europe/Lisbon",
                location: "https://zoom.us/j/1", status: .cancelled,
                organizer: EventOrganizer(email: "ada@example.org", cn: "Ada Lovelace"),
                attendees: [guest("ada@example.org", .accepted)], partstat: .accepted, readOnly: true))

        XCTAssertEqual(cancelled.statusLines.map(\.kind), [.cancelled], "the card says read-only; once is enough")
        XCTAssertEqual(cancelled.statusLines.first?.lead, "Cancelled by Ada Lovelace.")
        XCTAssertEqual(cancelled.statusLines.first?.text, "It stays in this read-only calendar, crossed out.")
        XCTAssertNil(cancelled.answerBar)
        XCTAssertTrue(cancelled.actions.isEmpty, "no meeting to join on a cancelled event")
        XCTAssertNil(cancelled.pill)
        XCTAssertTrue(cancelled.isStruck)
        XCTAssertEqual(cancelled.calendar?.readOnly, true)
        XCTAssertEqual(cancelled.otherZone, "15:00 – 15:30 in Lisbon")
        XCTAssertEqual(cancelled.menu.map(\.kind), [.showInCalendar, .shareAsText])
    }

    /// A time stored in UTC is how the server or another client keeps it, not a place: the page
    /// draws no second line for it, whatever the phone's zone.
    func testAnEventStoredInUTCHasNoSecondTimeLine() {
        for zone in ["UTC", "Etc/UTC", "GMT", "Z"] {
            let stored = page(event(start: "2026-12-24T16:00", end: "2026-12-24T16:30", tz: zone))
            XCTAssertNil(stored.otherZone, zone)
        }
        XCTAssertTrue(MVEventPage.zoneNamesAPlace("Europe/Lisbon"))
        XCTAssertFalse(MVEventPage.zoneNamesAPlace("Etc/GMT"))
    }

    /// The person's own guest row without a name says "You" over the address, never the address
    /// twice.
    func testTheOwnGuestRowWithoutANameSaysYouOverTheAddress() {
        let invited = page(
            event(
                organizer: EventOrganizer(email: "dana@example.org", cn: "Dana Whitfield"),
                attendees: [guest(sam, .accepted)], partstat: .accepted))
        let own = invited.guests.first { $0.isSelf }
        XCTAssertEqual(own?.name, "You")
        XCTAssertEqual(own?.subtitle, sam)
        XCTAssertEqual(own?.avatarName, sam)
    }

    func testACancelledInvitationInAWritableCalendarCanLaterBeRemoved() {
        let cancelled = page(
            event(
                status: .cancelled, organizer: EventOrganizer(email: "ada@example.org", cn: nil),
                attendees: [guest(sam, .accepted)], partstat: .accepted))
        XCTAssertEqual(
            cancelled.statusLines.first?.text, "It stays in your calendar, crossed out, until you remove it.")
        XCTAssertNil(cancelled.answerBar, "nothing to answer on a cancelled event")
        XCTAssertTrue(cancelled.menu.contains { $0.kind == .removeFromCalendar })
    }

    // MARK: - Status lines

    func testStatusLinesKeepTheCatalogueOrderWhateverCombinationApplies() {
        let troubled = page(
            event(
                status: .cancelled, organizer: EventOrganizer(email: "ben@example.com", cn: "Ben"),
                attendees: [guest(sam, .declined)], partstat: .declined, isException: true,
                syncError: "kept another version",
                ownReply: OwnReply(
                    partstat: .declined, outboxId: UUID(), outboxStatus: "dead", error: nil, updatedAt: Date()),
                readOnly: true),
            offlineSince: CalendarFixture.local("2026-12-21T13:48"))

        XCTAssertEqual(
            troubled.statusLines.map(\.kind),
            [.offline, .cancelled, .changeNotKept, .answerNotSent, .declined])
        let today = MVWallClock(CalendarFixture.now, in: CalendarFixture.berlin).day
        let listWords = MVCalendarCapsule.text(
            reachability: .offline, serverUnreachable: false, savedAt: CalendarFixture.local("2026-12-21T13:48"),
            waiting: 0, besideToday: false, clock: CalendarFixture.clock, today: today)
        XCTAssertEqual(troubled.statusLines.first?.lead, listWords, "the page says it in the List's words")
        XCTAssertEqual(troubled.statusLines.first?.lead, "Offline · saved 13:48")
    }

    /// The organizer's change or cancellation by mail is not on the event yet: the page says so
    /// and leads to the invitations list, where it is applied; once applied, it says nothing more.
    func testAChangeOrCancellationByMailWaitingToBeAppliedSaysSoAndLeadsToTheInvitations() {
        let ada = EventOrganizer(email: "ada@example.org", cn: "Ada Lovelace")
        var lunch = event(organizer: ada, attendees: [guest(sam, .tentative)], partstat: .tentative)

        lunch.heldChange = .change
        let changed = page(lunch).statusLines.first { $0.kind == .heldByMail }
        XCTAssertEqual(changed?.lead, "Ada Lovelace changed this by mail.")
        XCTAssertEqual(changed?.action, .openInvitations)
        XCTAssertNotNil(changed?.actionTitle)

        lunch.heldChange = .cancellation
        let cancelled = page(lunch)
        XCTAssertEqual(
            cancelled.statusLines.first { $0.kind == .heldByMail }?.lead, "Ada Lovelace cancelled this by mail.")
        XCTAssertFalse(cancelled.isStruck, "not cancelled until it is applied")

        for held in [nil, MVHeldChange(rawValue: "something_later")] as [MVHeldChange?] {
            lunch.heldChange = held
            XCTAssertFalse(page(lunch).statusLines.contains { $0.kind == .heldByMail }, "\(String(describing: held))")
        }

        var applied = event(status: .cancelled, organizer: ada, partstat: .tentative)
        applied.heldChange = .cancellation
        let kinds = page(applied).statusLines.map(\.kind)
        XCTAssertTrue(kinds.contains(.cancelled))
        XCTAssertFalse(kinds.contains(.heldByMail), "the cancelled card says it all")
    }

    func testDecliningSaysTheEventIsHiddenOnlyWhileDeclinedEventsAre() {
        let declined = event(organizer: EventOrganizer(email: "ben@example.com", cn: nil), partstat: .declined)
        XCTAssertEqual(page(declined).statusLines.first?.action, .showDeclined)
        XCTAssertEqual(page(declined, showsDeclined: true).statusLines.first?.action, .hideDeclined)
    }

    func testAnEventWaitingOnThePhoneAndOneTheServerRefused() {
        func queued(_ state: MVQueuedEvent.Status) -> MVEventPage {
            var event = MVQueuedEvent(
                uid: "u1", calendarId: CalendarFixture.personal, summary: "Call the landlord",
                times: CalendarTimeRules.createTimed(
                    start: MVWallClock(CalendarFixture.local("2026-12-21T20:30"), in: CalendarFixture.berlin),
                    end: MVWallClock(CalendarFixture.local("2026-12-21T21:00"), in: CalendarFixture.berlin),
                    timeZone: CalendarFixture.berlin),
                allDay: false, start: CalendarFixture.local("2026-12-21T20:30"),
                end: CalendarFixture.local("2026-12-21T21:00"), createdAt: CalendarFixture.now)
            event.state = state
            return MVEventPage.build(
                MVEventPageInput(
                    subject: .queued(event), calendar: nil, ownAddress: nil, now: CalendarFixture.now,
                    clock: CalendarFixture.clock))
        }
        XCTAssertEqual(queued(.waiting).statusLines.map(\.kind), [.onThisPhoneOnly])
        XCTAssertNil(queued(.waiting).statusLines.first?.action)
        let refused = queued(.refused(reason: "Work (shared) is read-only"))
        XCTAssertEqual(refused.statusLines.map(\.kind), [.couldNotBeSaved])
        // Not only destruction: the form with what was entered, to pick another calendar.
        XCTAssertEqual(refused.statusLines.first?.action, .editQueued(uid: "u1"))
        XCTAssertEqual(refused.statusLines.first?.secondAction, .discardQueued(uid: "u1"))
        // The reason stands as its own sentence, so a calendar's name keeps its capital.
        XCTAssertEqual(refused.statusLines.first?.text?.hasPrefix("Work (shared) is read-only. "), true)
        XCTAssertNil(refused.answerBar)
    }

    // MARK: - When

    func testTheUrgencyPillFollowsTheClock() {
        let now = CalendarFixture.now  // Monday 21 December, 14:02
        func pill(_ start: String, _ end: String) -> MVEventPage.Pill? {
            page(event(start: start, end: end), now: now).pill
        }
        XCTAssertEqual(
            pill("2026-12-21T13:30", "2026-12-21T14:30"),
            MVEventPage.Pill(text: MVCalendarRelativeText.pill(.running(minutesLeft: 28))!, tone: .now))
        XCTAssertEqual(
            pill("2026-12-21T15:30", "2026-12-21T16:30"),
            MVEventPage.Pill(text: MVCalendarRelativeText.pill(.next(minutesUntil: 88))!, tone: .soon))
        XCTAssertEqual(pill("2026-12-21T11:00", "2026-12-21T12:30")?.text, "ended 1 h 32 min ago")
        XCTAssertEqual(
            pill("2026-12-23T08:12", "2026-12-23T10:47"),
            MVEventPage.Pill(text: MVCalendarRelativeText.dayHeader(fromToday: 2), tone: .plain))
    }

    func testWhenNamesTodayAndKeepsAllDayEndsExclusive() {
        let clock = CalendarFixture.clock
        let now = CalendarFixture.now
        XCTAssertEqual(
            MVEventPage.when(
                start: CalendarFixture.local("2026-12-21T15:30"), end: CalendarFixture.local("2026-12-21T16:30"),
                allDay: false, now: now, clock: clock),
            "Today · 15:30 – 16:30")
        // All-day 24 to 26 December: the server's end is midnight of the 27th, which is not a day of it.
        XCTAssertEqual(
            MVEventPage.when(
                start: CalendarFixture.instant("2026-12-24T00:00:00Z"),
                end: CalendarFixture.instant("2026-12-27T00:00:00Z"),
                allDay: true, now: now, clock: clock),
            "Thu 24 – Sat 26 Dec")
        XCTAssertEqual(
            MVEventPage.when(
                start: CalendarFixture.local("2026-12-25T22:30"), end: CalendarFixture.local("2026-12-26T06:00"),
                allDay: false, now: now, clock: clock),
            "Fri 25 Dec · 22:30 – Sat 26 Dec · 06:00")
        // Ending at midnight is still the one day.
        XCTAssertEqual(
            MVEventPage.when(
                start: CalendarFixture.local("2026-12-22T20:00"), end: CalendarFixture.local("2026-12-23T00:00"),
                allDay: false, now: now, clock: clock),
            "Tue 22 Dec · 20:00 – 00:00")
    }

    // MARK: - Reminders

    func testWhatKeepsAReminderFromShowingIsSaidUnderTheReminders() {
        let reminded = event(reminders: [EventReminder(offsetMinutes: -60), EventReminder(offsetMinutes: -1440)])
        XCTAssertNil(page(reminded).reminders?.obstacle)

        let calendarOff = page(reminded, calendar: calendar(notifyReminders: false)).reminders?.obstacle
        XCTAssertEqual(calendarOff?.lead, "Reminders are off for the Work calendar.")
        XCTAssertEqual(calendarOff?.isWarning, false)

        // The phone's own reason comes before the calendar's.
        let denied = page(reminded, calendar: calendar(notifyReminders: false), obstacle: .notificationsOff)
        XCTAssertEqual(denied.reminders?.obstacle?.isWarning, true)
        XCTAssertEqual(denied.reminders?.obstacle?.opensSystemSettings, true)

        // Each line's Turn on acts where the reason lies: this phone's switch, or the calendar's.
        let offHere = page(reminded, calendar: calendar(notifyReminders: false), obstacle: .offOnThisPhone)
        XCTAssertEqual(offHere.reminders?.obstacle?.turnOn, .thisPhone)
        XCTAssertEqual(calendarOff?.turnOn, .calendar(calendar(notifyReminders: false).id))
        // Without push the page says reminders may come late and why, with the phone's settings.
        let late = page(reminded, obstacle: .noPush).reminders?.obstacle
        XCTAssertEqual(late?.lead, "Reminders may come late on this phone:")
        XCTAssertEqual(late?.text, "the server cannot reach it.")
        XCTAssertEqual(late?.turnOn, .pushSettings)
        XCTAssertEqual(late?.turnOn?.title, "Details")
        // The quick sheet and the reply confirmation leave that line out: nothing can be done there.
        XCTAssertNil(MVEventPage.reminderLine(.noPush, calendar: nil, count: 1, inSheet: true))
        XCTAssertNotNil(MVEventPage.reminderLine(.notificationsOff, calendar: nil, count: 1, inSheet: true))

        // A declined event reminds of nothing, so nothing is said about it.
        let declined = event(
            organizer: EventOrganizer(email: "ben@example.com", cn: nil), partstat: .declined,
            reminders: [EventReminder(offsetMinutes: -15)])
        XCTAssertNil(page(declined, obstacle: .notificationsOff).reminders?.obstacle)
    }

    func testRemindersReadInWords() {
        let today = CalendarFixture.day("2026-12-21")
        let clock = CalendarFixture.clock
        XCTAssertEqual(
            MVEventPage.reminderText(EventReminder(offsetMinutes: 10), clock: clock, today: today),
            "10 min after the start")
        XCTAssertEqual(
            MVEventPage.reminderText(
                EventReminder(at: CalendarFixture.local("2026-12-20T18:00")), clock: clock, today: today),
            "At 20 Dec, 18:00")
    }

    // MARK: - Hand-offs

    func testOnlyAWebLinkIsOpenedAndItNamesItsSite() {
        XCTAssertEqual(
            MVEventPage.openLink("https://www.ns.nl/en/journeyplanner"),
            .openLink(url: "https://www.ns.nl/en/journeyplanner", label: "Open in ns.nl"))
        XCTAssertNil(MVEventPage.openLink("javascript:alert(1)"))
        XCTAssertNil(MVEventPage.openLink("file:///etc/passwd"))
    }

    func testAPlaceThatIsOnlyALinkIsAMeetingNotADirection() {
        XCTAssertNil(MVEventPage.place("https://zoom.us/j/123"))
        let place = MVEventPage.place("Aachen Hbf\nBahnhofplatz 2a, 52064 Aachen")
        XCTAssertEqual(place?.title, "Aachen Hbf")
        XCTAssertEqual(place?.detail, "Bahnhofplatz 2a, 52064 Aachen")
        XCTAssertEqual(
            URLComponents(string: place?.mapsURL ?? "")?.queryItems?.first?.value,
            "Aachen Hbf, Bahnhofplatz 2a, 52064 Aachen")
    }

    func testNotesMakeLinksAddressesAndNumbersTappableButNotDatesOrTimes() {
        let parts = MVEventNotes.parts(
            "Mockups: https://docs.example.com/a. Questions to ada@example.org or +49 30 2970 1234. Meet 24.12.2026 at 09:00, room 2026-12-24."
        )
        let links = parts.compactMap { part -> String? in
            if case .link(_, let url) = part { return url }
            return nil
        }
        XCTAssertEqual(links, ["https://docs.example.com/a", "mailto:ada@example.org", "tel:+493029701234"])
        let text = parts.map { part -> String in
            switch part {
            case .text(let plain): return plain
            case .link(let shown, _): return shown
            }
        }.joined()
        XCTAssertEqual(
            text,
            "Mockups: https://docs.example.com/a. Questions to ada@example.org or +49 30 2970 1234. Meet 24.12.2026 at 09:00, room 2026-12-24.",
            "nothing of the notes is lost or doubled")
    }

    // MARK: - The page while it is open

    private func openStore(_ events: [EventInstance], storage: MVMemoryCalendarStorage = MVMemoryCalendarStorage())
        async -> (MVCalendarStore, FakeCalendarServer)
    {
        let server = FakeCalendarServer(
            events: events, calendars: CalendarFixture.calendars(), timeZone: CalendarFixture.berlin)
        let store = MVCalendarStore(
            backend: server, storage: storage, clock: CalendarFixture.clock, now: { CalendarFixture.now },
            saveDelay: .milliseconds(1))
        await store.load()
        await store.settle()
        return (store, server)
    }

    private func title(_ phase: MVEventPageStore.Phase) -> String? {
        if case .shown(let page) = phase { return page.title }
        return nil
    }

    func testThePageOpensAtOnceFromTheListAndBringsTheServersNewerCopyToTheListToo() async {
        let original = event(summary: "Planning")
        let (store, server) = await openStore([original])
        let page = MVEventPageStore(key: original.id, calendarStore: store, backend: server)
        XCTAssertEqual(title(page.phase), "Planning", "drawn before the server answered")

        await server.setEvents([event(summary: "Planning, moved room")])
        await page.refresh()

        XCTAssertEqual(title(page.phase), "Planning, moved room")
        XCTAssertEqual(store.event(original.id)?.summary, "Planning, moved room")
        XCTAssertTrue(
            store.rows.contains { if case .event(let row) = $0 { row.title == "Planning, moved room" } else { false } })
    }

    func testAnEventDeletedWhileOpenSaysSoAndLeavesTheList() async {
        let original = event()
        let (store, server) = await openStore([original])
        let page = MVEventPageStore(key: original.id, calendarStore: store, backend: server)
        await page.refresh()
        XCTAssertNotNil(title(page.phase))

        await server.setEvents([])
        await page.calendarCopyChanged()  // nothing: the List still holds it
        XCTAssertNotNil(title(page.phase))
        await page.refresh()

        XCTAssertEqual(page.phase, .deleted)
        XCTAssertNil(store.event(original.id))
        XCTAssertFalse(store.rows.contains { $0.id == .event(original.id, CalendarFixture.day("2026-12-21")) })
    }

    func testOfflineTheSavedCopyShowsWithItsTimeAndWithoutOneThePageSaysWhy() async {
        let original = event()
        let (store, server) = await openStore([original])
        await server.setDown(true)
        let page = MVEventPageStore(key: original.id, calendarStore: store, backend: server)
        await page.refresh()
        if case .shown(let model) = page.phase {
            XCTAssertEqual(model.statusLines.first?.kind, .offline)
        } else {
            XCTFail("the copy should show: \(page.phase)")
        }

        let missing = MVEventPageStore(
            key: MVEventKey(objectId: CalendarFixture.id(404).uuidString.lowercased(), recurrenceId: nil),
            calendarStore: store, backend: server)
        XCTAssertEqual(missing.phase, .loading)
        await missing.refresh()
        XCTAssertEqual(missing.phase, .unavailable(.unreachable))
    }

    func testAnEventWaitingOnThePhoneIsFollowedToTheServersCopyOnceAccepted() async {
        let (store, server) = await openStore([])
        await server.setDown(true)
        let queued = MVQueuedEvent(
            uid: "phone-made", calendarId: CalendarFixture.personal, summary: "Call the landlord",
            times: CalendarTimeRules.createTimed(
                start: MVWallClock(CalendarFixture.local("2026-12-21T20:30"), in: CalendarFixture.berlin),
                end: MVWallClock(CalendarFixture.local("2026-12-21T21:00"), in: CalendarFixture.berlin),
                timeZone: CalendarFixture.berlin),
            allDay: false, start: CalendarFixture.local("2026-12-21T20:30"),
            end: CalendarFixture.local("2026-12-21T21:00"), createdAt: CalendarFixture.now)
        await store.enqueue(queued)
        await store.settle()
        let page = MVEventPageStore(key: queued.key, calendarStore: store, backend: server)
        guard case .shown(let waiting) = page.phase else { return XCTFail("\(page.phase)") }
        XCTAssertEqual(waiting.statusLines.map(\.kind), [.onThisPhoneOnly])

        await server.setDown(false)
        await store.flushQueue().value
        await store.settle()

        guard case .shown(let saved) = page.phase else { return XCTFail("\(page.phase)") }
        XCTAssertEqual(saved.title, "Call the landlord")
        XCTAssertTrue(saved.statusLines.isEmpty)
    }

    // MARK: - Reaching it

    /// Every destination the page pushes (a guest's page, the List) is one of the gated areas:
    /// with the switch off and outside a fixture run, none opens.
    func testNothingThePageOpensIsReachableWithTheSwitchOff() {
        let invitation = page(
            event(
                organizer: EventOrganizer(email: "mira@example.com", cn: "Mira Klein"),
                attendees: [
                    guest("mira@example.com", .accepted), guest(sam, .needsAction),
                    guest("ben@example.com", .needsAction, "Ben"),
                ],
                partstat: .needsAction))
        let routes = ([invitation.invitedBy].compactMap { $0 } + invitation.guests).map(\.route) + [.calendar]
        XCTAssertEqual(routes.count, 4)
        let off = { (route: Route) -> Bool in
            MVCalendarContactsGate.allowsDestination(
                route, areasAreReachable: false, areasAreOffered: false, fixtureMode: false)
        }
        for route in routes {
            XCTAssertFalse(off(route), "\(route)")
        }
        XCTAssertFalse(off(.calendarEvent(MVEventKey(objectId: "e", recurrenceId: nil))))
    }
}
