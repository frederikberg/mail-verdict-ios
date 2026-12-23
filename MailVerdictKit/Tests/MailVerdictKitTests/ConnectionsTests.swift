import Foundation
import XCTest

@testable import MailVerdictKit

/// Where people and events lead from the mail screens, the composer and an assistant chat, and
/// that with the calendar and contacts switch off none of it shows.
final class ConnectionsTests: XCTestCase {
    private let on = MVConnections(areasAreReachable: true)
    private let off = MVConnections(areasAreReachable: false)

    private func chip(_ kind: AssistantChipKind, id: UUID = UUID(), dav: Bool = false, missing: Bool = false)
        throws -> AssistantChip
    {
        let json =
            #"{"kind":"\#(kind.rawValue)","id":"\#(id.uuidString)","label":"x","dav":\#(dav),"missing":\#(missing)}"#
        return try JSONDecoder.mvDefault.decode(AssistantChip.self, from: Data(json.utf8))
    }

    func testWithTheAreasUnreachableNothingLeadsToTheirPages() throws {
        XCTAssertNil(off.person(written: "Lena Hofmann <lena@example.com>"))
        XCTAssertNil(off.person(contactId: UUID()))
        XCTAssertNil(off.event(objectId: UUID(), recurrenceId: nil))
        for target in [try chip(.event), try chip(.contact), try chip(.account, dav: true)] {
            XCTAssertNil(off.route(for: target), "\(target.kind)")
        }
    }

    func testAnAddressAsAHeaderWritesItLeadsToThatPerson() throws {
        let named = try XCTUnwrap(on.person(written: "\"Hofmann, Lena\" <Lena@Example.com>"))
        XCTAssertEqual(named.title, "Show Hofmann, Lena")
        XCTAssertEqual(named.ref, .address(email: "Lena@Example.com", name: "Hofmann, Lena"))

        let bare = try XCTUnwrap(on.person(written: "lena@example.com"))
        XCTAssertEqual(bare.title, "Show lena@example.com")
        XCTAssertEqual(bare.ref, .address(email: "lena@example.com", name: nil))

        XCTAssertNil(on.person(written: "undisclosed-recipients:;"), "no address, no page")
    }

    func testAnAssistantChipOpensItsPageAndOtherChipsKeepTheirOwnTarget() throws {
        let eventId = UUID()
        XCTAssertEqual(
            on.route(for: try chip(.event, id: eventId)),
            .calendarEvent(MVEventKey(objectId: eventId.uuidString.lowercased(), recurrenceId: nil)))
        let contactId = UUID()
        XCTAssertEqual(on.route(for: try chip(.contact, id: contactId)), .person(.contact(contactId)))
        XCTAssertEqual(on.route(for: try chip(.account, dav: true)), .calendarServers)
        XCTAssertNil(on.route(for: try chip(.account)), "a mail account keeps its own screen")
        XCTAssertNil(on.route(for: try chip(.contact, missing: true)), "a chip of something gone opens nothing")
    }

    func testANewEventFromAMailIsTitledByItsSubjectWithoutReplyMarks() {
        let id = UUID()
        let request = MVNewEventRequest.from(subject: "Re: AW:Fwd:  Climbing on Saturday?", messageId: id)
        XCTAssertEqual(request.title, "Climbing on Saturday?")
        XCTAssertEqual(request.sourceMessageId, id)
        XCTAssertEqual(
            MVNewEventRequest.from(subject: "Regarding: the roof", messageId: id).title, "Regarding: the roof")
        XCTAssertNil(MVNewEventRequest.from(subject: "Re:", messageId: id).title)
    }

    // MARK: The reader's Options

    private func readerContext(glacier: Bool = false, areas: Bool, newEvent: Bool = false) -> MVMessageContext {
        MVMessageContext(
            surface: .readerOptionsMenu, source: .list, isRead: true, isStarred: false, isInTrash: false,
            isInJunk: false, isInGlacier: glacier, offersCalendarAndContacts: areas, offersNewEvent: newEvent)
    }

    private func all(_ context: MVMessageContext) -> [MVMessageUIAction] {
        MessageActionSet.actions(for: context).flatMap(\.actions)
    }

    func testTheOptionsMenuGainsItsTwoLinesOnlyWithTheAreasAndChangesNothingElse() {
        let added: Set<String> = [
            "\(MVMessageUIAction.addToContactsWithAssistant)", "\(MVMessageUIAction.newEventFromMail)",
        ]
        let today = all(readerContext(areas: false, newEvent: true))
        XCTAssertFalse(today.contains(.addToContactsWithAssistant))
        XCTAssertFalse(today.contains(.newEventFromMail), "no area, no new event, whatever the calendar can do")

        let withAreas = all(readerContext(areas: true, newEvent: true))
        XCTAssertTrue(withAreas.contains(.addToContactsWithAssistant))
        XCTAssertTrue(withAreas.contains(.newEventFromMail))
        XCTAssertEqual(withAreas.filter { !added.contains("\($0)") }, today, "every other line stays as it was")

        XCTAssertFalse(all(readerContext(areas: true)).contains(.newEventFromMail), "never without the quick sheet")
        XCTAssertFalse(
            all(readerContext(glacier: true, areas: true)).contains(.addToContactsWithAssistant),
            "the assistant cannot read a glaciered mail")
        XCTAssertEqual(MVMessageUIAction.addToContactsWithAssistant.assistantIntent?.rawValue, "add_to_contacts")
    }
}

/// The calendar and contacts shortcuts.
@MainActor
final class AreaShortcutTests: XCTestCase {
    private var suiteNames: [String] = []

    override func tearDown() async throws {
        for name in suiteNames { UserDefaults().removePersistentDomain(forName: name) }
        suiteNames = []
    }

    private func makeShell(on: Bool, servers: Bool) -> MVShell {
        let name = "area-shortcut-tests-\(UUID().uuidString)"
        suiteNames.append(name)
        let shell = MVShell(defaults: UserDefaults(suiteName: name)!)
        _ = shell.serverAnswered(features: on ? ["calendar_contacts"] : [], path: [])
        _ = shell.serversChanged(hasCalendarServer: servers, path: [])
        return shell
    }

    func testWithoutTheAreasACalendarOrContactsShortcutChangesNothing() async {
        for (on, servers) in [(false, true), (false, false), (true, false)] {
            let shell = makeShell(on: on, servers: servers)
            for target in [MVShortcutTarget.newEvent, .openCalendar, .newContact] {
                XCTAssertNil(shell.landInArea(target), "\(target) switch \(on) servers \(servers)")
                XCTAssertEqual(shell.shownArea, .mail)
                XCTAssertNil(shell.request)
            }
        }
    }

    func testAShortcutOpensItsAreaAndAsksForTheCreateSheetWhereItMakesSomething() async {
        let shell = makeShell(on: true, servers: true)
        XCTAssertEqual(shell.landInArea(.newContact), [])
        XCTAssertEqual(shell.shownArea, .contacts)
        XCTAssertEqual(shell.request?.kind, .create)
        XCTAssertEqual(shell.request?.area, .contacts)

        XCTAssertEqual(shell.landInArea(.openCalendar), [])
        XCTAssertEqual(shell.shownArea, .calendar)
        XCTAssertNil(shell.request, "opening the calendar asks for nothing")

        XCTAssertEqual(shell.landInArea(.newEvent), [])
        XCTAssertEqual(shell.request?.kind, .create)
        XCTAssertEqual(shell.request?.area, .calendar)

        XCTAssertNil(shell.landInArea(.newMessage), "a mail shortcut lands the way it always did")
    }

    /// The two shortcuts are listed for everyone: where the areas do not show, a run of one opens
    /// the set-up page or says why, never a page the app does not draw.
    func testWhereTheAreasDoNotShowAShortcutSetsThemUpOrSaysWhy() async {
        guard case .notice(let words)? = makeShell(on: false, servers: true).areaShortcutFallback else {
            return XCTFail("a server without the areas says so")
        }
        XCTAssertFalse(words.isEmpty)

        let withoutServer = makeShell(on: true, servers: false)
        XCTAssertEqual(withoutServer.areaShortcutFallback, .path([.calendarSetup]))
        XCTAssertTrue(withoutServer.allows(.calendarSetup, fixtureMode: false), "the set-up page draws")

        let name = "area-shortcut-tests-\(UUID().uuidString)"
        suiteNames.append(name)
        let unknown = MVShell(defaults: UserDefaults(suiteName: name)!)
        _ = unknown.serverAnswered(features: ["calendar_contacts"], path: [])
        XCTAssertNil(unknown.areaShortcutFallback, "nothing while the calendar servers are not known yet")
    }
}

/// "Events with Lena" on a person's page.
@MainActor
final class PersonEventsTests: XCTestCase {
    /// Monday 21 December 2026, 14:02 UTC.
    private let now = Date(timeIntervalSince1970: 1_797_861_720)
    private let clock = MVCalendarClock(timeZone: TimeZone(identifier: "UTC")!, uses24Hour: true, firstWeekday: .monday)

    private actor FakeEvents: MVPersonEventsBackend {
        var hits: [EventSearchHit] = []
        var calendarList: [MVCalendar] = []
        var fails = false
        private(set) var asked: [[String]] = []

        func set(_ hits: [EventSearchHit], calendars: [MVCalendar] = [], fails: Bool = false) {
            self.hits = hits
            calendarList = calendars
            self.fails = fails
        }

        func events(with addresses: [String], limit: Int, timeZone: TimeZone) async throws -> EventSearchResponse {
            asked.append(addresses)
            if fails { throw MVError.detail("Internal Server Error", statusCode: 500) }
            return EventSearchResponse(hits: hits)
        }

        func calendars() async throws -> [MVCalendar] { calendarList }
    }

    private func hit(
        _ summary: String, hoursFromNow: Double, minutes: Double = 60, place: String? = nil, upcoming: Bool = true,
        status: MVEventStatus = .confirmed, partstat: MVPartstat? = .accepted, hidden: Bool = false,
        calendarId: UUID = UUID()
    ) -> EventSearchHit {
        let start = now.addingTimeInterval(hoursFromNow * 3600)
        return EventSearchHit(
            objectId: UUID(), recurrenceId: nil, calendarId: calendarId, uid: UUID().uuidString, summary: summary,
            dtstart: start, dtend: start.addingTimeInterval(minutes * 60), tz: "UTC", allDay: false, location: place,
            status: status, rrule: nil, isRecurring: false, organizer: nil, partstat: partstat, upcoming: upcoming,
            calendarHidden: hidden, match: EventSearchMatch(field: "guest", text: "Lena <lena@example.com>"))
    }

    private func person(_ events: FakeEvents?, emails: [String] = ["lena@example.com", "Lena@Work.example"]) async
        -> MVPersonStore
    {
        let lena = ContactsTestData.contact(1, "Lena Hofmann", emails: emails)
        let server = FakeContactsServer([lena])
        let contacts = MVContactsStore(backend: server, storage: MVMemoryContactsCopy(), saveDelay: .milliseconds(1))
        await contacts.refresh()
        return MVPersonStore(
            ref: .contact(lena.id), contacts: contacts, backend: server, eventsBackend: events, now: { [now] in now },
            clock: clock)
    }

    func testThePageListsTheNextEventsWithThePersonAndNothingTheyWillNotAttend() async {
        let events = FakeEvents()
        await events.set([
            hit("Lunch", hoursFromNow: 22.5, place: "Pizzeria Roma"),
            hit("Cancelled call", hoursFromNow: 23, status: .cancelled),
            hit("Declined drinks", hoursFromNow: 24, partstat: .declined),
            hit("In a hidden calendar", hoursFromNow: 25, hidden: true),
            hit("Climbing", hoursFromNow: 116, place: "Kletterhalle Aachen"),
            hit("Design review", hoursFromNow: 200),
            hit("Fourth one", hoursFromNow: 300),
            hit("Last week", hoursFromNow: -150, upcoming: false),
        ])
        let page = await person(events)

        await page.load()

        let asked = await events.asked
        XCTAssertEqual(asked, [["lena@example.com", "lena@work.example"]], "every address of the person, once")
        guard case .loaded(let rows) = page.events else {
            return XCTFail("events never loaded: \(String(describing: page.events))")
        }
        XCTAssertEqual(rows.map(\.title), ["Lunch", "Climbing", "Design review"])
        XCTAssertEqual(rows.first?.detail, "Tomorrow, 12:32 · Pizzeria Roma")
        XCTAssertEqual(rows[1].detail, "Sat 26 Dec, 10:02 · Kletterhalle Aachen")
    }

    func testAnEventUnderWayAndAnAllDayEventSayWhenTheyAre() async {
        let running = hit("Standup", hoursFromNow: -0.25, minutes: 30)
        XCTAssertEqual(MVPersonEvents.when(running, now: now, clock: clock), "Now, until 14:17")
        let day = Date(timeIntervalSince1970: 1_797_897_600)  // 22 December 2026, 00:00 UTC
        let allDay = EventSearchHit(
            objectId: UUID(), recurrenceId: nil, calendarId: UUID(), uid: "u", summary: "Trip", dtstart: day,
            dtend: day.addingTimeInterval(2 * 86400), tz: nil, allDay: true, location: nil, status: .confirmed,
            rrule: nil, isRecurring: false, organizer: nil, partstat: nil, upcoming: true, calendarHidden: false,
            match: EventSearchMatch(field: "organizer", text: "Lena"))
        XCTAssertEqual(MVPersonEvents.when(allDay, now: now, clock: clock), "Tomorrow, all day")
    }

    func testAFailedReadSaysSoAndAPageWithoutTheSectionReadsNothing() async {
        let events = FakeEvents()
        await events.set([], fails: true)
        let failing = await person(events)
        await failing.load()
        XCTAssertEqual(failing.events, .failed)

        let without = await person(nil)
        await without.load()
        XCTAssertNil(without.events)

        let noAddress = await person(FakeEvents(), emails: [])
        await noAddress.load()
        XCTAssertEqual(noAddress.events, .loaded([]))
    }

    /// A mail row opens the reader paging through the search it was found in, and "All mail with"
    /// opens the search of the address the mail was found under: from and to, never what was
    /// searched last, and never an address with no mail.
    func testMailRowsAndAllMailOpenThePersonsMailSearch() async {
        let lena = ContactsTestData.contact(1, "Lena Hofmann", emails: ["lena@example.com", "lena@work.example"])
        let server = FakeContactsServer([lena])
        let work = SearchResult(
            id: UUID(), accountId: UUID(), folderId: UUID(), threadId: UUID(), subject: "Design review",
            fromAddr: "lena@work.example", toAddrs: nil, receivedAt: now, snippet: "", mirroredAt: now)
        await server.setMail(
            SearchResponse(results: [work], hasMore: false, nextCursor: nil, query: "", total: 1),
            for: "lena@work.example")
        let contacts = MVContactsStore(backend: server, storage: MVMemoryContactsCopy(), saveDelay: .milliseconds(1))
        await contacts.refresh()
        let page = MVPersonStore(ref: .contact(lena.id), contacts: contacts, backend: server, now: { [now] in now })

        await page.load()

        guard case .loaded(let rows, _) = page.mail else { return XCTFail("mail never loaded") }
        let search = SearchContext(mode: .text, query: "lena@work.example", fields: [.from, .to])
        XCTAssertEqual(rows.first?.reader, ReaderContext(source: .search(search), messageId: work.id))
        XCTAssertEqual(page.allMail.map(\.search), [search])
    }
}
