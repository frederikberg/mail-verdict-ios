import XCTest

@testable import MailVerdictKit

final class PersonPageTests: XCTestCase {

    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return calendar
    }()

    private func day(_ year: Int, _ month: Int, _ day: Int) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 14))!
    }

    private func page(_ contact: ContactResponse) -> MVPersonPage {
        MVPersonPage.contact(contact, addressbooks: [], now: day(2026, 12, 22), calendar: calendar)
    }

    // MARK: The four buttons

    func testAButtonIsLiveExactlyWhenTheContactHasItsData() {
        let mailOnly = page(ContactsTestData.contact(1, "Ada", emails: ["ada@example.org"]))
        XCTAssertEqual(mailOnly.actions.filter(\.isEnabled).map(\.kind), [.mail])

        let phoneOnly = page(ContactsTestData.contact(2, "Opa", phones: ["+49 2402 555 011"]))
        XCTAssertEqual(phoneOnly.actions.filter(\.isEnabled).map(\.kind), [.call, .message])

        let full = page(
            ContactsTestData.contact(
                3, "Lena", emails: ["lena@example.com"], phones: ["0171 555"], addresses: ["Street 1, 52070 Aachen"]))
        XCTAssertEqual(full.actions.filter(\.isEnabled).map(\.kind), [.mail, .call, .message, .directions])

        let notAContact = MVPersonPage.address(email: "tom@example.co.uk", name: "Tom Webster")
        XCTAssertEqual(notAContact.actions.filter(\.isEnabled).map(\.kind), [.mail])
        XCTAssertTrue(notAContact.isNotAContact)
    }

    /// The page only hands off to the phone's own apps: a dialer, Messages, Maps over https. Nothing
    /// that could run in the app or reach the phone's own address book.
    func testEveryHandOffIsADialerMessagesOrMapsURL() {
        let full = page(
            ContactsTestData.contact(
                3, "Lena", emails: ["lena@example.com"], phones: ["+49 (171) 555-0142", "0241 555"],
                urls: ["javascript:alert(1)", "lena.example.com"], addresses: ["Lothringerstraße 61, 52070 Aachen"]))
        let urls =
            full.actions.flatMap(\.targets).compactMap(\.url)
            + (full.phones + full.addresses + full.websites).flatMap { [$0.tap, $0.trailing] }.compactMap { $0 }
        XCTAssertEqual(Set(urls.compactMap(\.scheme)), ["tel", "sms", "https"])
        XCTAssertEqual(full.actions.first { $0.kind == .call }?.primary?.url?.absoluteString, "tel:+491715550142")
        XCTAssertEqual(full.actions.first { $0.kind == .call }?.targets.count, 2, "a long press lists every number")
        XCTAssertEqual(full.websites.map(\.value), ["lena.example.com"], "a script link is never offered")
        XCTAssertNil(full.actions.first { $0.kind == .mail }?.primary?.url, "mail opens the app's own composer")
    }

    func testAFaxNumberIsCalledButNeverTexted() {
        let contact = ContactResponse(
            id: UUID(), addressbookId: ContactsTestData.bookId, addressbookName: "Personal", readOnly: false,
            summary: "Praxis",
            phones: [
                ContactPhoneIO(number: "+49 241 1", type: "work,FAX"),
                ContactPhoneIO(number: "+49 171 2", type: "cell"),
            ])
        let page = page(contact)
        XCTAssertEqual(page.phones.map { $0.trailing != nil }, [false, true])
        XCTAssertEqual(page.actions.first { $0.kind == .message }?.targets.map(\.value), ["+49 171 2"])
        XCTAssertEqual(page.actions.first { $0.kind == .call }?.targets.count, 2)
    }

    /// "Mail with Lena" for a card with a given name; a card stored as one name is never cut to its
    /// first word, which would make "Studio front desk" a person called Studio, but loses its title.
    func testThePageAddressesAPersonByGivenNameAndAnythingElseWhole() {
        let desk = page(ContactsTestData.contact(1, "Studio front desk", emails: ["desk@example.org"]))
        XCTAssertEqual(desk.shortName, "Studio front desk")
        let doctor = page(ContactsTestData.contact(2, "Dr. Petra Weber", phones: ["+49 241 555"]))
        XCTAssertEqual(doctor.shortName, "Petra Weber")
    }

    /// One person, one colour: the avatar follows the first mail address, as the mail list's does.
    func testTheAvatarFollowsTheFirstMailAddressWhereThereIsOne() {
        let lena = ContactsTestData.contact(1, "Lena", emails: ["lena@example.com", "lena@work.example"])
        XCTAssertEqual(page(lena).avatarIdentity, "lena@example.com")
        let opa = ContactsTestData.contact(2, "Opa", phones: ["+49 2402 555 011"])
        XCTAssertEqual(page(opa).avatarIdentity, opa.id.uuidString)
    }

    func testTheAlphabetEdgeHasEveryLetterAndALetterWithoutContactsJumpsOn() {
        XCTAssertEqual(MVContactNames.indexTitles.count, 27)
        XCTAssertEqual(MVContactNames.indexTitles.first, "A")
        XCTAssertEqual(MVContactNames.indexTitles.last, "#")
        let keys = ["A", "B", "D", "M", "#"]
        XCTAssertEqual(MVContactNames.section(forIndexTitle: "B", in: keys), 1)
        XCTAssertEqual(MVContactNames.section(forIndexTitle: "C", in: keys), 2, "C has no one: D is next")
        XCTAssertEqual(MVContactNames.section(forIndexTitle: "Z", in: keys), 4, "nothing after Z but #")
        XCTAssertEqual(MVContactNames.section(forIndexTitle: "Z", in: ["A", "B"]), 1, "past the end: the last")
        XCTAssertNil(MVContactNames.section(forIndexTitle: "A", in: []))
    }

    func testAReadOnlyContactSaysWhereItIsAndCannotBeEdited() {
        let contact = ContactsTestData.contact(1, "Grace Hopper", emails: ["grace@example.mil"], readOnly: true)
        let books = [
            AddressbookSummaryResponse(
                id: ContactsTestData.bookId, davAccountId: UUID(), davAccountName: "Navy",
                displayName: "Company directory",
                readOnly: true, totalCount: 1)
        ]
        let page = MVPersonPage.contact(contact, addressbooks: books, now: Date(), calendar: calendar)
        XCTAssertEqual(page.readOnlyBook, "Company directory")
        XCTAssertFalse(page.canEdit)
    }

    // MARK: Birthdays

    func testBirthdayPillsOnTheListAndThePage() throws {
        let now = day(2026, 12, 22)
        let today = try XCTUnwrap(MVContactBirthday("1992-12-22"))
        XCTAssertEqual(today.listPill(now: now, calendar: calendar), "today")
        XCTAssertEqual(today.pagePill(now: now, calendar: calendar), "turns 34 today")

        let saturday = try XCTUnwrap(MVContactBirthday("--12-26"))
        XCTAssertEqual(saturday.listPill(now: now, calendar: calendar), "Sat")
        XCTAssertEqual(saturday.nearness(now: now, calendar: calendar), .thisWeek)
        XCTAssertEqual(saturday.pagePill(now: now, calendar: calendar), "in 4 days")

        let march = try XCTUnwrap(MVContactBirthday("1992-03-12"))
        XCTAssertNil(march.listPill(now: now, calendar: calendar))
        XCTAssertEqual(march.pagePill(now: now, calendar: calendar), "turns 35 in 80 days")
        XCTAssertEqual(march.dateText(calendar: calendar), "12 March 1992")

        let newYear = try XCTUnwrap(MVContactBirthday("2000-01-01"))
        XCTAssertEqual(newYear.daysUntilNext(now: now, calendar: calendar), 10, "the next one is in the new year")

        let leap = try XCTUnwrap(MVContactBirthday("2004-02-29"))
        XCTAssertEqual(leap.daysUntilNext(now: day(2027, 2, 28), calendar: calendar), 0)
        XCTAssertNil(MVContactBirthday("2004-04-31"))
        XCTAssertEqual(MVContactBirthday.monthNames.first, "January", "the form's wheel names months in words")
        XCTAssertEqual(MVContactBirthday.monthNames.count, 12)
    }

    /// A birthday saved without its year, in either way a server passes it on: Apple's year 1604
    /// or `--MM-DD`. Neither has an age, on the page or in the list.
    func testABirthdayWithoutItsYearHasNoAge() throws {
        let now = day(2026, 12, 22)
        for raw in ["1604-03-12", "--03-12"] {
            let birthday = try XCTUnwrap(MVContactBirthday(raw), raw)
            XCTAssertNil(birthday.year, raw)
            XCTAssertEqual(birthday.dateText(calendar: calendar), "12 March", raw)
            XCTAssertEqual(birthday.pagePill(now: now, calendar: calendar), "in 80 days", raw)
        }
        let soon = try XCTUnwrap(MVContactBirthday("1604-12-24"))
        XCTAssertEqual(soon.listPill(now: now, calendar: calendar), "Thu")
        XCTAssertEqual(soon.pagePill(now: now, calendar: calendar), "in 2 days")
        let form = MVContactForm(contact: ContactsTestData.contact(1, "Ada", birthday: "1604-03-12"))
        XCTAssertEqual(
            form.birthday, MVContactForm.Birthday(day: 12, month: 3, year: nil), "the form says Year unknown")
    }
}

@MainActor
final class PersonStoreTests: XCTestCase {

    func testAContactDeletedWhileItsPageIsOpenSaysSo() async {
        let lena = ContactsTestData.contact(1, "Lena Hofmann", emails: ["lena@example.com"])
        let server = FakeContactsServer([lena])
        let contacts = MVContactsStore(backend: server, storage: MVMemoryContactsCopy(), saveDelay: .milliseconds(1))
        await contacts.refresh()
        let person = MVPersonStore(ref: .contact(lena.id), contacts: contacts, backend: server)
        await person.load()
        XCTAssertEqual(person.page?.name, "Lena Hofmann")
        XCTAssertFalse(person.wasDeleted)

        contacts.apply([.contactObjectChanged(objectId: lena.id, addressbookId: nil, op: "delete")])

        XCTAssertTrue(person.wasDeleted)
        XCTAssertNil(person.page)
    }

    private func mail(
        _ subject: String, thread: Int, hoursAgo: Double, from: String, snippet: String = "Hi **Sam**, see you"
    ) -> SearchResult {
        SearchResult(
            id: UUID(), accountId: UUID(), folderId: UUID(),
            threadId: UUID(uuidString: String(format: "00000000-0000-4000-8000-%012x", thread))!, subject: subject,
            fromAddr: from, toAddrs: nil, receivedAt: Date(timeIntervalSince1970: 1_800_000_000 - hoursAgo * 3600),
            snippet: snippet, mirroredAt: Date())
    }

    /// A mail row says which way the mail went, by the person's name: the sender in its header
    /// form is still the person, and a snippet that is only the matched address header is left out
    /// rather than printed as `"Name" <address>`.
    func testAMailRowSaysWhichWayItWentByNameNeverInTheHeadersForm() async {
        let dana = ContactsTestData.contact(3, "Dana Whitfield", emails: ["dana.whitfield@example.org"])
        let server = FakeContactsServer([dana])
        await server.setMail(
            SearchResponse(
                results: [
                    mail(
                        "Invitation: Design review", thread: 1, hoursAgo: 2,
                        from: "\"Dana Whitfield\" <Dana.Whitfield@example.org>",
                        snippet: "\"Dana Whitfield\" <dana.whitfield@example.org>"),
                    mail(
                        "Accepted: Supplier lunch", thread: 2, hoursAgo: 1, from: "sam@example.com",
                        snippet: "sam@example.com dana.whitfield@example.org"),
                ], hasMore: false, nextCursor: nil, query: "", total: 2),
            for: "dana.whitfield@example.org")
        let contacts = MVContactsStore(backend: server, storage: MVMemoryContactsCopy(), saveDelay: .milliseconds(1))
        await contacts.refresh()
        let person = MVPersonStore(ref: .contact(dana.id), contacts: contacts, backend: server)

        await person.load()

        guard case .loaded(let rows, _) = person.mail else { return XCTFail("mail never loaded") }
        XCTAssertEqual(rows.map(\.snippet), ["to Dana Whitfield", "from Dana Whitfield"])
    }

    /// A person with two addresses: mail to either is listed, newest first and one row per
    /// conversation. "All mail" is a line per address, each naming the address it opens and that
    /// address's own count: one line called "all" would open the first address's mail alone, and
    /// the two counts added up would count a mail to both twice.
    func testMailWithAPersonCoversEveryAddressAndEachAllMailLineSaysWhichAddress() async {
        let lena = ContactsTestData.contact(1, "Lena Hofmann", emails: ["lena@example.com", "Lena@Work.example"])
        let server = FakeContactsServer([lena])
        await server.setMail(
            SearchResponse(
                results: [
                    mail("Climbing", thread: 1, hoursAgo: 1, from: "lena@example.com"),
                    mail("Re: Climbing", thread: 1, hoursAgo: 5, from: "lena@example.com"),
                    mail("Book club", thread: 2, hoursAgo: 30, from: "lena@example.com"),
                ], hasMore: true, nextCursor: "x", query: "", total: 47),
            for: "lena@example.com")
        await server.setMail(
            SearchResponse(
                results: [mail("Design review", thread: 3, hoursAgo: 3, from: "lena@work.example")], hasMore: false,
                nextCursor: nil, query: "", total: 1),
            for: "lena@work.example")
        let contacts = MVContactsStore(backend: server, storage: MVMemoryContactsCopy(), saveDelay: .milliseconds(1))
        await contacts.refresh()
        let person = MVPersonStore(ref: .contact(lena.id), contacts: contacts, backend: server)

        await person.load()

        let asked = await server.mailAddressesAsked
        XCTAssertEqual(Set(asked), ["lena@example.com", "lena@work.example"])
        guard case .loaded(let rows, _) = person.mail else { return XCTFail("mail never loaded") }
        XCTAssertEqual(rows.map(\.subject), ["Climbing", "Design review", "Book club"])
        XCTAssertEqual(
            rows.first?.snippet, "from Lena Hofmann · Hi Sam, see you", "search marks are not shown as asterisks")
        XCTAssertEqual(
            person.allMail.map(\.title), ["All mail with lena@example.com", "All mail with lena@work.example"])
        XCTAssertEqual(person.allMail.map(\.count), [47, 1])
        XCTAssertEqual(person.allMail.map(\.search.query), ["lena@example.com", "lena@work.example"])
    }

    func testMailWithAPersonOfOneAddressCarriesTheServersTotal() async {
        let ada = ContactsTestData.contact(2, "Ada Lovelace", emails: ["ada@example.org"])
        let server = FakeContactsServer([ada])
        await server.setMail(
            SearchResponse(
                results: [mail("Engines", thread: 1, hoursAgo: 1, from: "ada@example.org")], hasMore: true,
                nextCursor: "x", query: "", total: 47))
        let contacts = MVContactsStore(backend: server, storage: MVMemoryContactsCopy(), saveDelay: .milliseconds(1))
        await contacts.refresh()
        let person = MVPersonStore(ref: .contact(ada.id), contacts: contacts, backend: server)

        await person.load()

        XCTAssertEqual(person.allMail.map(\.count), [47])
        XCTAssertEqual(person.allMail.first?.title, "All mail with Ada Lovelace", "one line names the person")
    }

    func testAnAddressThatBelongsToAContactOpensThatContact() async {
        let lena = ContactsTestData.contact(1, "Lena Hofmann", emails: ["Lena@Example.com"])
        let server = FakeContactsServer([lena])
        let contacts = MVContactsStore(backend: server, storage: MVMemoryContactsCopy(), saveDelay: .milliseconds(1))
        await contacts.refresh()

        let person = MVPersonStore(
            ref: .address(email: "lena@example.com", name: "L. H."), contacts: contacts, backend: server)
        await person.load()

        XCTAssertEqual(person.page?.isNotAContact, false)
        XCTAssertEqual(person.page?.name, "Lena Hofmann")
    }
}

final class ContactsGeometryAndCopyTests: XCTestCase {

    private func item(_ key: String, _ n: Int) -> MVContactsItem {
        let base = Int(key.unicodeScalars.first?.value ?? 0) * 1000
        return .contact(UUID(uuidString: String(format: "00000000-0000-4000-8000-%012x", base + n))!)
    }

    private func sections(_ counts: [String: Int]) -> [MVContactsSection] {
        counts.keys.sorted().map { key in
            MVContactsSection(
                id: key, title: key, indexTitle: key, items: (0..<counts[key, default: 0]).map { item(key, $0) })
        }
    }

    /// The reader's row stays exactly where it was when contacts are added above it.
    func testTheReadersRowStaysPutWhenRowsArriveAbove() throws {
        let geometry = MVContactsListGeometry(headerHeight: 28, rowHeight: 60, topInset: 100, viewportHeight: 700)
        let before = sections(["A": 5, "C": 8, "M": 20])
        let offset = 900.0
        let anchor = try XCTUnwrap(geometry.anchor(offsetY: offset, in: before))

        var after = sections(["A": 9, "B": 3, "C": 8, "M": 20])
        after[2] = before[1]
        after[3] = before[2]
        let restored = try XCTUnwrap(geometry.offsetY(restoring: anchor, in: after))

        XCTAssertEqual(geometry.anchor(offsetY: restored, in: after), anchor)
        XCTAssertEqual(restored - offset, 4 * 60 + 28 + 3 * 60, "moved by exactly what arrived above")
    }

    func testARestoreForARowThatLeftLandsOnItsSection() throws {
        let geometry = MVContactsListGeometry(headerHeight: 28, rowHeight: 60, viewportHeight: 200)
        let before = sections(["A": 5, "C": 8])
        let anchor = try XCTUnwrap(geometry.anchor(offsetY: 5 * 60 + 28 + 28 + 60, in: before))
        let after = [
            before[0],
            MVContactsSection(id: "C", title: "C", indexTitle: "C", items: Array(before[1].items.dropFirst(2))),
        ]

        XCTAssertEqual(geometry.offsetY(restoring: anchor, in: after), 28 + 5 * 60)
    }

    func testTheCopyOnDiskReadsBackAndAnUnreadableOneIsDropped() async throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("contacts-copy-\(UUID())")
        defer { try? FileManager.default.removeItem(at: base) }
        let directory = MVContactsDiskCopy.directory(base: base, serverURL: "https://mail.example.org")
        let copy = MVContactsCopy(contacts: ContactsTestData.numbered(3), completedAt: Date(timeIntervalSince1970: 1e9))
        let disk = MVContactsDiskCopy(directory: directory)
        await disk.save(copy)
        let read = await MVContactsDiskCopy(directory: directory).load()
        XCTAssertEqual(read, copy)

        try Data(#"{"version": 99, "value": {}}"#.utf8).write(to: disk.fileURL)
        let unreadable = await MVContactsDiskCopy(directory: directory).load()
        XCTAssertNil(unreadable)
        XCTAssertFalse(FileManager.default.fileExists(atPath: disk.fileURL.path))

        MVContactsDiskCopy.removeAll(under: base)
        XCTAssertFalse(FileManager.default.fileExists(atPath: base.path))
    }

    // MARK: Reaching the screens

    /// With the switch off, the contacts screens draw only in a fixture run: a released build,
    /// which has none, cannot reach them however a route arrives.
    func testNoContactsDestinationIsReachableWithTheSwitchOffOutsideFixtureMode() {
        let areaRoutes: [Route] = [
            .contacts, .person(.contact(UUID())), .person(.address(email: "a@example.org", name: nil)),
            .contactGroup("Family"),
            .addressBooks,
            .calendar,
        ]
        for route in areaRoutes {
            XCTAssertFalse(off(route, fixtureMode: false), "\(route)")
            XCTAssertTrue(off(route, fixtureMode: true), "\(route)")
        }
        XCTAssertTrue(off(.orders, fixtureMode: false))
    }

    private func off(_ route: Route, fixtureMode: Bool) -> Bool {
        MVCalendarContactsGate.allowsDestination(
            route, areasAreReachable: false, areasAreOffered: false, fixtureMode: fixtureMode)
    }
}
