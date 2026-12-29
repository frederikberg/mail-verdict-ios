import Foundation

// The shapes of `/api/unlock`, from the server's docs/unlock.md. Its answers have no named schema in
// the vendored snapshot, so these types are not `ContractModel`s; the request bodies the snapshot does
// name are checked against it by `UnlockContractTests`.

/// `GET /api/unlock/state`: where the signed-in person and this device stand.
public struct UnlockState: Decodable, Sendable, Equatable {
    public enum Person: String, Decodable, Sendable {
        /// No keys yet.
        case new
        /// The operator set this person up; the server itself holds a way in until they have two.
        case custody
        case setUp = "set_up"
    }

    /// The way in this request's device session belongs to.
    public struct Device: Decodable, Sendable, Equatable {
        public let openerId: UUID
        public let label: String?
        /// Whether this device should show again that its secret still opens.
        public let proofDue: Bool

        enum CodingKeys: String, CodingKey { case openerId = "opener_id", label, proofDue = "proof_due" }

        public init(openerId: UUID, label: String?, proofDue: Bool) {
            self.openerId = openerId
            self.label = label
            self.proofDue = proofDue
        }
    }

    public struct WaysIn: Decodable, Sendable, Equatable {
        public enum MailKey: String, Decodable, Sendable { case none, unproven, proven }

        public let devices: Int
        public let mailKey: MailKey
        /// How many of the person's own ways in have shown that they open.
        public let proven: Int
        public let custody: Bool

        enum CodingKeys: String, CodingKey { case devices, mailKey = "mail_key", proven, custody }

        public init(devices: Int, mailKey: MailKey, proven: Int, custody: Bool = false) {
            self.devices = devices
            self.mailKey = mailKey
            self.proven = proven
            self.custody = custody
        }
    }

    /// An earlier mailbox of this person that was set aside. Its id is the user id it had.
    public struct Parked: Decodable, Sendable, Equatable {
        public let id: UUID
        public let parkedAt: Date

        enum CodingKeys: String, CodingKey { case id, parkedAt = "parked_at" }

        public init(id: UUID, parkedAt: Date) {
            self.id = id
            self.parkedAt = parkedAt
        }
    }

    public let userId: UUID
    public let person: Person
    public let locked: Bool
    /// The server would like the keys from a device now, locked or not.
    public let wanted: Bool
    public let lockedSince: Date?
    public let device: Device?
    public let waysIn: WaysIn?
    public let parked: [Parked]

    enum CodingKeys: String, CodingKey {
        case userId = "user_id", person, locked, wanted, lockedSince = "locked_since", device, waysIn = "ways_in",
            parked
    }

    public init(
        userId: UUID, person: Person, locked: Bool = false, wanted: Bool = false, lockedSince: Date? = nil,
        device: Device? = nil, waysIn: WaysIn? = nil, parked: [Parked] = []
    ) {
        self.userId = userId
        self.person = person
        self.locked = locked
        self.wanted = wanted
        self.lockedSince = lockedSince
        self.device = device
        self.waysIn = waysIn
        self.parked = parked
    }
}

/// What a device is told when it was set up. `mailKey` is there once, after a first set-up.
struct DeviceIssued: Decodable, Sendable {
    let openerId: UUID
    let session: String?
    let mailKey: String?

    enum CodingKeys: String, CodingKey { case openerId = "opener_id", session, mailKey = "mail_key" }
}

/// This phone's request to be let in by another device.
public struct DeviceApprovalRequest: Decodable, Sendable, Equatable {
    public let id: UUID
    public let digits: String
    public let expiresAt: Date

    enum CodingKeys: String, CodingKey { case id, digits, expiresAt = "expires_at" }
}

struct DeviceApprovalState: Decodable, Sendable {
    enum Outcome: String, Decodable, Sendable { case waiting, approved, refused, expired }
    let state: Outcome
}

/// Another device that asks to be let in. `copy` names the copy of the key service both secrets
/// have to reach.
public struct WaitingDevice: Decodable, Sendable, Equatable, Identifiable {
    public let id: UUID
    public let kind: String
    public let label: String?
    public let visit: Bool
    public let copy: String
    public let createdAt: Date

    enum CodingKeys: String, CodingKey { case id, kind, label, visit, copy, createdAt = "created_at" }
}

/// One of the person's set-up phones and browsers.
public struct SetUpDevice: Decodable, Sendable, Equatable, Identifiable {
    public let id: UUID
    public let kind: String
    public let label: String?
    public let visit: Bool
    public let current: Bool
    public let createdAt: Date
    public let lastUsedAt: Date?
    public let expiresAt: Date?

    enum CodingKeys: String, CodingKey {
        case id, kind, label, visit, current, createdAt = "created_at", lastUsedAt = "last_used_at",
            expiresAt = "expires_at"
    }
}

public struct AgentKey: Decodable, Sendable, Equatable, Identifiable {
    public let id: UUID
    public let label: String?
    public let canUnlock: Bool
    public let lastUsedAt: Date?

    enum CodingKeys: String, CodingKey { case id, label, canUnlock = "can_unlock", lastUsedAt = "last_used_at" }
}

/// One time the server got the person's keys back.
public struct UnlockHistoryEntry: Decodable, Sendable, Equatable {
    public let at: Date
    /// `cold_start`, `enrolment` or `drill`.
    public let cause: String
    /// `phone`, `browser`, `agent` or `mail_key`.
    public let kind: String?
    public let openerId: UUID?
    public let lockedSince: Date?

    enum CodingKeys: String, CodingKey { case at, cause, kind, openerId = "opener_id", lockedSince = "locked_since" }
}

/// What starting over means, in numbers.
public struct StartOverSummary: Decodable, Sendable, Equatable {
    public struct AtProvider: Decodable, Sendable, Equatable { public let messages: Int }
    public struct OnlyHere: Decodable, Sendable, Equatable {
        public let archivedMessages: Int
        public let orders: Int
        public let rules: Int
        public let chats: Int

        enum CodingKeys: String, CodingKey { case archivedMessages = "archived_messages", orders, rules, chats }
    }

    public let accounts: Int
    public let atProvider: AtProvider
    public let onlyHere: OnlyHere

    enum CodingKeys: String, CodingKey { case accounts, atProvider = "at_provider", onlyHere = "only_here" }

    /// "18,234 mails in 2 accounts", still at the mail provider.
    public var staysLine: String {
        "\(Self.counted(atProvider.messages, "mail")) in \(Self.counted(accounts, "account"))"
    }

    /// What exists only on this server, leaving out what there is none of.
    public var setAsideLines: [String] {
        [
            (onlyHere.archivedMessages, "archived mail"), (onlyHere.orders, "order"), (onlyHere.rules, "rule"),
            (onlyHere.chats, "chat"),
        ].filter { $0.0 > 0 }.map { Self.counted($0.0, $0.1) }
    }

    private static func counted(_ count: Int, _ noun: String) -> String {
        let digits = count.formatted(.number.locale(Locale(identifier: "en_US")))
        return "\(digits) \(noun)\(count == 1 ? "" : "s")"
    }
}
