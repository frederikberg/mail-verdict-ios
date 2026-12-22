import Foundation
import MailVerdictKit

#if DEBUG

    /// The screenshot entries of answering, the calendars sheet and Birthdays: the reply
    /// confirmation over a timed invitation that overlaps another event (c7-1) and over an all-day
    /// one (c7-1-all-day), the line under the answer bar once the reply is sent, on its way, or not
    /// sent (c7-sent, c7-sending, c7-not-sent), the reminders' Change list (c6-6-change), the
    /// calendars sheet (c8-1), a calendar's page (c8-2), and the List with a birthday from the
    /// contacts on today (c1-birthdays).
    ///
    /// Each reads `MVCalendarAnswerFixtureBackend` (`CalendarFixtures.backendAndStorage` hands it
    /// over for these ids); the sheets open by themselves for their ids, and `prepare` waits until
    /// one is on screen.
    enum CalendarAnsweringScreenshots {
        static let entries: [MVScreenshotEntry] = [
            sheet("c7-1", planning()),
            sheet("c7-1-all-day", MVCalendarAnswerFixtureBackend.offsiteKey),
            page("c7-sent", budgetReview()),
            page("c7-sending", budgetReview()),
            page("c7-not-sent", budgetReview()),
            sheet("c6-6-change", event(MVCalendarFixtureBackend.trainObjectId)),
            MVScreenshotEntry(
                id: "c8-1", destination: .route(.calendar),
                prepare: { _, _ in
                    await waitForSheet()
                }),
            MVScreenshotEntry(
                id: "c8-2", destination: .route(.calendarPage(CalendarContactsFixtureCorpus.workCalendarId)),
                prepare: { _, _ in try? await Task.sleep(for: .milliseconds(800)) }),
            MVScreenshotEntry(
                id: "c1-birthdays", destination: .route(.calendar),
                prepare: { env, conn in
                    let contacts = ContactsStoreHolder.shared.store(for: conn, serverURL: env.backendURL)
                    await contacts.load()
                    await contacts.settle()
                    let store = CalendarStoreHolder.shared.store(for: conn, serverURL: env.backendURL)
                    await store.load()
                    await store.settle()
                    _ = await poll { store.birthdays.isEmpty ? nil : true }
                    try? await Task.sleep(for: .milliseconds(600))
                }),
        ]

        /// An event's page once its own read has ended.
        private static func page(_ id: String, _ key: MVEventKey) -> MVScreenshotEntry {
            MVScreenshotEntry(
                id: id, destination: .route(.calendarEvent(key)),
                prepare: { _, _ in
                    _ = await poll {
                        let phase = CalendarEventDebugState.shared.snapshot().phase
                        return phase == "none" || phase == "loading" ? nil : true
                    }
                    try? await Task.sleep(for: .milliseconds(600))
                })
        }

        /// An event's page with the sheet its id opens over it.
        private static func sheet(_ id: String, _ key: MVEventKey) -> MVScreenshotEntry {
            MVScreenshotEntry(
                id: id, destination: .route(.calendarEvent(key)),
                prepare: { _, _ in
                    await waitForSheet()
                })
        }

        @MainActor
        private static func waitForSheet() async {
            _ = await poll { CalendarAnswerFixtures.sheetShown ? true : nil }
            // The sheet's own rise.
            try? await Task.sleep(for: .milliseconds(900))
        }

        private static func planning() -> MVEventKey {
            MVCalendarAnswerFixtureBackend.planningKey(now: CalendarFixtures.now, calendar: .current)
        }

        private static func budgetReview() -> MVEventKey {
            event(MVCalendarFixtureBackend.budgetReviewObjectId)
        }

        private static func event(_ objectId: UUID) -> MVEventKey {
            MVCalendarFixtureBackend.pageEvents(now: CalendarFixtures.now, calendar: .current)
                .first { $0.objectId == objectId }.map(MVEventKey.init)
                ?? MVEventKey(objectId: objectId.uuidString.lowercased(), recurrenceId: nil)
        }

        /// Up to five seconds, checked every 50 ms.
        @MainActor
        private static func poll<Value>(_ probe: @MainActor () -> Value?) async -> Value? {
            for _ in 0..<100 {
                if let value = probe() { return value }
                try? await Task.sleep(for: .milliseconds(50))
            }
            return nil
        }
    }

#endif
