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
    _ name: String, state: String = "active", error: String? = nil, problem: String? = nil, active: Bool = true,
    synced: Bool = true, kinds: [String] = ["calendar", "calendar", "addressbook"], polled: Date? = nil
) -> DavAccountResponse {
    let now = Date()
    return DavAccountResponse(
        id: UUID(), name: name, discoveryUrl: "https://dav.example.org/", username: "sam", isActive: active,
        state: state, stateError: error, stateProblem: problem, lastPolledAt: polled,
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

    func testEachServerSaysHowItIsAndOffersTheOneRepairThePhoneCanMake() async {
        let now = Date()
        let rows = [
            account("Home", polled: now.addingTimeInterval(-120)),
            account("Club", state: "error", error: "401 Unauthorized"),
            account("Office", state: "error", error: " ", synced: false, kinds: []),
            account("Old", active: false),
            account("New", state: "created", synced: false),
            account("Attic", state: "error", error: "fetch failed"),
            account("Lab", state: "error", error: "Could not discover current-user-principal"),
            account("Cellar", state: "error", error: "500 Internal Server Error"),
        ].map { MVCalendarServerRow($0, now: now) }

        XCTAssertEqual(rows[0].status, .healthy)
        XCTAssertEqual(rows[0].actions, [.syncNow])
        XCTAssertTrue(rows[0].detail.contains("2 calendars, 1 address book"), rows[0].detail)
        XCTAssertTrue(rows[0].detail.contains("2m ago"), rows[0].detail)

        XCTAssertEqual(rows[1].status, .retrying)
        XCTAssertEqual(rows[1].actions, [.changePassword], "a refused sign-in is repaired by a password")
        XCTAssertEqual(rows[1].detail, "The server refused the sign-in: 401 Unauthorized")

        XCTAssertEqual(rows[2].status, .failing)
        XCTAssertEqual(rows[2].actions, [.syncNow], "an unexplained error is no password problem")
        XCTAssertEqual(rows[2].detail, "Could not connect.")

        XCTAssertEqual(rows[3].status, .paused)
        XCTAssertEqual(rows[3].actions, [])

        XCTAssertEqual(rows[4].status, .syncing)

        XCTAssertEqual(rows[5].status, .retrying)
        XCTAssertEqual(rows[5].actions, [.syncNow], "a server that is down never asks for a password")
        XCTAssertEqual(rows[5].detail, "The server cannot be reached. It is tried again by itself.")

        XCTAssertEqual(rows[6].actions, [.changePassword])
        XCTAssertEqual(
            rows[6].detail, "The server did not show this account. A changed password is the usual reason.")

        XCTAssertEqual(rows[7].actions, [.syncNow])
        XCTAssertEqual(rows[7].detail, "Reconnecting after: 500 Internal Server Error", "the server's own words")
    }

    /// A server that synced and lists nothing is not shown as all fine: that is also how one reads
    /// that stopped letting MailVerdict in while still reporting itself active.
    func testASyncedServerListingNothingSaysSoAndIsNotHealthy() async {
        let now = Date()
        let empty = MVCalendarServerRow(account("Home", kinds: [], polled: now.addingTimeInterval(-60)), now: now)
        XCTAssertNotEqual(empty.status, .healthy)
        XCTAssertTrue(empty.detail.hasPrefix("No calendars or address books found"), empty.detail)
        XCTAssertEqual(empty.actions, [.syncNow])

        let neverPolled = MVCalendarServerRow(account("New", kinds: []), now: now)
        XCTAssertTrue(neverPolled.detail.hasPrefix("Nothing to show yet"), "before its first sync it may still come")
    }

    /// The same cases the Android kit reads its servers' errors by.
    func testOnlyAnErrorThatSaysTheSignInWasRefusedOrTheAccountWasNotShownIsAPasswordProblem() async {
        let cases: [(String, MVCalendarServerError)] = [
            ("401 Unauthorized", .signInRefused),
            ("PROPFIND returned 403", .signInRefused),
            ("Forbidden", .signInRefused),
            ("Authentication failed for alex", .signInRefused),
            ("fetch failed", .unreachable),
            ("connect ECONNREFUSED 10.0.0.4:443", .unreachable),
            ("getaddrinfo ENOTFOUND dav.example.org", .unreachable),
            ("The operation timed out", .unreachable),
            // What a refused sign-in reads as when the server's text carries no status.
            ("Could not discover current-user-principal", .accountNotFound),
            ("Request failed with 4011 items pending", .unknown),
            ("500 Internal Server Error", .unknown),
        ]
        for (error, expected) in cases {
            XCTAssertEqual(MVCalendarServerError.kind(error), expected, error)
        }
        XCTAssertEqual(MVCalendarServerError.kind(nil), .unknown)
    }

    /// A server that names the kind decides it, whatever its words would read as here.
    func testTheServersOwnKindWinsOverTheWordsAndTheWordsDecideOnlyWithoutIt() async {
        let now = Date()
        func row(_ error: String, _ problem: String?) -> MVCalendarServerRow {
            MVCalendarServerRow(account("Club", state: "error", error: error, problem: problem), now: now)
        }
        XCTAssertEqual(row("fetch failed", "sign_in_refused").actions, [.changePassword])
        XCTAssertEqual(row("401 Unauthorized", "unreachable").actions, [.syncNow])
        XCTAssertEqual(
            row("401 Unauthorized", "unreachable").detail, "The server cannot be reached. It is tried again by itself.")
        XCTAssertEqual(row("fetch failed", "account_not_found").actions, [.changePassword])
        XCTAssertEqual(row("401 Unauthorized", "unknown").actions, [.syncNow], "unknown is never a password problem")
        XCTAssertEqual(row("401 Unauthorized", "quota_exceeded").actions, [.syncNow], "a kind this phone does not know")
        // An older server: the words decide.
        XCTAssertEqual(row("401 Unauthorized", nil).actions, [.changePassword])
        XCTAssertEqual(row("fetch failed", nil).actions, [.syncNow])
    }

    func testTheKindDecodesWhenTheServerSendsItAndIsAbsentFromAnOlderOne() async throws {
        func decode(_ extra: String) throws -> DavAccountResponse {
            let json = """
                {"id":"6f7b9b52-1c43-4a8e-9d55-0f8c2b7a1e01","name":"Club","discovery_url":"https://dav.example.org/",
                "username":"sam","is_active":true,"state":"error","state_error":"fetch failed",\(extra)
                "last_polled_at":null,"collections":[],"created_at":"2026-12-21T10:00:00Z",
                "updated_at":"2026-12-21T10:00:00Z"}
                """
            return try JSONDecoder.mvDefault.decode(DavAccountResponse.self, from: Data(json.utf8))
        }
        XCTAssertEqual(try decode(#""state_problem":"sign_in_refused","#).stateProblem, "sign_in_refused")
        XCTAssertNil(try decode("").stateProblem)
        XCTAssertNil(try decode(#""state_problem":null,"#).stateProblem)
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
