import Foundation

extension MVApiClient {
    /// Drops the change stored for one occurrence of a series, so it follows the series again, and
    /// answers the occurrence as it now reads. An occurrence with no stored change is answered as
    /// it is, so asking twice is safe.
    public func revertOccurrence(objectId: UUID, recurrenceId: String, notify: Bool) async throws -> EventInstance {
        var allowed = CharacterSet.urlPathAllowed
        allowed.remove("/")
        let occurrence = recurrenceId.addingPercentEncoding(withAllowedCharacters: allowed) ?? recurrenceId
        return try await send(
            path: "/api/calendar/events/\(objectId)/occurrences/\(occurrence)/revert", method: "POST",
            body: try Self.encodeBody(EventRevertRequest(notify: notify)))
    }
}
