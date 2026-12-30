import XCTest
@testable import MailVerdictKit

@MainActor
final class MVSettingsCategoryStoreTests: XCTestCase {

    private func makeStore(category: MVSettingsCategory = .retry) throws -> MVSettingsCategoryStore {
        let factory = try MVRequestFactory(
            baseURL: "https://example.com", deviceName: "Test iPhone", authProvider: { .none })
        return MVSettingsCategoryStore(category: category, apiClient: MVApiClient(requestFactory: factory))
    }

    func testFieldsAreOrderedByLabelOrderThenAlphabetically() async throws {
        // "max_attempts" and "base_delay_seconds" are both labelled, in that declaration order;
        // "zzz_unlabelled" and "aaa_unlabelled" are not, so they follow, alphabetically.
        let data = Data(
            #"{"zzz_unlabelled": 1, "max_attempts": 2, "aaa_unlabelled": 3, "base_delay_seconds": 4}"#
                .utf8)
        let store = try makeStore()
        try store.apply(data)
        XCTAssertEqual(
            store.fields.map(\.key),
            ["base_delay_seconds", "max_attempts", "aaa_unlabelled", "zzz_unlabelled"])
    }

    /// What a field holds as its screen goes is written, and only when it differs from the value.
    func testWhatAFieldHoldsIsSavedOnlyWhereItDiffers() async throws {
        MVStubURLProtocol.reset()
        MVStubURLProtocol.stubsByPath = [
            "/api/settings/retry": .init(
                statusCode: 200, headers: ["Content-Type": "application/json"], body: Data("{}".utf8))
        ]
        let factory = try MVRequestFactory(
            baseURL: "https://example.com", deviceName: "Test iPhone", authProvider: { .none })
        let store = MVSettingsCategoryStore(
            category: .retry,
            apiClient: MVApiClient(requestFactory: factory, urlSession: MVStubURLProtocol.makeSession()))
        try store.apply(Data(#"{"max_attempts": 2, "note": "a"}"#.utf8))

        let unchanged = try await store.commit(key: "max_attempts", typed: "2")
        let noNumber = try await store.commit(key: "max_attempts", typed: "")
        let sameText = try await store.commit(key: "note", typed: "a")
        XCTAssertEqual(MVStubURLProtocol.capturedRequests.count, 0)
        let number = try await store.commit(key: "max_attempts", typed: "7")
        let text = try await store.commit(key: "note", typed: "b")

        XCTAssertEqual([unchanged, noNumber, sameText, number, text], [false, false, false, true, true])
        XCTAssertEqual(MVStubURLProtocol.capturedRequests.count, 2)
    }

    func testIdAndCategoryAreNeverShownAsFields() async throws {
        let data = Data(#"{"id": "x", "category": "retry", "max_attempts": 5}"#.utf8)
        let store = try makeStore()
        try store.apply(data)
        XCTAssertEqual(store.fields.map(\.key), ["max_attempts"])
    }

    /// The `ai` category's credential-status fields must never reach the generic field list —
    /// `ProviderKeySettings`'s own dedicated form reads them, not a `TextField`.
    func testAiCategoryExcludesProviderKeyStatusFieldsFromTheGenericList() async throws {
        let data = Data(
            #"""
            {"anthropic_api_key_configured": true, "anthropic_api_key_hint": "abcd",
             "openai_api_key_configured": false, "openai_api_key_hint": null, "model": "haiku"}
            """#.utf8)
        let store = try makeStore(category: .ai)
        try store.apply(data)
        XCTAssertEqual(store.fields.map(\.key), ["model"])
        XCTAssertEqual(store.providerStatus[.anthropic], MVProviderKeyStatus(configured: true, hint: "abcd"))
        XCTAssertEqual(store.providerStatus[.openai], MVProviderKeyStatus(configured: false, hint: nil))
    }

    /// A compatible server's key status is read the same generic way as the two named vendors'.
    func testAiCategoryReadsTheCustomProviderStatusToo() async throws {
        let data = Data(
            #"{"custom_api_key_configured": true, "custom_api_key_hint": "wxyz", "model": "m"}"#
                .utf8)
        let store = try makeStore(category: .ai)
        try store.apply(data)
        XCTAssertEqual(store.providerStatus[.custom], MVProviderKeyStatus(configured: true, hint: "wxyz"))
    }

    /// Only the `ai` category carries provider keys — a category switch must not leave a stale
    /// status behind from whatever was loaded before it.
    func testNonAiCategoriesHaveNoProviderStatus() async throws {
        let data = Data(#"{"max_attempts": 5}"#.utf8)
        let store = try makeStore(category: .retry)
        try store.apply(data)
        XCTAssertTrue(store.providerStatus.isEmpty)
    }

    /// active_model/active_provider/active_base_url are managed by the backend's backfill
    /// reconciler during a re-embed, never something to type into.
    func testSemanticCategoryExcludesTheManagedCutoverFields() async throws {
        let data = Data(
            #"""
            {"model": "new-model", "active_model": "old-model",
             "active_provider": "openai", "active_base_url": null}
            """#.utf8)
        let store = try makeStore(category: .semantic)
        try store.apply(data)
        XCTAssertEqual(store.fields.map(\.key), ["model"])
    }
}
