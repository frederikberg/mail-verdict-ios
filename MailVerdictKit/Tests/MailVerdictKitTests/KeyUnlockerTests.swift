import XCTest

@testable import MailVerdictKit
@testable import PushEnvelope

/// Unlocking against a key service that is not there yet, as right after a restart of the server.
final class KeyUnlockerTests: XCTestCase {

    override func tearDown() async throws { MVStubURLProtocol.reset() }

    private let away = MVOidcFixtures.jsonError(status: 503, detail: "unreachable")

    private func unlocker() -> KeyUnlocker { KeyUnlocker(urlSession: MVStubURLProtocol.makeSession()) }

    func testAKeyServiceThatIsStartingIsAskedAgain() async throws {
        for path in ["/api/unlock/transport", "/api/unlock"] {
            let rig = try UnlockRig(key: UnlockRig.key())
            rig.unlocks()
            MVStubURLProtocol.answerNext(path, with: [away, away])
            let key = try XCTUnwrap(rig.ring.current)
            let outcome = await unlocker().unlock(key, wantsSession: false)
            XCTAssertEqual(outcome, .unlocked(session: nil), path)
            XCTAssertEqual(UnlockRig.sent(path).count, 3, path)
            MVStubURLProtocol.reset()
        }
    }

    /// A background wake has only so long: the asking ends, by count and by time.
    func testTheAskingAgainIsBounded() async throws {
        let rig = try UnlockRig(key: UnlockRig.key())
        MVStubURLProtocol.stubsByPath["/api/unlock/transport"] = away
        let key = try XCTUnwrap(rig.ring.current)
        let outcome = await unlocker().unlock(key, wantsSession: false)
        XCTAssertEqual(outcome, .unavailable)
        XCTAssertEqual(UnlockRig.sent("/api/unlock/transport").count, 4)
    }

    func testNoAskingAgainOnceTheTimeForItIsUp() async throws {
        let rig = try UnlockRig(key: UnlockRig.key())
        MVStubURLProtocol.stubsByPath["/api/unlock/transport"] = away
        var unlocker = unlocker()
        unlocker.retryWindow = 0
        let key = try XCTUnwrap(rig.ring.current)
        let outcome = await unlocker.unlock(key, wantsSession: false)
        XCTAssertEqual(outcome, .unavailable)
        XCTAssertEqual(UnlockRig.sent("/api/unlock/transport").count, 1)
    }
}
