import Foundation

#if canImport(CryptoKit)
    import CryptoKit
#else
    import Crypto
#endif

/// The public key of one running copy of the server's key service (`GET /api/unlock/transport`).
/// It changes when that copy restarts, so it is asked for before every sealing and never kept.
public struct TransportKey: Codable, Sendable, Equatable {
    public let copy: String
    public let hybrid: String
    public let x25519: String

    public init(copy: String, hybrid: String, x25519: String) {
        self.copy = copy
        self.hybrid = hybrid
        self.x25519 = x25519
    }
}

/// A device secret sealed for one copy of the key service: the three fields every request that
/// shows the secret carries.
public struct SealedSecret: Codable, Sendable, Equatable {
    public let copy: String
    public let secret: String
    public let classic: Bool

    public init(copy: String, secret: String, classic: Bool) {
        self.copy = copy
        self.secret = secret
        self.classic = classic
    }
}

public enum SecretSealing {
    public enum Failure: Error, Equatable, Sendable {
        case unusableTransportKey
    }

    static func randomSecret() -> Data { SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) } }

    /// HPKE base mode, single shot, X-Wing with HKDF-SHA256 and ChaCha20-Poly1305: the key
    /// service's hybrid form, which every system this app runs on has.
    ///
    /// The person and the way in are bound through `info`, so a sealed secret taken from one
    /// request opens nothing for anybody else.
    public static func seal(_ key: DeviceKey, to transport: TransportKey) throws -> SealedSecret {
        guard let raw = Data(base64Encoded: transport.hybrid),
            let recipient = try? XWingMLKEM768X25519.PublicKey(rawRepresentation: raw)
        else { throw Failure.unusableTransportKey }
        let suite = HPKE.Ciphersuite(kem: .XWingMLKEM768X25519, kdf: .HKDF_SHA256, aead: .chaChaPoly)
        var sender = try HPKE.Sender(
            recipientKey: recipient, ciphersuite: suite, info: info(userId: key.userId, openerId: key.openerId))
        let sealed = try sender.encapsulatedKey + sender.seal(key.secret)
        return SealedSecret(copy: transport.copy, secret: sealed.base64EncodedString(), classic: false)
    }

    static func info(userId: UUID, openerId: UUID) -> Data {
        let ids = [userId, openerId].map { $0.uuidString.lowercased() }
        return Data("[\"mail-verdict\",\"device secret\",\"\(ids[0])\",\"\(ids[1])\"]".utf8)
    }
}
