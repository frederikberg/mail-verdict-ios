#if DEBUG

    import Foundation
    import MailVerdictKit

    /// What a fixture run's time grid needs beyond the calendar's own fixtures: a server that
    /// takes a move and answers the event at its new times, mailing nobody (a revert answers the
    /// occurrence as the phone holds it), and an event to show lifted.
    enum CalendarGridFixtures {
        /// Set by a screenshot before its grid is made: the grid opens with this event lifted.
        @MainActor static var lifted: MVCalendarDragPreview?

        struct MoveBackend: MVCalendarMoveBackend {
            let store: MVCalendarStore

            func updateEvent(objectId: UUID, _ request: EventUpdateRequest) async throws -> EventInstance {
                let key = MVEventKey(objectId: objectId.uuidString.lowercased(), recurrenceId: request.recurrenceId)
                guard let event = await store.event(key), let start = request.dtstart.flatMap(Self.instant),
                    let end = request.dtend.flatMap(Self.instant)
                else { throw MVError.detail("Event not found", statusCode: 404) }
                return Self.moved(event, start: start, end: end, isException: event.recurrenceId != nil)
            }

            func revertOccurrence(objectId: UUID, recurrenceId: String, notify: Bool) async throws -> EventInstance {
                let key = MVEventKey(objectId: objectId.uuidString.lowercased(), recurrenceId: recurrenceId)
                guard let event = await store.event(key) else {
                    throw MVError.detail("Event not found", statusCode: 404)
                }
                return Self.moved(event, start: event.dtstart, end: event.dtend, isException: false)
            }

            static func instant(_ text: String) -> Date? {
                let formatter = ISO8601DateFormatter()
                formatter.formatOptions = [.withInternetDateTime]
                return formatter.date(from: text)
            }

            static func moved(_ event: EventInstance, start: Date, end: Date, isException: Bool) -> EventInstance {
                EventInstance(
                    objectId: event.objectId, recurrenceId: event.recurrenceId, calendarId: event.calendarId,
                    uid: event.uid, summary: event.summary, dtstart: start, dtend: end, tz: event.tz,
                    allDay: event.allDay, location: event.location, description: event.description,
                    status: event.status, sequence: event.sequence + 1, rrule: event.rrule, organizer: event.organizer,
                    attendees: event.attendees, partstat: event.partstat, isRecurring: event.isRecurring,
                    isException: isException, pending: false, syncError: event.syncError, ownReply: event.ownReply,
                    sourceMessageId: event.sourceMessageId, readOnly: event.readOnly, reminders: event.reminders,
                    transparency: event.transparency, url: event.url, reminds: event.reminds, mailed: EventMailOut())
            }
        }
    }

#endif
