import XCTest

@testable import MailVerdictKit

/// The number behind the bell and the Mail tab's dot: one count, unknown kept apart from zero,
/// following the live events, kept across a restart.
@MainActor
final class MVDeviceBadgeStoreTests: XCTestCase {

    /// One server's offline cache directory, made by the tests that keep a copy.
    private let directory = FileManager.default.temporaryDirectory.appendingPathComponent("badge-\(UUID())")

    private func makeDirectory() {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDown() {
        MVStubURLProtocol.reset()
        try? FileManager.default.removeItem(at: directory)
        super.tearDown()
    }

    private func makeClient() -> MVApiClient {
        let factory = try! MVRequestFactory(
            baseURL: "https://stub.example.com", deviceName: "Test iPhone", authProvider: { .none })
        return MVApiClient(requestFactory: factory, urlSession: MVStubURLProtocol.makeSession())
    }

    private func makeStore(copy: MVDeviceBadgeCopy? = nil) -> MVDeviceBadgeStore {
        MVDeviceBadgeStore(apiClient: makeClient(), copy: copy)
    }

    private func answer(_ count: Int, status: Int = 200) {
        MVStubURLProtocol.stubsByPath["/api/alerts/badge"] = .init(
            statusCode: status, headers: ["Content-Type": "application/json"], body: Data(#"{"count":\#(count)}"#.utf8))
    }

    func testNoDotWhileUnknownOrZeroAndADotAboveZero() async {
        let store = makeStore()
        XCTAssertNil(store.count)
        XCTAssertFalse(store.showsMailDot, "nothing is known yet")

        answer(0)
        await store.load()
        XCTAssertEqual(store.count, 0)
        XCTAssertFalse(store.showsMailDot)

        answer(1)
        await store.load()
        XCTAssertTrue(store.showsMailDot)
    }

    /// Read or dismissed on another device: the alert event lowers the count, and the bell and
    /// the tab, reading the same store, both lose their mark.
    func testAnAlertEventLoweringTheCountToZeroTakesTheDotAndTheBellAway() async {
        answer(2)
        let store = makeStore()
        let suite = try! XCTUnwrap(UserDefaults(suiteName: "badge-bell-\(UUID())"))
        let mailboxes = MailboxesStore(
            apiClient: makeClient(), ledger: makeTestLedger(transport: makeClient()),
            uiState: MailboxesUIState(defaults: suite), recentViews: MVRecentViewRecord(defaults: suite),
            deviceBadge: store)
        await store.load()
        XCTAssertTrue(store.showsMailDot)
        XCTAssertEqual(mailboxes.bellBadgeCount, 2)

        let before = MVStubURLProtocol.capturedRequests.count
        store.apply([.mailNew(accountId: nil, folderId: nil, messageId: UUID())])
        try? await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertEqual(MVStubURLProtocol.capturedRequests.count, before, "mail arriving is not the alert itself")

        answer(0)
        store.apply([.alertsChanged])
        await waitUntil { !store.showsMailDot }
        XCTAssertEqual(mailboxes.bellBadgeCount, 0)
    }

    /// Whether new mail counts is the person's mail setting: turning it off on the web takes the
    /// dot away without an alert event.
    func testTurningNewMailOffForTheBellTakesTheDotAway() async {
        answer(1)
        let store = makeStore()
        await store.load()

        answer(0)
        store.apply([.settingsChanged(category: "calendar")])
        try? await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertTrue(store.showsMailDot, "another category says nothing about the bell")

        store.apply([.settingsChanged(category: "mail")])
        await waitUntil { !store.showsMailDot }
    }

    func testTheCountSurvivesARestartAndAFailedReadKeepsIt() async {
        makeDirectory()
        answer(3)
        await makeStore(copy: MVDeviceBadgeCopy(directory: directory)).load()

        let relaunched = makeStore(copy: MVDeviceBadgeCopy(directory: directory))
        XCTAssertTrue(relaunched.showsMailDot, "the dot is there before the server answers")

        answer(0, status: 500)
        await relaunched.load()
        XCTAssertEqual(relaunched.count, 3, "a refused read neither lights nor clears the dot")
    }

    /// Signing out removes the server's directory; a read landing afterwards must not leave the
    /// count behind for the next sign-in.
    func testASaveAfterTheDirectoryWentLeavesNothing() async {
        answer(4)
        await makeStore(copy: MVDeviceBadgeCopy(directory: directory)).load()
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path))
    }
}
