import Foundation
import MailVerdictKit
import SwiftUI

#if DEBUG

    /// The screenshot entries of answering, the calendars sheet and Birthdays: the reply
    /// confirmation over a timed invitation that overlaps another event (c7-1; with notifications
    /// off for the app, the line under its reminder, c7-1-obstacle), over an all-day
    /// one (c7-1-all-day), for a decline (c7-1-decline), after the server refused it with a note
    /// typed (c7-1-failed), and for Send again (c7-resend); the line under the answer bar once the
    /// reply is sent, on its way, or not sent (c7-sent, c7-sending, c7-not-sent), and after an
    /// answer that told nobody, read again (c7-silent), and its Send one (c7-send-one); the
    /// reminders' Change list (c6-6-change), the calendars sheet (c8-1), the sheet after the server
    /// refused hiding Work, its sentence over the sheet (c8-1-refused), a calendar's page (c8-2),
    /// and the List with a birthday from the contacts on today (c1-birthdays).
    ///
    /// Each reads `MVCalendarAnswerFixtureBackend` (`CalendarFixtures.backendAndStorage` hands it
    /// over for these ids); the sheets open by themselves for their ids (`open`), and `prepare`
    /// waits until one is on screen. A sheet that never appears holds the screen back from
    /// reporting ready, so the sweep fails on it instead of filing the page without it.
    enum CalendarAnsweringScreenshots {
        static let entries: [MVScreenshotEntry] = [
            sheet("c7-1", planning()),
            sheet("c7-1-obstacle", planning()),
            sheet("c7-1-all-day", MVCalendarAnswerFixtureBackend.offsiteKey),
            sheet("c7-1-decline", planning()),
            sheet("c7-1-failed", planning()),
            sheet("c7-resend", budgetReview()),
            page("c7-sent", budgetReview()),
            page("c7-sending", budgetReview()),
            page("c7-not-sent", budgetReview()),
            page("c7-silent", budgetReview()),
            sheet("c7-send-one", budgetReview()),
            sheet("c6-6-change", event(MVCalendarFixtureBackend.trainObjectId)),
            MVScreenshotEntry(
                id: "c8-1", destination: .route(.calendar),
                prepare: { _, _ in
                    await waitForSheet()
                }),
            MVScreenshotEntry(
                id: "c8-1-refused", destination: .route(.calendar),
                prepare: { env, conn in
                    await waitForSheet()
                    let store = CalendarStoreHolder.shared.store(for: conn, serverURL: env.backendURL)
                    let manage = MVCalendarManageStore(calendarStore: store, backend: CalendarWrites.backend(conn))
                    if let refusal = await manage.toggleShown(CalendarContactsFixtureCorpus.workCalendarId) {
                        env.toasts.show(MVToast(variant: .warning, message: refusal, duration: 0))
                    }
                    try? await Task.sleep(for: .milliseconds(600))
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

        /// Waits for the sheet; one that never appears never lets the screen report ready.
        @MainActor
        private static func waitForSheet() async {
            guard await poll(seconds: 10, { CalendarAnswerFixtures.sheetShown ? true : nil }) != nil else {
                try? await Task.sleep(for: .seconds(3600))
                return
            }
            // The sheet's own rise.
            try? await Task.sleep(for: .milliseconds(900))
        }

        /// What an event page opens over itself for this run's screen id, once everything an
        /// answer needs (the calendar's address and identity) is known, the moment the bar
        /// itself appears for a person.
        @MainActor
        static func open(ownSide: MVEventOwnSideStore, showsReminders: Binding<Bool>) async {
            let id = MVFixtureLaunch.targetScreenId()
            if id == "c6-6-change" {
                showsReminders.wrappedValue = true
                return
            }
            guard let id,
                [
                    "c7-1", "c7-1-obstacle", "c7-1-all-day", "c7-1-decline", "c7-1-failed", "c7-resend", "c7-send-one",
                ].contains(id),
                await poll(seconds: 10, { ownSide.canAnswer ? true : nil }) != nil
            else { return }
            switch id {
            case "c7-1-decline":
                _ = await ownSide.answer(.declined, wholeSeries: true)
            case "c7-resend":
                ownSide.sendAgain()
            case "c7-send-one":
                ownSide.sendLate()
            case "c7-1-failed":
                _ = await ownSide.answer(.accepted, wholeSeries: true)
                ownSide.note = "Running ten minutes late, start without me."
                await ownSide.confirm(reminder: ownSide.asking?.model.reminder, sendReply: true, markRead: false)
            default:
                _ = await ownSide.answer(.accepted, wholeSeries: true)
            }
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

        /// Up to `seconds`, checked every 50 ms.
        @MainActor
        private static func poll<Value>(seconds: Int = 5, _ probe: @MainActor () -> Value?) async -> Value? {
            for _ in 0..<(seconds * 20) {
                if let value = probe() { return value }
                try? await Task.sleep(for: .milliseconds(50))
            }
            return nil
        }
    }

#endif
