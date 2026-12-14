import XCTest

@testable import MailVerdictKit

/// The bell in Mailboxes and the app icon read one number through `getDeviceBadge`; what the
/// server answers decides which of its counts that is.
final class MVDeviceBadgeTests: XCTestCase {

    override func tearDown() {
        MVStubURLProtocol.reset()
        super.tearDown()
    }

    private func makeClient() throws -> MVApiClient {
        let factory = try MVRequestFactory(
            baseURL: "https://stub.example.com", deviceName: "Test iPhone", authProvider: { .none })
        return MVApiClient(requestFactory: factory, urlSession: MVStubURLProtocol.makeSession())
    }

    private func json(_ status: Int, _ body: String) -> MVStubURLProtocol.Stub {
        .init(statusCode: status, headers: ["Content-Type": "application/json"], body: Data(body.utf8))
    }

    func testARegisteredDeviceReadsItsOwnSubscription() async throws {
        let subscription = testUUID(7)
        MVStubURLProtocol.queue = [json(200, #"{"count":2}"#)]

        let badge = try await makeClient().getDeviceBadge(subscriptionId: subscription)

        XCTAssertEqual(badge, MVDeviceBadge(count: 2, subscriptionLost: false))
        let query = MVStubURLProtocol.capturedRequests.map { $0.url?.query ?? "" }
        XCTAssertEqual(query.count, 1)
        XCTAssertTrue(query[0].contains("subscription_id=\(subscription.uuidString)"), query[0])
    }

    func testASubscriptionTheServerNoLongerHasFallsBackToEveryFolder() async throws {
        MVStubURLProtocol.queue = [json(404, #"{"detail":"Subscription not found"}"#), json(200, #"{"count":0}"#)]

        let badge = try await makeClient().getDeviceBadge(subscriptionId: testUUID(7))

        XCTAssertEqual(badge, MVDeviceBadge(count: 0, subscriptionLost: true))
        let requests = MVStubURLProtocol.capturedRequests
        XCTAssertEqual(requests.count, 2)
        // Unscoped: no folder filter at all, which `folder_scoped=true` without ids would be.
        XCTAssertEqual(requests[1].url?.path, "/api/alerts/badge")
        XCTAssertNil(requests[1].url?.query)
    }
}
