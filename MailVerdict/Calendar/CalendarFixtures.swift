import Foundation
import MailVerdictKit

#if DEBUG

    /// The calendar screens' fixture data: the corpus through the real API client and the fixture
    /// table, plus the server states the table cannot express, chosen by the screenshot id this
    /// launch was asked for before the screen first reads anything.
    enum CalendarFixtures {
        @MainActor
        static func backendAndStorage(apiClient: MVApiClient) -> (any MVCalendarBackend, any MVCalendarStorage) {
            let now = Date()
            let calendar = Calendar.current
            let thisMonth = MVWallClock(now, in: calendar.timeZone).day.calendarMonth
            func copy(queue: [MVQueuedEvent] = []) -> any MVCalendarStorage {
                MVMemoryCalendarStorage(
                    copy: MVCalendarFixtureBackend.savedCopy(now: now, calendar: calendar, savedAgo: 15 * 60),
                    queue: queue)
            }
            func scripted(_ behaviour: MVCalendarFixtureBackend.Behaviour) -> MVCalendarFixtureBackend {
                MVCalendarFixtureBackend(behaviour: behaviour, now: now, calendar: calendar)
            }
            switch MVFixtureLaunch.targetScreenId() {
            case "c9-2":
                return (scripted(.firstSync), MVMemoryCalendarStorage())
            case "c9-3":
                return (
                    scripted(.unreachable),
                    copy(queue: MVCalendarFixtureBackend.queuedEvents(now: now, calendar: calendar))
                )
            case "c9-4":
                return (scripted(.failing), MVMemoryCalendarStorage())
            case "c9-7":
                return (scripted(.holding(after: thisMonth.adding(months: 2))), MVMemoryCalendarStorage())
            case "c9-8":
                return (scripted(.unreachable), copy())
            case "c1-loading":
                return (scripted(.holding(after: thisMonth.adding(months: -30))), MVMemoryCalendarStorage())
            case "c1-failed":
                return (scripted(.failing), copy())
            case "c9-5":
                CalendarContactsFixtureCorpus.register()
                return (
                    MVCalendarFixtureBackend(
                        base: apiClient, behaviour: .answering, now: now, calendar: calendar,
                        truncatedMonths: [thisMonth]),
                    MVMemoryCalendarStorage()
                )
            default:
                CalendarContactsFixtureCorpus.register()
                return (
                    MVCalendarFixtureBackend(base: apiClient, behaviour: .answering, now: now, calendar: calendar),
                    MVMemoryCalendarStorage()
                )
            }
        }

        /// The first Sunday at least six days ahead: free in the corpus, for the empty day of c9-5.
        static func freeSunday(from today: MVCalendarDay) -> MVCalendarDay {
            today.adding(days: 6).next(.sunday, includingToday: true)
        }
    }

#endif
