import PushEnvelope
import XCTest

@testable import MailVerdictKit

@MainActor
final class MVSecurityStoresTests: XCTestCase {

    override func tearDown() async throws { MVStubURLProtocol.reset() }

    private func defaults() -> UserDefaults {
        let name = "ways-in-\(UUID().uuidString)"
        return UserDefaults(suiteName: name)!
    }

    private func prover(_ rig: UnlockRig, confirms: Bool = true, asked: MVCallLog = MVCallLog()) -> MVDeviceProver {
        MVDeviceProver(api: rig.api, store: rig.store, serverOrigin: UnlockRig.origin) { reason in
            asked.record(reason)
            return confirms
        }
    }

    private func waysIn(
        _ rig: UnlockRig, prover: MVDeviceProver? = nil, defaults: UserDefaults? = nil,
        now: @escaping () -> Date = { Date() }
    ) -> MVWaysInStore {
        MVWaysInStore(
            api: rig.api, prover: prover ?? self.prover(rig), access: rig.access, serverOrigin: UnlockRig.origin,
            defaults: defaults ?? self.defaults(), now: now)
    }

    private static let waitingId = UUID(uuidString: "00000000-0000-4000-8000-0000000000aa")!
    private static let waitingPath = "/api/unlock/approvals/00000000-0000-4000-8000-0000000000aa/approve"
    private static let waitingList = """
        [{"id":"\(waitingId)","kind":"browser","label":"Firefox on the laptop","visit":false,"copy":"00000000000000c7",
        "created_at":"2026-01-01T00:00:00+00:00"}]
        """

    /// Both secrets have to reach the copy of the key service the other device sealed to.
    func testLettingADeviceInAsksThePersonAndSealsToTheRequestsCopy() async throws {
        let rig = try UnlockRig(key: UnlockRig.key())
        rig.state("set_up")
        rig.answer("/api/unlock/approvals", Self.waitingList)
        rig.answer(Self.waitingPath, "{}")
        let asked = MVCallLog()
        let store = waysIn(rig, prover: prover(rig, asked: asked))
        await store.load()
        let device = try XCTUnwrap(store.asking)
        let outcome = await store.letIn(device, digits: "47")
        XCTAssertEqual(outcome, .letIn)
        XCTAssertEqual(asked.all.count, 1)
        XCTAssertEqual(UnlockRig.sent("/api/unlock/transport").last?.url?.query, "copy=00000000000000c7")
        let body = UnlockRig.body(UnlockRig.sent(Self.waitingPath).first)
        XCTAssertEqual(body["digits"] as? String, "47")
        XCTAssertNotNil((body["proof"] as? [String: Any])?["secret"])
        XCTAssertNil(store.asking)
    }

    func testWithoutThePersonsYesNothingIsSent() async throws {
        let rig = try UnlockRig(key: UnlockRig.key())
        rig.state("set_up")
        rig.answer("/api/unlock/approvals", Self.waitingList)
        let store = waysIn(rig, prover: prover(rig, confirms: false))
        await store.load()
        let outcome = await store.letIn(try XCTUnwrap(store.asking), digits: "47")
        XCTAssertEqual(outcome, .notConfirmed)
        XCTAssertTrue(UnlockRig.sent(Self.waitingPath).isEmpty)
        XCTAssertNotNil(store.asking)
    }

    /// The third wrong entry ends the request at the server; the sheet must not go on asking.
    func testWrongDigitsMayBeTriedAgainUntilTheRequestIsOver() async throws {
        let rig = try UnlockRig(key: UnlockRig.key())
        rig.state("set_up")
        rig.answer("/api/unlock/approvals", Self.waitingList)
        rig.refuse(Self.waitingPath, 422, "wrong_digits")
        let store = waysIn(rig)
        await store.load()
        let device = try XCTUnwrap(store.asking)
        var outcome = await store.letIn(device, digits: "11")
        XCTAssertEqual(outcome, .wrongDigits)
        rig.answer("/api/unlock/approvals", "[]")
        outcome = await store.letIn(device, digits: "12")
        XCTAssertEqual(outcome, .over)
    }

    func testTheCardWaitsADayShowsWithOneWayInAndComesBackAfterLater() async throws {
        let rig = try UnlockRig(key: UnlockRig.key())
        rig.state("set_up", waysIn: #"{"devices":1,"mail_key":"unproven","agent_keys":0,"proven":1,"custody":false}"#)
        rig.answer("/api/unlock/approvals", "[]")
        let clock = Clock()
        let kept = defaults()
        let store = waysIn(rig, defaults: kept, now: { clock.now })
        store.wasJustSetUp()
        await store.load()
        XCTAssertFalse(store.showsCard)
        clock.now += 25 * 3600
        XCTAssertTrue(store.showsCard)
        store.later()
        XCTAssertFalse(waysIn(rig, defaults: kept, now: { clock.now }).showsCard, "a relaunch keeps the answer")
        clock.now += 8 * 24 * 3600
        XCTAssertTrue(store.showsCard)
        rig.state("set_up", waysIn: #"{"devices":1,"mail_key":"proven","agent_keys":0,"proven":2,"custody":false}"#)
        await store.load()
        XCTAssertFalse(store.showsCard)
    }

    private final class Clock { var now = Date(timeIntervalSince1970: 1_800_000_000) }

    /// A server that still works but would like the keys says so only here: nothing is refused, and
    /// the next restart would find nobody to ask.
    func testAServerThatWantsTheKeysGetsThemWithoutAWord() async throws {
        let rig = try UnlockRig(key: UnlockRig.key())
        rig.unlocks()
        rig.answer("/api/unlock/approvals", "[]")
        rig.answer(
            "/api/unlock/state",
            """
            {"user_id":"\(UnlockRig.person)","person":"set_up","unfinished":false,"locked":false,"wanted":true,
            "locked_since":null,"device":null,"ways_in":null,"parked":[],"ai_providers":null}
            """)
        await waysIn(rig).load()
        XCTAssertEqual(UnlockRig.sent("/api/unlock").count, 1)
        XCTAssertTrue(rig.events.all.isEmpty)
    }

    /// A locked server cannot name the ways in. Read only then, the card stayed away until the app was
    /// next brought to the front.
    func testTheCardShowsAfterTheServerWasFoundLocked() async throws {
        let rig = try UnlockRig(key: UnlockRig.key())
        rig.unlocks()
        rig.answer("/api/unlock/approvals", "[]")
        rig.state("set_up", locked: true)
        let locked = try XCTUnwrap(MVStubURLProtocol.stubsByPath["/api/unlock/state"])
        rig.state("set_up", waysIn: #"{"devices":1,"mail_key":"unproven","agent_keys":0,"proven":1,"custody":false}"#)
        MVStubURLProtocol.answerNext("/api/unlock/state", with: [locked])
        let store = waysIn(rig)
        await store.load()
        XCTAssertTrue(store.showsCard)
    }

    /// Everything is locked anew and nobody is put out.
    func testChangingAllLocksRemovesNobodyAndAsksThePerson() async throws {
        let rig = try UnlockRig(key: UnlockRig.key())
        rig.securityPage()
        rig.answer("/api/unlock/locks/change", "{}")
        let asked = MVCallLog()
        let store = MVSecurityStore(api: rig.api, prover: prover(rig, asked: asked))
        _ = await store.changeAllLocks()
        XCTAssertEqual(
            UnlockRig.body(UnlockRig.sent("/api/unlock/locks/change").first)["remove"] as? [String], [])
        XCTAssertEqual(asked.all.count, 1)
    }

    /// The old key is dead by then, so the page must know a key that was put away by hand.
    func testANewMailKeyCountsOnceItIsFilledInAndNoOtherDoes() async throws {
        let rig = try UnlockRig(key: UnlockRig.key())
        rig.securityPage()
        rig.answer("/api/unlock/mail-key", #"{"mail_key":"\#(UnlockRig.mailKey)"}"#)
        rig.answer("/api/unlock/mail-key/prove", #"{"proven":true}"#)
        let store = MVSecurityStore(api: rig.api, prover: prover(rig))
        let made = await store.makeMailKey()
        XCTAssertTrue(made)
        await store.checkNewMailKey("ZZZZZ-ZZZZZ-ZZZZZ-ZZZZZ-ZZZZK")
        XCTAssertFalse(store.newMailKeyIsProven)
        XCTAssertNotNil(store.problem)
        XCTAssertTrue(UnlockRig.sent("/api/unlock/mail-key/prove").isEmpty)
        await store.checkNewMailKey(UnlockRig.mailKey)
        XCTAssertTrue(store.newMailKeyIsProven)
    }

    func testAKeyThatWasNotReplacedIsToldApartFromOneThatMayHaveBeen() async throws {
        let rig = try UnlockRig(key: UnlockRig.key())
        rig.securityPage()
        let store = MVSecurityStore(api: rig.api, prover: prover(rig))
        rig.refuse("/api/unlock/mail-key", 403, "refused")
        var made = await store.makeMailKey()
        XCTAssertFalse(made)
        XCTAssertEqual(store.problem, MVSecurityStore.keyNotReplaced)
        rig.refuse("/api/unlock/mail-key", 502, "bad gateway")
        made = await store.makeMailKey()
        XCTAssertFalse(made)
        XCTAssertEqual(store.problem?.contains("still works"), false, store.problem ?? "")
    }

    func testRemovingALostPhoneChangesTheLocksAndTheLastWayInIsKept() async throws {
        let rig = try UnlockRig(key: UnlockRig.key())
        rig.securityPage()
        rig.answer("/api/unlock/locks/change", "{}")
        let lost = SetUpDevice(
            id: UUID(), kind: "phone", label: "Old iPhone", setUp: true, signedIn: true, visit: false, current: false,
            createdAt: Date(), lastUsedAt: nil, expiresAt: nil)
        let asked = MVCallLog()
        let store = MVSecurityStore(api: rig.api, prover: prover(rig, asked: asked))
        await store.removeLost(lost)
        let body = UnlockRig.body(UnlockRig.sent("/api/unlock/locks/change").first)
        XCTAssertEqual((body["remove"] as? [String])?.first.flatMap(UUID.init(uuidString:)), lost.id)
        XCTAssertEqual(asked.all.count, 1)

        rig.refuse("/api/unlock/devices/\(lost.id.uuidString.lowercased())", 409, "last_way_in")
        await store.remove(lost)
        XCTAssertTrue(store.problem?.contains("last way in") == true, store.problem ?? "")
    }
}

final class MVMailKeyTests: XCTestCase {
    /// Written by the server's own code from known bytes.
    func testReadsWhatTheServerWritesInAnyShapeAPersonTypesIt() throws {
        for text in ["000G4-0R40M-30E20-9185G-R38EG", "ZZZZZ-ZZZZZ-ZZZZZ-ZZZZZ-ZZZZK", "M6SC7-N75YR-3HGA9-T9DE6-TZMF3"]
        {
            XCTAssertEqual(try MVMailKey(typed: text).text, text)
            XCTAssertEqual(
                try MVMailKey(typed: " \(text.lowercased().replacingOccurrences(of: "-", with: " "))\n").text, text)
        }
        XCTAssertEqual(try MVMailKey(typed: "OOOG4-OR4OM-3OE2O-9I85G-R38EG").text, "000G4-0R40M-30E20-9185G-R38EG")
    }

    func testOneWrongCharacterIsNoticedBeforeAnythingIsAsked() {
        let text = "M6SC7-N75YR-3HGA9-T9DE6-TZMF3"
        XCTAssertThrowsError(try MVMailKey(typed: "M6SC7-N75YR-3HGA9-T9DE6-TZMF4")) {
            XCTAssertEqual($0 as? MVMailKey.Problem, .mistyped)
        }
        XCTAssertThrowsError(try MVMailKey(typed: String(text.dropLast(2)))) {
            XCTAssertEqual($0 as? MVMailKey.Problem, .wrongLength(23))
        }
        XCTAssertThrowsError(try MVMailKey(typed: "U" + text.dropFirst()))
    }
}

@MainActor
final class MVCatchingUpTests: XCTestCase {
    private let since = Date(timeIntervalSince1970: 1_800_000_000)
    private func wait(_ seconds: TimeInterval) async {
        try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
    }

    func testTheLineStaysWhileMailArrivesAndThenGoes() async {
        let line = MVCatchingUp(timing: .init(showsAfter: 0.05, quietFor: 0.4, firstMailWithin: 30))
        line.serverIsLocked()
        XCTAssertNil(line.shown, "not before it has lasted")
        await waitUntil { line.shown != nil }
        line.noticed(since: since)
        XCTAssertEqual(line.shown, .catchingUp(since: since, locked: true))
        line.serverIsUnlocked()
        XCTAssertEqual(line.shown, .catchingUp(since: since, locked: false))
        line.apply([.mailNew(accountId: nil, folderId: nil, messageId: nil)])
        await wait(0.2)
        XCTAssertNotNil(line.shown)
        line.apply([.folderSynced(accountId: nil, folderId: nil)])
        await wait(0.25)
        XCTAssertNotNil(line.shown, "still arriving")
        await waitUntil { line.shown == nil }
    }

    func testWhatTheLineSays() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let morning = calendar.date(from: DateComponents(year: 2026, month: 12, day: 30, hour: 3, minute: 2))!
        let later = morning.addingTimeInterval(5 * 3600)
        let locked = MVReachability.catchingUp(since: morning, locked: true)
        XCTAssertEqual(locked.stateText(now: later, calendar: calendar), "Mail since 03:02 is still arriving")
        XCTAssertEqual(
            locked.stateText(now: later.addingTimeInterval(24 * 3600), calendar: calendar),
            "Mail since Wed 03:02 is still arriving")
        XCTAssertFalse(locked.acceptsChanges)
        XCTAssertTrue(MVReachability.catchingUp(since: nil, locked: false).acceptsChanges)
        // Without a network the server's state is not what is wrong.
        XCTAssertEqual(MVReachability(pathAvailable: false, stream: .connected, catchingUp: locked), .offline)
        XCTAssertEqual(MVReachability(pathAvailable: true, stream: .reconnecting, catchingUp: locked), locked)
    }
}

/// The request bodies the vendored snapshot names: a key it does not know would be ignored by the
/// server without a word.
final class UnlockContractTests: XCTestCase {
    func testEveryBodySendsOnlyWhatTheServerReads() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("Fixtures/api-contract/openapi.json")
        let document = try XCTUnwrap(
            try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let schemas = try XCTUnwrap((document["components"] as? [String: Any])?["schemas"] as? [String: Any])
        let wayIn = SealedWayIn(openerId: UUID(), sealed: SealedSecret(copy: "c", secret: "s", classic: false))
        let bodies: [(String, any Encodable)] = [
            ("NewDeviceRequest", NewDeviceBody(wayIn: wayIn, label: "l", mailKey: "k")),
            ("ApproveRequest", ProvenBody(proof: wayIn, digits: "47")),
            ("ChangeLocksRequest", ProvenBody(proof: wayIn, remove: [UUID()])),
            ("ProofRequest", ProvenBody(proof: wayIn, purpose: "drill")),
            ("WithProof", ProvenBody(proof: wayIn)),
            ("OpenParkedRequest", wayIn), ("SealedFields", wayIn),
        ]
        for (name, body) in bodies {
            let schema = try XCTUnwrap(schemas[name] as? [String: Any], name)
            let known = Set(try XCTUnwrap(schema["properties"] as? [String: Any]).keys)
            let sent = try XCTUnwrap(
                try JSONSerialization.jsonObject(with: JSONEncoder.mvDefault.encode(body)) as? [String: Any])
            XCTAssertTrue(Set(sent.keys).isSubset(of: known), "\(name): \(sent.keys)")
            XCTAssertTrue(Set(schema["required"] as? [String] ?? []).isSubset(of: sent.keys), name)
        }
    }
}
