import Foundation
import MailVerdictKit
import XCTest

@testable import Push

#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

private final class Calls: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [String] = []
    func add(_ item: String) { lock.lock(); items.append(item); lock.unlock() }
    var all: [String] { lock.lock(); defer { lock.unlock() }; return items }
}

private struct Offline: Error {}

final class ServerSignOutTests: XCTestCase {
    private let subscription = UUID()

    /// Without a network for the push row, the sign-in still ends.
    func testAFailedPushDeleteDoesNotKeepTheSignInFromEnding() async {
        let calls = Calls()
        await ServerSignOut(
            deleteSubscription: { _ in throw Offline() }, endSignIn: { calls.add("sign-in ended") }
        ).run(subscriptionId: subscription, timeout: 5)
        XCTAssertEqual(calls.all, ["sign-in ended"])
    }

    /// Offline, a request can hang until the system gives up; sign-out must not wait for it.
    func testAHangingServerDoesNotHoldSignOutBeyondTheTimeout() async {
        let hanging = ServerSignOut(
            deleteSubscription: { _ in try await Task.sleep(nanoseconds: 60_000_000_000) },
            endSignIn: {})
        let started = Date()
        await hanging.run(subscriptionId: subscription, timeout: 0.2)
        XCTAssertLessThan(Date().timeIntervalSince(started), 5)
    }

    func testTheRecordIsForgottenPerServer() {
        let suite = UserDefaults(suiteName: "ServerSignOutTests-\(UUID())")!
        let records = PushRecordStore(defaults: suite)
        records.save(PushRegistrationRecord(isEnabled: true, subscriptionId: subscription), serverOrigin: "https://a")
        records.save(PushRegistrationRecord(isEnabled: true), serverOrigin: "https://b")
        records.remove(serverOrigin: "https://a")
        XCTAssertNil(records.load(serverOrigin: "https://a"))
        XCTAssertNotNil(records.load(serverOrigin: "https://b"))
    }
}

/// A server that lets a request in the way the real one does: once the device session has ended, a
/// sign-in alone reaches only what docs/unlock.md marks *sign-in only*.
private final class GatedServer: URLProtocol {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var hasSession = true
    nonisolated(unsafe) private static var isSignedIn = true
    nonisolated(unsafe) private static var answered: [String] = []

    static func start() { lock.withLock { (hasSession, isSignedIn, answered) = (true, true, []) } }
    static var signInEnded: Bool { lock.withLock { !isSignedIn } }
    static var sessionEnded: Bool { lock.withLock { !hasSession } }
    static var log: [String] { lock.withLock { answered } }

    private static func answer(_ method: String, _ path: String) -> (Int, String) {
        lock.withLock {
            let signIn = "00000000-0000-4000-8000-0000000000a1"
            let entry = "{\"id\":\"\(signIn)\",\"kind\":\"phone\",\"name\":null,\"revoked_at\":null,\"current\":true}"
            guard isSignedIn else { return (401, "{\"detail\":\"device_revoked\"}") }
            let signInOnly = path == "/api/me" || path == "/api/me/sign-ins/current/revoke"
            guard hasSession || signInOnly else { return (403, "{\"detail\":\"device_required\"}") }
            answered.append("\(method) \(path)")
            switch path.lowercased() {
            case "/api/me/sign-ins": return (200, "[\(entry)]")
            case "/api/unlock/sign-out": hasSession = false
            case "/api/me/sign-ins/current/revoke", "/api/me/sign-ins/\(signIn)/revoke":
                isSignedIn = false
                return (200, entry)
            default: break
            }
            return (200, "{}")
        }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        guard let url = request.url else { return }
        let (status, body) = Self.answer(request.httpMethod ?? "GET", url.path)
        let response = HTTPURLResponse(
            url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

final class ServerSignOutOrderTests: XCTestCase {
    /// Ended the other way round, the sign-in stayed valid on the server: the token of a phone given
    /// away went on working.
    func testSigningOutEndsTheDeviceSessionAndTheSignIn() async throws {
        GatedServer.start()
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [GatedServer.self]
        let factory = try MVRequestFactory(
            baseURL: "https://mail.example.com", deviceName: "Test iPhone", authProvider: { nil },
            deviceSession: { "s1" })
        let api = MVApiClient(requestFactory: factory, urlSession: URLSession(configuration: configuration))
        await ServerSignOut(api: api).run(subscriptionId: UUID(), timeout: 20)
        XCTAssertTrue(GatedServer.sessionEnded)
        XCTAssertTrue(GatedServer.signInEnded, "\(GatedServer.log)")
        XCTAssertTrue(
            GatedServer.log.first?.hasPrefix("DELETE /api/alerts/subscriptions/") == true, "\(GatedServer.log)")
    }
}
