import Foundation

/// The answer of `DELETE /api/calendar/events/{id}`: who a cancellation went to.
public struct EventDeleteResponse: ContractModel, Codable, Sendable, Equatable {
    public static let schemaName = "EventDeleteResponse"
    public enum ContractKeys: String, CodingKey, CaseIterable { case mailed }
    public typealias CodingKeys = ContractKeys

    public let mailed: EventMailOut

    public init(mailed: EventMailOut) {
        self.mailed = mailed
    }
}
