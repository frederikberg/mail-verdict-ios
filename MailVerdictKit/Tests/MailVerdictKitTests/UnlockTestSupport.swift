import Foundation
import PushEnvelope
import XCTest

@testable import MailVerdictKit

#if canImport(CryptoKit)
    import CryptoKit
#else
    import Crypto
#endif
#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

/// A server at `mail.example.com` that may be locked and that knows some ways in, served by
/// `MVStubURLProtocol`: every connection part under test is the real one.
final class UnlockRig: @unchecked Sendable {
    static let origin = "https://mail.example.com"
    static let person = UUID(uuidString: "00000000-0000-4000-8000-000000000001")!
    static let mailKey = "000G4-0R40M-30E20-9185G-R38EG"

    let store: MemoryDeviceKeyStore
    let access: MVDeviceAccess
    let api: MVApiClient
    let events = MVCallLog()
    let signedOut = MVCallLog()

    init(key: DeviceKey?, renewsSession: Bool = true) throws {
        store = MemoryDeviceKeyStore([Self.origin: DeviceKeyRing(current: key)])
        let session = MVStubURLProtocol.makeSession()
        let events = events
        let signedOut = signedOut
        let access = MVDeviceAccess(
            serverOrigin: Self.origin, store: store, unlocker: KeyUnlocker(urlSession: session),
            renewsSession: renewsSession, onEvent: { events.record("\($0)") })
        self.access = access
        let factory = try MVRequestFactory(
            baseURL: Self.origin, deviceName: "Test iPhone", authProvider: { MVOidcFixtures.tokens() },
            deviceSession: { access.session })
        api = MVApiClient(
            requestFactory: factory, urlSession: session,
            onAuthenticationFailure: { signedOut.record($0.userMessage) }, deviceAccess: access)
        MVStubURLProtocol.stubsByPath = ["/api/unlock/transport": Self.transport]
    }

    var ring: DeviceKeyRing { (try? store.ring(serverOrigin: Self.origin)) ?? DeviceKeyRing() }

    func answer(_ path: String, _ json: String) { MVStubURLProtocol.stubsByPath[path] = MVOidcFixtures.ok(json) }

    func refuse(_ path: String, _ status: Int, _ detail: String) {
        MVStubURLProtocol.stubsByPath[path] = MVOidcFixtures.jsonError(status: status, detail: detail)
    }

    /// `POST /api/unlock` as the server answers the way in stored now.
    func unlocks(session: String? = nil, openerId: UUID? = nil) {
        let opener = (openerId ?? ring.current?.openerId ?? UUID()).uuidString.lowercased()
        let sessions = session.map { #"{"opener_id":"\#(opener)","session":"\#($0)","expires_at":null}"# } ?? ""
        answer("/api/unlock", #"{"unlocked":["\#(Self.person)"],"sessions":[\#(sessions)]}"#)
    }

    func state(
        _ person: String, waysIn: String = "null", parked: UUID? = nil, unfinished: Bool = false,
        locked: Bool = false, aiProviders: String = "null"
    ) {
        let set = parked.map { #"{"id":"\#($0)","parked_at":"2026-01-02T03:04:05+00:00"}"# } ?? ""
        answer(
            "/api/unlock/state",
            """
            {"user_id":"\(Self.person)","person":"\(person)","unfinished":\(unfinished),"locked":\(locked),
            "wanted":\(locked),"locked_since":null,"device":null,"ways_in":\(waysIn),"parked":[\(set)],
            "ai_providers":\(aiProviders)}
            """)
    }

    /// What the Security page reads. Its four reads run together, so one left unanswered would cancel the
    /// others while they are being answered, which hangs swift-corelibs-foundation.
    func securityPage() {
        state("set_up")
        for list in ["devices", "agent-keys", "history"] { answer("/api/unlock/\(list)", "[]") }
    }

    static func key(stage: DeviceKey.Stage = .ready, session: String? = "old", userId: UUID = person) -> DeviceKey {
        var key = DeviceKey.generate(userId: userId, serverURL: origin, stage: stage)
        key.session = session
        return key
    }

    static let locked = MVOidcFixtures.jsonError(status: 423, detail: "locked")
    static let deviceRequired = MVOidcFixtures.jsonError(status: 403, detail: "device_required")
    static let transport: MVStubURLProtocol.Stub = {
        let hybrid = try! XWingMLKEM768X25519.PrivateKey.generate().publicKey.rawRepresentation
        return MVOidcFixtures.ok(
            #"{"copy":"00000000000000c1","hybrid":"\#(hybrid.base64EncodedString())","x25519":""}"#)
    }()

    static func sent(_ path: String) -> [URLRequest] {
        MVStubURLProtocol.capturedRequests.filter { $0.url?.path == path }
    }

    static func body(_ request: URLRequest?) -> [String: Any] {
        let data = request?.httpBody ?? Data()
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
    }
}
