import Foundation
import MailVerdictKit

#if DEBUG

    /// The calendar screens' fixture data: the corpus through the real API client and the fixture
    /// table, plus the server states the table cannot express, chosen by the screenshot id this
    /// launch was asked for before the screen first reads anything.
    enum CalendarFixtures {
        private static let launched = Date()
        /// The run's "now" at launch: 14:02 today (`MVCalendarFixtureBackend.designNow`). Every
        /// fixture event is placed relative to it, and the store's clock runs on from it.
        static let now = MVCalendarFixtureBackend.designNow(onDayOf: launched, calendar: .current)

        /// The clock a fixture run's calendar store and event pages read: `now`, moving on in real
        /// time.
        @Sendable static func clock() -> Date {
            now.addingTimeInterval(Date().timeIntervalSince(launched))
        }

        @MainActor
        static func backendAndStorage(apiClient: MVApiClient) -> (any MVCalendarBackend, any MVCalendarStorage) {
            let now = Self.now
            let calendar = Calendar.current
            let thisMonth = MVWallClock(now, in: calendar.timeZone).day.calendarMonth
            func copy(queue: [MVQueuedEvent] = [], pageEvents: Bool = false) -> any MVCalendarStorage {
                MVMemoryCalendarStorage(
                    copy: MVCalendarFixtureBackend.savedCopy(
                        now: now, calendar: calendar, savedAgo: 15 * 60, pageEvents: pageEvents),
                    queue: queue)
            }
            func answering(deleted: Set<UUID> = []) -> any MVCalendarBackend {
                CalendarContactsFixtureCorpus.register(now: now, calendar: calendar)
                return MVCalendarFixtureBackend(
                    base: apiClient, behaviour: .answering, now: now, calendar: calendar, deletedObjectIds: deleted,
                    pageEvents: true)
            }
            func scripted(_ behaviour: MVCalendarFixtureBackend.Behaviour) -> MVCalendarFixtureBackend {
                MVCalendarFixtureBackend(behaviour: behaviour, now: now, calendar: calendar)
            }
            if let id = MVFixtureLaunch.targetScreenId(), CalendarAnswerFixtures.screenIds.contains(id) {
                return (CalendarAnswerFixtures.backend(apiClient: apiClient), MVMemoryCalendarStorage())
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
            case "c9-8", "c9-6-offline", "c8-3-offline", "c8-3-no-copy":
                return (scripted(.unreachable), copy())
            case "c1-loading":
                return (scripted(.holding(after: thisMonth.adding(months: -30))), MVMemoryCalendarStorage())
            case "c1-failed":
                return (scripted(.failing), copy())
            case "c6-1", "c6-2", "c6-3", "c6-4", "c6-6", "c6-6-phone-off":
                return (answering(), MVMemoryCalendarStorage())
            case "c4-offline", "c4-offline-guests":
                return (scripted(.unreachable), copy())
            case "c5-refused":
                CalendarContactsFixtureCorpus.register(now: now, calendar: calendar)
                return (
                    MVCalendarFixtureBackend(
                        base: apiClient, behaviour: .answering, now: now, calendar: calendar, pageEvents: true,
                        writeRefusal: "This calendar is read-only"),
                    MVMemoryCalendarStorage()
                )
            case "c6-5":
                return (scripted(.unreachable), copy(pageEvents: true))
            case "c6-queued":
                return (
                    scripted(.unreachable),
                    copy(queue: MVCalendarFixtureBackend.queuedEvents(now: now, calendar: calendar))
                )
            case "c6-deleted":
                return (answering(deleted: [CalendarContactsFixtureCorpus.nextObjectId]), MVMemoryCalendarStorage())
            case "c6-held-change", "c6-held-cancellation":
                CalendarContactsFixtureCorpus.register(now: now, calendar: calendar)
                let held: MVHeldChange = MVFixtureLaunch.targetScreenId() == "c6-held-change" ? .change : .cancellation
                return (
                    MVCalendarFixtureBackend(
                        base: apiClient, behaviour: .answering, now: now, calendar: calendar,
                        heldChanges: [CalendarContactsFixtureCorpus.teamLunchObjectId: held]),
                    MVMemoryCalendarStorage()
                )
            case "c6-loading":
                return (scripted(.holding(after: thisMonth.adding(months: -30))), MVMemoryCalendarStorage())
            case "c6-no-copy":
                return (scripted(.unreachable), MVMemoryCalendarStorage())
            case "c6-failed":
                return (scripted(.failing), MVMemoryCalendarStorage())
            case "c9-5":
                CalendarContactsFixtureCorpus.register(now: now, calendar: calendar)
                return (
                    MVCalendarFixtureBackend(
                        base: apiClient, behaviour: .answering, now: now, calendar: calendar,
                        // The month of the day the screen opens on, so its line shows.
                        truncatedMonths: [freeSunday(from: MVWallClock(now, in: calendar.timeZone).day).calendarMonth]),
                    MVMemoryCalendarStorage()
                )
            default:
                CalendarContactsFixtureCorpus.register(now: now, calendar: calendar)
                return (
                    MVCalendarFixtureBackend(base: apiClient, behaviour: .answering, now: now, calendar: calendar),
                    MVMemoryCalendarStorage()
                )
            }
        }

        /// The drafts a fixture run starts with: the screens about a kept draft start with one.
        static func drafts() -> any MVEventDraftStorage {
            let now = Self.now
            let zone = Calendar.current.timeZone
            switch MVFixtureLaunch.targetScreenId() {
            case "c4-earlier":
                let typed = now.addingTimeInterval(-40 * 60)
                return MVMemoryEventDrafts(
                    quick: MVQuickEventDrafts(
                        current: MVQuickEventDraft(
                            line: "Call plumber about the boiler fri", contextDay: nil, readAt: typed, savedAt: typed)))
            case "c5-earlier":
                let typed = now.addingTimeInterval(-3 * 86400)
                let day = MVWallClock(typed, in: zone).day.adding(days: 4)
                var book = MVEventForm(
                    title: "Book club: chapter 4", startDay: day,
                    calendarId: CalendarContactsFixtureCorpus.personalCalendarId)
                book.notes = "Bring the second copy for Ada"
                return MVMemoryEventDrafts([MVEventDraft(kind: .new(book, uid: "c5-earlier-draft"), savedAt: typed)])
            case "c5-6", "c5-discarded":
                guard
                    let review = CalendarContactsFixtureCorpus.make(now: now, calendar: .current).events.first(where: {
                        $0.objectId == CalendarContactsFixtureCorpus.designReviewObjectId
                    })
                else { break }
                let base = MVEventForm(event: review, timeZone: zone, ownAddress: "sam@example.com")
                var typed = base
                typed.notes =
                    "Second pass over the bottom bar and the week strip. Mockups: https://docs.example.com/design/nav-2"
                typed.reminders.append(MVEventForm.Reminder(offsetMinutes: -1440))
                return MVMemoryEventDrafts([
                    MVEventDraft(
                        kind: .edit(key: review.id, changes: typed.changes(from: base), fingerprint: base.fingerprint),
                        savedAt: now.addingTimeInterval(-10 * 60))
                ])
            default:
                break
            }
            return MVMemoryEventDrafts()
        }

        /// What the phone's reminder check answers in a fixture run: notifications off, or reminders
        /// off on this phone, for the screens that show the line (the event's page, and the
        /// `-obstacle` twins of the quick sheet, the form, the reply confirmation and the
        /// invitations list's reply); nothing for every other.
        static var reminderObstacle: MVReminderObstacle? {
            switch MVFixtureLaunch.targetScreenId() {
            case "c6-6", "c4-1-obstacle", "c5-1-obstacle", "c7-1-obstacle", "c8-3-reply-obstacle":
                return .notificationsOff
            case "c6-6-phone-off": return .offOnThisPhone
            default: return nil
            }
        }

        /// The first Sunday at least six days ahead: free in the corpus, for the empty day of c9-5.
        static func freeSunday(from today: MVCalendarDay) -> MVCalendarDay {
            today.adding(days: 6).next(.sunday, includingToday: true)
        }
    }

#endif
