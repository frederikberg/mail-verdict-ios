import XCTest

@testable import PushEnvelope

#if canImport(CryptoKit)
    import CryptoKit
#else
    import Crypto
#endif

final class DeviceKeyRingTests: XCTestCase {
    private let mum = UUID()
    private let dad = UUID()

    private func key(_ userId: UUID, session: String? = nil) -> DeviceKey {
        DeviceKey(
            openerId: UUID(), secret: Data(repeating: 7, count: 32), userId: userId,
            serverURL: "https://mail.example.com", session: session, stage: .ready)
    }

    /// Signing out keeps the way in: the next sign-in of the same person unlocks with it instead of
    /// meeting the choice of a new phone.
    func testSigningOutKeepsTheWayInAndDropsItsSession() {
        let own = key(mum, session: "s")
        var ring = DeviceKeyRing(current: own)
        ring.putAway()
        XCTAssertNil(ring.current)
        XCTAssertEqual(ring.key(ofUser: mum)?.secret, own.secret)
        XCTAssertNil(ring.key(ofUser: mum)?.session)
        ring.use(ring.key(ofUser: mum)!)
        XCTAssertEqual(ring.current?.openerId, own.openerId)
        XCTAssertTrue(ring.earlier.isEmpty)
    }

    func testAnotherPersonOnTheSamePhoneLosesNobodysWayIn() {
        let first = key(mum)
        var ring = DeviceKeyRing(current: first)
        ring.use(key(dad))
        ring.use(key(dad))
        XCTAssertEqual(ring.earlier, [first])
        ring.forget(openerId: ring.current!.openerId)
        XCTAssertNil(ring.key(ofUser: dad))
        XCTAssertEqual(ring.key(ofUser: mum), first)
    }

    func testASecretIsNeverPrinted() {
        let own = DeviceKey.generate(userId: mum, serverURL: "https://mail.example.com", stage: .ready)
        let secret = own.secret.base64EncodedString()
        var dumped = ""
        dump(own, to: &dumped)
        for text in ["\(own)", String(reflecting: own), "\(DeviceKeyRing(current: own))", dumped] {
            XCTAssertFalse(text.contains(secret) || text.contains("32 bytes") || text.contains("serverURL"), text)
        }
        XCTAssertEqual(own.secret.count, 32)
    }
}

final class SecretSealingTests: XCTestCase {
    /// Opened the way the key service opens it. The info text and the layout (the KEM's output, then
    /// the sealed secret) are what the two sides have to agree on.
    func testTheKeyServiceOpensWhatThePhoneSeals() throws {
        let user = UUID(uuidString: "0A000000-0000-4000-8000-00000000000F")!
        let own = DeviceKey.generate(userId: user, serverURL: "https://mail.example.com", stage: .ready)
        let service = try XWingMLKEM768X25519.PrivateKey.generate()
        let sealed = try SecretSealing.seal(
            own,
            to: TransportKey(copy: "c", hybrid: service.publicKey.rawRepresentation.base64EncodedString(), x25519: ""))
        let raw = try XCTUnwrap(Data(base64Encoded: sealed.secret))
        XCTAssertEqual(raw.count, 1120 + 32 + 16)
        let info =
            "[\"mail-verdict\",\"device secret\",\"0a000000-0000-4000-8000-00000000000f\","
            + "\"\(own.openerId.uuidString.lowercased())\"]"
        var recipient = try HPKE.Recipient(
            privateKey: service,
            ciphersuite: .init(kem: .XWingMLKEM768X25519, kdf: .HKDF_SHA256, aead: .chaChaPoly),
            info: Data(info.utf8), encapsulatedKey: Data(raw.prefix(1120)))
        XCTAssertEqual(try recipient.open(Data(raw.dropFirst(1120))), own.secret)
        XCTAssertFalse(sealed.classic)
    }

    func testATransportKeyThatIsNoneIsRefusedRatherThanUsed() {
        let own = DeviceKey.generate(userId: UUID(), serverURL: "https://mail.example.com", stage: .ready)
        XCTAssertThrowsError(try SecretSealing.seal(own, to: TransportKey(copy: "c", hybrid: "bm8=", x25519: "")))
    }
}

final class UnlockWakeTests: XCTestCase {
    private func blob(_ json: String) -> String { Data(json.utf8).base64EncodedString() }

    func testAWakeIsToldApartFromASealedNotification() throws {
        XCTAssertEqual(UnlockWake(blob: blob(#"{"v":1,"wake":"keys","step":"quiet"}"#)), .quiet)
        XCTAssertEqual(UnlockWake(blob: blob(#"{"v":1,"wake":"keys","step":"plain"}"#)), .plain)
        XCTAssertEqual(UnlockWake(blob: blob(#"{"v":1,"wake":"keys","step":"later"}"#)), .plain)
        XCTAssertNil(UnlockWake(blob: blob(#"{"v":1,"wake":"else"}"#)))
        let installation = PushInstallation.generate()
        let sealed = try PushEnvelope.seal(
            Data(#"{"v":1,"wake":"keys"}"#.utf8), key: installation.contentKey,
            installationId: installation.installationId)
        XCTAssertNil(UnlockWake(blob: sealed))
    }

    /// Only a person who has to act is asked to, and only the last step makes a sound.
    func testTheNoticeAsksForThePersonOnlyWhereNothingElseHelps() {
        for step in [UnlockWake.quiet, .plain] {
            XCTAssertTrue(step.notice(after: .unlocked(session: nil)).isQuiet)
            XCTAssertFalse(step.notice(after: .unlocked(session: nil)).body.contains("Open"))
            XCTAssertTrue(step.notice(after: .refused).body.contains("Open MailVerdict"))
        }
        XCTAssertFalse(UnlockWake.quiet.notice(after: .unavailable).body.contains("Open"))
        XCTAssertFalse(UnlockWake.plain.notice(after: nil).isQuiet)
        XCTAssertTrue(UnlockWake.plain.notice(after: nil).body.contains("Open MailVerdict"))
    }

    func testAPhoneSetUpOnNoServerSaysSo() async {
        let outcome = await UnlockWake.unlockAll(
            MemoryDeviceKeyStore(), unlocker: KeyUnlocker(urlSession: .shared), timeout: 1)
        XCTAssertEqual(outcome, .refused)
    }
}
