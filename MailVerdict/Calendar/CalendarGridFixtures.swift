#if DEBUG

    import Foundation
    import MailVerdictKit

    /// What a fixture run's time grid needs beyond the calendar's own fixtures: the revert of a
    /// moved occurrence, and an event to show lifted.
    enum CalendarGridFixtures {
        /// Set by a screenshot before its grid is made: the grid opens with this event lifted.
        @MainActor static var lifted: MVCalendarDragPreview?
        /// Set by a screenshot before its grid is made: the question a drop asks stands over it.
        @MainActor static var question: CalendarDropQuestion?
        /// Set by a screenshot before its grid is made: the minute it opens on, a third down.
        @MainActor static var openingMinute: Int?
        /// Set by a screenshot before its grid is made: the all-day area opens at its last lane.
        @MainActor static var allDayScrolledToEnd = false

        /// Records, for `/calendar/fixture-clock`, whether the calendar's events stand where the
        /// fixture clock puts them: the Dentist at 58 minutes after the run's 14:02. Events placed
        /// by another clock (the device's) are what made the grid's pictures show nothing of the
        /// afternoon.
        @MainActor
        static func recordClock(_ store: MVCalendarStore) {
            let clock = store.clock
            let dentist = store.cache.events.values.first { $0.objectId == CalendarContactsFixtureCorpus.nextObjectId }
            let wanted = CalendarFixtures.now.addingTimeInterval(58 * 60)
            CalendarGridDebugState.shared.recordClock(
                CalendarClockDebugSnapshot(
                    fixtureNow: clock.time(
                        minuteOfDay: MVWallClock(CalendarFixtures.now, in: clock.timeZone).minuteOfDay),
                    dentistStart: dentist.map {
                        clock.time(minuteOfDay: MVWallClock($0.dtstart, in: clock.timeZone).minuteOfDay)
                    },
                    holds: dentist.map { abs($0.dtstart.timeIntervalSince(wanted)) < 1 }))
        }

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
