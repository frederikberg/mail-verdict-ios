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
    /// Set up, and no device ever came back after it: somebody stopped half-way, so there may be no
    /// other device to ask, and the person may be set up anew from here.
    public let unfinished: Bool
    public let locked: Bool
    /// The server would like the keys from a device now, locked or not.
    public let wanted: Bool
    public let lockedSince: Date?
    public let device: Device?
    public let waysIn: WaysIn?
    public let parked: [Parked]
    /// The AI providers in use, for somebody who is about to be set up; `nil` for everybody else.
    public let aiProviders: [AiProvider]?

    enum CodingKeys: String, CodingKey {
        case userId = "user_id", person, unfinished, locked, wanted, lockedSince = "locked_since", device, waysIn =
            "ways_in",
            parked, aiProviders = "ai_providers"
    }

    public init(
        userId: UUID, person: Person, unfinished: Bool = false, locked: Bool = false, wanted: Bool = false,
        lockedSince: Date? = nil, device: Device? = nil, waysIn: WaysIn? = nil, parked: [Parked] = [],
        aiProviders: [AiProvider]? = nil
    ) {
        self.userId = userId
        self.person = person
        self.unfinished = unfinished
        self.locked = locked
        self.wanted = wanted
        self.lockedSince = lockedSince
        self.device = device
        self.waysIn = waysIn
        self.parked = parked
        self.aiProviders = aiProviders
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

/// One of the person's phones and browsers: the one list of everything that is signed in or set up.
public struct SetUpDevice: Decodable, Sendable, Equatable, Identifiable {
    public let id: UUID
    public let kind: String
    public let label: String?
    /// Whether it was let in. One that is only signed in reads nothing.
    public let setUp: Bool
    /// Whether the person is signed in there; one that is not unlocks again at its next sign-in.
    public let signedIn: Bool
    public let visit: Bool
    public let current: Bool
    public let createdAt: Date
    public let lastUsedAt: Date?
    public let expiresAt: Date?

    enum CodingKeys: String, CodingKey {
        case id, kind, label, setUp = "set_up", signedIn = "signed_in", visit, current, createdAt = "created_at",
            lastUsedAt = "last_used_at",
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

/// `GET /api/unlock/operator-view`: what whoever runs the server can see, in the server's own words.
/// They follow from what each column of its database holds, so the app shows them as they come.
public struct OperatorView: Decodable, Sendable, Equatable {
    public struct Part: Decodable, Sendable, Equatable, Identifiable {
        public struct Detail: Decodable, Sendable, Equatable {
            public let about: String
            public let visible: [String]
        }

        public let id: String
        public let title: String
        public let locked: String?
        public let seen: String
        public let details: [Detail]
        public let compares: Bool
        public let canOpen: [String]

        enum CodingKeys: String, CodingKey { case id, title, locked, seen, details, compares, canOpen = "can_open" }

        /// A part this app does not know is shown like any other.
        public var symbol: String {
            switch id {
            case "mail": return "envelope"
            case "sending": return "paperplane"
            case "calendar": return "calendar"
            case "orders": return "shippingbox"
            case "sorting": return "line.3.horizontal.decrease.circle"
            case "assistant": return "sparkles"
            case "alerts": return "bell"
            case "devices": return "laptopcomputer.and.iphone"
            case "service": return "gearshape"
            default: return "square.on.circle"
            }
        }
    }

    public let summary: String
    /// Set while the server itself holds a key to this person's mail.
    public let now: String?
    public let parts: [Part]
    public let comparesMeans: String
    public let canOpenMeans: String
    public let beyond: [String]

    enum CodingKeys: String, CodingKey {
        case summary, now, parts, comparesMeans = "compares_means", canOpenMeans = "can_open_means", beyond
    }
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
