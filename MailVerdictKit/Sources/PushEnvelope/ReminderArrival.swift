import Foundation

/// The names a reminder's notification goes by. The server names a firing
/// `mvr-<32 hex>@YYYYMMDDTHHMMSSZ` (its reminder id, read off the events API and the push, never
/// worked out here); an event made on this phone and not saved yet gets the phone's own
/// `mvl-<uid>|<trigger>@<time>`. Neither ever parses as a UUID, so the clearing passes that look
/// for an alert's id leave both alone.
public enum ReminderName {
    public static let serverPrefix = "mvr-"
    public static let localPrefix = "mvl-"

    /// The phone's own copy fires this long after the reminder's time: the server's push, which
    /// leaves within seconds of it, normally comes first, and without reception the copy is late
    /// by no more than this.
    public static let ownCopyDelay: TimeInterval = 45

    /// A pending or delivered notification this phone's reminder code owns.
    public static func isOwn(_ identifier: String) -> Bool {
        identifier.hasPrefix(serverPrefix) || identifier.hasPrefix(localPrefix)
    }

    /// The part before `@`: the same reminder at any time, which stays when the event moves.
    public static func key(of name: String) -> String? {
        guard let at = name.lastIndex(of: "@") else { return nil }
        return String(name[..<at])
    }

    /// The firing the name carries after `@`.
    public static func firesAt(of name: String) -> Date? {
        guard let at = name.lastIndex(of: "@") else { return nil }
        return stampFormatter.date(from: String(name[name.index(after: at)...]))
    }

    /// `mvl-<uid>|o-15@20261222T111500Z`: a trigger written as the server writes it.
    public static func local(uid: String, offsetMinutes: Int, firesAt: Date) -> String {
        "\(localPrefix)\(uid)|o\(offsetMinutes)@\(stamp(firesAt))"
    }

    /// The uid in a phone-made name.
    public static func localUid(of name: String) -> String? {
        guard name.hasPrefix(localPrefix), let bar = name.firstIndex(of: "|") else { return nil }
        return String(name[name.index(name.startIndex, offsetBy: localPrefix.count)..<bar])
    }

    public static func stamp(_ date: Date) -> String {
        stampFormatter.string(from: date)
    }

    private static var stampFormatter: DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
        return formatter
    }
}

/// One reminder the phone's own copy was scheduled for, kept until a day after its time.
public struct ReminderShownEntry: Codable, Equatable, Sendable {
    public let name: String
    public let firesAt: Date
    public let uid: String?

    public init(name: String, firesAt: Date, uid: String?) {
        self.name = name
        self.firesAt = firesAt
        self.uid = uid
    }

    enum CodingKeys: String, CodingKey {
        case name, firesAt = "fires_at", uid
    }
}

/// What the notification extension does with a reminder's push, so one reminder is one
/// notification whether the phone's own copy or the push got there first.
public enum ReminderArrival {
    public struct Decision: Equatable, Sendable {
        /// The phone's own copy has already shown this reminder: the push is handed over without
        /// sound and without a banner (an iPhone cannot withhold a push).
        public let quiet: Bool
        /// Own copies not to fire: this reminder at another time (the event moved), and every
        /// phone-made copy of the event now that the server has named its reminders.
        public let removePending: [String]
        /// The own copy already on screen, which the push replaces.
        public let removeDelivered: [String]
    }

    /// - Parameters:
    ///   - pending: The identifiers of pending notifications, `nil` when they could not be read in
    ///     time; the own copy's time then decides whether it fired.
    public static func decide(
        reminderId: String, uid: String?, firesAt: Date, shown: [ReminderShownEntry], pending: Set<String>?,
        now: Date
    ) -> Decision {
        let key = ReminderName.key(of: reminderId) ?? reminderId
        let localPrefix = uid.map { "\(ReminderName.localPrefix)\($0)|" }
        var removePending = (pending ?? []).filter { name in
            (name.hasPrefix(key + "@") && name != reminderId)
                || (localPrefix.map { name.hasPrefix($0) } ?? false)
        }

        let own = shown.filter { entry in
            entry.name == reminderId || (uid != nil && entry.uid == uid && entry.firesAt == firesAt)
        }
        let fired = own.filter { entry in
            if let pending { return !pending.contains(entry.name) && now >= entry.firesAt }
            return now >= entry.firesAt.addingTimeInterval(ReminderName.ownCopyDelay)
        }
        if !fired.isEmpty {
            return Decision(
                quiet: true, removePending: removePending.sorted(), removeDelivered: fired.map(\.name).sorted())
        }
        // The push shows the reminder: the own copy for the same firing must not follow it.
        removePending.insert(reminderId)
        for entry in own { removePending.insert(entry.name) }
        return Decision(quiet: false, removePending: removePending.sorted(), removeDelivered: [])
    }
}

#if canImport(Security)
    import Security

    /// The list of reminders the phone's own copy was scheduled for, where the notification
    /// extension can read it: one item in the Keychain group app and extension already share for
    /// the push keys (`PushKeychain`), readable while the phone is locked, never synchronised.
    public enum ReminderShownKeychain {
        static let service = "mailverdict.reminders"
        static let account = "shown"

        public static func load() -> [ReminderShownEntry] {
            var query = baseQuery()
            query[kSecReturnData as String] = true
            query[kSecMatchLimit as String] = kSecMatchLimitOne
            var result: AnyObject?
            guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data
            else { return [] }
            return (try? JSONDecoder().decode([ReminderShownEntry].self, from: data)) ?? []
        }

        public static func save(_ entries: [ReminderShownEntry]) {
            let query = baseQuery()
            SecItemDelete(query as CFDictionary)
            guard !entries.isEmpty, let data = try? JSONEncoder().encode(entries) else { return }
            var add = query
            add[kSecValueData as String] = data
            add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            SecItemAdd(add as CFDictionary, nil)
        }

        private static func baseQuery() -> [String: Any] {
            [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: service,
                kSecAttrAccount as String: account,
                kSecAttrAccessGroup as String: PushKeychain.accessGroup,
                kSecAttrSynchronizable as String: false,
            ]
        }
    }
#endif
