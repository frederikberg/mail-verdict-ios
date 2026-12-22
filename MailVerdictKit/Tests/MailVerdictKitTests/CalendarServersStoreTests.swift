import Foundation
import XCTest

@testable import MailVerdictKit

/// A server that answers from what the test set and records what it was asked.
private final class FakeServers: MVCalendarServersBackend, @unchecked Sendable {
    private let lock = NSLock()
    private var _accounts: [DavAccountResponse]
    private var _updates: [(UUID, DavAccountUpdateRequest)] = []
    private var _listReads = 0
    var refusesUpdate = false

    init(_ accounts: [DavAccountResponse]) { _accounts = accounts }

    var accounts: [DavAccountResponse] {
        get { lock.withLock { _accounts } }
        set { lock.withLock { _accounts = newValue } }
    }
    var updates: [(UUID, DavAccountUpdateRequest)] { lock.withLock { _updates } }
    var listReads: Int { lock.withLock { _listReads } }

    func listDavAccounts() async throws -> [DavAccountResponse] {
        lock.withLock {
            _listReads += 1
            return _accounts
        }
    }

    func syncDavAccount(id: UUID) async throws -> DavSyncRequested {
        try JSONDecoder().decode(
            DavSyncRequested.self, from: Data(#"{"status":"sync_requested","dav_account_id":"\#(id)"}"#.utf8))
    }

    func updateDavAccount(id: UUID, _ request: DavAccountUpdateRequest) async throws -> DavAccountResponse {
        if refusesUpdate { throw MVError.http(statusCode: 400, reason: "The server refused the sign-in.") }
        return lock.withLock {
            _updates.append((id, request))
            return _accounts.first { $0.id == id }!
        }
    }
}

private func account(
    _ name: String, state: String = "active", error: String? = nil, active: Bool = true, synced: Bool = true,
    kinds: [String] = ["calendar", "calendar", "addressbook"], polled: Date? = nil
) -> DavAccountResponse {
    let now = Date()
    return DavAccountResponse(
        id: UUID(), name: name, discoveryUrl: "https://dav.example.org/", username: "sam", isActive: active,
        state: state, stateError: error, lastPolledAt: polled,
        collections: kinds.map {
            DavCollectionSummary(
                id: UUID(), kind: $0, displayName: nil, syncTier: nil, initialSyncDone: synced, totalCount: 1,
                backfillTotal: nil, lastSyncedAt: nil)
        }, createdAt: now, updatedAt: now)
}

/// Every method is `async`: a `@MainActor` test class whose methods are all synchronous crashes the
/// Linux test runner.
@MainActor
final class CalendarServersStoreTests: XCTestCase {
    func testWhetherThePersonHasACalendarServerIsUnknownUntilTheFirstAnswer() async {
        let fake = FakeServers([])
        let store = MVCalendarServersStore(backend: fake)
        XCTAssertNil(store.hasCalendarServer)
        await store.load()
        XCTAssertEqual(store.hasCalendarServer, false)
        fake.accounts = [account("Home")]
        store.apply([.calendarAccountChanged(davAccountId: nil)])
        for _ in 0..<100 where store.hasCalendarServer != true { try? await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(store.hasCalendarServer, true, "a server added elsewhere is announced and read again")
    }

    func testEachServerSaysHowItIsAndOffersWhatThePhoneCanDo() async {
        let now = Date()
        let rows = [
            account("Home", polled: now.addingTimeInterval(-120)),
            account("Club", state: "error", error: "401 Unauthorized"),
            account("Office", state: "error", error: " ", synced: false, kinds: []),
            account("Old", active: false),
            account("New", state: "created", synced: false),
        ].map { MVCalendarServerRow($0, now: now) }

        XCTAssertEqual(rows[0].status, .healthy)
        XCTAssertEqual(rows[0].actions, [.syncNow])
        XCTAssertTrue(rows[0].detail.contains("2 calendars, 1 address book"), rows[0].detail)
        XCTAssertTrue(rows[0].detail.contains("2m ago"), rows[0].detail)

        XCTAssertEqual(rows[1].status, .retrying)
        XCTAssertEqual(rows[1].actions.first, .changePassword, "a refused sign-in is repaired by a password")
        XCTAssertTrue(rows[1].detail.contains("401 Unauthorized"), "the server's own words are kept")

        XCTAssertEqual(rows[2].status, .failing)
        XCTAssertEqual(
            rows[2].actions.first, .tryAgain, "words that say nothing never send the person to a password first")
        XCTAssertFalse(rows[2].detail.trimmingCharacters(in: .whitespaces).isEmpty, "never a blank line")

        XCTAssertEqual(rows[3].status, .paused)
        XCTAssertEqual(rows[3].actions, [])

        XCTAssertEqual(rows[4].status, .syncing)
    }

    func testAServerThatCannotBeReachedIsNeverOfferedAPasswordChange() async {
        let row = MVCalendarServerRow(
            account("Office", state: "error", error: "getaddrinfo ENOTFOUND dav.office.example.net", synced: false),
            now: Date())
        XCTAssertEqual(row.actions, [.tryAgain])
        XCTAssertTrue(row.detail.hasPrefix("Cannot reach the server"), row.detail)
        XCTAssertTrue(row.detail.contains("dav.office.example.net"), "the server's own words follow")
    }

    func testChangePasswordSendsThePasswordAloneAndSaysWhyWhenRefused() async {
        let club = account("Club", state: "error", error: "401 Unauthorized")
        let fake = FakeServers([club])
        let store = MVCalendarServersStore(backend: fake)
        await store.load()

        let empty = await store.changePassword(club.id, to: "")
        XCTAssertNotNil(empty)
        XCTAssertTrue(fake.updates.isEmpty, "nothing is sent without a password")

        fake.refusesUpdate = true
        let refusal = await store.changePassword(club.id, to: "secret-1")
        XCTAssertNotNil(refusal)
        XCTAssertTrue(refusal?.contains("not changed") == true, refusal ?? "")

        fake.refusesUpdate = false
        let taken = await store.changePassword(club.id, to: "secret-2")
        XCTAssertNil(taken)
        XCTAssertEqual(fake.updates.count, 1)
        XCTAssertEqual(fake.updates.first?.1, DavAccountUpdateRequest(password: "secret-2"))
        XCTAssertNil(store.working)
    }

    func testALoadThatFailsKeepsWhatWasKnown() async {
        let failing = FailingServers()
        let store = MVCalendarServersStore(backend: failing)
        await store.load()
        XCTAssertNil(store.hasCalendarServer, "a failed first read decides nothing")
        XCTAssertNotNil(store.loadFailure)
    }
}

private struct FailingServers: MVCalendarServersBackend {
    func listDavAccounts() async throws -> [DavAccountResponse] { throw URLError(.notConnectedToInternet) }
    func syncDavAccount(id: UUID) async throws -> DavSyncRequested { throw URLError(.notConnectedToInternet) }
    func updateDavAccount(id: UUID, _ request: DavAccountUpdateRequest) async throws -> DavAccountResponse {
        throw URLError(.notConnectedToInternet)
    }
}
