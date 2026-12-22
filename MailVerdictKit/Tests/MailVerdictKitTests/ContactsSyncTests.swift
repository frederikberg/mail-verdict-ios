import XCTest

@testable import MailVerdictKit

/// Keeping the book current through the server's contact routes: the first page's total and sync
/// token, the changes feed (410 included), the contacts last mailed with, and the structured name
/// and address parts on read.
@MainActor
final class ContactsSyncTests: XCTestCase {

    private func makeStore(_ server: FakeContactsServer, storage: MVMemoryContactsCopy = MVMemoryContactsCopy())
        -> MVContactsStore
    {
        MVContactsStore(
            backend: server, storage: storage, recentDebounce: .milliseconds(1), saveDelay: .milliseconds(1))
    }

    func testTheFirstReadSaysHowManyOfTheTotalItHas() async {
        let server = FakeContactsServer(ContactsTestData.numbered(450))
        await server.hold(at: "200")
        let store = makeStore(server)
        await store.load()
        await server.waitUntilHeld()

        XCTAssertEqual(store.progressLine, "Fetching contacts, 200 of 450")
        await server.releaseHeldPage()
        await store.settle()
        XCTAssertNil(store.progressLine)
    }

    func testAfterAWholeReadOnlyWhatChangedIsAskedFor() async {
        let book = ContactsTestData.numbered(3)
        let server = FakeContactsServer(book)
        await server.setFirstPageToken("t1")
        let storage = MVMemoryContactsCopy()
        let store = makeStore(server, storage: storage)
        await store.refresh()

        let renamed = ContactsTestData.contact(2, "Renamed Person")
        let added = ContactsTestData.contact(9, "Added Person")
        await server.setChangesAnswer(
            ContactChangesResponse(changed: [renamed, added], removed: [book[2].id], syncToken: "t2"))
        await store.refresh()

        XCTAssertEqual(
            Set(store.contacts.map(\.summary)), ["Person 0001", "Renamed Person", "Added Person"],
            "changes and additions are in, the removed contact is gone")
        let pages = await server.cursorsAsked
        XCTAssertEqual(pages, [nil], "no page of the book is read again")

        // A cold start opens the copy and asks from the token the last answer gave.
        await server.setChangesAnswer(
            ContactChangesResponse(changed: [renamed], removed: [book[2].id], syncToken: "t3"))
        let next = makeStore(server, storage: storage)
        await next.refresh()
        let asked = await server.changesAsked
        XCTAssertEqual(asked, ["t1", "t2"])
        XCTAssertEqual(next.contacts.count, 3, "an entry repeated across answers changes nothing")
    }

    func testAnExpiredTokenReadsTheWholeBookAgain() async {
        let book = ContactsTestData.numbered(3)
        let server = FakeContactsServer(book)
        await server.setFirstPageToken("old")
        let store = makeStore(server)
        await store.refresh()

        // 410: the server cannot say what changed; the book is read whole and removals found that way.
        await server.setChangesAnswer(nil)
        await server.setFirstPageToken("fresh")
        await server.setBook([book[0]])
        await store.refresh()

        XCTAssertEqual(store.contacts.map(\.id), [book[0].id])
        XCTAssertNil(store.lastFailure, "a 410 is not a failure to show")
        await server.setChangesAnswer(ContactChangesResponse(changed: [], removed: [], syncToken: "after"))
        await store.refresh()
        let asked = await server.changesAsked
        XCTAssertEqual(asked, ["old", "fresh"], "the next ask uses the new whole read's token")
    }

    func testAReadCutShortAndResumedStillEndsWithTheFirstPagesToken() async {
        let server = FakeContactsServer(ContactsTestData.numbered(450))
        await server.setFirstPageToken("first")
        await server.setUnreachable(at: "200")
        let storage = MVMemoryContactsCopy()
        await makeStore(server, storage: storage).refresh()

        await server.setUnreachable(at: nil)
        await server.setFirstPageToken("never-seen")
        let resumed = makeStore(server, storage: storage)
        await resumed.refresh()
        XCTAssertEqual(resumed.contacts.count, 450)

        await server.setChangesAnswer(ContactChangesResponse(changed: [], removed: [], syncToken: "next"))
        await resumed.refresh()
        let asked = await server.changesAsked
        XCTAssertEqual(asked, ["first"], "the token minted before the read began, not a later one")
    }

    func testTheRowOfRecentFacesFollowsTheBookAndHidesWhileNarrowed() async {
        let book = [
            ContactsTestData.contact(1, "Ada", categories: ["Work"]), ContactsTestData.contact(2, "Ben"),
        ]
        let server = FakeContactsServer(book)
        await server.setRecent([book[1], book[0]])
        let store = makeStore(server)
        await store.refresh()
        XCTAssertEqual(store.recentlyMailed.map(\.summary), ["Ben", "Ada"], "newest first, as the server ranks")

        var changed = book
        changed[1] = ContactsTestData.contact(2, "Ben Renamed")
        await server.setBook(changed)
        store.apply([.contactObjectChanged(objectId: book[1].id, addressbookId: nil, op: "update")])
        await waitUntil { store.recentlyMailed.first?.summary == "Ben Renamed" }

        await store.setFilter(.group("category:Work"))
        XCTAssertEqual(store.recentlyMailed, [], "hidden while a chip narrows the list")
        await store.setFilter(.all)
        store.setQuery("ada")
        XCTAssertEqual(store.recentlyMailed, [], "hidden while searching")
    }

    func testAPhotoWithANewVersionIsANewPicture() async {
        let id = UUID()
        let old = ContactPhotoOut(kind: "embedded", url: "/api/contacts/\(id)/photo", version: "10-aa")
        let new = ContactPhotoOut(kind: "embedded", url: "/api/contacts/\(id)/photo", version: "12-bb")
        XCTAssertNotEqual(old.avatarSource(contactId: id), new.avatarSource(contactId: id))
    }

    func testStructuredPartsAreWhatThePageShows() async {
        let contact = ContactResponse(
            id: UUID(), addressbookId: UUID(), addressbookName: "Personal", readOnly: false,
            summary: "Dr. Lena Hofmann",
            addresses: [
                ContactAddressIO(
                    label: "home", text: "Lothringerstraße 61, Aachen, 52070, Germany", street: "Lothringerstraße 61",
                    postalCode: "52070", city: "Aachen", country: "Germany")
            ], name: ContactNameIO(given: "Lena", family: "Hofmann", prefix: "Dr."))
        let page = MVPersonPage.contact(
            contact, addressbooks: [], now: Date(), calendar: Calendar(identifier: .gregorian))
        XCTAssertEqual(page.addresses.first?.value, "Lothringerstraße 61\n52070 Aachen\nGermany")
        XCTAssertEqual(page.shortName, "Lena")
    }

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
