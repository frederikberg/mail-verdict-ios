import PushEnvelope
import XCTest

@testable import MailVerdictKit

#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

/// What a locked server, or one that does not count this phone's session, costs the person: nothing.
@MainActor
final class MVDeviceAccessTests: XCTestCase {
    private static let me = """
        {"user_id":"00000000-0000-4000-8000-000000000001","email":null,"display_name":"Mum","role":"user",
        "disabled":false}
        """

    override func tearDown() async throws { MVStubURLProtocol.reset() }

    func testALockedServerIsUnlockedAndTheReadAnswered() async throws {
        let rig = try UnlockRig(key: UnlockRig.key())
        rig.unlocks()
        rig.answer("/api/me", Self.me)
        MVStubURLProtocol.answerNext("/api/me", with: [UnlockRig.locked])
        _ = try await rig.api.getMe()
        XCTAssertEqual(UnlockRig.sent("/api/me").count, 2)
        // The extension and the app share one session: unlocking alone never asks for another.
        XCTAssertEqual(UnlockRig.body(UnlockRig.sent("/api/unlock").first)["session"] as? Bool, false)
        XCTAssertNil(UnlockRig.sent("/api/unlock").first?.value(forHTTPHeaderField: "Authorization"))
        XCTAssertEqual(rig.events.all, ["locked", "unlocked"])
    }

    func testAWriteThatMetALockedServerIsSentOnceMore() async throws {
        let rig = try UnlockRig(key: UnlockRig.key())
        rig.unlocks()
        rig.answer("/api/unlock/sign-out", "{}")
        MVStubURLProtocol.answerNext("/api/unlock/sign-out", with: [UnlockRig.locked])
        try await rig.api.endDeviceSession()
        XCTAssertEqual(UnlockRig.sent("/api/unlock/sign-out").count, 2)
    }

    func testASessionThatDoesNotCountIsRenewedKeptAndUsed() async throws {
        let rig = try UnlockRig(key: UnlockRig.key())
        rig.unlocks(session: "new")
        rig.answer("/api/me", Self.me)
        MVStubURLProtocol.answerNext("/api/me", with: [UnlockRig.deviceRequired])
        _ = try await rig.api.getMe()
        XCTAssertEqual(
            UnlockRig.sent("/api/me").map { $0.value(forHTTPHeaderField: "X-Device-Session") }, ["old", "new"])
        XCTAssertEqual(rig.ring.current?.session, "new")
        XCTAssertTrue(rig.signedOut.all.isEmpty)
    }

    /// Started over on another device: this phone's way in still opens the mailbox that was set aside,
    /// so it gets sessions for as long as it asks, and none of them counts for the one in use.
    func testAPhoneOfAMailboxStartedOverElsewhereIsSentToSetUp() async throws {
        let rig = try UnlockRig(key: UnlockRig.key())
        rig.unlocks(session: "for the mailbox set aside")
        rig.refuse("/api/me", 403, "device_required")
        do {
            _ = try await rig.api.getMe()
            XCTFail("answered")
        } catch { XCTAssertEqual((error as? MVError)?.isDeviceRequired, true) }
        XCTAssertEqual(rig.events.all, ["refused"])
        XCTAssertNotNil(rig.ring.current, "it still opens the mailbox set aside")
        XCTAssertTrue(rig.signedOut.all.isEmpty)
    }

    /// An extension that asked for a session would end the app's.
    func testAnExtensionNeverAsksForASession() async throws {
        let rig = try UnlockRig(key: UnlockRig.key(), renewsSession: false)
        rig.refuse("/api/me", 403, "device_required")
        do {
            _ = try await rig.api.getMe()
            XCTFail("answered")
        } catch {}
        XCTAssertTrue(UnlockRig.sent("/api/unlock").isEmpty)
        XCTAssertTrue(rig.signedOut.all.isEmpty)
    }

    /// A removed phone goes to set-up; the sign-in is still good and stays.
    func testARemovedWayInIsReportedAndSignsNobodyOut() async throws {
        let rig = try UnlockRig(key: UnlockRig.key())
        rig.refuse("/api/unlock", 403, "refused")
        rig.refuse("/api/me", 403, "device_required")
        do {
            _ = try await rig.api.getMe()
            XCTFail("answered")
        } catch { XCTAssertEqual((error as? MVError)?.isDeviceRequired, true) }
        XCTAssertEqual(rig.events.all, ["refused"])
        XCTAssertTrue(rig.signedOut.all.isEmpty)
        XCTAssertNotNil(rig.ring.current, "forgetting a way in is set-up's decision, once it knows who is signed in")
    }

    /// A login proxy in front of the server answers 403 as well. It says nothing about the way in.
    func testAProxysRefusalIsNotTheServersWord() async throws {
        let rig = try UnlockRig(key: UnlockRig.key())
        MVStubURLProtocol.stubsByPath["/api/unlock"] = MVOidcFixtures.proxyForbidden
        let outcome = await rig.access.unlock()
        XCTAssertEqual(outcome, .unavailable)
        XCTAssertTrue(rig.events.all.isEmpty)
    }

    func testARestartedKeyServiceIsSealedToAgain() async throws {
        let rig = try UnlockRig(key: UnlockRig.key())
        rig.unlocks()
        MVStubURLProtocol.answerNext(
            "/api/unlock", with: [MVOidcFixtures.jsonError(status: 409, detail: "transport_changed")])
        let outcome = await rig.access.unlock()
        XCTAssertEqual(outcome, .unlocked(session: nil))
        XCTAssertEqual(UnlockRig.sent("/api/unlock/transport").count, 2)
    }

    /// A server that cannot be unlocked just now is one the saved copy stands in for, and an action
    /// waits for rather than being given up.
    func testAServerThatStaysLockedReadsAsUnreachable() async throws {
        let rig = try UnlockRig(key: UnlockRig.key())
        rig.refuse("/api/unlock", 503, "unreachable")
        MVStubURLProtocol.stubsByPath["/api/me"] = UnlockRig.locked
        do {
            _ = try await rig.api.getMe()
            XCTFail("answered")
        } catch {
            XCTAssertTrue(error.mvIsServerUnreachable)
            XCTAssertEqual(MVIntentDelivery.classify(error), .busy(error.mvUserMessage))
        }
        XCTAssertTrue(rig.signedOut.all.isEmpty)
    }

    func testAReadDoesNotWaitForASlowUnlocking() async throws {
        let rig = try UnlockRig(key: UnlockRig.key())
        rig.unlocks()
        MVStubURLProtocol.stubsByPath["/api/unlock"]?.delay = 4
        MVStubURLProtocol.stubsByPath["/api/me"] = UnlockRig.locked
        let began = Date()
        do {
            _ = try await rig.api.getMe()
            XCTFail("answered")
        } catch { XCTAssertTrue(error.mvIsServerUnreachable) }
        XCTAssertLessThan(Date().timeIntervalSince(began), 3)
        // It goes on, and says so when it is through.
        await waitUntil({ rig.events.all == ["locked", "unlocked"] }, timeout: 10)
    }

    func testManyRequestsUnlockOnce() async throws {
        let rig = try UnlockRig(key: UnlockRig.key())
        rig.unlocks()
        MVStubURLProtocol.stubsByPath["/api/unlock"]?.delay = 0.3
        async let first = rig.access.unlock(noticedLocked: true)
        async let second = rig.access.unlock(noticedLocked: true)
        async let third = rig.access.unlock()
        let outcomes = await [first, second, third]
        XCTAssertEqual(outcomes, Array(repeating: .unlocked(session: nil), count: 3))
        XCTAssertEqual(UnlockRig.sent("/api/unlock").count, 1)
        XCTAssertEqual(rig.events.all, ["locked", "unlocked"])
    }

    // MARK: The live stream

    private func stream(_ rig: UnlockRig, signedOut: MVCallLog) throws -> LiveEventHub {
        let access = rig.access
        return LiveEventHub(
            requestFactory: try MVRequestFactory(
                baseURL: UnlockRig.origin, deviceName: "Test iPhone", authProvider: { MVOidcFixtures.tokens() },
                deviceSession: { access.session }),
            urlSessionConfiguration: MVStubURLProtocol.makeConfiguration(),
            credentialRefresher: RefusingRefresher(), onAuthenticationFailure: { signedOut.record("signed out") },
            deviceAccess: access)
    }

    private struct RefusingRefresher: MVCredentialRefreshing {
        func refreshIfNeeded() async {}
        func refresh(afterRejectionOf accessToken: String?) async -> MVRefreshOutcome { .rejected }
    }

    /// The stream cannot tell a 403's reason from its status. Taken for a refused token it ended the
    /// sign-in, where the phone only had to unlock.
    func testAStreamRefusedForTheDeviceRenewsTheSessionAndSignsNobodyOut() async throws {
        let rig = try UnlockRig(key: UnlockRig.key())
        rig.unlocks(session: "new")
        let signedOut = MVCallLog()
        MVStubURLProtocol.stubsByPath["/api/events"] = UnlockRig.deviceRequired
        let hub = try stream(rig, signedOut: signedOut)
        hub.connect()
        await waitUntil(
            {
                UnlockRig.sent("/api/events").contains { $0.value(forHTTPHeaderField: "X-Device-Session") == "new" }
            }, timeout: 10)
        hub.disconnect()
        XCTAssertTrue(signedOut.all.isEmpty)
    }

    /// With nothing but the stream open, it is what notices.
    func testAStreamOfAMailboxStartedOverElsewhereSendsThePhoneToSetUp() async throws {
        let rig = try UnlockRig(key: UnlockRig.key())
        rig.unlocks(session: "for the mailbox set aside")
        MVStubURLProtocol.stubsByPath["/api/events"] = UnlockRig.deviceRequired
        let hub = try stream(rig, signedOut: MVCallLog())
        hub.connect()
        await waitUntil({ rig.events.all.contains("refused") }, timeout: 15)
        hub.disconnect()
        XCTAssertEqual(rig.events.all.first, "refused")
    }

    func testAStreamRefusedForItsTokenStillEndsTheSession() async throws {
        let rig = try UnlockRig(key: UnlockRig.key())
        let signedOut = MVCallLog()
        MVStubURLProtocol.stubsByPath["/api/events"] = MVOidcFixtures.proxyForbidden
        let hub = try stream(rig, signedOut: signedOut)
        hub.connect()
        await waitUntil({ !signedOut.all.isEmpty }, timeout: 10)
        hub.disconnect()
        XCTAssertTrue(UnlockRig.sent("/api/unlock").isEmpty)
    }

    func testAStreamOfALockedServerUnlocksIt() async throws {
        let rig = try UnlockRig(key: UnlockRig.key())
        rig.unlocks()
        MVStubURLProtocol.stubsByPath["/api/events"] = UnlockRig.locked
        let hub = try stream(rig, signedOut: MVCallLog())
        hub.connect()
        await waitUntil({ rig.events.all.contains("unlocked") }, timeout: 10)
        hub.disconnect()
    }
}
