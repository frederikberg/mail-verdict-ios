import Foundation
import Observation

/// One line of the "Mail with Lena" section, and the reader it opens: the conversation, paged
/// through the person's mail it was found in.
public struct MVPersonMailRow: Equatable, Sendable, Identifiable {
    public let id: UUID
    public let subject: String
    public let snippet: String
    public let date: String
    public let reader: ReaderContext
}

/// One "All mail with" line: the person's mail search for one of their addresses, and how many
/// mails the server counts for it. The search takes one address, so a person whose mail arrived
/// from several gets a line per address, each naming its address; one line alone names the person.
public struct MVPersonAllMail: Equatable, Sendable, Identifiable {
    public let title: String
    public let count: Int
    public let search: SearchContext
    public var id: String { search.query }
}

/// A person's page: opens at once from the book on the phone, follows it while open, and reads
/// the newest mail with the person from the server.
@Observable
@MainActor
public final class MVPersonStore {
    public enum MailState: Equatable, Sendable {
        case loading
        /// The newest conversations across every address, and the "All mail with" lines.
        case loaded(rows: [MVPersonMailRow], allMail: [MVPersonAllMail])
        case failed
    }

    public enum EventsState: Equatable, Sendable {
        case loading
        case loaded([MVPersonEventRow])
        case failed
    }

    public let ref: MVPersonRef
    public private(set) var mail: MailState = .loading
    /// The account of the newest mail with the person: the one a new mail to them is sent from.
    public private(set) var lastAccountId: UUID?
    /// `nil` where the page shows no events section.
    public private(set) var events: EventsState?
    /// The contact was removed while its page was open.
    public var wasDeleted: Bool {
        guard case .contact(let id) = ref else { return false }
        return wasInBook && contacts.contact(id: id) == nil
    }
    /// Neither the phone nor the server has the contact the page was opened for.
    public private(set) var notFound = false
    public private(set) var isLoading = false
    public private(set) var loadFailure: String?
    /// The contact read from the server for a page opened before the book on the phone had it.
    private var fetched: ContactResponse?
    /// The contact carrying the address of an address page, found by the server.
    private var resolved: ContactResponse?
    /// The book on the phone held the contact when the page opened.
    private var wasInBook = false

    private let contacts: MVContactsStore
    private let backend: any MVContactsBackend
    private let eventsBackend: (any MVPersonEventsBackend)?
    private let now: @Sendable () -> Date
    private let calendar: Calendar
    private let clock: MVCalendarClock

    public static let mailRows = 3

    /// `eventsBackend` `nil` leaves the events section out.
    public init(
        ref: MVPersonRef, contacts: MVContactsStore, backend: any MVContactsBackend,
        eventsBackend: (any MVPersonEventsBackend)? = nil, now: @escaping @Sendable () -> Date = { Date() },
        calendar: Calendar = .current, clock: MVCalendarClock = .current()
    ) {
        self.ref = ref
        self.contacts = contacts
        self.backend = backend
        self.eventsBackend = eventsBackend
        self.now = now
        self.calendar = calendar
        self.clock = clock
        events = eventsBackend == nil ? nil : .loading
    }

    /// The contact on the page, as the book on the phone holds it now.
    public var contact: ContactResponse? {
        let found: ContactResponse?
        switch ref {
        case .contact(let id):
            found = contacts.contact(id: id) ?? (wasDeleted ? nil : fetched)
        case .address(let email, _):
            found = contacts.contact(forEmail: email) ?? resolved
        }
        return found
    }

    /// What the page draws; `nil` while a contact page has nothing to show yet.
    public var page: MVPersonPage? {
        if let contact {
            return MVPersonPage.contact(contact, addressbooks: contacts.addressbooks, now: now(), calendar: calendar)
        }
        if case .address(let email, let name) = ref { return MVPersonPage.address(email: email, name: name) }
        return nil
    }

    public func load() async {
        isLoading = true
        loadFailure = nil
        defer { isLoading = false }
        await contacts.load()
        switch ref {
        case .contact(let id):
            wasInBook = contacts.contact(id: id) != nil
            if !wasInBook {
                do {
                    fetched = try await backend.contact(id: id)
                } catch  where error.mvIsNotFound {
                    notFound = true
                } catch {
                    loadFailure = error.mvUserMessage
                }
            }
        case .address(let email, _):
            if contacts.contact(forEmail: email) == nil, contacts.completedAt == nil {
                resolved = try? await backend.resolveContact(email: email)
            }
        }
        async let mailRead: Void = loadMail()
        async let eventsRead: Void = loadEvents()
        _ = await (mailRead, eventsRead)
    }

    /// Mail from or to any of the person's addresses (the search's from and to fields; an address
    /// only in copy is not found), newest first, one row per conversation, and an "All mail with"
    /// line for each address the server found mail for.
    public func loadMail() async {
        let addresses = Self.distinctAddresses(page?.mailAddresses ?? [])
        guard !addresses.isEmpty else {
            mail = .loaded(rows: [], allMail: [])
            return
        }
        if case .loaded = mail {} else { mail = .loading }
        do {
            var answers: [(address: String, response: SearchResponse)] = []
            for address in addresses {
                answers.append((address, try await backend.mail(with: address, limit: Self.mailPerAddress)))
            }
            let found = Dictionary(
                answers.flatMap { answer in answer.response.results.map { ($0.id, answer.address) } },
                uniquingKeysWith: { first, _ in first })
            let newest = Self.newestConversations(answers.map(\.response))
            lastAccountId = newest.first?.accountId
            mail = .loaded(
                rows: newest.map { row($0, address: found[$0.id] ?? addresses[0], addresses: addresses) },
                allMail: allMailLines(answers))
        } catch {
            guard !error.mvIsCancellation else { return }
            if case .loaded = mail { return }
            mail = .failed
        }
    }

    /// A line per address with mail. The server counts one address at a time, and a mail to two of
    /// them is in both counts, so the counts are never added up into one "all".
    private func allMailLines(_ answers: [(address: String, response: SearchResponse)]) -> [MVPersonAllMail] {
        let withMail = answers.filter { !$0.response.results.isEmpty }
        let name = page?.shortName ?? ""
        let namesThePerson = withMail.count == 1 && !name.isEmpty
        return withMail.map { answer in
            MVPersonAllMail(
                title: "All mail with \(namesThePerson ? name : answer.address)",
                count: max(answer.response.total, answer.response.results.count),
                search: Self.mailSearch(answer.address))
        }
    }

    /// Enough mails per address that three conversations remain once a long thread is one row.
    static let mailPerAddress = 20

    static func distinctAddresses(_ addresses: [String]) -> [String] {
        var seen = Set<String>()
        return addresses.map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    /// The newest mail of each conversation across every answer, newest first, at most `mailRows`.
    static func newestConversations(_ answers: [SearchResponse]) -> [SearchResult] {
        var seenMail = Set<UUID>()
        var seenThread = Set<UUID>()
        return answers.flatMap(\.results)
            .filter { seenMail.insert($0.id).inserted }
            .sorted { ($0.receivedAt ?? .distantPast) > ($1.receivedAt ?? .distantPast) }
            .filter { seenThread.insert($0.threadId).inserted }
            .prefix(mailRows).map { $0 }
    }

    /// The mail search for one of the person's addresses: what "All mail with" opens and what a
    /// row's reader pages through.
    public static func mailSearch(_ address: String) -> SearchContext {
        SearchContext(mode: .text, query: address, fields: [.from, .to])
    }

    /// "from Dana · Thanks, see you then", "to Dana": which way the mail went, then its first
    /// words. A snippet that is the matched address header (the search found the mail by its
    /// address) says nothing the direction does not, so it is left out. Today's time is the
    /// calendar's clock, as every time on this page.
    private func row(_ result: SearchResult, address: String, addresses: [String]) -> MVPersonMailRow {
        let snippet = parseBoldMarkers(result.snippet ?? "").map(\.text).joined()
            .split(whereSeparator: \.isNewline).joined(separator: " ")
        let subject = result.subject?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let name = page.map(\.shortName).flatMap { $0.isEmpty ? nil : $0 } ?? address
        let fromThem = addresses.contains { sameAddress($0, result.fromAddr) }
        let direction = "\(fromThem ? "from" : "to") \(name)"
        let words = snippet.contains("@") ? "" : snippet.trimmingCharacters(in: .whitespaces)
        return MVPersonMailRow(
            id: result.id, subject: subject.isEmpty ? "(no subject)" : subject,
            snippet: words.isEmpty ? direction : "\(direction) · \(words)",
            date: MVDateFormat.relativeDate(
                result.receivedAt, now: now(), calendar: calendar, time: { [clock] in clock.time($0) }),
            reader: ReaderContext(source: .search(Self.mailSearch(address)), messageId: result.id))
    }

    /// The "All mail with" lines under the person's newest mail; none while there is no mail to list.
    public var allMail: [MVPersonAllMail] {
        guard case .loaded(let rows, let lines) = mail, !rows.isEmpty else { return [] }
        return lines
    }

    /// The person's next events (`MVPersonEvents`). A person without a mail address has none to
    /// look for, so the section holds only its "New event with" line.
    public func loadEvents() async {
        guard let eventsBackend else { return }
        let addresses = Self.distinctAddresses(page?.mailAddresses ?? [])
        guard !addresses.isEmpty else {
            events = .loaded([])
            return
        }
        if case .loaded = events {} else { events = .loading }
        do {
            async let found = eventsBackend.events(
                with: addresses, limit: MVPersonEvents.searchLimit, timeZone: clock.timeZone)
            // Without the calendars every row still reads; only its colour falls back.
            async let calendars = (try? eventsBackend.calendars()) ?? []
            let (response, known) = try await (found, calendars)
            events = .loaded(MVPersonEvents.rows(response.hits, calendars: known, now: now(), clock: clock))
        } catch {
            guard !error.mvIsCancellation else { return }
            if case .loaded = events { return }
            events = .failed
        }
    }
}
