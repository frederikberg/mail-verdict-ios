import Foundation
import MailVerdictKit
import PushEnvelope

/// The app's own clearing pass: which delivered notifications to withdraw because their alert was
/// read or dismissed elsewhere, and the badge to show. Runs on activation, on a background
/// read-sync wake, on every live event that can change the badge and on a push arriving in front;
/// the extension's piggybacked `resolved` ids are the other layer.
///
/// The badge is always the server's current number for this device (`MVDeviceBadge`), never one
/// kept from an earlier push: a push carries the number at the moment it was sent.
public struct PushReconciler: Sendable {
    /// The server's cap on one `POST /api/alerts/lookup`.
    static let lookupLimit = 200

    public struct Outcome: Sendable, Equatable {
        public let identifiersToRemove: [String]
        /// `nil` when the server could not be asked — leave the badge as it is rather than guess.
        public let badge: Int?
        /// The server no longer has the subscription this device holds: register again.
        public let subscriptionLost: Bool
    }

    /// Whether one of these live events can change the number the server counts: an alert raised
    /// or dismissed, a sync notification raised or acknowledged, or a resync after a gap.
    public static func changesBadge(_ invalidations: [MVLiveInvalidation]) -> Bool {
        invalidations.contains { $0 == .alertsChanged || $0 == .notificationsChanged || $0 == .resync }
    }

    private let backend: any PushBackend

    public init(backend: any PushBackend) {
        self.backend = backend
    }

    /// - Parameters:
    ///   - notificationsEnabled: The person's own switch; with it off the icon shows nothing.
    ///   - subscriptionId: This device's row on the server, once registered.
    public func reconcile(
        delivered: [DeliveredNotification], notificationsEnabled: Bool, subscriptionId: UUID?
    ) async -> Outcome {
        // The badge first: it is what the person sees, and a slow lookup must not hold it back.
        let reading = await badge(notificationsEnabled: notificationsEnabled, subscriptionId: subscriptionId)

        let ids = Array(Set(delivered.compactMap(\.alertId)))
        var active = Set<UUID>()
        var answered = true
        var start = 0
        while start < ids.count {
            let chunk = Array(ids[start..<min(start + Self.lookupLimit, ids.count)])
            guard let rows = try? await backend.lookupAlerts(ids: chunk) else {
                answered = false
                break
            }
            active.formUnion(rows.filter { $0.dismissedAt == nil }.map(\.id))
            start += Self.lookupLimit
        }
        // An unanswered lookup says nothing about which alerts are gone; withdrawing on it would
        // clear every banner whenever the server is unreachable.
        let remove =
            answered ? PushClearing.identifiersToRemove(from: delivered, isStale: { !active.contains($0) }) : []
        return Outcome(
            identifiersToRemove: remove, badge: reading?.count, subscriptionLost: reading?.subscriptionLost ?? false)
    }

    private func badge(notificationsEnabled: Bool, subscriptionId: UUID?) async -> MVDeviceBadge? {
        guard notificationsEnabled else { return MVDeviceBadge(count: 0, subscriptionLost: false) }
        let backend = backend
        return try? await MVDeviceBadge.read(
            subscriptionId: subscriptionId,
            subscriptionBadge: { try await backend.badge(subscriptionId: $0) },
            unscopedBadge: { try await backend.unscopedBadge() })
    }
}
