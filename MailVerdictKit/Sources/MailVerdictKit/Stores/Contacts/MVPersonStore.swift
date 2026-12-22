import Foundation
import Observation

/// One line of the "Mail with Lena" section.
public struct MVPersonMailRow: Equatable, Sendable, Identifiable {
    public let id: UUID
    public let subject: String
    public let snippet: String
    public let date: String
}

/// A person's page: opens at once from the book on the phone, follows it while open, and reads
/// the newest mail with the person from the server.
@Observable
@MainActor
public final class MVPersonStore {
    public enum MailState: Equatable, Sendable {
        case loading
        case loaded(rows: [MVPersonMailRow], total: Int)
        case failed
    }

    public let ref: MVPersonRef
    public private(set) var mail: MailState = .loading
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
    private let now: @Sendable () -> Date
    private let calendar: Calendar

    public static let mailRows = 3

    public init(
        ref: MVPersonRef, contacts: MVContactsStore, backend: any MVContactsBackend,
        now: @escaping @Sendable () -> Date = { Date() }, calendar: Calendar = .current
    ) {
        self.ref = ref
        self.contacts = contacts
        self.backend = backend
        self.now = now
        self.calendar = calendar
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
        await loadMail()
    }

    public func loadMail() async {
        guard let address = page?.mailAddresses.first else {
            mail = .loaded(rows: [], total: 0)
            return
        }
        if case .loaded = mail {} else { mail = .loading }
        do {
            let response = try await backend.mail(with: address, limit: Self.mailRows)
            mail = .loaded(rows: response.results.prefix(Self.mailRows).map(row), total: response.total)
        } catch {
            guard !error.mvIsCancellation else { return }
            if case .loaded = mail { return }
            mail = .failed
        }
    }

    private func row(_ result: SearchResult) -> MVPersonMailRow {
        let snippet = parseBoldMarkers(result.snippet ?? "").map(\.text).joined()
            .split(whereSeparator: \.isNewline).joined(separator: " ")
        let subject = result.subject?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return MVPersonMailRow(
            id: result.id, subject: subject.isEmpty ? "(no subject)" : subject, snippet: snippet,
            date: MVDateFormat.relativeDate(result.receivedAt, now: now(), calendar: calendar))
    }

    /// "All mail with Lena" and its count; `nil` while there is no mail to list.
    public var allMail: (title: String, count: Int)? {
        guard case .loaded(let rows, let total) = mail, !rows.isEmpty, let page else { return nil }
        return ("All mail with \(page.shortName)", max(total, rows.count))
    }
}
