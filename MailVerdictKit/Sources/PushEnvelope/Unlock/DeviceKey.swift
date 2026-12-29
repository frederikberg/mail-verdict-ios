import Foundation

/// What this phone holds to open one person's mailbox on one server: its way in.
///
/// The secret is made on the phone and leaves it only sealed to the server's key service
/// (`SecretSealing`). Whoever has it can unlock that person, so it is never printed.
public struct DeviceKey: Codable, Sendable, Equatable {
    /// How far the way in has come.
    public enum Stage: String, Codable, Sendable {
        /// Sent with the person's first set-up; the answer, and with it the Mail Key, was not seen.
        case settingUp
        /// Sent with a request to be let in, or with the Mail Key; not known to open yet.
        case asking
        /// Opens, but the person has not saved the Mail Key made with it.
        case showingMailKey
        case ready
    }

    public let openerId: UUID
    public let secret: Data
    public let userId: UUID
    /// The server's whole address: the notification extension knows it from nowhere else.
    public let serverURL: String
    public var session: String?
    public var stage: Stage

    public init(
        openerId: UUID, secret: Data, userId: UUID, serverURL: String, session: String? = nil, stage: Stage
    ) {
        self.openerId = openerId
        self.secret = secret
        self.userId = userId
        self.serverURL = serverURL
        self.session = session
        self.stage = stage
    }

    /// A new way in with 32 bytes from the platform's secure random source.
    public static func generate(userId: UUID, serverURL: String, stage: Stage) -> DeviceKey {
        DeviceKey(
            openerId: UUID(), secret: SecretSealing.randomSecret(), userId: userId, serverURL: serverURL,
            stage: stage)
    }

    enum CodingKeys: String, CodingKey {
        case openerId = "opener_id", secret, userId = "user_id", serverURL = "server_url", session, stage
    }
}

extension DeviceKey: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    public var description: String { "DeviceKey(\(openerId.uuidString.lowercased()), \(stage.rawValue))" }
    public var debugDescription: String { description }
    public var customMirror: Mirror { Mirror(self, children: ["openerId": openerId, "stage": stage]) }
}

/// Every way in this phone holds for one server: the one in use, and those of people or mailboxes
/// it was set up for earlier. An earlier one is kept because it still opens what it was made for: a
/// person signing in again, or a mailbox that was set aside and comes back.
public struct DeviceKeyRing: Codable, Sendable, Equatable {
    public private(set) var current: DeviceKey?
    public private(set) var earlier: [DeviceKey]

    public init(current: DeviceKey? = nil, earlier: [DeviceKey] = []) {
        self.current = current
        self.earlier = earlier
    }

    public func key(ofUser userId: UUID) -> DeviceKey? {
        if let current, current.userId == userId { return current }
        return earlier.first { $0.userId == userId }
    }

    /// Makes `key` the one in use, in place of any other for the same person.
    public mutating func use(_ key: DeviceKey) {
        if let current, current.userId != key.userId { earlier.insert(current, at: 0) }
        earlier.removeAll { $0.userId == key.userId }
        current = key
    }

    /// Drops a way in the server refused.
    public mutating func forget(openerId: UUID) {
        if current?.openerId == openerId { current = nil }
        earlier.removeAll { $0.openerId == openerId }
    }

    /// Signed out: nothing is in use, and what was stays for the next sign-in, without its session.
    public mutating func putAway() {
        guard var key = current else { return }
        key.session = nil
        current = nil
        earlier.removeAll { $0.userId == key.userId }
        earlier.insert(key, at: 0)
    }
}

/// Where the rings live: the Keychain on a phone, memory in tests and fixture runs.
///
/// Reading throws when the store cannot answer (a phone not unlocked since it started), which is
/// not the same as holding nothing: a caller that mixed the two up would set the person up again.
public protocol DeviceKeyStoring: Sendable {
    func ring(serverOrigin: String) throws -> DeviceKeyRing
    func save(_ ring: DeviceKeyRing, serverOrigin: String) throws
    /// Every server's ring, for the notification extension, which is not told which server asks.
    func allRings() throws -> [DeviceKeyRing]
}

extension DeviceKeyStoring {
    public func update(serverOrigin: String, _ change: (inout DeviceKeyRing) -> Void) throws {
        var ring = try ring(serverOrigin: serverOrigin)
        change(&ring)
        try save(ring, serverOrigin: serverOrigin)
    }
}

public final class MemoryDeviceKeyStore: DeviceKeyStoring, @unchecked Sendable {
    private let lock = NSLock()
    private var rings: [String: DeviceKeyRing]

    public init(_ rings: [String: DeviceKeyRing] = [:]) { self.rings = rings }

    public func ring(serverOrigin: String) throws -> DeviceKeyRing {
        lock.lock()
        defer { lock.unlock() }
        return rings[serverOrigin] ?? DeviceKeyRing()
    }

    public func save(_ ring: DeviceKeyRing, serverOrigin: String) throws {
        lock.lock()
        defer { lock.unlock() }
        rings[serverOrigin] = ring
    }

    public func allRings() throws -> [DeviceKeyRing] {
        lock.lock()
        defer { lock.unlock() }
        return Array(rings.values)
    }
}

public enum ServerOrigin {
    /// `scheme://host[:port]`, lowercased: the one key everything kept for a server is filed under,
    /// so a trailing slash or a path on the configured address never makes the same server look new.
    public static func of(_ serverURL: String) -> String? {
        guard let components = URLComponents(string: serverURL.trimmingCharacters(in: .whitespaces)),
            let scheme = components.scheme?.lowercased(), let host = components.host?.lowercased(), !host.isEmpty
        else { return nil }
        return components.port.map { "\(scheme)://\(host):\($0)" } ?? "\(scheme)://\(host)"
    }
}
