import Foundation
import MailVerdictKit

/// What signing out tells the server while the phone still holds its credential: drop this
/// device's push registration, end its device session, then end this sign-in. Each step is best
/// effort and the whole run is bounded, so a phone without a network still signs out; whatever the
/// server did not hear it forgets on its own once the sign-in's token expires or is revoked.
public struct ServerSignOut: Sendable {
    public var deleteSubscription: @Sendable (UUID) async throws -> Void
    public var endDeviceSession: @Sendable () async throws -> Void
    public var endSignIn: @Sendable () async throws -> Void

    public init(
        deleteSubscription: @escaping @Sendable (UUID) async throws -> Void,
        endDeviceSession: @escaping @Sendable () async throws -> Void = {},
        endSignIn: @escaping @Sendable () async throws -> Void
    ) {
        self.deleteSubscription = deleteSubscription
        self.endDeviceSession = endDeviceSession
        self.endSignIn = endSignIn
    }

    public init(api: MVApiClient) {
        self.init(
            deleteSubscription: { try await api.deletePushSubscription(id: $0) },
            endDeviceSession: { try await api.endDeviceSession() },
            endSignIn: { try await api.revokeCurrentSignIn() })
    }

    /// Runs the steps in order and gives up after `timeout` seconds. The push row needs the device
    /// session, and everything needs the sign-in, so each goes before what it needs.
    public func run(subscriptionId: UUID?, timeout: TimeInterval) async {
        await withTaskGroup(of: Void.self) { group in
            group.addTask { await steps(subscriptionId: subscriptionId) }
            group.addTask { try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000)) }
            await group.next()
            group.cancelAll()
        }
    }

    private func steps(subscriptionId: UUID?) async {
        if let subscriptionId { try? await deleteSubscription(subscriptionId) }
        try? await endDeviceSession()
        try? await endSignIn()
    }
}

/// The phone's own copy of the push registration: the content key the notification extension
/// opens alerts with, and the record of the registration. With both gone a late push is
/// unreadable and the app registers afresh on the next sign-in.
public enum PushLocalSignOut {
    public static func clear(
        serverOrigin: String, records: PushRecordStore, installations: some PushInstallationStoring
    ) {
        try? installations.delete(serverOrigin: serverOrigin)
        records.remove(serverOrigin: serverOrigin)
    }
}
