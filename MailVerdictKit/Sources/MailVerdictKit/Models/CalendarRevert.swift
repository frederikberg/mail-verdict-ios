import Foundation

/// The body of `POST /api/calendar/events/{id}/occurrences/{recurrence id}/revert`: whether the
/// guests hear that the occurrence follows its series again.
public struct EventRevertRequest: ContractModel, Codable, Sendable, Equatable {
    public static let schemaName = "EventRevertRequest"
    public enum ContractKeys: String, CodingKey, CaseIterable { case notify }
    public typealias CodingKeys = ContractKeys

    @MVDefaulted<MVDefaultTrue> public var notify: Bool

    public init(notify: Bool) {
        self.notify = notify
    }
}
