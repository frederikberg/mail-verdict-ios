import XCTest

@testable import MailVerdictKit

/// An invitations server whose reads can be held after they were made (an answer that left before
/// a write), whose writes can be held or refused, and which can be taken down.
actor HeldInvitationsServer: MVInvitationsBackend {
    var items: [InvitationItem]
    var isDown = false
    var refusal: Error?
    private(set) var reads = 0
    private(set) var writes: [([String], Bool)] = []
    private var holdsReads = false
    private var heldReads: [CheckedContinuation<Void, Never>] = []
    private var holdsWrites = false
    private var heldWrites: [CheckedContinuation<Void, Never>] = []

    init(_ items: [InvitationItem]) { self.items = items }

    func setDown(_ down: Bool) { isDown = down }
    func setRefusal(_ error: Error?) { refusal = error }
    func setItems(_ items: [InvitationItem]) { self.items = items }
    func holdReads() { holdsReads = true }
    func holdWrites() { holdsWrites = true }
    var waitingReads: Int { heldReads.count }
    var waitingWrites: Int { heldWrites.count }

    /// Lets the oldest held read answer; later reads stay held.
    func releaseOneRead() {
        guard !heldReads.isEmpty else { return }
        heldReads.removeFirst().resume()
    }

    func releaseReads() {
        holdsReads = false
        for read in heldReads { read.resume() }
        heldReads = []
    }

    func releaseWrites() {
        holdsWrites = false
        for write in heldWrites { write.resume() }
        heldWrites = []
    }

    private var counted: Int { items.filter { !$0.setAside && !$0.fromSpam }.count }

    func invitations() async throws -> InvitationListResponse {
        reads += 1
        if isDown { throw URLError(.notConnectedToInternet) }
        let answer = InvitationListResponse(items: items, count: counted)
        if holdsReads { await withCheckedContinuation { heldReads.append($0) } }
        return answer
    }

    func setInvitationsAside(_ keys: [String], setAside: Bool) async throws -> Int {
        writes.append((keys, setAside))
        if holdsWrites { await withCheckedContinuation { heldWrites.append($0) } }
        if isDown { throw URLError(.notConnectedToInternet) }
        if let refusal { throw refusal }
        items = items.map { keys.contains($0.item) ? $0.withSetAside(setAside) : $0 }
        return counted
    }

    func importInvitation(messageId: UUID, _ request: ImportInvitationRequest) async throws -> Invitation {
        if isDown { throw URLError(.notConnectedToInternet) }
        if let refusal { throw refusal }
        items.removeAll { $0.messageId == messageId }
        return Invitation(
            messageId: messageId, method: .request, status: .imported, uid: "x", summary: "x", dtstart: Date(),
            dtend: Date(), allDay: false, location: nil, organizer: nil, ownAddress: nil, sequence: 0,
            calendarId: request.calendarId, calendarName: nil, objectId: nil, error: nil, ownReply: nil, fromAddr: nil)
    }
}

@MainActor
final class CalendarInvitationsListTests: XCTestCase {
    private let now = CalendarFixture.now

    private func answer(_ n: Int, _ summary: String, setAside: Bool = false, spam: Bool = false) -> InvitationItem {
        InvitationItem(
            item: "event:\(CalendarFixture.id(n).uuidString.lowercased())", kind: .needsAnswer, uid: "\(n)",
            summary: summary, start: now.addingTimeInterval(Double(n) * 3600),
            end: now.addingTimeInterval(Double(n) * 3600 + 1800),
            organizer: EventOrganizer(email: "mira@example.com", cn: "Mira Klein"), objectId: CalendarFixture.id(n),
            calendarId: CalendarFixture.work, setAside: setAside, fromSpam: spam)
    }

    private var mixed: [InvitationItem] {
        [
            answer(1, "Planning"), answer(2, "Housewarming"), answer(3, "Demo", setAside: true),
            answer(4, "Webinar", spam: true),
            InvitationItem(
                item: "mail:a:INBOX:1", kind: .pendingReview, status: "pending_review",
                messageId: CalendarFixture.id(50),
                method: "REQUEST", uid: "m1", summary: "Offsite", start: now.addingTimeInterval(86400 * 3),
                end: now.addingTimeInterval(86400 * 3 + 3600), oldStart: now.addingTimeInterval(86400 * 2),
                oldEnd: now.addingTimeInterval(86400 * 2 + 3600),
                organizer: EventOrganizer(email: "ada@example.org", cn: "Ada"), fromAddr: "ada@example.org",
                objectId: CalendarFixture.id(60), calendarId: CalendarFixture.work),
        ]
    }

    private func made(_ server: HeldInvitationsServer, storage: MVInvitationsStorage = MVMemoryInvitationsStorage())
        -> (MVInvitationsStore, MVCalendarStore)
    {
        let calendarServer = FakeCalendarServer(
            events: [], calendars: CalendarFixture.calendars(), timeZone: CalendarFixture.berlin)
        let calendar = MVCalendarStore(
            backend: calendarServer, storage: MVMemoryCalendarStorage(), clock: CalendarFixture.clock,
            now: { [now] in now })
        let store = MVInvitationsStore(backend: server, storage: storage, now: { [now] in now })
        store.countChanged = { calendar.takeInvitationCount($0) }
        return (store, calendar)
    }

    private func sections(_ store: MVInvitationsStore) -> MVInvitationSections {
        MVInvitationsList.sections(
            store.items, calendars: CalendarFixture.calendars(), places: [:], now: now, clock: CalendarFixture.clock)
    }

    private func until(_ condition: @MainActor () async -> Bool) async {
        for _ in 0..<200 {
            if await condition() { return }
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    /// The number on the line and the tab is the number of rows opening the list shows: set-aside
    /// and spam items are listed but not counted.
    func testTheCountIsTheRowsTheListShowsAndReachesTheBadge() async {
        let (store, calendar) = made(HeldInvitationsServer(mixed))
        await store.load()
        let drawn = sections(store)
        XCTAssertEqual(drawn.waiting.count + drawn.changed.count + drawn.unfiled.count, 3)
        XCTAssertEqual(store.count, drawn.count)
        XCTAssertEqual(calendar.invitationCount, drawn.count)
        XCTAssertEqual(drawn.setAside.map(\.title), ["Demo"])
        XCTAssertEqual(drawn.spam.map(\.title), ["Webinar"])
        XCTAssertNil(drawn.spam.first?.aside, "a spam row is not counted, so there is nothing to set aside")
    }

    /// "Not now" moves the row at once, before the server answered; the message carries the
    /// server's count; Undo brings it back through the same route and the count follows.
    func testNotNowLeavesTheCountAtOnceAndUndoBringsItBack() async {
        let server = HeldInvitationsServer(mixed)
        let (store, calendar) = made(server)
        await store.load()
        let planning = store.items[0]
        await server.holdWrites()
        let pending = Task { await store.setAside(planning) }
        await until { await server.waitingWrites == 1 }
        XCTAssertEqual(store.count, 2, "the row left before the server answered")
        XCTAssertEqual(calendar.invitationCount, 2)
        XCTAssertTrue(sections(store).setAside.contains { $0.title == "Planning" })
        await server.releaseWrites()
        let change = await pending.value
        XCTAssertFalse(change.failed)
        XCTAssertTrue(change.message.contains("2 still wait"), change.message)
        XCTAssertNotNil(change.undo)

        let undone = await store.undo(change)
        XCTAssertEqual(undone?.failed, false)
        XCTAssertEqual(store.count, 3)
        XCTAssertEqual(calendar.invitationCount, 3)
        let writes = await server.writes
        XCTAssertEqual(writes.map(\.1), [true, false])
        XCTAssertEqual(writes.map(\.0), [[planning.item], [planning.item]])
    }

    /// A refused "Not now" puts the row back and says what the server said and where the row is.
    func testARefusedNotNowPutsTheRowBackAndSaysSo() async {
        let server = HeldInvitationsServer(mixed)
        let (store, calendar) = made(server)
        await store.load()
        await server.setRefusal(MVError.detail("Event not found", statusCode: 404))
        let change = await store.setAside(store.items[1])
        XCTAssertTrue(change.failed)
        XCTAssertNil(change.undo)
        XCTAssertTrue(change.message.contains("Event not found"), change.message)
        XCTAssertTrue(change.message.contains("still in the list"), change.message)
        XCTAssertEqual(store.count, 3)
        XCTAssertEqual(calendar.invitationCount, 3)
    }

    /// A read that left the server before "Not now" landed never draws the row back.
    func testAReadFromBeforeAWriteIsNotAppliedOverIt() async {
        let server = HeldInvitationsServer(mixed)
        let (store, _) = made(server)
        await store.load()
        await server.holdReads()
        let reading = Task { await store.refresh() }
        await until { await server.waitingReads == 1 }
        let change = await store.setAside(store.items[0])
        XCTAssertFalse(change.failed)
        // The answer that left before the write arrives; the read after the write is held.
        let readsBefore = await server.reads
        await server.releaseOneRead()
        await until {
            let reads = await server.reads
            let waiting = await server.waitingReads
            return reads == readsBefore + 1 && waiting == 1
        }
        XCTAssertTrue(store.items[0].setAside, "the older answer drew the row back")
        XCTAssertEqual(store.count, 2)
        await server.releaseReads()
        await reading.value
        XCTAssertTrue(store.items[0].setAside)
    }

    /// A change of what waits, announced live (another device, an answer elsewhere), is read again
    /// and the count follows.
    func testALiveChangeReadsTheListAgain() async {
        let server = HeldInvitationsServer(mixed)
        let (store, calendar) = made(server)
        await store.load()
        await server.setItems(Array(mixed.dropFirst()))
        store.apply([.calendarInvitationsChanged(count: 2)])
        await until { store.count == 2 }
        XCTAssertEqual(store.count, 2)
        XCTAssertEqual(calendar.invitationCount, 2)
        await server.setItems(Array(mixed.dropFirst(2)))
        store.apply([.calendarObjectChanged(MVCalendarObjectChange(objectId: nil, calendarId: nil, op: "update"))])
        await until { store.count == 1 }
        XCTAssertEqual(calendar.invitationCount, 1)
    }

    /// Offline the list is the copy on the phone, said as such; "Not now" sends nothing and says so.
    /// Without a copy the list says it cannot be read.
    func testOfflineTheCopyShowsAndNothingIsSent() async {
        let server = HeldInvitationsServer(mixed)
        await server.setDown(true)
        let saved = now.addingTimeInterval(-3600)
        let (store, calendar) = made(
            server, storage: MVMemoryInvitationsStorage(copy: MVInvitationsCopy(items: mixed, savedAt: saved)))
        await store.load()
        XCTAssertEqual(store.phase, .shown)
        XCTAssertTrue(store.isOffline)
        XCTAssertEqual(store.savedAt, saved)
        XCTAssertEqual(calendar.invitationCount, 3)
        let change = await store.setAside(store.items[0])
        XCTAssertTrue(change.failed)
        XCTAssertTrue(change.message.contains("needs a connection"), change.message)
        let writes = await server.writes
        XCTAssertTrue(writes.isEmpty)
        XCTAssertEqual(store.count, 3)

        let (empty, _) = made(server)
        await empty.load()
        XCTAssertEqual(empty.phase, .unavailable(.unreachable))
    }

    /// A notification about one invitation opens the list on its row, found by its mail, also
    /// when the row is set aside; the row is named once the list has it, not before.
    func testTheListOpensOnTheRowANotificationNamed() async {
        let (store, _) = made(HeldInvitationsServer(mixed))
        store.reveal(.message(CalendarFixture.id(50)))
        XCTAssertNil(store.targetRow, "nothing is read yet")
        await store.load()
        XCTAssertEqual(store.targetRow?.item, "mail:a:INBOX:1")
        store.targetShown()
        XCTAssertNil(store.targetRow)
        store.reveal(.item(mixed[2].item))
        XCTAssertEqual(store.targetRow?.setAside, true)
    }

    /// A notification's invitation the server no longer lists (answered elsewhere before the tap)
    /// is dropped by the read that lacks it, so no later open of the list jumps to it.
    func testATargetNoReadHoldsIsDropped() async {
        let (store, _) = made(HeldInvitationsServer(mixed))
        store.reveal(.item("mail:gone:INBOX:9"))
        await store.load()
        XCTAssertNil(store.target)
    }

    /// The line and the badge follow the list after every read, also when another source (the
    /// count route, a live event) moved the calendar's number while the list's own stayed.
    func testEveryReadOfTheListTellsTheCalendarItsCount() async {
        let (store, calendar) = made(HeldInvitationsServer(mixed))
        await store.load()
        XCTAssertEqual(calendar.invitationCount, 3)
        calendar.takeInvitationCount(4)
        await store.refresh()
        XCTAssertEqual(calendar.invitationCount, 3)
    }

    /// An answer given in the list takes its row away when the confirmation closes, before the
    /// server's next list arrives; that list decides what still waits.
    func testAnAnswerTakesItsRowAwayAtOnceAndTheNextReadDecides() async {
        let server = HeldInvitationsServer(mixed)
        let (store, calendar) = made(server)
        await store.load()
        let planning = store.items[0]
        await server.holdReads()
        let answering = Task { await store.answered(planning) }
        await until { await server.waitingReads == 1 }
        XCTAssertFalse(store.items.contains { $0.item == planning.item }, "the answered row left at once")
        XCTAssertEqual(calendar.invitationCount, 2)
        // Answered for one occurrence only: the series still waits, and the server's list says so.
        await server.releaseReads()
        await answering.value
        XCTAssertTrue(store.items.contains { $0.item == planning.item })
        XCTAssertEqual(calendar.invitationCount, 3)
    }

    /// "Bring all back" returns every item set aside at once, and is undone together.
    func testEverythingSetAsideComesBackAtOnce() async {
        let server = HeldInvitationsServer(mixed)
        let (store, _) = made(server)
        await store.load()
        _ = await store.setAllAside()
        XCTAssertEqual(store.count, 0)
        let back = await store.bringAllBack()
        XCTAssertEqual(store.count, 4, "the three set aside together and the one set aside before")
        XCTAssertTrue(store.setAsideItems.isEmpty)
        XCTAssertEqual(back?.failed, false)
        XCTAssertNotNil(back?.undo)
    }

    /// A waiting row says when, how it repeats and where, then from whom on a line of its own; one
    /// today says how soon, as the event's page does.
    func testAWaitingRowSaysWhereAndFromWhomAndHowSoon() {
        let item = InvitationItem(
            item: "event:x", kind: .needsAnswer, uid: "x", summary: "Planning", start: now.addingTimeInterval(5280),
            end: now.addingTimeInterval(8880), organizer: EventOrganizer(email: "mira@example.com", cn: "Mira Klein"),
            objectId: CalendarFixture.id(70), calendarId: CalendarFixture.work, rrule: "FREQ=MONTHLY;INTERVAL=3")
        let row = MVInvitationsList.sections(
            [item], calendars: CalendarFixture.calendars(), places: [CalendarFixture.id(70): "Lothringerstr. 61"],
            now: now, clock: CalendarFixture.clock
        ).waiting[0]
        let second = row.lines[1].text
        XCTAssertTrue(second.contains("Lothringerstr. 61"), second)
        XCTAssertFalse(second.contains("from"), second)
        XCTAssertEqual(row.lines[2].text, "from Mira Klein")
        XCTAssertEqual(row.pill?.tone, .soon)
    }

    /// A server without the list is said to be one; no count is invented for the badge.
    func testAServerWithoutTheListGivesNoCount() async {
        actor Old: MVInvitationsBackend {
            func invitations() async throws -> InvitationListResponse {
                throw MVError.detail("Not Found", statusCode: 404)
            }
            func setInvitationsAside(_ items: [String], setAside: Bool) async throws -> Int { 0 }
            func importInvitation(messageId: UUID, _ request: ImportInvitationRequest) async throws -> Invitation {
                throw MVError.detail("Not Found", statusCode: 404)
            }
        }
        let store = MVInvitationsStore(backend: Old(), storage: MVMemoryInvitationsStorage())
        var told: [Int] = []
        store.countChanged = { told.append($0) }
        await store.load()
        XCTAssertTrue(store.isUnsupported)
        XCTAssertTrue(told.isEmpty)
    }

    /// A change mailed by someone else than the organizer it names says both, before it is applied.
    func testAChangeFromAnotherSenderThanItsOrganizerSaysBoth() async {
        let forged = InvitationItem(
            item: "mail:a:INBOX:2", kind: .pendingReview, status: "pending_review", messageId: CalendarFixture.id(51),
            method: "REQUEST", uid: "m2", summary: "Board meeting", start: now.addingTimeInterval(86400),
            end: now.addingTimeInterval(90000), oldStart: now, oldEnd: now.addingTimeInterval(3600),
            organizer: EventOrganizer(email: "ceo@example.com", cn: "CEO"), fromAddr: "someone@evil.example",
            objectId: CalendarFixture.id(61), calendarId: CalendarFixture.work)
        let row = MVInvitationsList.row(
            forged, calendars: CalendarFixture.calendars(), now: now, clock: CalendarFixture.clock)
        let text = row.lines.map(\.text).joined(separator: " ")
        XCTAssertTrue(text.contains("someone@evil.example"), text)
        XCTAssertTrue(text.contains("ceo@example.com"), text)
        XCTAssertEqual(
            row.opens, .event(MVEventKey(objectId: CalendarFixture.id(61).uuidString.lowercased(), recurrenceId: nil)))
    }

    /// The mail's sender comes as a header: the organizer's own mail is no forward, and a real
    /// forward names its sender by name, never in the raw `"Name" <address>` form.
    func testAnInvitationNamesItsSenderByNameAndSaysForwardedOnlyWhenSomeoneElseSentIt() {
        func row(from: String) -> MVInvitationRow {
            let item = InvitationItem(
                item: "mail:a:INBOX:3", kind: .unfiled, status: "unlinked", messageId: CalendarFixture.id(52),
                method: "REQUEST", uid: "m3", summary: "Design review", start: now.addingTimeInterval(86400),
                end: now.addingTimeInterval(90000),
                organizer: EventOrganizer(email: "dana.whitfield@example.org", cn: "Dana Whitfield"), fromAddr: from)
            return MVInvitationsList.row(
                item, calendars: CalendarFixture.calendars(), now: now, clock: CalendarFixture.clock)
        }
        let own = row(from: "\"Dana Whitfield\" <Dana.Whitfield@example.org>").lines.map(\.text)
        XCTAssertEqual(own.count, 2, "\(own)")
        XCTAssertEqual(own[1], "from Dana Whitfield")
        let forwarded = row(from: "\"Ben Fischer\" <ben@example.com>").lines.map(\.text)
        XCTAssertEqual(forwarded.last, "Forwarded by Ben Fischer")
        XCTAssertEqual(row(from: "<ben@example.com>").lines.last?.text, "Forwarded by ben@example.com")
    }

    /// The fixture run's list counts what the calendar's fixture server puts on the line, so the
    /// pictures never show a count that disagrees with its list.
    func testTheFixtureListCountsWhatTheFixtureLineSays() async throws {
        let items = MVCalendarListsFixtures.invitations(now: now)
        let drawn = MVInvitationsList.sections(
            items, calendars: [], places: [:], now: now, clock: CalendarFixture.clock)
        let line = try await MVCalendarFixtureBackend(behaviour: .answering, now: now).openInvitationCount()
        XCTAssertEqual(drawn.count, line)
        XCTAssertEqual(drawn.setAside.count, 2)
        XCTAssertEqual(drawn.spam.count, 1)
    }
}
