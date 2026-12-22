import Foundation

/// Light or dark: the app theme, and the scheme a message body is drawn in.
public enum MVCanvas: String, Sendable, Equatable, Codable, CaseIterable {
    case light
    case dark

    public var toggled: MVCanvas { self == .dark ? .light : .dark }
}

/// Per-message scheme choices, most recently set last — port of the web's `message-scheme` store in
/// `email-renderer.tsx`. Keyed by message rather than sender or globally: how a message reads is a
/// property of its own markup. Only a choice that differs from what the theme would show is kept,
/// so a message switched back follows the theme again. Capped so the record cannot grow with the
/// mailbox.
public struct MVMessageSchemeChoices: Sendable, Equatable, Codable {
    public struct Entry: Sendable, Equatable, Codable {
        public let messageId: UUID
        public let scheme: MVCanvas
    }

    public static let capacity = 2000

    public private(set) var entries: [Entry] = []

    public init(entries: [Entry] = []) {
        self.entries = entries
    }

    public func choice(for messageId: UUID) -> MVCanvas? {
        entries.last { $0.messageId == messageId }?.scheme
    }

    /// `nil` forgets the message's choice.
    public mutating func set(_ scheme: MVCanvas?, for messageId: UUID) {
        entries.removeAll { $0.messageId == messageId }
        guard let scheme else { return }
        entries.append(Entry(messageId: messageId, scheme: scheme))
        if entries.count > Self.capacity {
            entries.removeFirst(entries.count - Self.capacity)
        }
    }
}

/// `MVMessageSchemeChoices`, persisted in `UserDefaults`. The key the reader used when it picked a
/// canvas per message is removed rather than read: those choices were made against other output.
// `@unchecked Sendable`: `UserDefaults` is thread-safe, but swift-corelibs-foundation does not
// mark it `Sendable` — the same reasoning as `MVRecentViewRecord`.
public struct MVMessageSchemeStore: @unchecked Sendable {
    static let key = "mv.reader.messageSchemes"
    static let retiredKey = "mv.reader.canvasChoices"
    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public func load() -> MVMessageSchemeChoices {
        defaults.removeObject(forKey: Self.retiredKey)
        guard let data = defaults.data(forKey: Self.key),
            let choices = try? JSONDecoder().decode(MVMessageSchemeChoices.self, from: data)
        else { return MVMessageSchemeChoices() }
        return choices
    }

    public func save(_ choices: MVMessageSchemeChoices) {
        if let data = try? JSONEncoder().encode(choices) {
            defaults.set(data, forKey: Self.key)
        }
    }
}
