import Foundation

/// The notification a server sends when everything restarted at once and nobody's device has
/// unlocked it yet. Locked, the server cannot seal an envelope: the phone's content key is among
/// what it lost. So this one push carries no secret and says only what it is, as the blob
/// `base64({"v":1,"wake":"keys","step":"quiet"|"plain"})`. A sealed envelope starts with its
/// version byte, never with a brace, so the two cannot be mistaken for each other.
public enum UnlockWake: String, Sendable, Equatable {
    /// Shown without a sound: the phone most likely settles it by itself.
    case quiet
    /// The person is asked to open the app if this one does not settle it either.
    case plain

    /// The one collapse id of the whole ladder, so a later step replaces an earlier one. It is also
    /// the delivered notification's identifier, by which the app takes it back.
    public static let collapseId = "mv-unlock"

    public init?(blob: String) {
        guard let data = Data(base64Encoded: blob), let wire = try? JSONDecoder().decode(Wire.self, from: data),
            wire.v == 1, wire.wake == "keys"
        else { return nil }
        // An unknown step still is a wake; asking plainly is the safe reading.
        self = UnlockWake(rawValue: wire.step ?? "") ?? .plain
    }

    private struct Wire: Decodable {
        let v: Int
        let wake: String
        let step: String?
    }

    /// The notification once `outcome` is known, `nil` for a phone whose time ran out first.
    public func notice(after outcome: UnlockOutcome?) -> UnlockNotice {
        if case .unlocked = outcome {
            return UnlockNotice(body: "Mail is arriving again. There is nothing to do.", isQuiet: true)
        }
        if self == .quiet, outcome != .refused {
            return UnlockNotice(body: "Catching up after a restart. This continues by itself.", isQuiet: true)
        }
        return UnlockNotice(body: "Open MailVerdict to keep receiving mail.", isQuiet: self == .quiet)
    }

    /// Unlocks every server this phone is set up on, since the push does not say which one asks;
    /// normally there is one. Answers the worst outcome; a phone set up on none can do nothing.
    public static func unlockAll(
        _ store: some DeviceKeyStoring, unlocker: KeyUnlocker, timeout: TimeInterval
    ) async -> UnlockOutcome {
        guard let rings = try? store.allRings() else { return .unavailable }
        let keys = rings.compactMap(\.current).filter { $0.stage == .ready || $0.stage == .showingMailKey }
        guard !keys.isEmpty else { return .refused }
        return await withTaskGroup(of: UnlockOutcome.self) { group in
            for key in keys {
                group.addTask { await unlocker.unlock(key, wantsSession: false, timeout: timeout) }
            }
            var worst = UnlockOutcome.unlocked(session: nil)
            for await outcome in group {
                switch (worst, outcome) {
                case (_, .refused): worst = .refused
                case (.unlocked, .unavailable): worst = .unavailable
                default: break
                }
            }
            return worst
        }
    }
}

public struct UnlockNotice: Sendable, Equatable {
    public let title = "MailVerdict"
    public let body: String
    /// No sound, and no lighting up the screen.
    public let isQuiet: Bool
}
