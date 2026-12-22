import Foundation
import Observation

/// What the calendar servers' section needs of the server.
public protocol MVCalendarServersBackend: Sendable {
    func listDavAccounts() async throws -> [DavAccountResponse]
    func syncDavAccount(id: UUID) async throws -> DavSyncRequested
    func updateDavAccount(id: UUID, _ request: DavAccountUpdateRequest) async throws -> DavAccountResponse
}

extension MVApiClient: MVCalendarServersBackend {}

/// One calendar server as its row says it: the name, how it is, one line of detail and what the
/// phone can do about it, the likeliest remedy first.
public struct MVCalendarServerRow: Identifiable, Equatable, Sendable {
    public enum Status: Equatable, Sendable {
        case healthy, syncing, retrying, failing, paused
    }

    public enum Action: Equatable, Sendable {
        case syncNow, tryAgain, changePassword

        public var title: String {
            switch self {
            case .syncNow: return "Sync now"
            case .tryAgain: return "Try again"
            case .changePassword: return "Change password"
            }
        }
    }

    public let id: UUID
    public let name: String
    public let status: Status
    public let detail: String
    /// What the row offers, the likeliest remedy first; empty when the phone can do nothing.
    public let actions: [Action]

    /// The server's state in words. A failing server shows the server's own error; where those
    /// words plainly say the server could not be reached, or that it refused the sign-in, the row
    /// says so in front of them and offers that remedy first. Words it cannot read offer both, Try
    /// again first, since a password is the one thing the phone should not ask for on a guess.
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
            let kind = error.map(MVCalendarServerError.kind) ?? .unknown
            let words = kind.sentence(error ?? "Could not connect.")
            detail = syncedBefore ? "Reconnecting. \(words)" : words
            actions = kind.remedies
        case "created", "syncing":
            status = .syncing
            detail = syncedBefore ? Self.contents(account, now: now) : "Fetching calendars and contacts…"
            actions = [.syncNow]
        default:
            status = .healthy
            detail = Self.contents(account, now: now)
            actions = [.syncNow]
        }
    }

    /// "7 calendars, 2 address books · synced 2m ago".
    static func contents(_ account: DavAccountResponse, now: Date) -> String {
        let calendars = account.collections.filter { $0.kind == "calendar" }.count
        let books = account.collections.filter { $0.kind == "addressbook" }.count
        var parts: [String] = []
        if calendars > 0 { parts.append(calendars == 1 ? "1 calendar" : "\(calendars) calendars") }
        if books > 0 { parts.append(books == 1 ? "1 address book" : "\(books) address books") }
        let what = parts.isEmpty ? "Nothing to show yet" : parts.joined(separator: ", ")
        let when = account.lastPolledAt.map { "synced \(MVDateFormat.relativeAgo($0, now: now))" } ?? "not synced yet"
        return "\(what) · \(when)"
    }
}

/// What a calendar server's error text plainly says, read from the words alone: the server sends
/// free text with no kind, so only the unmistakable cases are named, and anything else is passed
/// on as it came.
public enum MVCalendarServerError: Equatable, Sendable {
    case unreachable, signInRefused, unknown

    static func kind(_ text: String) -> MVCalendarServerError {
        let words = text.lowercased()
        let signIn = ["401", "403", "unauthorized", "forbidden", "authentication", "credentials", "password"]
        if signIn.contains(where: words.contains) { return .signInRefused }
        let reach = [
            "enotfound", "getaddrinfo", "econnrefused", "etimedout", "ehostunreach", "enetunreach", "econnreset",
            "timed out", "timeout", "could not resolve", "connection refused", "certificate", "ssl", "tls",
        ]
        if reach.contains(where: words.contains) { return .unreachable }
        return .unknown
    }

    /// The server's own words, with what they mean for the person in front where that is plain.
    func sentence(_ words: String) -> String {
        switch self {
        case .unreachable: return "Cannot reach the server: \(words)"
        case .signInRefused: return "The server refused the sign-in: \(words)"
        case .unknown: return words
        }
    }

    var remedies: [MVCalendarServerRow.Action] {
        switch self {
        case .unreachable: return [.tryAgain]
        case .signInRefused: return [.changePassword, .tryAgain]
        case .unknown: return [.tryAgain, .changePassword]
        }
    }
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
