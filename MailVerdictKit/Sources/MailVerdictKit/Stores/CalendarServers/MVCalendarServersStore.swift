import Foundation
import Observation

/// What the calendar servers' section needs of the server.
public protocol MVCalendarServersBackend: Sendable {
    func listDavAccounts() async throws -> [DavAccountResponse]
    func syncDavAccount(id: UUID) async throws -> DavSyncRequested
    func updateDavAccount(id: UUID, _ request: DavAccountUpdateRequest) async throws -> DavAccountResponse
}

extension MVApiClient: MVCalendarServersBackend {}

/// One calendar server as its row says it: the name, how it is, one line of detail and the one
/// thing the phone can do about it.
public struct MVCalendarServerRow: Identifiable, Equatable, Sendable {
    public enum Status: Equatable, Sendable {
        /// `listsNothing`: synced, and the server lists no calendar and no address book, which is
        /// also how a server that stopped letting MailVerdict in reads.
        case healthy, listsNothing, syncing, retrying, failing, paused
    }

    public enum Action: Equatable, Sendable {
        case syncNow, changePassword

        public var title: String {
            switch self {
            case .syncNow: return "Sync now"
            case .changePassword: return "Change password"
            }
        }
    }

    public let id: UUID
    public let name: String
    public let status: Status
    public let detail: String
    /// What the row offers; empty when the phone can do nothing.
    public let actions: [Action]

    /// The server's state in words. Change password is offered only when the server's error says
    /// the sign-in was refused or the server did not show the account; a server that cannot be
    /// reached says so and offers Sync now, and any other error shows the server's own words with
    /// Sync now, never a guessed cause.
    public init(_ account: DavAccountResponse, now: Date) {
        id = account.id
        name = account.name
        let syncedBefore = account.collections.contains(where: \.initialSyncDone)
        let trimmed = account.stateError?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let error: String? = trimmed.isEmpty ? nil : trimmed
        let state = account.isActive ? account.state : "disabled"
        switch state {
        case "disabled":
            status = .paused
            detail = "Paused. It is resumed on the web."
            actions = []
        case "error":
            status = syncedBefore ? .retrying : .failing
            switch MVCalendarServerError.kind(problem: account.stateProblem, error: error) {
            case .signInRefused:
                detail = "The server refused the sign-in. The password was probably changed."
                actions = [.changePassword]
            case .accountNotFound:
                detail = "The server did not show this account. A changed password is the usual reason."
                actions = [.changePassword]
            case .unreachable:
                detail =
                    syncedBefore
                    ? "The server cannot be reached right now. It is tried again by itself."
                    : "This server has never answered. Check its address on the web; it is tried again by itself."
                actions = [.syncNow]
            case .unknown:
                detail = syncedBefore ? "Reconnecting after: \(error ?? "an error")" : error ?? "Could not connect."
                actions = [.syncNow]
            }
        case "locked":
            status = .syncing
            detail = "Catching up after a restart. This continues by itself."
            actions = []
        case "created", "syncing":
            status = .syncing
            detail = syncedBefore ? Self.contents(account, now: now) : "Fetching calendars and contacts…"
            actions = [.syncNow]
        default:
            status = Self.listsNothing(account) ? .listsNothing : .healthy
            detail = Self.contents(account, now: now)
            actions = [.syncNow]
        }
    }

    static func listsNothing(_ account: DavAccountResponse) -> Bool {
        account.lastPolledAt != nil && !account.collections.contains { ["calendar", "addressbook"].contains($0.kind) }
    }

    /// "7 calendars, 2 address books · synced 2m ago". A server synced that lists nothing says so:
    /// "yet" would promise something is coming.
    static func contents(_ account: DavAccountResponse, now: Date) -> String {
        let calendars = account.collections.filter { $0.kind == "calendar" }.count
        let books = account.collections.filter { $0.kind == "addressbook" }.count
        var parts: [String] = []
        if calendars > 0 { parts.append(calendars == 1 ? "1 calendar" : "\(calendars) calendars") }
        if books > 0 { parts.append(books == 1 ? "1 address book" : "\(books) address books") }
        let nothing = listsNothing(account) ? "No calendars or address books found" : "Nothing to show yet"
        let what = parts.isEmpty ? nothing : parts.joined(separator: ", ")
        let when = account.lastPolledAt.map { "synced \(MVDateFormat.relativeAgo($0, now: now))" } ?? "not synced yet"
        return "\(what) · \(when)"
    }
}

/// What went wrong with a calendar server. The server says it (`DavAccountResponse.stateProblem`),
/// and its answer wins; a kind it names that this phone does not know is unknown. Only a server too
/// old to say leaves it to the error's own words (`kind(_:)`).
public enum MVCalendarServerError: Equatable, Sendable {
    case signInRefused, accountNotFound, unreachable, unknown

    static func kind(problem: String?, error: String?) -> MVCalendarServerError {
        switch problem {
        case nil: return kind(error)
        case "sign_in_refused": return .signInRefused
        case "account_not_found": return .accountNotFound
        case "unreachable": return .unreachable
        default: return .unknown
        }
    }

    /// The error text read the way the server reads it: the sign-in counts as refused only where
    /// the text says so, an HTTP 401 or 403 or the words a refusal is reported in. A network
    /// failure is named by the errors the sync's fetch and socket layers write. A server that
    /// answers without showing the account (no principal found) is what a refused sign-in reads as
    /// when no status reaches the text, so it is its own kind. Anything else is unknown, never a
    /// password problem.
    static func kind(_ error: String?) -> MVCalendarServerError {
        guard let text = error?.lowercased() else { return .unknown }
        if text.range(of: #"\b40[13]\b"#, options: .regularExpression) != nil
            || refusedWords.contains(where: text.contains)
        {
            return .signInRefused
        }
        if unreachableWords.contains(where: text.contains) { return .unreachable }
        if text.contains("current-user-principal") { return .accountNotFound }
        return .unknown
    }

    private static let refusedWords = [
        "unauthorized", "forbidden", "authentication failed", "invalid credentials", "login failed",
    ]
    private static let unreachableWords = [
        "fetch failed", "econnrefused", "econnreset", "enotfound", "eai_again", "getaddrinfo", "ehostunreach",
        "enetunreach", "etimedout", "timed out", "timeout", "socket hang up",
    ]
}

/// The person's calendar servers: the answer to "has this person a calendar server" that the shell
/// shows the areas by, and the rows of the servers' section with Sync now and Change password.
/// Re-read when the stream announces a server or its collections changed, and on reconnect.
@Observable
@MainActor
public final class MVCalendarServersStore {
    public private(set) var accounts: [DavAccountResponse]?
    /// The servers could not be read and nothing is known.
    public private(set) var loadFailure: String?
    /// The server a request is on its way for.
    public private(set) var working: UUID?
    /// What went wrong with the last Sync now, by server.
    public private(set) var actionFailure: [UUID: String] = [:]

    private let backend: any MVCalendarServersBackend
    private let now: @Sendable () -> Date
    private var liveToken: MVSubscriptionToken?
    private var wasConnected: Bool?
    private var loadGeneration = 0

    public init(backend: any MVCalendarServersBackend, now: @escaping @Sendable () -> Date = { Date() }) {
        self.backend = backend
        self.now = now
    }

    /// `nil` until the first answer.
    public var hasCalendarServer: Bool? { accounts.map { !$0.isEmpty } }

    public var rows: [MVCalendarServerRow] {
        let now = now()
        return (accounts ?? []).map { MVCalendarServerRow($0, now: now) }
    }

    public func load() async {
        loadGeneration += 1
        let generation = loadGeneration
        do {
            let read = try await backend.listDavAccounts()
            guard generation == loadGeneration else { return }
            accounts = read.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            loadFailure = nil
        } catch {
            guard generation == loadGeneration, accounts == nil else { return }
            loadFailure = error.mvUserMessage
        }
    }

    public func syncNow(_ id: UUID) async {
        guard working == nil else { return }
        working = id
        defer { working = nil }
        do {
            _ = try await backend.syncDavAccount(id: id)
            actionFailure[id] = nil
            await load()
        } catch {
            actionFailure[id] = "Sync was not started: \(error.mvUserMessage)"
        }
    }

    /// The new password, sent alone; the server reconnects with it. The answer is `nil` when it
    /// was taken, else the reason it was not, for the sheet to keep the typed password beside.
    public func changePassword(_ id: UUID, to password: String) async -> String? {
        guard !password.isEmpty else { return "Enter the new password." }
        guard working == nil else { return "Another change is still on its way." }
        working = id
        defer { working = nil }
        do {
            let updated = try await backend.updateDavAccount(id: id, DavAccountUpdateRequest(password: password))
            if let index = accounts?.firstIndex(where: { $0.id == id }) { accounts?[index] = updated }
            actionFailure[id] = nil
            return nil
        } catch {
            return "The password was not changed: \(error.mvUserMessage)"
        }
    }

    public func subscribeToLive(_ hub: LiveEventHub) {
        guard liveToken == nil else { return }
        liveToken = hub.subscribe(self)
    }
}

extension MVCalendarServersStore: LiveEventSubscriber {
    public func apply(_ invalidations: [MVLiveInvalidation]) {
        let concerned = invalidations.contains { invalidation in
            switch invalidation {
            case .calendarAccountChanged, .calendarCollectionChanged, .contactCollectionChanged, .resync:
                return true
            default:
                return false
            }
        }
        if concerned { Task { await self.load() } }
    }

    public func setConnected(_ connected: Bool) {
        defer { wasConnected = connected }
        guard connected, wasConnected == false else { return }
        Task { await load() }
    }

    public func networkPathRestored() {
        guard loadFailure != nil else { return }
        Task { await load() }
    }
}
