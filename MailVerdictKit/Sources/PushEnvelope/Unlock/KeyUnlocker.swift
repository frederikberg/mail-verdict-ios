import Foundation

#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

public enum UnlockOutcome: Sendable, Equatable {
    /// The server has the keys, whether or not it lacked them before. `session` when one was asked
    /// for.
    case unlocked(session: String?)
    /// The server knows this way in no more: removed, or never let in.
    case refused
    /// No answer, or none that says anything about the way in.
    case unavailable
}

/// Unlocks a server with a device key. No sign-in is involved, the secret is the proof, so the
/// notification extension can do it with nothing but what it reads from the Keychain.
public struct KeyUnlocker: Sendable {
    private let urlSession: URLSession

    public init(urlSession: URLSession) { self.urlSession = urlSession }

    /// - Parameter wantsSession: only the app asks for a session: a new one ends the one before,
    ///   which the app is using.
    public func unlock(_ key: DeviceKey, wantsSession: Bool, timeout: TimeInterval = 15) async -> UnlockOutcome {
        // The key service may restart between the two requests; its new key is fetched and the
        // secret sealed again.
        for _ in 0..<3 {
            guard
                let (status, body) = await send(key.serverURL, path: "/api/unlock/transport", timeout: timeout),
                status == 200, let transport = try? JSONDecoder().decode(TransportKey.self, from: body),
                let sealed = try? SecretSealing.seal(key, to: transport),
                let request = try? JSONEncoder().encode(
                    Request(openerId: key.openerId, sealed: sealed, session: wantsSession)),
                let (answer, answerBody) = await send(
                    key.serverURL, path: "/api/unlock", body: request, timeout: timeout)
            else { return .unavailable }
            let detail = (try? JSONDecoder().decode(Refusal.self, from: answerBody))?.detail
            switch (answer, detail) {
            case (200, _):
                guard let decoded = try? JSONDecoder().decode(Answer.self, from: answerBody) else {
                    return .unavailable
                }
                let session = decoded.sessions.first { $0.openerId == key.openerId }?.session
                if wantsSession, session == nil { return .unavailable }
                return .unlocked(session: session)
            // Only the server's own word ends a way in. A proxy in front of it answers 403 too.
            case (403, "refused"): return .refused
            case (409, "transport_changed"): continue
            default: return .unavailable
            }
        }
        return .unavailable
    }

    private func send(
        _ serverURL: String, path: String, body: Data? = nil, timeout: TimeInterval
    ) async -> (Int, Data)? {
        let base = serverURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: (base.hasSuffix("/") ? String(base.dropLast()) : base) + path) else { return nil }
        var request = URLRequest(url: url, timeoutInterval: timeout)
        if let body {
            request.httpMethod = "POST"
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        guard let (data, response) = try? await urlSession.data(for: request),
            let http = response as? HTTPURLResponse
        else { return nil }
        return (http.statusCode, data)
    }

    private struct Request: Encodable {
        let openerId: UUID
        let sealed: SealedSecret
        let session: Bool

        enum CodingKeys: String, CodingKey { case openerId = "opener_id", session }

        func encode(to encoder: Encoder) throws {
            try sealed.encode(to: encoder)
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(openerId.uuidString.lowercased(), forKey: .openerId)
            try container.encode(session, forKey: .session)
        }
    }

    private struct Refusal: Decodable { let detail: String }

    private struct Answer: Decodable {
        struct Session: Decodable {
            let openerId: UUID
            let session: String
            enum CodingKeys: String, CodingKey { case openerId = "opener_id", session }
        }
        let sessions: [Session]
    }
}
