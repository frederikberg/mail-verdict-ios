import XCTest

@testable import MailVerdictKit

/// A server holding an address book, paged by offset the way `GET /contacts` pages today, that a
/// test can make fail on a chosen page, hold a page until released, and change between reads.
actor FakeContactsServer: MVContactsBackend {
    var book: [ContactResponse]
    var groups: [ContactGroupOut] = []
    var books: [AddressbookSummaryResponse] = []
    /// The cursor of every page asked for, in order.
    private(set) var cursorsAsked: [String?] = []
    private(set) var contactReads: [UUID] = []
    /// Page requests at this cursor fail as an unreachable server.
    var unreachableAtCursor: String?
    /// Every request fails as an unreachable server.
    var isDown = false
    /// A page request at this cursor waits until `releaseHeldPage()`.
    var holdAtCursor: String?
    private var heldPage: CheckedContinuation<Void, Never>?
    private var heldWaiter: CheckedContinuation<Void, Never>?
    var mailResponse = SearchResponse(results: [], hasMore: false, nextCursor: nil, query: "", total: 0)
    private(set) var mailAddressesAsked: [String] = []

    init(_ book: [ContactResponse]) {
        self.book = book
    }

    func setBook(_ book: [ContactResponse]) { self.book = book }
    func setUnreachable(at cursor: String?) { unreachableAtCursor = cursor }
    func setDown(_ down: Bool) { isDown = down }
    func hold(at cursor: String?) { holdAtCursor = cursor }
    func setMail(_ response: SearchResponse) { mailResponse = response }

    /// Returns once a page request is parked at `holdAtCursor`.
    func waitUntilHeld() async {
        if heldPage != nil { return }
        await withCheckedContinuation { heldWaiter = $0 }
    }

    func releaseHeldPage() {
        holdAtCursor = nil
        heldPage?.resume()
        heldPage = nil
    }

    func contactsPage(group: String?, cursor: String?, limit: Int) async throws -> ContactListResponse {
        cursorsAsked.append(cursor)
        if isDown { throw URLError(.notConnectedToInternet) }
        if let unreachableAtCursor, unreachableAtCursor == cursor {
            throw URLError(.notConnectedToInternet)
        }
        if let holdAtCursor, holdAtCursor == cursor {
            await withCheckedContinuation { continuation in
                heldPage = continuation
                heldWaiter?.resume()
                heldWaiter = nil
            }
        }
        let start = Int(cursor ?? "0") ?? 0
        let page = Array(book.dropFirst(start).prefix(limit))
        let end = start + page.count
        let more = end < book.count
        return ContactListResponse(contacts: page, hasMore: more, nextCursor: more ? String(end) : nil)
    }

    func contact(id: UUID) async throws -> ContactResponse {
        contactReads.append(id)
        guard let found = book.first(where: { $0.id == id }) else {
            throw MVError.detail("Contact not found", statusCode: 404)
        }
        return found
    }

    func resolveContact(email: String) async throws -> ContactResponse? {
        book.first { $0.emails.contains { $0.email == email } }
    }

    func contactGroups() async throws -> ContactGroupsResponse {
        if isDown { throw URLError(.notConnectedToInternet) }
        return ContactGroupsResponse(groups: groups)
    }

    func addressbooks() async throws -> [AddressbookSummaryResponse] {
        if isDown { throw URLError(.notConnectedToInternet) }
        return books
    }
    func recentCorrespondents(query: String) async throws -> [ContactSearchHitOut] { [] }

    func mail(with address: String, limit: Int) async throws -> SearchResponse {
        mailAddressesAsked.append(address)
        return mailResponse
    }
}

enum ContactsTestData {
    static let bookId = UUID()

    static func contact(
        _ n: Int, _ name: String, emails: [String] = [], phones: [String] = [], organization: String? = nil,
        title: String? = nil, notes: String? = nil, categories: [String] = [], urls: [String] = [],
        addresses: [String] = [], birthday: String? = nil, readOnly: Bool = false
    ) -> ContactResponse {
        ContactResponse(
            id: UUID(uuidString: String(format: "00000000-0000-4000-8000-%012x", n))!, addressbookId: bookId,
            addressbookName: "Personal", readOnly: readOnly, summary: name,
            emails: emails.map { ContactEmailIO(email: $0, type: "work") }, organization: organization, title: title,
            phones: phones.map { ContactPhoneIO(number: $0, type: "cell") },
            addresses: addresses.map { ContactAddressIO(label: "home", text: $0) }, birthday: birthday, urls: urls,
            notes: notes, categories: categories)
    }

    static func numbered(_ count: Int) -> [ContactResponse] {
        (0..<count).map { contact($0 + 1, String(format: "Person %04d", $0 + 1)) }
    }
}

@MainActor
final class ContactsStoreTests: XCTestCase {

    private func makeStore(_ server: FakeContactsServer, storage: MVMemoryContactsCopy = MVMemoryContactsCopy())
        -> MVContactsStore
    {
        MVContactsStore(
            backend: server, storage: storage, recentDebounce: .milliseconds(1), saveDelay: .milliseconds(1))
    }

    // MARK: Keeping the whole book

    func testTheWholeBookIsReadPageByPageAndKept() async {
        let server = FakeContactsServer(ContactsTestData.numbered(450))
        let storage = MVMemoryContactsCopy()
        let store = makeStore(server, storage: storage)

        await store.refresh()

        XCTAssertEqual(store.contacts.count, 450)
        XCTAssertNotNil(store.completedAt)
        let asked = await server.cursorsAsked
        XCTAssertEqual(asked, [nil, "200", "400"])
        let saved = await storage.load()
        XCTAssertEqual(saved?.contacts.count, 450)
        XCTAssertNil(saved?.pass, "a finished read leaves nothing to resume")
    }

    func testAReadCutShortResumesWhereItStoppedInsteadOfStartingOver() async {
        let server = FakeContactsServer(ContactsTestData.numbered(450))
        await server.setUnreachable(at: "200")
        let storage = MVMemoryContactsCopy()
        let first = makeStore(server, storage: storage)

        await first.refresh()

        XCTAssertEqual(first.lastFailure, .unreachable)
        XCTAssertEqual(first.contacts.count, 200, "the first page is on screen while the rest cannot be read")
        XCTAssertNil(first.completedAt)

        // The app is closed and opened again with the server back.
        await server.setUnreachable(at: nil)
        await server.hold(at: "200")
        let second = makeStore(server, storage: storage)
        await second.load()
        await server.waitUntilHeld()
        XCTAssertEqual(second.contacts.count, 200, "what the cut-short read gathered opens at once")
        await server.releaseHeldPage()
        await second.settle()

        XCTAssertEqual(second.contacts.count, 450)
        let asked = await server.cursorsAsked
        XCTAssertEqual(asked, [nil, "200", "200", "400"], "the second read starts at the page that failed")
    }

    func testAContactTheServerNoLongerReturnsIsRemovedAtTheNextRead() async {
        let book = ContactsTestData.numbered(3)
        let server = FakeContactsServer(book)
        let storage = MVMemoryContactsCopy(MVContactsCopy(contacts: book, completedAt: Date()))
        await server.setBook([book[0], book[2]])
        let store = makeStore(server, storage: storage)

        await store.refresh()

        XCTAssertEqual(store.contacts.map(\.id), [book[0].id, book[2].id])
    }

    func testASavedBookStaysOnScreenWhileTheServerCannotBeReached() async {
        let book = ContactsTestData.numbered(3)
        let server = FakeContactsServer(book)
        await server.setDown(true)
        let savedAt = Date(timeIntervalSince1970: 1_800_000_000)
        let store = makeStore(
            server, storage: MVMemoryContactsCopy(MVContactsCopy(contacts: book, completedAt: savedAt)))

        await store.refresh()

        XCTAssertEqual(store.contacts.count, 3)
        XCTAssertEqual(store.savedCopyAt, savedAt)
        XCTAssertNil(store.refreshFailureLine, "unreachable is the capsule's to say, not a failure line")
        XCTAssertFalse(store.isEmptyBook)
    }

    // MARK: Live changes

    func testAChangedContactIsReadAgainAndADeletedOneLeaves() async {
        var book = ContactsTestData.numbered(3)
        let server = FakeContactsServer(book)
        let store = makeStore(server)
        await store.refresh()

        book[1] = ContactsTestData.contact(2, "Renamed Person")
        await server.setBook(book)
        store.apply([.contactObjectChanged(objectId: book[1].id, addressbookId: nil, op: "update")])
        await waitUntil { store.contact(id: book[1].id)?.summary == "Renamed Person" }

        store.apply([.contactObjectChanged(objectId: book[2].id, addressbookId: nil, op: "delete")])
        XCTAssertNil(store.contact(id: book[2].id), "a removal shows at once, without asking the server")
        let reads = await server.contactReads
        XCTAssertEqual(reads, [book[1].id])
    }

    func testAContactRemovedWhileTheBookIsBeingReadDoesNotComeBack() async {
        let book = ContactsTestData.numbered(450)
        let server = FakeContactsServer(book)
        await server.hold(at: "400")
        let store = makeStore(server)
        await store.load()
        await server.waitUntilHeld()

        // Contact 5 was on the first page, already read, when it is deleted elsewhere.
        await server.setBook(book.filter { $0.id != book[4].id })
        store.apply([.contactObjectChanged(objectId: book[4].id, addressbookId: nil, op: "delete")])
        await server.releaseHeldPage()
        await store.settle()

        XCTAssertNil(store.contact(id: book[4].id))
        XCTAssertEqual(store.contacts.count, 449)
    }

    func testAContactChangedWhileTheBookIsBeingReadKeepsItsChange() async {
        var book = ContactsTestData.numbered(450)
        let server = FakeContactsServer(book)
        await server.hold(at: "400")
        let store = makeStore(server)
        await store.load()
        await server.waitUntilHeld()

        book[3] = ContactsTestData.contact(4, "Changed Meanwhile")
        await server.setBook(book)
        store.apply([.contactObjectChanged(objectId: book[3].id, addressbookId: nil, op: "update")])
        await server.releaseHeldPage()
        await store.settle()
        await waitUntil { store.contact(id: book[3].id)?.summary == "Changed Meanwhile" }

        XCTAssertEqual(store.contacts.count, 450)
    }

    // MARK: Search

    func testSearchLooksInEveryFieldAndSaysWhereItMatched() async {
        let book = [
            ContactsTestData.contact(
                1, "Lena Hofmann", emails: ["lena@studio.example.org"], phones: ["+49 171 555 0142"]),
            ContactsTestData.contact(2, "Jonas Albrecht", organization: "Webwerk GmbH"),
            ContactsTestData.contact(3, "Rosa Lindqvist", notes: "Has the key to locker no. 214"),
            ContactsTestData.contact(4, "Tom Okafor", categories: ["Climbing"]),
            ContactsTestData.contact(5, "Opa Heinz", phones: ["(02402) 555-011"]),
            ContactsTestData.contact(6, "Ännchen Müller"),
        ]
        let store = makeStore(FakeContactsServer(book))
        await store.refresh()

        func hits(_ query: String) -> [String] {
            store.setQuery(query)
            return store.sections.first { $0.id == "contacts" }?.items.compactMap { item -> String? in
                guard case .contact(let id) = item else { return nil }
                return store.contact(id: id)?.summary
            } ?? []
        }
        XCTAssertEqual(hits("studio.example"), ["Lena Hofmann"], "a mail address")
        XCTAssertEqual(hits("1715550142"), ["Lena Hofmann"], "a number typed without spaces")
        XCTAssertEqual(hits("0142"), ["Lena Hofmann"])
        XCTAssertEqual(hits("02402 555011"), ["Opa Heinz"], "a number typed with other punctuation")
        XCTAssertEqual(hits("webwerk"), ["Jonas Albrecht"], "a company")
        XCTAssertEqual(hits("locker"), ["Rosa Lindqvist"], "notes")
        XCTAssertEqual(hits("climb"), ["Tom Okafor"], "a group")
        XCTAssertEqual(hits("annchen"), ["Ännchen Müller"], "accents never matter")
        XCTAssertEqual(hits("lena 0142"), ["Lena Hofmann"], "every word must be found, in any field")
        XCTAssertEqual(hits("lena webwerk"), [])

        store.setQuery("webwerk")
        let row = store.rowData(for: .contact(book[1].id))
        XCTAssertEqual(row?.subtitleSymbol, "building.2", "the second line names the field that matched")
        XCTAssertEqual(row?.subtitleSegments.filter(\.isBold).map(\.text), ["Webwerk"])
    }

    func testANameStartingWithTheQueryComesBeforeOneThatOnlyContainsIt() async {
        let book = [
            ContactsTestData.contact(1, "Anna Weber", organization: "Clinic"),
            ContactsTestData.contact(2, "Beate Webster"),
            ContactsTestData.contact(3, "Carl Smith", organization: "Webwerk"),
            ContactsTestData.contact(4, "Dora Cobweb"),
        ]
        let store = makeStore(FakeContactsServer(book))
        await store.refresh()
        store.setQuery("web")
        let order = store.sections.first?.items.compactMap { item -> String? in
            guard case .contact(let id) = item else { return nil }
            return store.contact(id: id)?.summary
        }
        XCTAssertEqual(order, ["Anna Weber", "Beate Webster", "Dora Cobweb", "Carl Smith"])
    }

    // MARK: Sections

    func testSectionsFollowTheShownNameWithEverythingElseUnderHashAtTheEnd() async {
        var nameless = ContactsTestData.contact(9, "", emails: ["zz@example.org"])
        nameless = ContactResponse(
            id: nameless.id, addressbookId: nameless.addressbookId, addressbookName: "Personal", readOnly: false,
            summary: "  ", emails: nameless.emails)
        let book = [
            ContactsTestData.contact(1, "Zoe Adams"), ContactsTestData.contact(2, "42 Taxi"),
            ContactsTestData.contact(3, "Ölmann Petra"), ContactsTestData.contact(4, "Dr. Petra Weber"),
            ContactsTestData.contact(5, "anna schmitz"), ContactsTestData.contact(6, "Ada Lovelace"), nameless,
        ]
        let store = makeStore(FakeContactsServer(book))
        await store.refresh()

        XCTAssertEqual(store.sections.map(\.title), ["A", "D", "O", "Z", "#"])
        let names = store.sections.map { section in
            section.items.compactMap { item -> String? in
                guard case .contact(let id) = item, let contact = store.contact(id: id) else { return nil }
                return MVContactNames.shownName(contact)
            }
        }
        XCTAssertEqual(names[0], ["Ada Lovelace", "anna schmitz"], "case never orders")
        XCTAssertEqual(names[4], ["42 Taxi", "zz@example.org"], "a nameless contact sorts by its address under #")
    }

    func testAGroupChipShowsTheGroupsMembersAndCountsThem() async {
        let book = [
            ContactsTestData.contact(1, "Ada", categories: ["Work"]), ContactsTestData.contact(2, "Ben"),
            ContactsTestData.contact(3, "Cleo", categories: ["Work", "Family"]),
        ]
        let server = FakeContactsServer(book)
        await server.setGroups([ContactGroupOut(id: "category:Work", name: "Work", kind: "category", count: 99)])
        let store = makeStore(server)
        await store.refresh()

        let chip = store.chips.first { $0.filter == .group("category:Work") }
        await store.setFilter(.group("category:Work"))
        let shown = store.sections.flatMap(\.items).count
        XCTAssertEqual(shown, 2)
        XCTAssertEqual(chip?.count, shown, "the number on the chip is what choosing it shows")
    }

    // MARK: Helpers

    private func waitUntil(_ condition: @MainActor () -> Bool, file: StaticString = #filePath, line: UInt = #line)
        async
    {
        for _ in 0..<200 {
            if condition() { return }
            try? await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("condition never held", file: file, line: line)
    }
}

extension FakeContactsServer {
    func setGroups(_ groups: [ContactGroupOut]) { self.groups = groups }
}
