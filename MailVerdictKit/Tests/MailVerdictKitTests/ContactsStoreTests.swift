import XCTest

@testable import MailVerdictKit

/// A server holding an address book, paged in name order, that a test can make fail on a chosen
/// page, hold a page until released, change between reads, answer the changes feed for, and write.
actor FakeContactsServer: MVContactsBackend {
    var book: [ContactResponse]
    var groups: [ContactGroupOut] = []
    var books: [AddressbookSummaryResponse] = []
    /// The cursor of every page asked for, in order.
    private(set) var cursorsAsked: [String?] = []
    private(set) var contactReads: [UUID] = []
    /// Page requests at this cursor fail as an unreachable server.
    var unreachableAtCursor: String?
    /// A place this server never handed out.
    private var refusedCursor: String?
    func refuse(cursor: String) { refusedCursor = cursor }
    /// Every request fails as an unreachable server.
    var isDown = false
    /// A page request at this cursor waits until `releaseHeldPage()`.
    var holdAtCursor: String?
    private var heldPage: CheckedContinuation<Void, Never>?
    private var heldWaiter: CheckedContinuation<Void, Never>?
    var mailResponse = SearchResponse(results: [], hasMore: false, nextCursor: nil, query: "", total: 0)
    /// The answer for one address; any other address gets `mailResponse`.
    var mailByAddress: [String: SearchResponse] = [:]
    private(set) var mailAddressesAsked: [String] = []

    init(_ book: [ContactResponse]) {
        self.book = book
    }

    func setBook(_ book: [ContactResponse]) { self.book = book }
    func setUnreachable(at cursor: String?) { unreachableAtCursor = cursor }
    func setDown(_ down: Bool) { isDown = down }
    func hold(at cursor: String?) { holdAtCursor = cursor }
    func setMail(_ response: SearchResponse) { mailResponse = response }
    func setMail(_ response: SearchResponse, for address: String) { mailByAddress[address] = response }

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
        if let refusedCursor, refusedCursor == cursor { throw MVError.detail("Invalid cursor", statusCode: 400) }
        if let holdAtCursor, holdAtCursor == cursor {
            await withCheckedContinuation { continuation in
                heldPage = continuation
                heldWaiter?.resume()
                heldWaiter = nil
            }
        }
        // Keyset paging, as the server pages: a cursor names the last contact read (by name, then
        // id), so a contact added or removed before it shifts nothing. Its text is how many
        // contacts the read had when it was handed out, which keeps the tests' cursors readable.
        let ordered = book.sorted { ($0.summary, $0.id.uuidString) < ($1.summary, $1.id.uuidString) }
        let after = cursor.flatMap { cursorKeys[$0] }
        let rest = after.map { key in ordered.filter { ($0.summary, $0.id.uuidString) > key } } ?? ordered
        let page = Array(rest.prefix(limit))
        let end = (Int(cursor ?? "0") ?? 0) + page.count
        let more = rest.count > page.count
        if more, let last = page.last { cursorKeys[String(end)] = (last.summary, last.id.uuidString) }
        return ContactListResponse(
            contacts: page, hasMore: more, nextCursor: more ? String(end) : nil,
            total: cursor == nil ? book.count : nil, syncToken: cursor == nil ? firstPageToken : nil)
    }

    private var cursorKeys: [String: (String, String)] = [:]

    /// The token the first page of a whole read carries.
    var firstPageToken: String?
    /// The next answer of the changes feed; `nil` answers 410, the book must be read whole.
    var changesAnswer: ContactChangesResponse?
    private(set) var changesAsked: [String] = []
    var recent: [ContactResponse] = []
    private(set) var created: [ContactCreateRequest] = []
    private(set) var updates: [(id: UUID, request: ContactUpdateRequest)] = []
    private(set) var deleted: [UUID] = []
    /// Writes to these contacts are refused with this error.
    var refusals: [UUID: MVError] = [:]
    var createRefusal: Error?
    /// The address books request fails with this error: the whole read fails as a refusal.
    var booksRefusal: Error?

    func setFirstPageToken(_ token: String?) { firstPageToken = token }
    func setChangesAnswer(_ answer: ContactChangesResponse?) { changesAnswer = answer }
    func setRecent(_ contacts: [ContactResponse]) { recent = contacts }
    func refuse(_ id: UUID, with error: MVError) { refusals[id] = error }
    func setCreateRefusal(_ error: Error?) { createRefusal = error }

    func contactChanges(since token: String) async throws -> ContactChangesResponse {
        changesAsked.append(token)
        if isDown { throw URLError(.notConnectedToInternet) }
        guard let changesAnswer else { throw MVError.detail("Sync token expired", statusCode: 410) }
        return changesAnswer
    }

    func recentContacts(limit: Int) async throws -> [ContactResponse] {
        Array(recent.prefix(limit))
    }

    func createContact(_ request: ContactCreateRequest) async throws -> ContactResponse {
        if let createRefusal { throw createRefusal }
        created.append(request)
        let name = request.name.map { [$0.given, $0.family].filter { !$0.isEmpty }.joined(separator: " ") }
        let contact = ContactResponse(
            id: UUID(), addressbookId: request.addressbookId, addressbookName: "Personal", readOnly: false,
            summary: name ?? request.organization ?? request.emails.first?.email ?? "", emails: request.emails,
            organization: request.organization, categories: request.categories, name: request.name)
        book.append(contact)
        return contact
    }

    func updateContact(id: UUID, _ request: ContactUpdateRequest) async throws -> ContactResponse {
        if let refusal = refusals[id] { throw refusal }
        updates.append((id, request))
        guard let index = book.firstIndex(where: { $0.id == id }) else {
            throw MVError.detail("Contact not found", statusCode: 404)
        }
        let was = book[index]
        let updated = ContactResponse(
            id: was.id, addressbookId: was.addressbookId, addressbookName: was.addressbookName, readOnly: was.readOnly,
            summary: request.name.map { [$0.given, $0.family].filter { !$0.isEmpty }.joined(separator: " ") }
                ?? was.summary,
            emails: request.emails ?? was.emails, organization: request.organization ?? was.organization,
            title: request.title ?? was.title, phones: request.phones ?? was.phones, addresses: was.addresses,
            birthday: request.birthday ?? was.birthday, urls: request.urls ?? was.urls,
            notes: request.notes ?? was.notes,
            categories: request.categories ?? was.categories, photo: was.photo, name: request.name ?? was.name)
        book[index] = updated
        return updated
    }

    func deleteContact(id: UUID) async throws {
        if let refusal = refusals[id] { throw refusal }
        deleted.append(id)
        book.removeAll { $0.id == id }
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
        if let booksRefusal { throw booksRefusal }
        return books
    }
    func recentCorrespondents(query: String) async throws -> [ContactSearchHitOut] { [] }

    func mail(with address: String, limit: Int) async throws -> SearchResponse {
        mailAddressesAsked.append(address)
        return mailByAddress[address] ?? mailResponse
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

    /// The place a read stopped at can be one the server does not know any more, after an update of
    /// either side. Asked with it for ever, the book never came.
    func testAPlaceTheServerDoesNotKnowStartsTheReadOver() async {
        let server = FakeContactsServer(ContactsTestData.numbered(300))
        await server.refuse(cursor: "old")
        let storage = MVMemoryContactsCopy(
            MVContactsCopy(pass: MVContactsCopy.Pass(cursor: "old", startedAt: Date())))

        let store = makeStore(server, storage: storage)
        await store.load()
        await store.settle()

        XCTAssertEqual(store.contacts.count, 300)
        XCTAssertNotNil(store.completedAt)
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
        let capsule = store.offlineCapsuleText(reachability: .online) ?? ""
        XCTAssertTrue(
            capsule.hasPrefix("Server unreachable · list from "), "the path is up, the server is not: \(capsule)")
    }

    /// A book the phone holds empty, while the server's changes feed names none of the contacts
    /// (as after a server that stopped letting MailVerdict in emptied it and let it in again): a
    /// refresh reads the book whole instead of trusting that feed, so the contacts return without
    /// signing out.
    func testAnEmptiedBookComesBackWholeWhateverTheChangesFeedSays() async {
        let book = ContactsTestData.numbered(3)
        let server = FakeContactsServer(book)
        await server.setBooks([Self.personal])
        await server.setChangesAnswer(ContactChangesResponse(changed: [], removed: [], syncToken: "t2"))
        let storage = MVMemoryContactsCopy(
            MVContactsCopy(contacts: [], addressbooks: [Self.personal], completedAt: Date(), syncToken: "t1"))
        let store = makeStore(server, storage: storage)

        await store.refresh()

        XCTAssertEqual(store.contacts.count, 3)
    }

    /// The address books changed since the last refresh (one went, another came): what the book
    /// holds is read whole, never patched by a feed that knows only the old set.
    func testAChangedSetOfAddressBooksReadsTheBookWhole() async {
        let kept = ContactsTestData.numbered(2)
        let server = FakeContactsServer(kept)
        await server.setBooks([Self.personal])
        await server.setChangesAnswer(ContactChangesResponse(changed: [], removed: [], syncToken: "t2"))
        let gone = AddressbookSummaryResponse(
            id: UUID(), davAccountId: UUID(), davAccountName: "Old", displayName: "Old", readOnly: false, totalCount: 1)
        let storage = MVMemoryContactsCopy(
            MVContactsCopy(
                contacts: kept + [ContactsTestData.contact(9, "In the old book")], addressbooks: [gone],
                completedAt: Date(), syncToken: "t1"))
        let store = makeStore(server, storage: storage)

        await store.refresh()

        XCTAssertEqual(Set(store.contacts.map(\.id)), Set(kept.map(\.id)))
    }

    /// With no address book to save in, a new contact is refused with the reason instead of
    /// opening a form that cannot be saved; with one, and before the server said, nothing refuses.
    func testANewContactIsRefusedOnlyOnceTheServerListsNoAddressBookToSaveIn() async {
        let server = FakeContactsServer([])
        let store = makeStore(server)
        XCTAssertNil(store.newContactRefusal, "not known yet: the form may open")
        await store.refresh()
        XCTAssertEqual(store.newContactRefusal?.hasPrefix("No address book found."), true)

        await server.setBooks([Self.personal])
        await store.refresh()
        XCTAssertNil(store.newContactRefusal)
    }

    private static let personal = AddressbookSummaryResponse(
        id: ContactsTestData.bookId, davAccountId: UUID(), davAccountName: "Home", displayName: "Personal",
        readOnly: false, totalCount: 3)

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
        XCTAssertEqual(hits("0171 555 0142"), ["Lena Hofmann"], "a number as dialled at home finds +49 171 …")
        XCTAssertEqual(hits("02402 555011"), ["Opa Heinz"], "a number typed with other punctuation")
        XCTAssertEqual(hits("webwerk"), ["Jonas Albrecht"], "a company")
        XCTAssertEqual(hits("locker"), ["Rosa Lindqvist"], "notes")
        XCTAssertEqual(hits("climb"), ["Tom Okafor"], "a group")
        XCTAssertEqual(hits("annchen"), ["Ännchen Müller"], "accents never matter")
        XCTAssertEqual(hits("lena 0142"), ["Lena Hofmann"], "every word must be found, in any field")
        XCTAssertEqual(hits("lena webwerk"), [])

        store.setQuery("webwerk")
        let company = store.rowData(for: .contact(book[1].id))
        XCTAssertNil(company?.subtitleSymbol, "the company is the row's usual second line: nothing to explain")
        XCTAssertEqual(company?.subtitleSegments.filter(\.isBold).map(\.text), ["Webwerk"])

        store.setQuery("locker")
        let note = store.rowData(for: .contact(book[2].id))
        XCTAssertEqual(note?.subtitleSymbol, "note.text", "a line the row does not usually show says where it is from")
        XCTAssertEqual(note?.subtitleSegments.filter(\.isBold).map(\.text), ["locker"])
    }

    /// While the server is still asked for people from the mail, an empty result is not yet "no
    /// results"; once it answers, it is.
    func testNoResultsIsSaidOnlyOnceTheMailWasLookedThrough() async {
        let store = makeStore(FakeContactsServer([ContactsTestData.contact(1, "Lena Hofmann")]))
        await store.refresh()

        store.setQuery("nordwind")
        XCTAssertTrue(store.sections.isEmpty)
        XCTAssertTrue(store.isLookingThroughMail)
        await waitUntil { !store.isLookingThroughMail }

        store.setQuery("")
        XCTAssertFalse(store.isLookingThroughMail)
    }

    func testAFailedRefreshSaysHowOldTheListOnScreenIs() async {
        // The time the list was read, so the line stays true however long the phone sits there, on
        // the region's clock: a 12-hour region reads it as the capsule and the draft line do.
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        calendar.locale = Locale(identifier: "en_US")
        let now = Date(timeIntervalSince1970: 1_798_538_400)  // Tue 29 Dec 2026, 10:00 UTC
        let cases: [(savedAt: Date, words: [String])] = [
            (now.addingTimeInterval(-10 * 60), ["9:50", "AM"]),
            (now.addingTimeInterval(-13 * 3600), ["yesterday", "9:00", "PM"]),
        ]
        for (savedAt, words) in cases {
            let book = ContactsTestData.numbered(2)
            let server = FakeContactsServer(book)
            await server.setChangesAnswer(nil)
            let store = MVContactsStore(
                backend: server, storage: MVMemoryContactsCopy(MVContactsCopy(contacts: book, completedAt: savedAt)),
                now: { now }, calendar: calendar, recentDebounce: .milliseconds(1), saveDelay: .milliseconds(1))
            await server.refuseBooks(with: MVError.detail("Internal Server Error", statusCode: 500))

            await store.refresh()

            let line = store.refreshFailureLine ?? ""
            XCTAssertTrue(line.hasPrefix("Could not refresh. Showing the list from "), line)
            for word in words { XCTAssertTrue(line.contains(word), "\(word) in \(line)") }
        }
    }

    /// "Add to a contact…" from a number in a mail: the number joins the contact's numbers, the
    /// others go back as stored; one they already have, written another way, writes nothing.
    func testANumberFromAMailJoinsAContactOnce() async throws {
        let lena = ContactsTestData.contact(1, "Lena Hofmann", phones: ["+49 241 555 0100"])
        let server = FakeContactsServer([lena])
        let store = makeStore(server)
        await store.refresh()

        _ = try await store.addPhone("+49 171 555-0142", to: lena.id)
        _ = try await store.addPhone("+49 (241) 5550100", to: lena.id)

        let updates = await server.updates
        XCTAssertEqual(updates.count, 1, "the number she has already is not written again")
        XCTAssertEqual(updates.first?.request.phones?.map(\.number), ["+49 241 555 0100", "+49 171 555-0142"])
    }

    /// The call question in a mail names whose number it is, however the mail wrote it; a number
    /// nobody has names no one.
    func testANumberInAMailIsKnownAsItsContacts() async {
        let lena = ContactsTestData.contact(1, "Lena Hofmann", phones: ["+49 171 555 0142"])
        let store = makeStore(FakeContactsServer([lena]))
        await store.refresh()

        XCTAssertEqual(store.owner(ofPhone: "+491715550142")?.line, "Lena Hofmann · mobile")
        XCTAssertEqual(store.owner(ofPhone: "+49 (171) 555-0142")?.contactId, lena.id)
        XCTAssertNil(store.owner(ofPhone: "+49 171 555 0143"))
    }

    /// Undo of that: the number leaves again however the mail wrote it, and her own stays.
    func testUndoingANumberFromAMailTakesOnlyThatNumberOut() async throws {
        let lena = ContactsTestData.contact(1, "Lena Hofmann", phones: ["+49 241 555 0100"])
        let server = FakeContactsServer([lena])
        let store = makeStore(server)
        await store.refresh()

        _ = try await store.addPhone("+49 171 555-0142", to: lena.id)
        try await store.removePhone("+491715550142", from: lena.id)

        let updates = await server.updates
        XCTAssertEqual(updates.count, 2)
        XCTAssertEqual(updates.last?.request.phones?.map(\.number), ["+49 241 555 0100"])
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

    func testAPrefixStoredApartFilesTheNameWithoutItAndOneTypedInStays() async {
        let typed = ContactsTestData.contact(1, "Dr. Petra Weber")
        let base = ContactsTestData.contact(2, "Dr. Paul Adler")
        let apart = ContactResponse(
            id: base.id, addressbookId: base.addressbookId, addressbookName: "Personal", readOnly: false,
            summary: base.summary, name: ContactNameIO(given: "Paul", family: "Adler", prefix: "Dr."))
        let store = makeStore(FakeContactsServer([typed, apart, ContactsTestData.contact(3, "Otto")]))
        await store.refresh()
        XCTAssertEqual(MVContactNames.sectionKey(apart), "P")
        XCTAssertEqual(MVContactNames.sectionKey(typed), "D")
        XCTAssertEqual(store.sections.map(\.title), ["D", "O", "P"])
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
        await store.setFilter(.all)
        XCTAssertEqual(store.chips.first?.count, store.sections.flatMap(\.items).count, "All too")
    }

    /// While the first read is under way a chip shows the server's count of the group, never a count
    /// of the part of the book that has arrived.
    func testAChipCountsTheWholeGroupWhileTheBookIsStillBeingRead() async {
        let book = (1...450).map {
            ContactsTestData.contact($0, String(format: "Person %04d", $0), categories: ["Work"])
        }
        let server = FakeContactsServer(book)
        await server.setGroups([ContactGroupOut(id: "category:Work", name: "Work", kind: "category", count: 450)])
        await server.hold(at: "200")
        let store = makeStore(server)
        await store.load()
        await server.waitUntilHeld()

        XCTAssertEqual(store.contacts.count, 200)
        XCTAssertEqual(store.chips.first { $0.filter == .group("category:Work") }?.count, 450)
        XCTAssertEqual(store.chips.first?.count, 450, "All counts the book, not what has arrived")

        await server.releaseHeldPage()
        await store.settle()
    }

    func testAGroupOnAPersonsPageListsItsMembersWithoutTouchingTheList() async {
        let book = [
            ContactsTestData.contact(1, "Ada", categories: ["Family"]), ContactsTestData.contact(2, "Ben"),
            ContactsTestData.contact(3, "Cleo", categories: ["Family"]),
        ]
        let store = makeStore(FakeContactsServer(book))
        await store.refresh()
        store.setQuery("cl")

        XCTAssertEqual(store.groupSections("Family").flatMap(\.items), [.contact(book[0].id), .contact(book[2].id)])
        XCTAssertEqual(store.query, "cl", "the search that led to the person is still there on the way back")
        XCTAssertEqual(store.filter, .all)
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
    func refuseBooks(with error: Error) { booksRefusal = error }
}
