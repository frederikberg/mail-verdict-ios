import Observation
import XCTest

@testable import MailVerdictKit

/// A `withObservationTracking` `onChange` handler is `@Sendable`; this is the reference-type flag
/// it sets, mutated only from this actor in practice.
private final class ObservationFlag: @unchecked Sendable {
    var value = false
}

@MainActor
final class MailboxesStoreTests: XCTestCase {

    private func makeStore() -> MailboxesStore {
        let factory = try! MVRequestFactory(
            baseURL: "https://stub.example.com", deviceName: "Test iPhone", authProvider: { .none })
        let client = MVApiClient(requestFactory: factory, urlSession: MVStubURLProtocol.makeSession())
        let suite = try! XCTUnwrap(UserDefaults(suiteName: "mailboxes-store-\(UUID())"))
        return MailboxesStore(
            apiClient: client, ledger: makeTestLedger(transport: client), uiState: MailboxesUIState(defaults: suite),
            diskCache: MailboxesDiskCache(
                directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)),
            recentViews: MVRecentViewRecord(defaults: suite))
    }

    /// `isCollapsed`/`toggleCollapsed` used to read and write straight through to `UserDefaults`,
    /// which Swift's Observation framework never sees — so `MailboxesScreen`'s section content
    /// (driven by `store.isCollapsed(_:)`) never re-rendered after a tap, and the chevron never
    /// moved either. Collapse state has to live in the store's own `@Observable` storage for
    /// SwiftUI to notice it changed at all.
    func testTogglingCollapseNotifiesObservers() async {
        let store = makeStore()
        let key = MailboxesUIState.accountKey(UUID())
        XCTAssertFalse(store.isCollapsed(key))

        // `onChange` is `@Sendable`, so the flag it sets needs a reference type rather than a
        // captured `var` — the mutation itself still happens synchronously, on this actor, inside
        // `toggleCollapsed` below.
        let notified = ObservationFlag()
        withObservationTracking {
            _ = store.isCollapsed(key)
        } onChange: {
            notified.value = true
        }
        store.toggleCollapsed(key)

        XCTAssertTrue(notified.value, "collapsing a section never notified an observer reading isCollapsed(_:)")
        XCTAssertTrue(store.isCollapsed(key))
    }

    /// Collapse state has to survive a relaunch, which the `@Observable` mirror only does if it is
    /// actually seeded from the persisted store at init — a plain `= []` would drop it silently.
    func testCollapseStateSurvivesARelaunch() async {
        let suite = try! XCTUnwrap(UserDefaults(suiteName: "mailboxes-store-\(UUID())"))
        let key = MailboxesUIState.accountKey(UUID())
        MailboxesUIState(defaults: suite).setCollapsed(true, forKey: key)

        let factory = try! MVRequestFactory(
            baseURL: "https://stub.example.com", deviceName: "Test iPhone", authProvider: { .none })
        let client = MVApiClient(requestFactory: factory, urlSession: MVStubURLProtocol.makeSession())
        let relaunched = MailboxesStore(
            apiClient: client, ledger: makeTestLedger(transport: client), uiState: MailboxesUIState(defaults: suite),
            diskCache: MailboxesDiskCache(
                directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)),
            recentViews: MVRecentViewRecord(defaults: suite))

        XCTAssertTrue(relaunched.isCollapsed(key), "a relaunch lost collapse state persisted by an earlier instance")
    }

    /// Too old to paint before the network answers, the last overview is still what leads to the
    /// lists saved for reading offline once the server turns out to be unreachable.
    func testAStaleOverviewIsShownWhenTheServerIsUnreachable() async {
        defer { MVStubURLProtocol.reset() }
        // Every read fails, the accounts read last. The load awaits that one first, so by the time
        // it throws no other request is still in flight to be cancelled — answering a cancelled
        // request is what swift-corelibs-foundation hangs or crashes on.
        MVStubURLProtocol.stub = .init(statusCode: 503, headers: [:], body: Data())
        MVStubURLProtocol.stubsByPath = [
            "/api/accounts": .init(statusCode: 503, headers: [:], body: Data(), delay: 0.3)
        ]
        let accountId = UUID()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let diskCache = MailboxesDiskCache(directory: directory)
        diskCache.save(
            MVMailboxesCacheSnapshot(
                unified: [],
                accounts: [
                    MVMailboxesCachedAccount(
                        id: accountId, name: "Work", emoji: nil,
                        folders: [
                            MVMailboxesCachedFolder(
                                id: UUID(), displayName: "Inbox", specialUse: "inbox", badgeCount: 0, totalCount: 3)
                        ])
                ],
                savedAt: Date(timeIntervalSinceNow: -3 * 86_400)))
        let factory = try! MVRequestFactory(
            baseURL: "https://stub.example.com", deviceName: "Test iPhone", authProvider: { .none })
        let client = MVApiClient(requestFactory: factory, urlSession: MVStubURLProtocol.makeSession())
        let suite = try! XCTUnwrap(UserDefaults(suiteName: "mailboxes-store-\(UUID())"))
        let store = MailboxesStore(
            apiClient: client, ledger: makeTestLedger(transport: client), uiState: MailboxesUIState(defaults: suite),
            diskCache: diskCache, recentViews: MVRecentViewRecord(defaults: suite))
        XCTAssertTrue(store.accountSections.isEmpty, "a stale overview painted before the network answered")

        await store.load()

        XCTAssertEqual(store.accountSections.map(\.id), [accountId])
        XCTAssertNotNil(store.loadError)
        XCTAssertNotNil(store.staleSince, "three days old counts stood there as if they were live")
    }

    /// Nothing saved and no answer: an overview that knows nothing must not say there is nothing.
    func testWithoutAnAnswerOrACopyNothingIsKnown() async {
        defer { MVStubURLProtocol.reset() }
        MVStubURLProtocol.stub = .init(statusCode: 503, headers: [:], body: Data())
        MVStubURLProtocol.stubsByPath = [
            "/api/accounts": .init(statusCode: 503, headers: [:], body: Data(), delay: 0.3)
        ]
        let store = makeStore()
        XCTAssertFalse(store.hasLoaded)
        await store.load()
        XCTAssertFalse(store.hasLoaded)
        XCTAssertNotNil(store.loadError)
    }

    /// Mailboxes shows its first-open field instead of the overview on `hasAnyAccount == false`,
    /// so a server that answers with no accounts has to flip it, and a screen that has not heard
    /// yet must not show the field.
    func testNoAccountsFromTheServerShowsTheFirstOpenState() async {
        defer { MVStubURLProtocol.reset() }
        MVStubURLProtocol.stub = .init(statusCode: 200, headers: [:], body: Data("[]".utf8))
        MVStubURLProtocol.stubsByPath = [
            "/api/alerts/badge": .init(statusCode: 200, headers: [:], body: Data(#"{"count":0}"#.utf8))
        ]
        let store = makeStore()
        XCTAssertTrue(store.hasAnyAccount, "the first-open field showed before the server was asked")

        await store.load()

        XCTAssertNil(store.loadError)
        XCTAssertFalse(store.hasAnyAccount)
    }
}

final class MailboxesFolderRowTests: XCTestCase {

    /// The default matches every real IMAP folder, the overwhelming majority of rows -- a call
    /// site that never heard of the glacier still builds an ordinary row.
    func testKindDefaultsToImap() {
        let row = MailboxesFolderRow(
            id: UUID(), accountId: UUID(), displayName: "Projects", specialUse: nil, badgeCount: 0, totalCount: 0)
        XCTAssertEqual(row.kind, "imap")
        XCTAssertFalse(row.isGlacier)
    }

    func testGlacierKindIsFlagged() {
        let row = MailboxesFolderRow(
            id: UUID(), accountId: UUID(), displayName: "Glacier", specialUse: nil, badgeCount: 0, totalCount: 0,
            kind: "glacier")
        XCTAssertTrue(row.isGlacier)
    }

    /// A disk cache written before `kind` existed has no such key -- decoding it must not throw,
    /// and the row it produces reads as an ordinary folder rather than crashing the cache load.
    func testACachedFolderWithNoStoredKindDecodesAsImap() throws {
        let json = Data(
            #"{"id":"\#(UUID().uuidString)","displayName":"Projects","specialUse":null,"badgeCount":0,"totalCount":0}"#
                .utf8)
        let cached = try JSONDecoder().decode(MVMailboxesCachedFolder.self, from: json)
        XCTAssertEqual(cached.kind, "imap")
    }
}
