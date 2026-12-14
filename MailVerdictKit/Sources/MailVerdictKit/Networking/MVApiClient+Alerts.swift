import Foundation

extension MVApiClient {

    public func listAlerts(
        limit: Int = 50, folderIds: [UUID]? = nil, unseenOnly: Bool = false
    ) async throws -> [AlertResponse] {
        var query: [URLQueryItem] = [URLQueryItem(name: "limit", value: String(limit))]
        if let folderIds {
            folderIds.forEach { query.append(URLQueryItem(name: "folder_ids", value: $0.uuidString)) }
            query.append(URLQueryItem(name: "folder_scoped", value: "true"))
        }
        if unseenOnly { query.append(URLQueryItem(name: "unseen_only", value: "true")) }
        return try await send(path: "/api/alerts", query: query)
    }

    public func getUnseenAlertCount(folderIds: [UUID]? = nil) async throws -> AlertUnseenCountResponse {
        var query: [URLQueryItem] = []
        if let folderIds {
            folderIds.forEach { query.append(URLQueryItem(name: "folder_ids", value: $0.uuidString)) }
            query.append(URLQueryItem(name: "folder_scoped", value: "true"))
        }
        return try await send(path: "/api/alerts/unseen-count", query: query)
    }

    public func dismissAlert(id: UUID) async throws {
        try await sendNoContent(path: "/api/alerts/\(id)/dismiss", method: "POST")
    }

    public func dismissAllAlerts(kinds: [String] = []) async throws {
        var query: [URLQueryItem] = []
        kinds.forEach { query.append(URLQueryItem(name: "kind", value: $0)) }
        try await sendNoContent(path: "/api/alerts/dismiss-all", method: "POST", query: query)
    }

    public func listPushSubscriptions() async throws -> [PushSubscriptionResponse] {
        try await send(path: "/api/alerts/subscriptions")
    }

    public func updatePushSubscription(
        id: UUID, _ request: PushSubscriptionUpdate
    ) async throws -> PushSubscriptionResponse {
        try await send(
            path: "/api/alerts/subscriptions/\(id)", method: "PATCH", body: try Self.encodeBody(request)
        )
    }

    public func deletePushSubscription(id: UUID) async throws {
        try await sendNoContent(path: "/api/alerts/subscriptions/\(id)", method: "DELETE")
    }

    // MARK: Native push

    public func getNativePushConfig() async throws -> NativePushConfigResponse {
        try await send(path: "/api/alerts/native-push")
    }

    public func registerNativePushSubscription(
        _ request: NativeSubscriptionCreate
    ) async throws -> PushSubscriptionResponse {
        try await send(
            path: "/api/alerts/subscriptions/native", method: "POST", body: try Self.encodeBody(request)
        )
    }

    public func testPushSubscription(id: UUID) async throws {
        try await sendNoContent(path: "/api/alerts/subscriptions/\(id)/test", method: "POST")
    }

    public func lookupAlerts(ids: [UUID]) async throws -> [AlertResponse] {
        try await send(
            path: "/api/alerts/lookup", method: "POST", body: try Self.encodeBody(AlertLookupRequest(ids: ids))
        )
    }

    /// Either a registered device's own scope (`subscriptionId`) or an explicit folder scope —
    /// the same two ways `list_for_alert` itself resolves "which folders alert".
    public func getAlertBadge(subscriptionId: UUID) async throws -> AlertBadgeResponse {
        try await send(
            path: "/api/alerts/badge",
            query: [URLQueryItem(name: "subscription_id", value: subscriptionId.uuidString)]
        )
    }

    /// `nil` is every folder, the same as `listAlerts`; an empty list is folder-less alerts only.
    public func getAlertBadge(folderIds: [UUID]?) async throws -> AlertBadgeResponse {
        var query: [URLQueryItem] = []
        if let folderIds {
            folderIds.forEach { query.append(URLQueryItem(name: "folder_ids", value: $0.uuidString)) }
            query.append(URLQueryItem(name: "folder_scoped", value: "true"))
        }
        return try await send(path: "/api/alerts/badge", query: query)
    }

    /// The number this device's bell and its app icon both show.
    public func getDeviceBadge(subscriptionId: UUID?) async throws -> MVDeviceBadge {
        try await MVDeviceBadge.read(
            subscriptionId: subscriptionId,
            subscriptionBadge: { try await self.getAlertBadge(subscriptionId: $0).count },
            unscopedBadge: { try await self.getAlertBadge(folderIds: nil).count })
    }
}

/// The one badge a device shows, on its bell and on its app icon alike, as the server counts it
/// (`alerts/badge.py`): the device's own push subscription while the server still has it for this
/// user, every folder when the device has none — the choice the web bell makes too.
public struct MVDeviceBadge: Sendable, Equatable {
    public let count: Int
    /// The subscription asked about is gone (404) or now someone else's (403): `count` is the
    /// unscoped number, and the device is pushed nothing until it registers again.
    public let subscriptionLost: Bool

    public init(count: Int, subscriptionLost: Bool) {
        self.count = count
        self.subscriptionLost = subscriptionLost
    }

    /// Throws only when the server could not be asked at all. A server that answers the
    /// subscription's count with an error is asked for the unscoped one instead: a refusal that
    /// repeats on every read would otherwise keep whatever number the icon showed before, for good.
    public static func read(
        subscriptionId: UUID?,
        subscriptionBadge: @Sendable (UUID) async throws -> Int,
        unscopedBadge: @Sendable () async throws -> Int
    ) async throws -> MVDeviceBadge {
        guard let subscriptionId else {
            return MVDeviceBadge(count: try await unscopedBadge(), subscriptionLost: false)
        }
        do {
            return MVDeviceBadge(count: try await subscriptionBadge(subscriptionId), subscriptionLost: false)
        } catch let error as MVError where error.statusCode != nil || error.isDecoding {
            let lost = error.statusCode == 404 || error.statusCode == 403
            return MVDeviceBadge(count: try await unscopedBadge(), subscriptionLost: lost)
        }
    }
}

extension MVError {
    fileprivate var isDecoding: Bool {
        if case .decoding = self { return true }
        return false
    }
}
