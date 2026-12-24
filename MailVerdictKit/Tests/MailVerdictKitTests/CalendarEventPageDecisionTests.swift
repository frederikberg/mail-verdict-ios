import XCTest

@testable import MailVerdictKit

/// The event page where the person decides: who answered what, which events an answer is for,
/// what the buttons promise, and that an event never reads as deleted while it is being saved.
@MainActor
final class CalendarEventPageDecisionTests: XCTestCase {
    private let sam = "sam@example.com"

    private func event(
        location: String? = nil, end: String = "2026-12-21T16:30", organizer: EventOrganizer? = nil,
        attendees: [EventAttendee] = [], partstat: MVPartstat? = nil, rrule: String? = nil,
        recurrence: String? = nil, isException: Bool = false, status: MVEventStatus = .confirmed,
        readOnly: Bool = false, description: String? = nil, ownReply: OwnReply? = nil
    ) -> EventInstance {
        EventInstance(
            objectId: CalendarFixture.id(88), recurrenceId: recurrence, calendarId: CalendarFixture.work,
            uid: "88@example.com", summary: "Planning", dtstart: CalendarFixture.local("2026-12-21T15:30"),
            dtend: CalendarFixture.local(end), tz: "Europe/Berlin", allDay: false, location: location,
            description: description, status: status, sequence: 0, rrule: rrule, organizer: organizer,
            attendees: attendees, partstat: partstat, isRecurring: rrule != nil, isException: isException,
            pending: false, syncError: nil, ownReply: ownReply, sourceMessageId: nil, readOnly: readOnly,
            transparency: .opaque)
    }

    private func guest(_ email: String, _ partstat: MVPartstat, _ name: String? = nil) -> EventAttendee {
        EventAttendee(email: email, cn: name, partstat: partstat, role: .reqParticipant)
    }

    private func page(_ event: EventInstance, showsDeclined: Bool = false) -> MVEventPage {
        MVEventPage.build(
            MVEventPageInput(
                subject: .event(event), calendar: CalendarFixture.calendars()[1], ownAddress: sam,
                now: CalendarFixture.now, clock: CalendarFixture.clock, showsDeclined: showsDeclined))
    }

    private let mira = EventOrganizer(email: "mira@example.com", cn: "Mira Klein")

    // MARK: - Who answered what

    func testTheOrganizerCarriesNoAnswerAndIsNotCountedAmongTheGuests() async {
        let invitation = page(
            event(
                organizer: mira,
                attendees: [
                    guest("mira@example.com", .accepted, "Mira Klein"), guest("ben@example.com", .needsAction),
                    guest(sam, .needsAction, "Sam Berger"),
                ], partstat: .needsAction))
        XCTAssertNil(invitation.invitedBy?.answer, "the first answer on an invitation is never the organizer's")
        XCTAssertEqual(invitation.guests.first?.email, sam, "the person's own row comes first")
        XCTAssertEqual(invitation.guestsLine, "2 guests · 2 no answer")

        let own = page(
            event(
                organizer: EventOrganizer(email: sam, cn: "Sam Berger"),
                attendees: [
                    guest(sam, .accepted), guest("mira@example.com", .accepted), guest("ben@example.com", .tentative),
                ],
                partstat: .accepted))
        // On the person's own meeting the organizer stands apart, so the count heads exactly its
        // rows.
        XCTAssertEqual(own.organizedBy?.email, sam)
        XCTAssertEqual(own.organizedBy?.subtitle, "You")
        XCTAssertNil(own.invitedBy)
        XCTAssertEqual(own.guests.map(\.email), ["mira@example.com", "ben@example.com"])
        XCTAssertEqual(own.guestsLine, "2 guests · 1 accepted, 1 tentative")
    }

    // MARK: - Which events an answer is for

    func testAnAnswerIsForTheSeriesUnlessThePageShowsAnOccurrenceThatDiffers() async {
        let occurrence = event(
            organizer: mira, attendees: [guest(sam, .needsAction)], partstat: .needsAction, rrule: "FREQ=MONTHLY",
            recurrence: "20261221T143000Z")
        XCTAssertTrue(page(occurrence).answersWholeSeriesFirst)
        let differing = event(
            organizer: mira, attendees: [guest(sam, .needsAction)], partstat: .needsAction, rrule: "FREQ=MONTHLY",
            recurrence: "20261221T143000Z", isException: true)
        XCTAssertFalse(page(differing).answersWholeSeriesFirst)
    }

    // MARK: - What the buttons promise

    func testDirectionsAndATappablePlaceOnlyWhereThereIsSomewhereToGo() async {
        func routes(_ location: String) -> Bool {
            let built = page(event(location: location))
            // The button and the row agree: both, or neither.
            XCTAssertEqual(
                built.actions.contains { $0.title == "Directions" }, built.place?.directionsURL != nil, location)
            return built.place?.directionsURL != nil
        }
        XCTAssertTrue(routes("Praxis Dr. Weber\nTheaterstr. 12, Aachen"))
        XCTAssertTrue(routes("Theaterstr. 12, Aachen"))
        // A venue: one line, no house number, a town after the comma.
        XCTAssertTrue(routes("Haus Overbach, Jülich"))
        // Rooms, however written, have nowhere to route to: no button, and the row opens nothing.
        XCTAssertFalse(routes("Room Kopenhagen, 3rd floor"))
        XCTAssertFalse(routes("Room Oslo"))
        XCTAssertFalse(routes("Meeting room 4"))
        XCTAssertFalse(routes("Raum 2.14, 2. OG"))
        // The place itself is still shown, and copied on a long press.
        XCTAssertEqual(page(event(location: "Room Oslo")).place?.title, "Room Oslo")
    }

    func testAPlaceThatIsOnlyTheLinkOfAnUnnamedServiceIsJoined() async {
        let built = page(event(location: "https://talk.example.org/room/7f3a"))
        XCTAssertNil(built.place)
        XCTAssertEqual(built.actions.first, .join(url: "https://talk.example.org/room/7f3a", label: "Join video call"))
        // A service it knows keeps its own name.
        XCTAssertEqual(page(event(location: "https://zoom.us/j/1")).actions.first?.title, "Join Zoom meeting")
    }

    // MARK: - Reminders before answering

    /// The reminder of an invitation is chosen in the reply confirmation, as the line says: no Add
    /// or Change beside it, so nothing the person adds is later called "from the invitation".
    /// A declined event offers no reminder to add.
    func testAnInvitationOffersNoReminderButtonUntilItIsAnswered() async {
        let unanswered = page(event(organizer: mira, attendees: [guest(sam, .needsAction)], partstat: .needsAction))
        XCTAssertEqual(unanswered.reminders?.lines, ["No reminder yet"])
        XCTAssertEqual(unanswered.reminders?.note, "You choose one when you answer")
        XCTAssertNil(unanswered.reminders?.changeTitle)

        let accepted = page(event(organizer: mira, attendees: [guest(sam, .accepted)], partstat: .accepted))
        XCTAssertEqual(accepted.reminders?.changeTitle, "Add")

        let declined = page(event(organizer: mira, attendees: [guest(sam, .declined)], partstat: .declined))
        XCTAssertNil(declined.reminders)
    }

    // MARK: - Who an answer tells

    func testTheAnswerBarNamesWhoIsToldAndAsWhom() async {
        let bar = page(event(organizer: mira, attendees: [guest(sam, .needsAction)], partstat: .needsAction))
            .answerBar
        XCTAssertEqual(bar?.header, "Answer Mira Klein as sam@example.com")
        let answered = page(event(organizer: mira, attendees: [guest(sam, .accepted)], partstat: .accepted))
            .answerBar
        XCTAssertEqual(answered?.header, "Change your answer to Mira Klein")
    }

    /// The person's own row says what became of their reply, as the line under the bar does.
    func testTheOwnRowCarriesTheReplysState() async {
        let built = page(
            event(
                organizer: mira, attendees: [guest("ben@example.com", .accepted), guest(sam, .accepted)],
                partstat: .accepted))
        let notSent = MVAnswerStatus.make(
            event: event(
                organizer: mira, partstat: .accepted,
                ownReply: OwnReply(
                    partstat: .accepted, outboxId: UUID(), outboxStatus: "dead", error: nil,
                    updatedAt: CalendarFixture.now)),
            sending: false, silent: false, offline: false, ownAddress: sam, now: CalendarFixture.now,
            clock: CalendarFixture.clock)
        let marked = built.withReply(notSent).guests
        XCTAssertEqual(marked.first?.email, sam)
        XCTAssertEqual(marked.first?.replyNote, "not sent")
        XCTAssertEqual(marked.first?.replyNoteWarns, true)
        XCTAssertNil(marked.last?.replyNote, "only the person's own row")
    }

    func testAnInvitationNoAddressAnswersForSaysWhyItCannotBeAnswered() async {
        let unlinked = MVEventPage.build(
            MVEventPageInput(
                subject: .event(event(organizer: mira, attendees: [guest(sam, .needsAction)], partstat: .needsAction)),
                calendar: CalendarFixture.calendars()[1], ownAddress: nil, now: CalendarFixture.now,
                clock: CalendarFixture.clock))
        XCTAssertNil(unlinked.answerBar)
        XCTAssertTrue(unlinked.statusLines.contains { $0.kind == .cannotAnswer })
        XCTAssertNil(unlinked.reminders?.note, "no \"you choose one when you answer\" where nobody can")
    }

    func testTheOverlapSetsTheOverlappedEventsNamesApart() async {
        var overlapping = event(organizer: mira, attendees: [guest(sam, .needsAction)], partstat: .needsAction)
        overlapping = EventInstance(
            objectId: overlapping.objectId, recurrenceId: nil, calendarId: overlapping.calendarId,
            uid: overlapping.uid, summary: overlapping.summary, dtstart: overlapping.dtstart,
            dtend: overlapping.dtend, tz: overlapping.tz, allDay: false, location: nil, description: nil,
            status: .confirmed, sequence: 0, rrule: nil, organizer: mira, attendees: overlapping.attendees,
            partstat: .needsAction, isRecurring: false, isException: false, pending: false, syncError: nil,
            ownReply: nil, sourceMessageId: nil, readOnly: false, transparency: .opaque,
            overlaps: [
                EventOverlap(
                    objectId: CalendarFixture.id(3), recurrenceId: nil, summary: "Dentist",
                    start: CalendarFixture.local("2026-12-21T15:00"), end: CalendarFixture.local("2026-12-21T15:45"),
                    calendarId: CalendarFixture.personal)
            ])
        let line = page(overlapping).statusLines.first { $0.kind == .overlap }
        XCTAssertEqual(line?.emphasized, ["Dentist"])
        XCTAssertEqual(line?.lead.contains("Dentist"), true)
    }

    func testJoinIsTheFilledButtonOnlyUntilTheMeetingIsOver() async {
        let link = "Join: https://zoom.us/j/123"
        XCTAssertTrue(page(event(description: link)).joinIsProminent)
        XCTAssertFalse(page(event(end: "2026-12-21T13:00", description: link)).joinIsProminent)
    }

    // MARK: - Lines that can be acted on

    func testShowingDeclinedEventsCanBeTakenBackFromTheSameLine() async {
        let declined = event(organizer: mira, attendees: [guest(sam, .declined)], partstat: .declined)
        XCTAssertEqual(
            page(declined).statusLines.first { $0.kind == .declined }?.action, .showDeclined)
        XCTAssertEqual(
            page(declined, showsDeclined: true).statusLines.first { $0.kind == .declined }?.action, .hideDeclined)
    }

    /// Not told and not kept are one card about one answer, which does not repeat its lead; the
    /// line under the bar then adds nothing. That a declined event is hidden is its own grey line.
    func testTwoFactsAboutOneAnswerAreOneCard() async {
        let dead = OwnReply(partstat: .declined, outboxId: UUID(), outboxStatus: "dead", error: nil, updatedAt: Date())
        let troubled = EventInstance(
            objectId: CalendarFixture.id(88), recurrenceId: nil, calendarId: CalendarFixture.work, uid: "88",
            summary: "Planning", dtstart: CalendarFixture.local("2026-12-21T15:30"),
            dtend: CalendarFixture.local("2026-12-21T16:30"), tz: "Europe/Berlin", allDay: false, location: nil,
            description: nil, status: .confirmed, sequence: 0, rrule: nil, organizer: mira,
            attendees: [guest(sam, .declined)], partstat: .declined, isRecurring: false, isException: false,
            pending: false, syncError: "kept another version", ownReply: dead, sourceMessageId: nil, readOnly: false,
            transparency: .opaque)
        let built = page(troubled)
        XCTAssertNotNil(built.answerBar)
        let cards = built.statusLines.filter { [.changeNotKept, .answerNotSent].contains($0.kind) }
        XCTAssertEqual(cards.count, 1)
        XCTAssertEqual(cards.first?.lead, "You declined, but Mira Klein has not been told.")
        XCTAssertEqual(cards.first?.action, .sendAgain)
        XCTAssertFalse(cards.first?.text?.contains("not sent") == true, "the lead says it once")
        XCTAssertTrue(cards.first?.text?.contains("A change you made after answering was not kept") == true)
        let declinedLine = built.statusLines.first { $0.kind == .declined }
        XCTAssertEqual(declinedLine?.tone, .plain)
        XCTAssertEqual(declinedLine?.action, .showDeclined)
        let status = MVAnswerStatus.make(
            event: troubled, sending: false, silent: false, offline: false, ownAddress: sam, now: CalendarFixture.now,
            clock: CalendarFixture.clock)
        XCTAssertNotNil(status)
        XCTAssertNil(built.barStatus(status), "the card says it; the line under the bar does not repeat it")

        let onlyDeclined = page(event(organizer: mira, attendees: [guest(sam, .declined)], partstat: .declined))
        XCTAssertEqual(onlyDeclined.statusLines.first { $0.kind == .declined }?.lead, "You declined.")
        XCTAssertFalse(onlyDeclined.statusLines.contains(where: \.isAnswerCard))
    }

    func testAGuestIsNotToldAnOccurrenceDiffersAndReadOnlyIsSaidOnce() async {
        let differing = event(
            organizer: mira, attendees: [guest(sam, .accepted)], partstat: .accepted, rrule: "FREQ=WEEKLY",
            recurrence: "20261221T143000Z", isException: true)
        XCTAssertFalse(page(differing).statusLines.contains { $0.kind == .exception })
        let cancelled = event(organizer: mira, status: .cancelled, readOnly: true)
        XCTAssertTrue(page(cancelled).statusLines.contains { $0.kind == .cancelled })
        XCTAssertFalse(page(cancelled).statusLines.contains { $0.kind == .readOnly })
    }

    // MARK: - An event being saved never reads as deleted

    func testAnEventMadeOnThePhoneNeverReadsAsDeletedWhenTheServerAcceptsIt() async throws {
        let server = FakeCalendarServer(
            events: [], calendars: CalendarFixture.calendars(), timeZone: CalendarFixture.berlin)
        let storage = ProbingCalendarStorage()
        let store = MVCalendarStore(
            backend: server, storage: storage, clock: CalendarFixture.clock, now: { CalendarFixture.now },
            saveDelay: .milliseconds(1))
        // Today's months read, then the connection lost while the event is made.
        await store.load()
        await store.settle()
        await server.setDown(true)
        let times = CalendarTimeRules.createTimed(
            start: MVWallClock(CalendarFixture.local("2026-12-21T18:00"), in: CalendarFixture.berlin),
            end: MVWallClock(CalendarFixture.local("2026-12-21T19:00"), in: CalendarFixture.berlin),
            timeZone: CalendarFixture.berlin)
        let queued = MVQueuedEvent(
            uid: "made-here", calendarId: CalendarFixture.personal, summary: "Call the landlord", times: times,
            allDay: false, start: CalendarFixture.local("2026-12-21T18:00"),
            end: CalendarFixture.local("2026-12-21T19:00"), createdAt: CalendarFixture.now)
        await store.enqueue(queued)
        await store.settle()
        let page = MVEventPageStore(
            key: queued.key, calendarStore: store, backend: server, now: { CalendarFixture.now })
        storage.probe = { page.phase }

        await server.setDown(false)
        await store.flushQueue().value
        XCTAssertFalse(storage.phases.isEmpty, "the queue was written while the page was open")
        XCTAssertFalse(storage.phases.contains(.deleted), "never 'deleted' while the queue is written")
        guard case .shown = page.phase else { return XCTFail("the server's copy on the page") }
    }
}

/// A store's storage that records what a page shows each time the queue is written.
@MainActor
final class ProbingCalendarStorage: MVCalendarStorage {
    var probe: (@MainActor () -> MVEventPageStore.Phase)?
    private(set) var phases: [MVEventPageStore.Phase] = []
    private var queue: [MVQueuedEvent] = []

    nonisolated init() {}

    func loadCopy() async -> MVCalendarCopy? { nil }
    func saveCopy(_ copy: MVCalendarCopy) async {}
    func loadQueue() async -> [MVQueuedEvent] { queue }
    func saveQueue(_ queue: [MVQueuedEvent]) async {
        if let probe { phases.append(probe()) }
        self.queue = queue
    }
    func loadHeldDeletes() async -> [MVHeldDelete] { [] }
    func saveHeldDeletes(_ deletes: [MVHeldDelete]) async {}
    func discard() async {}
}
