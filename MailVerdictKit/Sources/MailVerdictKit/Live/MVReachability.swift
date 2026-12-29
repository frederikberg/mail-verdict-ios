import Foundation
import Observation

/// Whether the server can be reached right now, as every screen shows it — the one answer the
/// list and the reader both read, so they never disagree about being offline.
public enum MVReachability: Sendable, Equatable {
    case online
    /// The device has no network path at all.
    case offline
    /// The device has a network path, but the server's live stream has not come back within its
    /// grace period — the server, a VPN or the proxy in front of it is down.
    case serverUnreachable
    /// The server restarted and is, or was until a moment ago, without this person's keys. `since` is
    /// when it noticed. While `locked` nothing can be written; afterwards everything works again and
    /// the mail that waited is still arriving.
    case catchingUp(since: Date?, locked: Bool)

    /// `stream` is `LiveEventHub.visibleConnectionState`, already past its grace period.
    /// `.disconnected` is a connection that was never started or was closed on sign-out. A locked
    /// server refuses the stream too, so catching up is asked about first.
    public init(pathAvailable: Bool, stream: MVConnectionState, catchingUp: MVReachability? = nil) {
        guard pathAvailable else {
            self = .offline
            return
        }
        if let catchingUp {
            self = catchingUp
            return
        }
        switch stream {
        case .connected: self = .online
        case .reconnecting: self = .serverUnreachable
        case .disconnected: self = .offline
        }
    }

    /// Whether a change can go to the server now.
    public var acceptsChanges: Bool {
        switch self {
        case .online, .catchingUp(_, locked: false): return true
        case .offline, .serverUnreachable, .catchingUp(_, locked: true): return false
        }
    }

    /// What is wrong, in the few words a capsule has; `nil` while nothing is.
    public func stateText(now: Date = Date(), calendar: Calendar = .current) -> String? {
        switch self {
        case .online: return nil
        case .offline: return "Offline"
        case .serverUnreachable: return "Server unreachable"
        case .catchingUp(let since?, _):
            return "Mail since \(MVDateFormat.since(since, now: now, calendar: calendar)) is still arriving"
        case .catchingUp(nil, _): return "Mail is still arriving"
        }
    }
}

/// The device's network path as something a view can observe: `MVConnectivity` reports changes
/// through a callback, which SwiftUI cannot see.
///
/// A path lost for less than `offlineGrace` does not count — a handover between Wi-Fi and cellular
/// reports a brief loss, and showing "Offline" for it would flash the capsule for nothing. A path
/// coming back counts at once. The intent ledger reads the raw connectivity instead: pausing
/// delivery for the blip is right there.
@Observable
@MainActor
public final class MVNetworkStatus {
    public static let defaultOfflineGrace: TimeInterval = 2

    public private(set) var pathAvailable: Bool
    @ObservationIgnored private var pendingLoss: Task<Void, Never>?

    public init(connectivity: any MVConnectivity, offlineGrace: TimeInterval = defaultOfflineGrace) {
        pathAvailable = connectivity.isOnline
        connectivity.observe { [weak self] online in
            self?.pathChanged(online: online, grace: offlineGrace)
        }
    }

    private func pathChanged(online: Bool, grace: TimeInterval) {
        pendingLoss?.cancel()
        pendingLoss = nil
        if online {
            if !pathAvailable { pathAvailable = true }
            return
        }
        pendingLoss = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(grace * 1_000_000_000))
            guard !Task.isCancelled, let self else { return }
            self.pathAvailable = false
        }
    }
}

/// A short line saying the screen is not live, for the capsule a screen shows while offline.
public struct MVOfflineNotice: Sendable, Equatable {
    public let text: String
    public var symbol = MVSymbols.offline

    /// `savedAt` is when the content on screen was saved, when it came from the offline cache
    /// rather than the server. `nil` when there is nothing worth saying: online and live.
    public static func make(reachability: MVReachability, savedAt: Date?, now: Date = Date()) -> MVOfflineNotice? {
        let saved = savedAt.map { "Saved \(MVDateFormat.relativeAgo($0, now: now))" }
        switch reachability {
        case .offline, .serverUnreachable:
            return MVOfflineNotice(
                text: [reachability.stateText(now: now), saved].compactMap { $0 }.joined(separator: " · "))
        case .catchingUp:
            // Since when says how old the content is, and says it better than when it was saved.
            var parts = [reachability.stateText(now: now)]
            if case .catchingUp(since: nil, _) = reachability { parts.append(saved) }
            return MVOfflineNotice(
                text: parts.compactMap { $0 }.joined(separator: " · "), symbol: MVSymbols.catchingUp)
        case .online:
            return saved.map { MVOfflineNotice(text: "Showing a saved copy · \($0)") }
        }
    }
}
