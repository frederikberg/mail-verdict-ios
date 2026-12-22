#if DEBUG

    import Foundation
    import MailVerdictKit

    /// What a fixture run's time grid needs beyond the calendar's own fixtures: the revert of a
    /// moved occurrence, and an event to show lifted.
    enum CalendarGridFixtures {
        /// Set by a screenshot before its grid is made: the grid opens with this event lifted.
        @MainActor static var lifted: MVCalendarDragPreview?

        /// Puts a moved occurrence back by answering it as the phone holds it.
        struct MoveBackend: MVCalendarMoveBackend {
            let store: MVCalendarStore

            func revertOccurrence(objectId: UUID, recurrenceId: String, notify: Bool) async throws -> EventInstance {
                let key = MVEventKey(objectId: objectId.uuidString.lowercased(), recurrenceId: recurrenceId)
                guard let event = await store.event(key) else {
                    throw MVError.detail("Event not found", statusCode: 404)
                }
                return event
            }
        }
    }

#endif
