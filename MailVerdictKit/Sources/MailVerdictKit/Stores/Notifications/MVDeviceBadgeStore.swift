import Foundation
import Observation

/// The number behind Mailboxes' bell, as `MVDeviceBadge` reads it, held once for the app: the
/// bell and the Mail tab's dot read this instance, so the two never disagree, and the dot is
/// right whichever area is in front. `nil` until the first answer, or the copy saved from the
/// last one, so an unknown count shows nothing rather than a zero.
@Observable
@MainActor
public final class MVDeviceBadgeStore {
    public private(set) var count: Int?

    private let apiClient: MVApiClient
    /// This device's push subscription while it has one, which scopes the count to the number the
    /// app icon shows.
    private let deviceSubscription: @MainActor () -> UUID?
    private let copy: MVDeviceBadgeCopy?
    private var liveSubscriptionToken: MVSubscriptionToken?

    public init(
        apiClient: MVApiClient, copy: MVDeviceBadgeCopy? = nil,
        deviceSubscription: @escaping @MainActor () -> UUID? = { nil }
    ) {
        self.apiClient = apiClient
        self.copy = copy
        self.deviceSubscription = deviceSubscription
        count = copy?.load()
    }

    /// The Mail tab's dot: something waits behind the bell. No number; nothing while unknown.
    public var showsMailDot: Bool { MVShellBadge.mailDot(count) }

    /// A failed read keeps what is shown: a dropped request must not light or clear the dot.
    public func load() async {
        guard let badge = try? await apiClient.getDeviceBadge(subscriptionId: deviceSubscription()) else { return }
        if badge.count != count { count = badge.count }
        copy?.save(badge.count)
    }

    public func subscribeToLive(_ hub: LiveEventHub) {
        guard liveSubscriptionToken == nil else { return }
        liveSubscriptionToken = hub.subscribe(self)
    }
}

extension MVDeviceBadgeStore: LiveEventSubscriber {
    public func apply(_ invalidations: [MVLiveInvalidation]) {
        guard MVLiveInvalidation.changesDeviceBadge(invalidations) else { return }
        Task { await self.load() }
    }
}

/// The last count read, kept in one server's offline cache directory, so the dot is there again
/// after a restart before the server answers, and leaves with the server on sign-out.
public struct MVDeviceBadgeCopy: Sendable {
    private let fileURL: URL

    public init(directory: URL) {
        fileURL = directory.appendingPathComponent("device-badge.json")
    }

    private struct Stored: Codable {
        let count: Int
    }

    /// Never creates the directory: a save landing after sign-out removed it must not bring it back.
    public func save(_ count: Int) {
        guard let data = try? JSONEncoder().encode(Stored(count: count)) else { return }
        try? data.write(to: fileURL, options: MVOfflineCache.writingOptions)
    }

    public func load() -> Int? {
        guard let data = try? Data(contentsOf: fileURL) else { return nil }
        return (try? JSONDecoder().decode(Stored.self, from: data))?.count
    }
}
