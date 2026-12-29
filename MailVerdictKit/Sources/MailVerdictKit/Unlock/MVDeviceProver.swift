import Foundation
import PushEnvelope

/// The person did not confirm with Face ID, Touch ID or their code. Nothing was sent.
public struct MVNotConfirmed: Error, Equatable {}

/// Shows this phone's secret again, for the steps that could let somebody else in.
///
/// The secret has to be readable while the phone is locked, so that the notification extension can
/// unlock the server. What stands between somebody holding this unlocked phone and those steps is
/// therefore asked here: the person confirms before the secret is read.
public struct MVDeviceProver: Sendable {
    let api: MVApiClient
    let store: any DeviceKeyStoring
    let serverOrigin: String
    let confirm: @MainActor @Sendable (_ reason: String) async -> Bool

    public init(
        api: MVApiClient, store: any DeviceKeyStoring, serverOrigin: String,
        confirm: @escaping @MainActor @Sendable (_ reason: String) async -> Bool
    ) {
        self.api = api
        self.store = store
        self.serverOrigin = serverOrigin
        self.confirm = confirm
    }

    /// - Parameter reason: what the person is asked to confirm; `nil` for a step that lets nobody in
    ///   and runs without them (the monthly check, the Mail Key of a set-up under way).
    /// - Parameter copy: the copy of the key service both secrets have to reach, when the request
    ///   takes part in one another device began.
    func prove<T: Sendable>(
        _ reason: String?, copy: String? = nil, _ step: @Sendable (SealedWayIn) async throws -> T
    ) async throws -> T {
        if let reason, await !confirm(reason) { throw MVNotConfirmed() }
        guard let key = try store.ring(serverOrigin: serverOrigin).current else {
            throw MVError.detail("device_required", statusCode: 403)
        }
        return try await api.sealing(key, copy: copy, step)
    }
}

extension MVApiClient {
    /// Seals the secret freshly and runs `step` with it; again when the key service restarted in
    /// between, which costs the server nothing and the person no question.
    func sealing<T: Sendable>(
        _ key: DeviceKey, copy: String? = nil, _ step: @Sendable (SealedWayIn) async throws -> T
    ) async throws -> T {
        var attempt = 0
        while true {
            attempt += 1
            let transport = try await transportKey(copy: copy)
            let sealed = SealedWayIn(openerId: key.openerId, sealed: try SecretSealing.seal(key, to: transport))
            do {
                return try await step(sealed)
            } catch let error as MVError where copy == nil && attempt < 3 && error.isTransportChanged {
                continue
            }
        }
    }
}

extension MVError {
    var isTransportChanged: Bool { hasDetail("transport_changed") }

    func hasDetail(_ text: String) -> Bool {
        if case .detail(text, _) = self { return true }
        return false
    }
}
