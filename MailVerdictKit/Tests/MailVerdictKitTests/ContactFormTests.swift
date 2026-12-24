import XCTest

@testable import MailVerdictKit

/// The contact form: how a stored name opens, what a save sends (and what it leaves alone), the
/// save rule, and the drafts that keep what was typed.
@MainActor
final class ContactFormTests: XCTestCase {

    private static let bookId = ContactsTestData.bookId

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        calendar.locale = Locale(identifier: "en_GB")
        return calendar
    }

    private func lena(phones: [ContactPhoneIO]? = nil, name: ContactNameIO? = nil, summary: String = "Lena Hofmann")
        -> ContactResponse
    {
        ContactResponse(
            id: UUID(uuidString: "00000000-0000-4000-8000-0000000000a1")!, addressbookId: Self.bookId,
            addressbookName: "Personal", readOnly: false, summary: summary,
            emails: [ContactEmailIO(email: "lena@example.com", type: "INTERNET")], organization: "Studio",
            phones: phones ?? [ContactPhoneIO(number: "+49 171 555 0142", type: "CELL")],
            addresses: [
                ContactAddressIO(
                    label: "HOME", text: "Lothringerstraße 61, Aachen, 52070", street: "Lothringerstraße 61",
                    postalCode: "52070", city: "Aachen")
            ], birthday: "1992-03-12", categories: ["Climbing"], name: name)
    }

    private func book() -> [AddressbookSummaryResponse] {
        [
            AddressbookSummaryResponse(
                id: Self.bookId, davAccountId: UUID(), davAccountName: "Home", displayName: "Personal",
                readOnly: false, totalCount: 1)
        ]
    }

    private func stores(_ contacts: [ContactResponse], drafts: MVMemoryContactDrafts = MVMemoryContactDrafts())
        async -> (FakeContactsServer, MVContactsStore)
    {
        let server = FakeContactsServer(contacts)
        await server.setBooks(book())
        let store = MVContactsStore(
            backend: server, storage: MVMemoryContactsCopy(), recentDebounce: .milliseconds(1),
            saveDelay: .milliseconds(1))
        await store.refresh()
        return (server, store)
    }

    private func form(
        _ mode: MVContactFormStore.Mode, _ contacts: MVContactsStore, _ drafts: MVMemoryContactDrafts,
        now: Date = Date()
    ) -> MVContactFormStore {
        MVContactFormStore(
            mode: mode, contacts: contacts, drafts: drafts, now: { now }, calendar: calendar,
            draftDelay: .milliseconds(1))
    }

    // MARK: Opening

    func testANameStoredWholeOpensSplitAtTheLastSpace() async {
        let legacy = MVContactForm(
            contact: lena(name: ContactNameIO(family: "Anna Maria Weber"), summary: "Anna Maria Weber"))
        XCTAssertEqual([legacy.given, legacy.family], ["Anna Maria", "Weber"])

        let oneWord = MVContactForm(contact: lena(name: ContactNameIO(family: "Weber"), summary: "Weber"))
        XCTAssertEqual([oneWord.given, oneWord.family], ["", "Weber"], "one word stays the last name it was")

        let noName = MVContactForm(contact: lena(name: nil, summary: "Tom Webster"))
        XCTAssertEqual([noName.given, noName.family], ["Tom", "Webster"])

        let structured = MVContactForm(
            contact: lena(name: ContactNameIO(given: "Lena", family: "Hofmann Weber"), summary: "Lena Hofmann Weber"))
        XCTAssertEqual([structured.given, structured.family], ["Lena", "Hofmann Weber"], "parts are never re-split")
    }

    // MARK: What a save sends

    func testAnEditSendsOnlyWhatChangedAndEveryOtherEntryAsRead() async {
        let contact = lena(
            phones: [
                ContactPhoneIO(number: "+49 171 555 0142", type: "CELL"),
                ContactPhoneIO(number: "0241 1", type: "WORK"),
            ],
            name: ContactNameIO(given: "Lena", family: "Hofmann"))
        let (server, contacts) = await stores([contact])
        let store = form(.edit(contact.id), contacts, MVMemoryContactDrafts())
        await store.open()

        store.update { $0.phones[1].value = "0241 2" }
        let saved = await store.save()

        XCTAssertNotNil(saved)
        let updates = await server.updates
        XCTAssertEqual(updates.count, 1)
        let request = updates[0].request
        XCTAssertEqual(
            request.phones,
            [ContactPhoneIO(number: "+49 171 555 0142", type: "CELL"), ContactPhoneIO(number: "0241 2", type: "WORK")],
            "the untouched number goes back exactly as read, its stored type included")
        XCTAssertEqual(
            request, ContactUpdateRequest(phones: request.phones), "nothing else is sent, so nothing else is rewritten")
    }

    func testClearingAFieldSendsTheEmptyValueTheServerClearsWith() async {
        let contact = lena(name: ContactNameIO(given: "Lena", family: "Hofmann"))
        let (server, contacts) = await stores([contact])
        let store = form(.edit(contact.id), contacts, MVMemoryContactDrafts())
        await store.open()

        store.update {
            $0.company = ""
            $0.phones = []
            $0.birthday = nil
        }
        await store.save()

        let request = await server.updates.first?.request
        XCTAssertEqual(request?.organization, "")
        XCTAssertEqual(request?.phones, [])
        XCTAssertEqual(request?.birthday, "")
    }

    func testANameStoredWholeIsWrittenInPartsWhenTheContactIsSaved() async {
        let contact = lena(name: ContactNameIO(family: "Lena Hofmann"))
        let (server, contacts) = await stores([contact])
        let store = form(.edit(contact.id), contacts, MVMemoryContactDrafts())
        await store.open()

        store.update { $0.notes = "Climbs on Saturdays" }
        await store.save()

        let request = await server.updates.first?.request
        XCTAssertEqual(request?.name, ContactNameIO(given: "Lena", family: "Hofmann"))
        XCTAssertNil(request?.summary, "the shown name follows from the parts")
        XCTAssertNil(request?.addresses, "the untouched address is not sent")
    }

    func testAFieldChangedElsewhereWhileTheFormWasOpenIsNotWrittenBack() async {
        let contact = lena(name: ContactNameIO(given: "Lena", family: "Hofmann"))
        let (server, contacts) = await stores([contact])
        let store = form(.edit(contact.id), contacts, MVMemoryContactDrafts())
        await store.open()

        // Another device changes the phone while the person edits the notes.
        let elsewhere = ContactResponse(
            id: contact.id, addressbookId: contact.addressbookId, addressbookName: "Personal", readOnly: false,
            summary: contact.summary, emails: contact.emails, organization: contact.organization,
            phones: [ContactPhoneIO(number: "+49 160 999", type: "CELL")], addresses: contact.addresses,
            birthday: contact.birthday, categories: contact.categories, name: contact.name)
        await server.setBook([elsewhere])
        contacts.apply([.contactObjectChanged(objectId: contact.id, addressbookId: nil, op: "update")])
        for _ in 0..<100 where contacts.contact(id: contact.id)?.phones != elsewhere.phones {
            try? await Task.sleep(for: .milliseconds(10))
        }

        store.update { $0.notes = "Has the key" }
        await store.save()

        let request = await server.updates.first?.request
        XCTAssertEqual(request, ContactUpdateRequest(notes: "Has the key"))
    }

    func testANewContactSendsNameAndAddressInParts() async {
        let (server, contacts) = await stores([])
        let store = form(
            .new(prefill: .newContact(name: "Tom Webster", email: "tom@example.co.uk", addressbookId: nil)), contacts,
            MVMemoryContactDrafts())
        await store.open()
        store.update {
            $0.addresses = [MVContactForm.Address(label: "home", street: "High St 1", postalCode: "AB1", city: "York")]
        }
        await store.save()

        let created = await server.created
        XCTAssertEqual(created.count, 1)
        XCTAssertEqual(created.first?.addressbookId, Self.bookId, "the only writable book")
        XCTAssertEqual(created.first?.name, ContactNameIO(given: "Tom", family: "Webster"))
        XCTAssertNil(created.first?.summary)
        XCTAssertEqual(created.first?.addresses.first?.street, "High St 1")
        XCTAssertEqual(created.first?.addresses.first?.city, "York")
        XCTAssertEqual(created.first?.emails.map(\.email), ["tom@example.co.uk"])
    }

    func testAContactNeedsSomethingToBeShownBy() async {
        let (server, contacts) = await stores([])
        let store = form(.new(prefill: MVContactForm()), contacts, MVMemoryContactDrafts())
        await store.open()
        store.update { $0.notes = "Called about the flat" }
        XCTAssertNotNil(store.saveBlockReason, "notes alone show the contact by nothing")
        XCTAssertFalse(store.canSave)
        let refused = await store.save()
        XCTAssertNil(refused)
        let none = await server.created
        XCTAssertTrue(none.isEmpty)

        store.update { $0.phones = [MVContactForm.Entry(type: "cell", value: "+49 171 1")] }
        XCTAssertNil(store.saveBlockReason, "a number alone is a contact, shown by that number")
        XCTAssertTrue(store.canSave)
        await store.save()
        let created = await server.created
        XCTAssertEqual(created.first?.phones.map(\.number), ["+49 171 1"])
        XCTAssertNil(created.first?.summary, "the server shows it by the number")
    }

    func testAPhoneLineWithoutADigitKeepsTheContactFromBeingSaved() async {
        let contact = lena(name: ContactNameIO(given: "Lena", family: "Hofmann"))
        let (server, contacts) = await stores([contact])
        let store = form(.edit(contact.id), contacts, MVMemoryContactDrafts())
        await store.open()
        let line = MVContactForm.Entry(type: "work", value: "Lead designer")
        store.update { $0.phones.append(line) }
        XCTAssertEqual(store.form.phonesWithoutDigit, [line.id], "the line itself says why")
        XCTAssertNil(store.saveBlockReason, "the band under the bar stays as it was: nothing moves")
        XCTAssertFalse(store.canSave)
        _ = await store.save()
        let refused = await server.updates
        XCTAssertTrue(refused.isEmpty, "nothing was sent")

        store.update { form in
            if let index = form.phones.firstIndex(where: { $0.id == line.id }) {
                form.phones[index].value = "0241 555 12 ext 3"
            }
        }
        XCTAssertTrue(store.form.phonesWithoutDigit.isEmpty, "letters beside digits are a number")
        XCTAssertTrue(store.canSave)
    }

    func testASaveRefusedAsNotFoundSaysWhatIsGone() async {
        let contact = lena(name: ContactNameIO(given: "Lena", family: "Hofmann"))
        let (server, contacts) = await stores([contact])
        await server.refuse(contact.id, with: MVError.detail("Not Found", statusCode: 404))
        let store = form(.edit(contact.id), contacts, MVMemoryContactDrafts())
        await store.open()
        store.update { $0.jobTitle = "Designer" }
        _ = await store.save()
        XCTAssertEqual(
            store.saveFailure,
            "Not saved in “Personal”: the contact is no longer on the server. What you typed is kept.")
    }

    func testAnEditNothingWasChangedInHasNothingToSave() async {
        let contact = lena(name: ContactNameIO(given: "Lena", family: "Hofmann"))
        let (_, contacts) = await stores([contact])
        let store = form(.edit(contact.id), contacts, MVMemoryContactDrafts())
        await store.open()
        XCTAssertFalse(store.canSave)
        store.update { $0.jobTitle = "Designer" }
        XCTAssertTrue(store.canSave)
    }

    func testTheFormColoursAPersonAsTheListDoes() async {
        let contact = lena(name: ContactNameIO(given: "Lena", family: "Hofmann"))
        let (_, contacts) = await stores([contact])
        let store = form(.edit(contact.id), contacts, MVMemoryContactDrafts())
        await store.open()
        store.update { $0.given = "Lena Maria" }
        XCTAssertEqual(store.avatarIdentity, MVContactNames.avatarIdentity(contact))
    }

    // MARK: The red minus

    func testARemovedLineStaysInItsPlaceAndUndoBringsItBackWithWhatItHeld() async {
        let contact = lena(
            phones: [
                ContactPhoneIO(number: "+49 171 555 0142", type: "CELL"),
                ContactPhoneIO(number: "0241 1", type: "WORK"),
                ContactPhoneIO(number: "0241 2", type: "HOME"),
            ],
            name: ContactNameIO(given: "Lena", family: "Hofmann"))
        let (server, contacts) = await stores([contact])
        let store = form(.edit(contact.id), contacts, MVMemoryContactDrafts())
        await store.open()
        let work = store.form.phones[1]

        store.removeEntry(work.id, from: .phones)
        XCTAssertEqual(store.form.phones.map(\.value), ["+49 171 555 0142", "0241 2"], "Save would not send it")
        XCTAssertEqual(store.entryRows(.phones).map(\.id)[1], work.id, "drawn where it was, struck through")

        store.removeEntry(store.form.phones[0].id, from: .phones)
        store.undoRemoval(work.id)
        XCTAssertEqual(store.form.phones.map(\.value), ["0241 1", "0241 2"], "back after what was above it")
        XCTAssertEqual(store.form.phones.first?.type, "WORK")
        XCTAssertFalse(store.removals.contains { $0.id == work.id })

        store.update { $0.notes = "x" }
        await store.save()
        XCTAssertTrue(store.removals.isEmpty, "nothing to take back once saved")
        let request = await server.updates.first?.request
        XCTAssertEqual(request?.phones?.map(\.number), ["0241 1", "0241 2"])
    }

    func testAnEmptyLineGoesWithoutAnUndoAndTheBirthdayComesBackWhole() async {
        let contact = lena(name: ContactNameIO(given: "Lena", family: "Hofmann"))
        let (_, contacts) = await stores([contact])
        let store = form(.edit(contact.id), contacts, MVMemoryContactDrafts())
        await store.open()
        let blank = MVContactForm.Entry(type: "home", value: " ")
        store.update { $0.emails.append(blank) }
        store.removeEntry(blank.id, from: .emails)
        XCTAssertTrue(store.removals.isEmpty, "nothing typed, nothing to take back")

        let birthday = store.form.birthday
        store.removeBirthday()
        XCTAssertNil(store.form.birthday)
        guard let removed = store.removedBirthday else { return XCTFail("no Undo for the birthday") }
        store.undoRemoval(removed.id)
        XCTAssertEqual(store.form.birthday, birthday)
    }

    /// "Year unknown" switched on and off again gives back the year that was stored, so a look at
    /// the switch never writes a made-up year to every device; and an edit left that way sends no
    /// birthday at all.
    func testYearUnknownOnAndOffAgainKeepsTheStoredYear() async {
        let contact = lena(name: ContactNameIO(given: "Lena", family: "Hofmann"))
        let (server, contacts) = await stores([contact])
        let store = form(.edit(contact.id), contacts, MVMemoryContactDrafts())
        await store.open()
        XCTAssertEqual(store.form.birthday?.year, 1992, "the fixture's stored year")

        store.setBirthdayYearUnknown(true)
        XCTAssertNil(store.form.birthday?.year)
        store.setBirthdayYearUnknown(false)
        XCTAssertEqual(store.form.birthday?.year, 1992)

        store.update { $0.notes = "Has the key" }
        await store.save()
        let request = await server.updates.first?.request
        XCTAssertNil(request?.birthday, "the birthday did not change, so nothing is sent for it")
    }

    // MARK: Drafts

    func testANewContactsDraftIsTheWholeFormAndComesBackAfterTheAppWasClosed() async {
        let (_, contacts) = await stores([])
        let drafts = MVMemoryContactDrafts()
        let typedAt = Date(timeIntervalSince1970: 1_800_000_000)
        let first = form(.new(prefill: MVContactForm()), contacts, drafts, now: typedAt)
        await first.open()
        first.update {
            $0.given = "Tom"
            $0.notes = "Met at the climbing hall"
        }
        await first.flushDraft()

        let reopened = form(.new(prefill: MVContactForm()), contacts, drafts, now: typedAt.addingTimeInterval(600))
        await reopened.open()
        XCTAssertEqual(reopened.form.given, "Tom")
        XCTAssertEqual(reopened.form.notes, "Met at the climbing hall")
        XCTAssertEqual(reopened.restoredLine, "Restored what you had typed at 09:00.")
        XCTAssertTrue(reopened.isDirty, "closing it still asks")
    }

    func testAnEditsDraftIsLaidOverTheContactAsItIsNow() async {
        let contact = lena(name: ContactNameIO(given: "Lena", family: "Hofmann"))
        let (server, contacts) = await stores([contact])
        let drafts = MVMemoryContactDrafts()
        let typedAt = Date(timeIntervalSince1970: 1_800_000_000)
        let first = form(.edit(contact.id), contacts, drafts, now: typedAt)
        await first.open()
        first.update { $0.notes = "Has the key" }
        await first.flushDraft()

        let kept = await drafts.load(.edit(contact.id))
        guard case .edit(_, let changes, _) = kept?.kind else { return XCTFail("no edit draft") }
        XCTAssertEqual(
            changes,
            {
                var c = MVContactForm.Changes(); c.notes = "Has the key"; return c
            }(), "only what changed")

        // A week later the company changed on another device.
        let changed = ContactResponse(
            id: contact.id, addressbookId: contact.addressbookId, addressbookName: "Personal", readOnly: false,
            summary: contact.summary, emails: contact.emails, organization: "Studio Kaltwasser", phones: contact.phones,
            addresses: contact.addresses, birthday: contact.birthday, categories: contact.categories, name: contact.name
        )
        await server.setBook([changed])
        await contacts.refresh()
        let reopened = form(.edit(contact.id), contacts, drafts, now: typedAt.addingTimeInterval(7 * 86400))
        await reopened.open()

        XCTAssertEqual(reopened.form.company, "Studio Kaltwasser", "the other device's change shows")
        XCTAssertEqual(reopened.form.notes, "Has the key", "the person's own change is laid over it")
        XCTAssertEqual(
            reopened.restoredLine,
            "Restored what you had typed on Fri 15 Jan, 09:00. The contact changed since; your changes are laid over it."
        )
    }

    func testARefusedSaveKeepsTheFormAndItsDraftAndSaysWhatHappened() async {
        let (server, contacts) = await stores([])
        let drafts = MVMemoryContactDrafts()
        await server.setCreateRefusal(
            MVError.detail("A contact needs a name, a company, an email address or a phone number", statusCode: 422))
        let store = form(.new(prefill: MVContactForm()), contacts, drafts)
        await store.open()
        store.update { $0.given = "Tom" }

        let saved = await store.save()
        XCTAssertNil(saved)
        XCTAssertEqual(
            store.saveFailure,
            "Not saved in “Personal”: A contact needs a name, a company, an email address or a phone number. What you typed is kept."
        )
        XCTAssertEqual(store.form.given, "Tom")
        let draft = await drafts.load(.new)
        XCTAssertNotNil(draft, "what was typed outlives the app")

        await server.setCreateRefusal(URLError(.notConnectedToInternet))
        await store.save()
        XCTAssertEqual(
            store.saveFailure,
            "Not saved: the server cannot be reached. What you typed is kept on this phone; save again when you are online."
        )

        await server.setCreateRefusal(nil)
        let accepted = await store.save()
        XCTAssertNotNil(accepted)
        let left = await drafts.load(.new)
        XCTAssertNil(left, "the draft leaves once the server accepted")
        XCTAssertNotNil(contacts.contact(id: accepted!.id), "the new contact is in the list at once")
    }

    func testDiscardOnTheRestoredLineCanBeUndoneUntilTheFormCloses() async {
        let (_, contacts) = await stores([])
        let drafts = MVMemoryContactDrafts()
        let first = form(.new(prefill: MVContactForm()), contacts, drafts)
        await first.open()
        first.update { $0.notes = "Met at the climbing hall" }
        await first.flushDraft()

        let reopened = form(.new(prefill: MVContactForm()), contacts, drafts)
        await reopened.open()
        reopened.discardRestored()
        XCTAssertEqual(reopened.form.notes, "")
        await reopened.flushDraft()
        let kept = await drafts.load(.new)
        XCTAssertNotNil(kept, "one tap never throws the draft away while it can be undone")

        reopened.undoDiscard()
        XCTAssertEqual(reopened.form.notes, "Met at the climbing hall")
        XCTAssertNotNil(reopened.restoredLine)

        reopened.discardRestored()
        await reopened.closed()
        let left = await drafts.load(.new)
        XCTAssertNil(left, "closed after Discard, the draft goes")
    }

    func testAddOnOnePersonNeverOpensOrReplacesAnothersUnfinishedContact() async {
        let (server, contacts) = await stores([])
        let drafts = MVMemoryContactDrafts()
        let yesterday = form(.new(prefill: MVContactForm()), contacts, drafts)
        await yesterday.open()
        yesterday.update {
            $0.given = "Anna"
            $0.family = "Schmitz"
        }
        await yesterday.flushDraft()

        let tom = form(
            .new(prefill: .newContact(name: "Tom Webster", email: "tom@example.co.uk", addressbookId: nil)), contacts,
            drafts)
        await tom.open()
        XCTAssertEqual(tom.form.typedName, "Tom Webster", "the person tapped")
        XCTAssertEqual(tom.waitingDraftName, "Anna Schmitz")
        tom.update { $0.notes = "Webwerk" }
        await tom.save()

        let anna = await drafts.load(.new)
        guard case .new(let waiting) = anna?.kind else { return XCTFail("Anna's unfinished contact is gone") }
        XCTAssertEqual(waiting.typedName, "Anna Schmitz")
        let created = await server.created
        XCTAssertEqual(created.first?.name?.given, "Tom")
    }

    func testAddOnTheSamePersonContinuesTheirUnfinishedContact() async {
        let (_, contacts) = await stores([])
        let drafts = MVMemoryContactDrafts()
        let yesterday = form(.new(prefill: MVContactForm()), contacts, drafts)
        await yesterday.open()
        yesterday.update {
            $0.emails = [MVContactForm.Entry(type: "home", value: "Tom@Example.co.uk")]
            $0.notes = "Webwerk"
        }
        await yesterday.flushDraft()

        let tom = form(
            .new(prefill: .newContact(name: "Tom Webster", email: "tom@example.co.uk", addressbookId: nil)), contacts,
            drafts)
        await tom.open()
        XCTAssertEqual(tom.form.notes, "Webwerk")
        XCTAssertNil(tom.waitingDraftName)
        XCTAssertNotNil(tom.restoredLine)
    }

    func testDiscardingRemovesTheDraft() async {
        let (_, contacts) = await stores([])
        let drafts = MVMemoryContactDrafts()
        let store = form(.new(prefill: MVContactForm()), contacts, drafts)
        await store.open()
        store.update { $0.given = "Tom" }
        await store.flushDraft()
        await store.discard()
        // The sheet going away writes what it holds once more; a discarded form holds nothing to keep.
        await store.flushDraft()
        let left = await drafts.load(.new)
        XCTAssertNil(left)
    }

    func testADraftForAContactRemovedElsewhereIsOfferedAsANewContact() async {
        let contact = lena(name: ContactNameIO(given: "Lena", family: "Hofmann"))
        let drafts = MVMemoryContactDrafts()
        var changes = MVContactForm.Changes()
        changes.notes = "Has the key"
        await drafts.save(
            MVContactDraft(kind: .edit(contactId: contact.id, changes: changes, fingerprint: "x"), savedAt: Date()))

        await drafts.contactRemoved(contact, now: Date())

        let offered = await drafts.load(.new)
        guard case .new(let form) = offered?.kind else { return XCTFail("not offered as a new contact") }
        XCTAssertEqual([form.given, form.family, form.notes], ["Lena", "Hofmann", "Has the key"])
        let gone = await drafts.load(.edit(contact.id))
        XCTAssertNil(gone)
    }
}

extension FakeContactsServer {
    func setBooks(_ books: [AddressbookSummaryResponse]) { self.books = books }
}
