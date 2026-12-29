import Foundation
import Observation

/// Whether the server is catching up after it lost this person's keys, for the one line that says so.
///
/// It begins when the server says it is locked, and shows only once that has lasted `showsAfter`: this
/// phone unlocks it within a moment, and a line that came and went in that moment would only
/// unsettle. After the unlocking it stays while the mail that waited arrives, because until then the
/// newest mail in a list is as old as the restart: it ends when nothing has arrived for `quietFor`.
@Observable
@MainActor
public final class MVCatchingUp {
    public struct Timing: Sendable {
        public var showsAfter: TimeInterval
        public var quietFor: TimeInterval
        public var firstMailWithin: TimeInterval

        public init(showsAfter: TimeInterval = 1.5, quietFor: TimeInterval = 8, firstMailWithin: TimeInterval = 40) {
            self.showsAfter = showsAfter
            self.quietFor = quietFor
            self.firstMailWithin = firstMailWithin
        }
    }

    private enum Phase { case idle, locked, arriving }

    /// What a screen shows, `nil` for nothing.
    public private(set) var shown: MVReachability?

    @ObservationIgnored private var phase = Phase.idle
    @ObservationIgnored private var since: Date?
    @ObservationIgnored private var timer: Task<Void, Never>?
    @ObservationIgnored private let timing: Timing

    public init(timing: Timing = Timing()) { self.timing = timing }

    public func serverIsLocked() {
        guard phase != .locked else { return }
        phase = .locked
        // Still on screen from a moment ago: nothing to wait for.
        if shown != nil {
            publish()
            return
        }
        after(timing.showsAfter) { $0.publish() }
    }

    /// Follows what the connection learns. Since when is asked for at once, because the server
    /// answers it only while it is locked, and this phone is unlocking it.
    public func follow(_ event: MVDeviceAccessEvent, api: MVApiClient) async {
        switch event {
        case .locked:
            serverIsLocked()
            noticed(since: try? await api.getUnlockState().lockedSince)
        case .unlocked:
            serverIsUnlocked()
            guard since == nil else { return }
            noticed(since: try? await api.unlockHistory().first { $0.cause == "cold_start" }?.lockedSince)
        case .refused: break
        }
    }

    /// When the server noticed, once it said so.
    public func noticed(since date: Date?) {
        guard let date, phase != .idle else { return }
        since = date
        if shown != nil { publish() }
    }

    public func serverIsUnlocked() {
        guard phase == .locked else { return }
        phase = .arriving
        publish()
        after(timing.firstMailWithin) { $0.end() }
    }

    private func publish() { shown = .catchingUp(since: since, locked: phase == .locked) }

    private func end() {
        phase = .idle
        since = nil
        shown = nil
        timer?.cancel()
    }

    private func after(_ seconds: TimeInterval, _ then: @escaping @MainActor (MVCatchingUp) -> Void) {
        timer?.cancel()
        timer = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            guard let self, !Task.isCancelled else { return }
            then(self)
        }
    }
}

extension MVCatchingUp: LiveEventSubscriber {
    public func apply(_ invalidations: [MVLiveInvalidation]) {
        for case .keysChanged(let locked) in invalidations { locked ? serverIsLocked() : serverIsUnlocked() }
        guard phase == .arriving else { return }
        let arrived = invalidations.contains {
            switch $0 {
            case .mailNew, .folderSynced: return true
            default: return false
            }
        }
        if arrived { after(timing.quietFor) { $0.end() } }
    }
}
