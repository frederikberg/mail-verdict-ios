import PushEnvelope
import XCTest

@testable import MailVerdictKit

/// The way from a sign-in to the mailbox, against a server that answers as docs/unlock.md says.
@MainActor
final class MVDeviceSetupStoreTests: XCTestCase {

    override func tearDown() async throws { MVStubURLProtocol.reset() }

    private func store(_ rig: UnlockRig) -> MVDeviceSetupStore {
        MVDeviceSetupStore(
            api: rig.api, keys: rig.store, access: rig.access, serverURL: UnlockRig.origin,
            serverOrigin: UnlockRig.origin, deviceName: "Mum's iPhone", pollEvery: 0.05)
    }

    private func issued(_ rig: UnlockRig, mailKey: String?) -> String {
        let key = mailKey.map { "\"\($0)\"" } ?? "null"
        let opener = rig.ring.current?.openerId ?? UUID()
        return #"{"opener_id":"\#(opener)","session":"s1","expires_at":null,"mail_key":\#(key)}"#
    }

    private func shownKey(_ store: MVDeviceSetupStore) -> MVMailKey? {
        if case .mailKey(let key) = store.step { return key }
        return nil
    }

    /// The phone's way in is on the phone before the server hears of it. Ended in between, the next
    /// start repeats the request with the same one, and since the Mail Key made with it was never
    /// seen, it shows a new one instead of letting the person believe they have one.
    func testASetUpWhoseAnswerWasLostIsRepeatedAndStillShowsAMailKey() async throws {
        let rig = try UnlockRig(key: nil)
        rig.state("new")
        MVStubURLProtocol.stubsByPath["/api/unlock/setup"] = .init(
            statusCode: 200, headers: [:], body: Data(), failure: .networkConnectionLost)
        let first = store(rig)
        await first.start()
        guard case .failed = first.step else { return XCTFail("\(first.step)") }
        let kept = try XCTUnwrap(rig.ring.current)
        XCTAssertEqual(kept.stage, .settingUp)

        rig.answer("/api/unlock/setup", issued(rig, mailKey: nil))
        rig.answer("/api/unlock/mail-key", #"{"mail_key":"\#(UnlockRig.mailKey)"}"#)
        let second = store(rig)
        await second.start()
        XCTAssertEqual(shownKey(second)?.text, UnlockRig.mailKey)
        XCTAssertEqual(rig.ring.current?.openerId, kept.openerId)
        XCTAssertEqual(rig.ring.current?.session, "s1")
        XCTAssertEqual(rig.access.session, "s1")
    }

    /// The app ended while the Mail Key was on show: the next start must not lead to the mailbox as
    /// though it had been saved.
    func testAMailKeyThatWasNeverKeptIsShownAnewNotSkipped() async throws {
        let rig = try UnlockRig(key: UnlockRig.key(stage: .showingMailKey))
        rig.state("set_up")
        rig.unlocks(session: "s2")
        rig.answer("/api/unlock/mail-key", #"{"mail_key":"\#(UnlockRig.mailKey)"}"#)
        let store = store(rig)
        await store.start()
        XCTAssertNotNil(shownKey(store))
        XCTAssertTrue(store.replacesShownKey, "the key written down before is worthless, and nobody says so")
        XCTAssertFalse(store.canContinue)
        await store.finishWithMailKey()
        XCTAssertNotNil(shownKey(store), "nothing leads on before the key was put somewhere")
        store.savedAsPDF()
        await store.finishWithMailKey()
        XCTAssertEqual(store.step, .done)
        XCTAssertEqual(rig.ring.current?.stage, .ready)
    }

    /// Saved, then the app ended before Continue: the saved key is the key. Another one in its place would
    /// leave the person with a page that opens nothing.
    func testAKeySavedBeforeTheAppEndedStaysTheKey() async throws {
        for keep in [MVDeviceSetupStore.Kept.savedAsPDF, .offeredToPasswords, .proven] {
            let rig = try UnlockRig(key: UnlockRig.key(stage: .showingMailKey))
            rig.state("set_up")
            rig.unlocks(session: "s2")
            rig.answer("/api/unlock/mail-key", #"{"mail_key":"\#(UnlockRig.mailKey)"}"#)
            rig.answer("/api/unlock/mail-key/prove", #"{"proven":true}"#)
            let first = store(rig)
            await first.start()
            switch keep {
            case .savedAsPDF: first.savedAsPDF()
            case .offeredToPasswords: first.offeredToPasswords()
            case .proven: await first.check(UnlockRig.mailKey)
            }
            XCTAssertNotNil(shownKey(first), "the page stays until Continue")
            let made = UnlockRig.sent("/api/unlock/mail-key").count

            let second = store(rig)
            await second.start()
            XCTAssertEqual(second.step, .done, "\(keep)")
            XCTAssertEqual(UnlockRig.sent("/api/unlock/mail-key").count, made, "\(keep): another key was made")
            MVStubURLProtocol.reset()
        }
    }

    /// The server said no, so the key shown before still works, and nobody is kept from their mail.
    func testAKeyTheServerDidNotReplaceStillWorks() async throws {
        let rig = try UnlockRig(key: UnlockRig.key(stage: .showingMailKey))
        rig.state("set_up")
        rig.unlocks(session: "s2")
        rig.refuse("/api/unlock/mail-key", 403, "refused")
        let refused = store(rig)
        await refused.start()
        XCTAssertEqual(refused.step, .mailKeyNotReplaced)
        refused.keepEarlierShownKey()
        XCTAssertEqual(refused.step, .done)

        // Without an answer nobody knows, and only another try helps.
        let unsure = try UnlockRig(key: UnlockRig.key(stage: .showingMailKey))
        unsure.state("set_up")
        unsure.unlocks(session: "s2")
        unsure.refuse("/api/unlock/mail-key", 503, "unreachable")
        let store = store(unsure)
        await store.start()
        guard case .failed = store.step else { return XCTFail("\(store.step)") }
    }

    func testOnlyTheKeyOnShowProvesIt() async throws {
        let rig = try UnlockRig(key: nil)
        rig.state("new")
        rig.answer("/api/unlock/setup", issued(rig, mailKey: UnlockRig.mailKey))
        // The answer names a way in, which the store checks against its own: let it through once stored.
        let store = store(rig)
        store.show(.mailKey(try MVMailKey(typed: UnlockRig.mailKey)))
        rig.answer("/api/unlock/mail-key/prove", #"{"proven":true}"#)
        await store.check("ZZZZZ-ZZZZZ-ZZZZZ-ZZZZZ-ZZZZK")
        XCTAssertNotNil(store.problem)
        XCTAssertFalse(store.canContinue)
        await store.check(UnlockRig.mailKey.lowercased())
        XCTAssertEqual(store.kept, .proven)
        store.offeredToPasswords()
        XCTAssertEqual(store.kept, .proven, "a proven key stays proven")
    }

    /// Kept by hand, with no password app and no PDF: filling it in once is what leads on.
    func testAKeyKeptByHandLeadsOnOnceItIsFilledIn() async throws {
        let rig = try UnlockRig(key: UnlockRig.key(stage: .showingMailKey))
        rig.answer("/api/unlock/mail-key/prove", #"{"proven":true}"#)
        let store = store(rig)
        store.show(.mailKey(try MVMailKey(typed: UnlockRig.mailKey)))
        XCTAssertFalse(store.replacesShownKey)
        await store.check(UnlockRig.mailKey)
        await store.finishWithMailKey()
        XCTAssertEqual(store.step, .done)
    }

    func testAKnownPhoneGoesStraightIn() async throws {
        let rig = try UnlockRig(key: UnlockRig.key(session: nil))
        rig.state("set_up")
        rig.unlocks(session: "s2")
        let store = store(rig)
        await store.start()
        XCTAssertEqual(store.step, .done)
        XCTAssertEqual(rig.access.session, "s2")
    }

    /// Removed elsewhere: the secret is dropped and the phone is a new one.
    func testARemovedPhoneAsksToBeLetInAgain() async throws {
        let rig = try UnlockRig(key: UnlockRig.key())
        rig.state("set_up")
        rig.refuse("/api/unlock", 403, "refused")
        let store = store(rig)
        await store.start()
        XCTAssertEqual(store.step, .choosing)
        XCTAssertNil(rig.ring.current)
    }

    /// While the server holds a key for the person, a phone that has its own comes in with it: making
    /// another would throw away one that opens.
    func testAPhoneHoldingAKeyComesInWithItWhileTheServerHoldsThePersonsKey() async throws {
        let held = UnlockRig.key(session: nil)
        let rig = try UnlockRig(key: held)
        rig.state("custody")
        rig.unlocks(session: "s2")
        rig.answer("/api/unlock/setup", issued(rig, mailKey: UnlockRig.mailKey))
        let store = store(rig)
        await store.start()
        XCTAssertEqual(store.step, .done)
        XCTAssertEqual(rig.ring.current?.openerId, held.openerId)
        XCTAssertEqual(rig.ring.current?.secret, held.secret)
        XCTAssertTrue(UnlockRig.sent("/api/unlock/setup").isEmpty)
    }

    /// A key the server refuses is no key: in custody the phone is then set up like one that holds none.
    func testAPhoneWhoseKeyIsRefusedInCustodyIsSetUpAnew() async throws {
        let held = UnlockRig.key(session: nil)
        let rig = try UnlockRig(key: held)
        rig.state("custody")
        rig.refuse("/api/unlock", 403, "refused")
        rig.answer("/api/unlock/setup", issued(rig, mailKey: UnlockRig.mailKey))
        let store = store(rig)
        await store.start()
        XCTAssertNotNil(shownKey(store))
        XCTAssertNotEqual(rig.ring.current?.openerId, held.openerId)
        XCTAssertEqual(UnlockRig.sent("/api/unlock/setup").count, 1)
    }

    /// No answer is no reason to give up a secret that may be the only way in.
    func testAnUnreachableServerCostsNoWayIn() async throws {
        for person in ["set_up", "custody"] {
            let held = UnlockRig.key()
            let rig = try UnlockRig(key: held)
            rig.state(person)
            rig.refuse("/api/unlock", 503, "unreachable")
            let store = store(rig)
            await store.start()
            guard case .failed = store.step else { return XCTFail("\(person): \(store.step)") }
            XCTAssertEqual(rig.ring.current?.secret, held.secret, person)
            XCTAssertTrue(UnlockRig.sent("/api/unlock/setup").isEmpty, person)
            MVStubURLProtocol.reset()
        }
    }

    func testAnApprovedPhoneComesInWithItsOwnSecret() async throws {
        let rig = try UnlockRig(key: nil)
        rig.state("set_up")
        let id = UUID()
        rig.answer(
            "/api/unlock/approvals",
            #"{"id":"\#(id)","digits":"47","copy":"00000000000000c1","expires_at":"2030-01-01T00:00:00+00:00"}"#)
        rig.answer("/api/unlock/approvals/\(id.uuidString.lowercased())", #"{"state":"waiting"}"#)
        let store = store(rig)
        await store.start()
        XCTAssertEqual(store.step, .choosing)
        await store.askAnotherDevice()
        guard case .waiting(let request) = store.step else { return XCTFail("\(store.step)") }
        XCTAssertEqual(request.digits, "47")
        let asked = try XCTUnwrap(rig.ring.current)
        XCTAssertEqual(asked.stage, .asking)
        rig.unlocks(session: "s3")
        rig.answer("/api/unlock/approvals/\(id.uuidString.lowercased())", #"{"state":"approved"}"#)
        await waitUntil({ store.step == .done }, timeout: 10)
        XCTAssertEqual(rig.ring.current?.openerId, asked.openerId)
        XCTAssertEqual(rig.ring.current?.stage, .ready)
        XCTAssertEqual(rig.ring.current?.session, "s3")
    }

    /// Somebody began the set-up elsewhere and left: there may be no other device to ask, so the person is
    /// offered to be set up here instead of being sent to one.
    func testASetUpNobodyFinishedIsTakenOverHere() async throws {
        let rig = try UnlockRig(key: nil)
        rig.state("set_up", unfinished: true)
        rig.answer("/api/unlock/mail-key", #"{"mail_key":"\#(UnlockRig.mailKey)"}"#)
        let store = store(rig)
        await store.start()
        XCTAssertEqual(store.step, .unfinished)
        rig.answer("/api/unlock/setup", issued(rig, mailKey: UnlockRig.mailKey))
        await store.setUpHere()
        XCTAssertNotNil(shownKey(store))
        XCTAssertEqual(UnlockRig.sent("/api/unlock/setup").count, 1)
    }

    /// The one switch beside the Mail Key says what may happen to the person's mail; its answer reaches
    /// the server before the mailbox opens.
    func testTheAnswerAboutAiProvidersIsSentWhenThePersonGoesOn() async throws {
        for uses in [true, false] {
            let rig = try UnlockRig(key: nil)
            rig.state(
                "new",
                aiProviders: #"[{"address":"api.openai.com","name":"OpenAI","purposes":["spam"],"agreed":null}]"#)
            rig.answer("/api/unlock/setup", issued(rig, mailKey: UnlockRig.mailKey))
            rig.answer("/api/me/ai-providers", "[]")
            let store = store(rig)
            await store.start()
            XCTAssertEqual(store.aiProviders.map(\.address), ["api.openai.com"])
            XCTAssertTrue(store.usesAi)
            store.usesAi = uses
            store.savedAsPDF()
            await store.finishWithMailKey()
            XCTAssertEqual(store.step, .done)
            let sent = UnlockRig.body(UnlockRig.sent("/api/me/ai-providers").first)
            XCTAssertEqual(sent["answers"] as? [String: Bool], ["api.openai.com": uses])
            MVStubURLProtocol.reset()
        }
    }

    /// An answer lost on the way holds nobody up: the question comes back above the mail.
    func testALostAnswerAboutAiProvidersStillOpensTheMailbox() async throws {
        let rig = try UnlockRig(key: nil)
        rig.state("new", aiProviders: #"[{"address":"a.example","name":null,"purposes":["spam"],"agreed":null}]"#)
        rig.answer("/api/unlock/setup", issued(rig, mailKey: UnlockRig.mailKey))
        rig.refuse("/api/me/ai-providers", 409, "provider_changed")
        let store = store(rig)
        await store.start()
        store.savedAsPDF()
        await store.finishWithMailKey()
        XCTAssertEqual(store.step, .done)
    }

    func testARefusedPhoneKeepsNothing() async throws {
        let rig = try UnlockRig(key: nil)
        rig.state("set_up")
        let id = UUID()
        rig.answer(
            "/api/unlock/approvals",
            #"{"id":"\#(id)","digits":"47","copy":"00000000000000c1","expires_at":"2030-01-01T00:00:00+00:00"}"#)
        rig.answer("/api/unlock/approvals/\(id.uuidString.lowercased())", #"{"state":"refused"}"#)
        let store = store(rig)
        await store.askAnotherDevice()
        await waitUntil({ store.step == .notLetIn(expired: false) }, timeout: 10)
        XCTAssertNil(rig.ring.current)
    }

    func testAMistypedMailKeyNeverLeavesThePhoneAndAWrongOneIsSaidPlainly() async throws {
        let rig = try UnlockRig(key: nil)
        rig.state("set_up")
        rig.refuse("/api/unlock/devices", 403, "refused")
        let store = store(rig)
        store.chooseMailKey()
        await store.enter(mailKey: "000G4-0R40M-30E20-9185G-R38EH")
        XCTAssertNotNil(store.problem)
        XCTAssertTrue(UnlockRig.sent("/api/unlock/devices").isEmpty)
        await store.enter(mailKey: UnlockRig.mailKey)
        XCTAssertEqual(store.step, .enteringMailKey(earlier: nil), "the person stays where they typed")
        XCTAssertTrue(store.problem?.contains("does not open") == true, store.problem ?? "")
        XCTAssertFalse(rig.signedOut.all.contains { _ in true })
    }

    /// Started over elsewhere: this phone still opens the mailbox that was set aside, and offers it
    /// rather than quietly beginning an empty one.
    func testAPhoneThatOpensAnEarlierMailboxOffersIt() async throws {
        let earlier = UnlockRig.key(userId: UUID())
        let rig = try UnlockRig(key: earlier)
        rig.state("new", parked: earlier.userId)
        let store = store(rig)
        await store.start()
        guard case .reopening(let parked) = store.step else { return XCTFail("\(store.step)") }
        XCTAssertEqual(parked.id, earlier.userId)
        XCTAssertTrue(UnlockRig.sent("/api/unlock/setup").isEmpty)
    }

    /// The store of a phone not unlocked since it started answers nothing, which is not "no way in".
    func testAStoreThatCannotAnswerSetsNobodyUp() async throws {
        struct Shut: DeviceKeyStoring {
            struct Failure: Error {}
            func ring(serverOrigin: String) throws -> DeviceKeyRing { throw Failure() }
            func save(_ ring: DeviceKeyRing, serverOrigin: String) throws { throw Failure() }
            func allRings() throws -> [DeviceKeyRing] { throw Failure() }
        }
        let rig = try UnlockRig(key: nil)
        rig.state("new")
        let store = MVDeviceSetupStore(
            api: rig.api, keys: Shut(), access: rig.access, serverURL: UnlockRig.origin,
            serverOrigin: UnlockRig.origin, deviceName: "iPhone")
        await store.start()
        guard case .failed = store.step else { return XCTFail("\(store.step)") }
        XCTAssertTrue(UnlockRig.sent("/api/unlock/setup").isEmpty)
    }
}
