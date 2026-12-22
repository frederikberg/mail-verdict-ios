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

/// A person's page: opens at once from the book on the phone, follows it while open, and reads
/// the newest mail with the person from the server.
@Observable
@MainActor
public final class MVPersonStore {
    public enum MailState: Equatable, Sendable {
        case loading
        /// `total` is `nil` when it cannot be said truthfully (a person with several addresses).
        case loaded(rows: [MVPersonMailRow], total: Int?)
        case failed
    }

    public enum EventsState: Equatable, Sendable {
        case loading
        case loaded([MVPersonEventRow])
        case failed
    }

    public let ref: MVPersonRef
    public private(set) var mail: MailState = .loading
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
    /// only in copy is not found), newest first, one row per conversation. The server counts one
    /// address at a time and a mail to two of them would count twice, so a total is kept only for a
    /// person with one address.
    public func loadMail() async {
        let addresses = Self.distinctAddresses(page?.mailAddresses ?? [])
        guard !addresses.isEmpty else {
            mail = .loaded(rows: [], total: 0)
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
            mail = .loaded(
                rows: Self.newestConversations(answers.map(\.response)).map {
                    row($0, address: found[$0.id] ?? addresses[0])
                },
                total: answers.count == 1 ? answers[0].response.total : nil)
        } catch {
            guard !error.mvIsCancellation else { return }
            if case .loaded = mail { return }
            mail = .failed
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

    private func row(_ result: SearchResult, address: String) -> MVPersonMailRow {
        let snippet = parseBoldMarkers(result.snippet ?? "").map(\.text).joined()
            .split(whereSeparator: \.isNewline).joined(separator: " ")
        let subject = result.subject?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return MVPersonMailRow(
            id: result.id, subject: subject.isEmpty ? "(no subject)" : subject, snippet: snippet,
            date: MVDateFormat.relativeDate(result.receivedAt, now: now(), calendar: calendar),
            reader: ReaderContext(source: .search(Self.mailSearch(address)), messageId: result.id))
    }

    /// "All mail with Lena", how many mails that is when it can be counted, and the search it
    /// opens (the first address's: the search takes one); `nil` while there is no mail to list.
    public var allMail: (title: String, count: Int?, search: SearchContext)? {
        guard case .loaded(let rows, let total) = mail, !rows.isEmpty, let page,
            let address = Self.distinctAddresses(page.mailAddresses).first
        else { return nil }
        return ("All mail with \(page.shortName)", total.map { max($0, rows.count) }, Self.mailSearch(address))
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
