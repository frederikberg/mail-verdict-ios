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
        readOnly: Bool = false, description: String? = nil
    ) -> EventInstance {
        EventInstance(
            objectId: CalendarFixture.id(88), recurrenceId: recurrence, calendarId: CalendarFixture.work,
            uid: "88@example.com", summary: "Planning", dtstart: CalendarFixture.local("2026-12-21T15:30"),
            dtend: CalendarFixture.local(end), tz: "Europe/Berlin", allDay: false, location: location,
            description: description, status: status, sequence: 0, rrule: rrule, organizer: organizer,
            attendees: attendees, partstat: partstat, isRecurring: rrule != nil, isException: isException,
            pending: false, syncError: nil, ownReply: nil, sourceMessageId: nil, readOnly: readOnly,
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
        XCTAssertNil(own.guests.first?.answer)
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

    func testDirectionsOnlyForAPlaceThatReadsAsAnAddress() async {
        XCTAssertFalse(
            page(event(location: "Room Kopenhagen, 3rd floor")).actions.contains { $0.title == "Directions" })
        XCTAssertTrue(
            page(event(location: "Praxis Dr. Weber\nTheaterstr. 12, Aachen")).actions.contains {
                $0.title == "Directions"
            })
        XCTAssertTrue(page(event(location: "Theaterstr. 12, Aachen")).actions.contains { $0.title == "Directions" })
        // The room alone still opens in the maps app from its row.
        XCTAssertNotNil(page(event(location: "Room Kopenhagen, 3rd floor")).place?.mapsURL)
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
    func discard() async {}
}
