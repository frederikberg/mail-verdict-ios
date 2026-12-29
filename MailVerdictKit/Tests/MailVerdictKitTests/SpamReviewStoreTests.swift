import XCTest
@testable import MailVerdictKit

@MainActor
final class SpamReviewStoreTests: XCTestCase {

    override func tearDown() {
        MVStubURLProtocol.reset()
        super.tearDown()
    }

    private func makeStore(
        transport: RecordingIntentTransport = RecordingIntentTransport(), toasts: MVToastStore? = nil
    ) -> SpamReviewStore {
        let factory = try! MVRequestFactory(
            baseURL: "https://stub.example.com", deviceName: "Test iPhone", authProvider: { .none })
        let client = MVApiClient(requestFactory: factory, urlSession: MVStubURLProtocol.makeSession())
        return SpamReviewStore(
            apiClient: client, ledger: makeTestLedger(transport: transport, toasts: toasts), toasts: toasts)
    }

    private func itemJSON(messageId: UUID, accountId: UUID = UUID(), isJunk: Bool = true) -> String {
        """
        {"message_id":"\(messageId)","account_id":"\(accountId)","folder_id":"\(UUID())",
        "is_junk":\(isJunk),"subject":"Win big","from_addr":"spam@example.com","received_at":null,
        "snippet":"Click now","verdict_id":"\(UUID())","model_used":"gpt","reasoning":"looks spammy",
        "verdict_created_at":"2026-01-01T00:00:00+00:00"}
        """
    }

    func testLoadPopulatesItemsAndReaderTitle() async {
        let a = UUID()
        let json = """
            {"items":[\(itemJSON(messageId: a))],"has_more":false,"next_cursor":null}
            """
        MVStubURLProtocol.stub = .init(statusCode: 200, headers: [:], body: Data(json.utf8))

        let store = makeStore()
        await store.load()

        XCTAssertEqual(store.items.map(\.messageId), [a])
        XCTAssertEqual(store.readerTitle, "1 to Review")
        XCTAssertNil(store.errorMessage)
    }

    func testReaderTitleGetsATrailingPlusWhenMoreIsKnownToExist() async {
        let a = UUID()
        let json = """
            {"items":[\(itemJSON(messageId: a))],"has_more":true,"next_cursor":"\(UUID())"}
            """
        MVStubURLProtocol.stub = .init(statusCode: 200, headers: [:], body: Data(json.utf8))
        let store = makeStore()
        await store.load()
        XCTAssertEqual(store.readerTitle, "1+ to Review")
    }

    func testApplyingVerdictIssuedReloads() async throws {
        let store = makeStore()
        let a = UUID()
        MVStubURLProtocol.stub = .init(
            statusCode: 200, headers: [:],
            body: Data("{\"items\":[\(itemJSON(messageId: a))],\"has_more\":false,\"next_cursor\":null}".utf8))

        store.apply([.verdictIssued(accountId: nil, messageId: a, isSpam: true)])
        try await Task.sleep(nanoseconds: 50_000_000)

        XCTAssertEqual(store.items.map(\.messageId), [a])
    }

    func testLoadFailurePopulatesErrorMessage() async {
        MVStubURLProtocol.stub = .init(statusCode: 500, headers: [:], body: Data(#"{"detail":"boom"}"#.utf8))
        let store = makeStore()
        await store.load()
        XCTAssertEqual(store.errorMessage, "boom")
        XCTAssertEqual(store.items, [])
    }

    /// The row goes at once, the sentence names the folder, and Undo takes the mail back there.
    func testARulingSaysWhereTheMailWentAndIsUndone() async throws {
        let toasts = MVToastStore()
        let transport = RecordingIntentTransport()
        let store = makeStore(transport: transport, toasts: toasts)
        MVStubURLProtocol.stub = .init(
            statusCode: 200, headers: [:],
            body: Data(
                "{\"items\":[\(itemJSON(messageId: testUUID(1)))],\"has_more\":false,\"next_cursor\":null}".utf8))
        await store.load()

        store.decide(store.items[0], isSpam: false)
        XCTAssertEqual(store.items, [])
        XCTAssertEqual(toasts.current?.message, "Moved to Inbox")
        await waitUntil { transport.calls == ["not_spam 1"] }
        toasts.current?.action?()
        await waitUntil { transport.calls.count == 2 }
        XCTAssertEqual(transport.calls.last, "move 1")
    }

    /// A refusal used to be swallowed: the row was gone and nobody said that nothing had happened.
    func testARefusedRulingIsSaidAndTheRowComesBack() async throws {
        let toasts = MVToastStore()
        let transport = RecordingIntentTransport()
        transport.handler = { _ in throw MVError.detail("No junk folder found for this account", statusCode: 400) }
        let store = makeStore(transport: transport, toasts: toasts)
        MVStubURLProtocol.stub = .init(
            statusCode: 200, headers: [:],
            body: Data(
                "{\"items\":[\(itemJSON(messageId: testUUID(1), isJunk: false))],\"has_more\":false,\"next_cursor\":null}"
                    .utf8))
        await store.load()
        store.decide(store.items[0], isSpam: true)
        await waitUntil { store.items.count == 1 && toasts.current?.isRefusal == true }
        XCTAssertEqual(toasts.current?.message, "Could not move to Junk: No junk folder found for this account")
    }

    func testDecideAllClearsEveryLoadedRowOnSuccess() async {
        let a = UUID(), b = UUID()
        let listJSON = """
            {"items":[\(itemJSON(messageId: a)),\(itemJSON(messageId: b))],"has_more":false,"next_cursor":null}
            """
        MVStubURLProtocol.stub = .init(statusCode: 200, headers: [:], body: Data(listJSON.utf8))
        let store = makeStore()
        await store.load()

        MVStubURLProtocol.stub = .init(
            statusCode: 200, headers: [:], body: Data(#"{"success":true,"message_id":"\#(a)","is_spam":true}"#.utf8))
        let result = await store.decideAll(isSpam: true)

        XCTAssertEqual(result.attempted, 2)
        XCTAssertEqual(result.succeeded, 2)
        XCTAssertEqual(result.failed, 0)
        XCTAssertEqual(store.items, [])
    }

    func testReaderListSourceRowIdsWalkLoadedOrder() async {
        let a = UUID(), b = UUID()
        let json = """
            {"items":[\(itemJSON(messageId: a)),\(itemJSON(messageId: b))],"has_more":false,"next_cursor":null}
            """
        MVStubURLProtocol.stub = .init(statusCode: 200, headers: [:], body: Data(json.utf8))
        let store = makeStore()
        await store.load()

        XCTAssertEqual(store.rowIds, [a, b])
        XCTAssertFalse(store.hasNewer)
    }
}
