import XCTest

@testable import MailVerdictKit

/// Selecting several contacts: what Delete asks, what a partial failure says and leaves selected,
/// Add to group, and who Mail writes to.
@MainActor
final class ContactsSelectionTests: XCTestCase {

    private func setUp(_ book: [ContactResponse]) async -> (FakeContactsServer, MVContactsStore, MVContactsSelection) {
        let server = FakeContactsServer(book)
        let store = MVContactsStore(
            backend: server, storage: MVMemoryContactsCopy(), recentDebounce: .milliseconds(1),
            saveDelay: .milliseconds(1))
        await store.refresh()
        return (server, store, MVContactsSelection(contacts: store))
    }

    private let book = [
        ContactsTestData.contact(1, "Ben Fischer", emails: ["ben@example.com"]),
        ContactsTestData.contact(2, "Clara Neumann", emails: ["clara@example.com"], categories: ["Climbing"]),
        ContactsTestData.contact(3, "Felix Brandt"),
        ContactsTestData.contact(4, "Ada Lovelace", emails: ["ada@example.org"]),
    ]

    func testTheDeleteQuestionNamesWhoGoes() async {
        XCTAssertEqual(
            MVContactsBulk.deleteQuestion(names: ["Ben Fischer", "Clara Neumann", "Felix Brandt"]),
            MVContactsBulk.Question(
                title: "Delete 3 contacts?",
                message:
                    "Ben Fischer, Clara Neumann and Felix Brandt. This removes them from your address book on every device.",
                confirm: "Delete 3 contacts"))
        XCTAssertEqual(MVContactsBulk.deleteQuestion(names: ["Ben Fischer"]).title, "Delete Ben Fischer?")
        XCTAssertEqual(
            MVContactsBulk.outcome(
                done: "Deleted", failedVerb: "deleted", total: 2, failures: [("Ada", "offline"), ("Ben", "offline")]),
            "None of the 2 contacts could be deleted: offline")
        let many = MVContactsBulk.deleteQuestion(names: (1...8).map { "P\($0)" })
        XCTAssertTrue(many.message.hasPrefix("P1, P2, P3, P4, P5 and 3 more."), many.message)
    }

    func testAPartialFailureSaysWhoWasNotDeletedAndKeepsThemSelected() async {
        let (server, store, selection) = await setUp(book)
        await server.refuse(book[2].id, with: MVError.detail("Permission denied", statusCode: 403))
        selection.begin(with: book[0].id)
        selection.toggle(book[1].id)
        selection.toggle(book[2].id)

        await selection.deleteSelected()

        XCTAssertEqual(selection.outcome, "Deleted 2 of 3; Felix Brandt could not be deleted: Permission denied")
        XCTAssertEqual(selection.selected, [book[2].id], "what failed stays selected for another try")
        XCTAssertTrue(selection.isActive)
        XCTAssertEqual(store.contacts.map(\.summary), ["Ada Lovelace", "Felix Brandt"])
        let deleted = await server.deleted
        XCTAssertEqual(Set(deleted), [book[0].id, book[1].id])
    }

    func testAReadOnlyContactIsNeverSentAndCountsAsNotDeleted() async {
        let shared = ContactsTestData.contact(5, "Studio desk", readOnly: true)
        let (server, _, selection) = await setUp(book + [shared])
        selection.begin(with: shared.id)
        selection.toggle(book[0].id)

        await selection.deleteSelected()

        let deleted = await server.deleted
        XCTAssertEqual(deleted, [book[0].id])
        XCTAssertEqual(
            selection.outcome,
            "Deleted 1 of 2; Studio desk could not be deleted: the address book “Personal” is read-only")
    }

    func testDeletingEveryoneSuccessfullyEndsSelecting() async {
        let (_, store, selection) = await setUp(book)
        selection.begin(with: book[0].id)
        await selection.deleteSelected()
        XCTAssertFalse(selection.isActive)
        XCTAssertNil(selection.outcome)
        XCTAssertNil(store.contact(id: book[0].id))
    }

    func testAddToGroupWritesOnlyThoseNotInItYet() async {
        let (server, store, selection) = await setUp(book)
        selection.begin(with: book[0].id)
        selection.toggle(book[1].id)

        await selection.addSelected(toGroup: "Climbing")

        let updates = await server.updates
        XCTAssertEqual(updates.map(\.id), [book[0].id], "Clara is in Climbing already")
        XCTAssertEqual(updates.first?.request, ContactUpdateRequest(categories: ["Climbing"]))
        XCTAssertEqual(store.contact(id: book[0].id)?.categories, ["Climbing"])
        XCTAssertFalse(selection.isActive)
    }

    func testUndoOfAddToGroupTakesOutOnlyThoseItPutIn() async throws {
        let (_, store, selection) = await setUp(book)
        selection.begin(with: book[0].id)
        selection.toggle(book[1].id)

        let addition = await selection.addSelected(toGroup: "Climbing")
        XCTAssertEqual(addition?.added, [book[0].id])
        XCTAssertEqual(addition?.message, "Added 2 to Climbing", "the line counts everyone the person chose")

        let failure = await selection.undo(try XCTUnwrap(addition))
        XCTAssertNil(failure)
        XCTAssertEqual(store.contact(id: book[0].id)?.categories, [])
        XCTAssertEqual(store.contact(id: book[1].id)?.categories, ["Climbing"], "Clara was in it before and stays")
    }

    func testSelectedContactsOutOfSightAreSaid() async {
        let (_, store, selection) = await setUp(book)
        selection.begin(with: book[0].id)
        selection.toggle(book[1].id)
        selection.toggle(book[2].id)
        XCTAssertNil(selection.notShownLine)

        await store.setFilter(.group("category:Climbing"))
        XCTAssertEqual(selection.title, "3 selected")
        XCTAssertEqual(selection.notShownLine, "2 of the selected are not in this list")
    }

    func testMailGoesToEachSelectedPersonsFirstAddress() async {
        let (_, _, selection) = await setUp(book)
        selection.begin(with: book[0].id)
        selection.toggle(book[2].id)
        selection.toggle(book[3].id)
        XCTAssertEqual(selection.mailRecipients, ["ada@example.org", "ben@example.com"], "Felix has no address")
    }

    func testSelectAllTakesWhatTheChipShows() async {
        let (_, store, selection) = await setUp(book)
        await store.setFilter(.group("category:Climbing"))
        selection.begin()
        selection.selectAll()
        XCTAssertEqual(selection.selected, [book[1].id])
        XCTAssertEqual(selection.title, "1 selected")
    }
}
