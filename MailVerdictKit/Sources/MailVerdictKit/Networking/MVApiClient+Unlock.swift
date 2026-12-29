import Foundation
import PushEnvelope

/// A way in with its sealed secret: what a phone sends to be set up, and what it shows as proof.
struct SealedWayIn: Encodable, Sendable, Equatable {
    let openerId: UUID
    let sealed: SealedSecret

    enum CodingKeys: String, CodingKey { case openerId = "opener_id" }

    func encode(to encoder: Encoder) throws {
        try sealed.encode(to: encoder)
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(openerId.uuidString.lowercased(), forKey: .openerId)
    }
}

/// The body of `/setup`, `/approvals` and `/devices`: a phone never is a visit.
struct NewDeviceBody: Encodable, Sendable {
    let wayIn: SealedWayIn
    let label: String
    var mailKey: String?

    enum CodingKeys: String, CodingKey { case kind, label, mailKey = "mail_key" }

    func encode(to encoder: Encoder) throws {
        try wayIn.encode(to: encoder)
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode("phone", forKey: .kind)
        try container.encode(label, forKey: .label)
        try container.encodeIfPresent(mailKey, forKey: .mailKey)
    }
}

/// The body of every step that needs the secret again, with whatever else the step takes.
struct ProvenBody: Encodable, Sendable {
    let proof: SealedWayIn
    var digits: String?
    var remove: [UUID]?
    var purpose: String?
}

struct MailKeyPayload: Codable {
    let mailKey: String
    enum CodingKeys: String, CodingKey { case mailKey = "mail_key" }
}

extension MVApiClient {
    private static let unlockPath = "/api/unlock"

    /// The key the secret is sealed to; of the copy named, where a request says which.
    func transportKey(copy: String? = nil) async throws -> TransportKey {
        try await send(
            path: "\(Self.unlockPath)/transport", query: copy.map { [URLQueryItem(name: "copy", value: $0)] } ?? [])
    }

    // MARK: With a sign-in alone

    public func getUnlockState() async throws -> UnlockState { try await send(path: "\(Self.unlockPath)/state") }

    func setUpPerson(_ body: NewDeviceBody) async throws -> DeviceIssued {
        try await send(path: "\(Self.unlockPath)/setup", method: "POST", body: Self.encodeBody(body))
    }

    func askToBeLetIn(_ body: NewDeviceBody) async throws -> DeviceApprovalRequest {
        try await send(path: "\(Self.unlockPath)/approvals", method: "POST", body: Self.encodeBody(body))
    }

    func approvalState(id: UUID) async throws -> DeviceApprovalState.Outcome {
        let answer: DeviceApprovalState = try await send(path: "\(Self.unlockPath)/approvals/\(id.mvPath)")
        return answer.state
    }

    func withdrawApproval(id: UUID) async throws {
        try await sendNoContent(path: "\(Self.unlockPath)/approvals/\(id.mvPath)", method: "DELETE")
    }

    func addDeviceWithMailKey(_ body: NewDeviceBody) async throws -> DeviceIssued {
        try await send(path: "\(Self.unlockPath)/devices", method: "POST", body: Self.encodeBody(body))
    }

    func getStartOverSummary() async throws -> StartOverSummary {
        try await send(path: "\(Self.unlockPath)/start-over")
    }

    func startOver() async throws {
        try await sendNoContent(
            path: "\(Self.unlockPath)/start-over", method: "POST", body: Self.encodeBody(["confirm": true]))
    }

    func openParked(id: UUID, with wayIn: SealedWayIn) async throws {
        try await sendNoContent(
            path: "\(Self.unlockPath)/parked/\(id.mvPath)/open", method: "POST", body: Self.encodeBody(wayIn))
    }

    func openParked(id: UUID, mailKey: String) async throws {
        try await sendNoContent(
            path: "\(Self.unlockPath)/parked/\(id.mvPath)/open", method: "POST",
            body: Self.encodeBody(MailKeyPayload(mailKey: mailKey)))
    }

    // MARK: From a set-up device

    func listWaitingDevices() async throws -> [WaitingDevice] { try await send(path: "\(Self.unlockPath)/approvals") }

    func letDeviceIn(id: UUID, body: ProvenBody) async throws {
        try await sendNoContent(
            path: "\(Self.unlockPath)/approvals/\(id.mvPath)/approve", method: "POST", body: Self.encodeBody(body))
    }

    func refuseDevice(id: UUID) async throws {
        try await sendNoContent(path: "\(Self.unlockPath)/approvals/\(id.mvPath)/refuse", method: "POST")
    }

    func listSetUpDevices() async throws -> [SetUpDevice] { try await send(path: "\(Self.unlockPath)/devices") }

    func renameSetUpDevice(id: UUID, label: String) async throws {
        try await sendNoContent(
            path: "\(Self.unlockPath)/devices/\(id.mvPath)", method: "PATCH",
            body: Self.encodeBody(["label": label]))
    }

    func removeSetUpDevice(id: UUID) async throws {
        try await sendNoContent(path: "\(Self.unlockPath)/devices/\(id.mvPath)", method: "DELETE")
    }

    /// Ends this phone's session; it stays set up.
    public func endDeviceSession() async throws {
        try await sendNoContent(path: "\(Self.unlockPath)/sign-out", method: "POST")
    }

    func makeMailKey(proof: SealedWayIn) async throws -> String {
        let answer: MailKeyPayload = try await send(
            path: "\(Self.unlockPath)/mail-key", method: "POST", body: Self.encodeBody(ProvenBody(proof: proof)))
        return answer.mailKey
    }

    func proveMailKey(_ mailKey: String) async throws {
        try await sendNoContent(
            path: "\(Self.unlockPath)/mail-key/prove", method: "POST",
            body: Self.encodeBody(MailKeyPayload(mailKey: mailKey)))
    }

    func listAgentKeys() async throws -> [AgentKey] { try await send(path: "\(Self.unlockPath)/agent-keys") }

    func removeAgentKey(id: UUID) async throws {
        try await sendNoContent(path: "\(Self.unlockPath)/agent-keys/\(id.mvPath)", method: "DELETE")
    }

    func changeAllLocks(_ body: ProvenBody) async throws {
        try await sendNoContent(
            path: "\(Self.unlockPath)/locks/change", method: "POST", body: Self.encodeBody(body))
    }

    /// Shows that this phone's way in still opens; the server repairs it if not.
    func drill(proof: SealedWayIn) async throws {
        try await sendNoContent(
            path: "\(Self.unlockPath)/proof", method: "POST",
            body: Self.encodeBody(ProvenBody(proof: proof, purpose: "drill")))
    }

    public func getOperatorView() async throws -> OperatorView {
        try await send(path: "\(Self.unlockPath)/operator-view")
    }

    func unlockHistory() async throws -> [UnlockHistoryEntry] { try await send(path: "\(Self.unlockPath)/history") }
}

extension UUID {
    fileprivate var mvPath: String { uuidString.lowercased() }
}
