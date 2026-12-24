import Foundation
import MailVerdictKit
import Push

#if DEBUG

    /// The invitations list (c8-3: answers owed, a change, an invitation in no calendar, the two
    /// folded rows; c8-3-empty; c8-3-set-aside with the Undo toast and the set-aside rows open;
    /// c8-3-reply-obstacle, Accept pressed on the first row with notifications off for
    /// the app, the reply confirmation's reminder line; c8-3-offline over the copy; c8-3-failed, a server error over the copy; c8-3-no-copy offline
    /// with nothing saved; c8-3-bring-back, the "…" menu after everything was set aside), event
    /// search (c9-6 with upcoming and past hits, c9-6-none, c9-6-truncated, c9-6-offline over the
    /// calendar's copy, c9-6-page-failed with the first page in and the next one refused,
    /// c9-6-birthday with Clara's birthday today among her hits) and the calendar settings (c8-4;
    /// c8-4-last-pick after a new event went to Work while the default is Personal; c8-6 with
    /// notifications off for the app, the line on top and both switches saying nothing can show). Which server each meets is chosen in `CalendarListsFixtures` and,
    /// for the calendar itself, `CalendarFixtures.backendAndStorage`.
    enum CalendarListsScreenshots {
        static let entries: [MVScreenshotEntry] =
            ["c8-3", "c8-3-empty", "c8-3-offline", "c8-3-failed", "c8-3-no-copy"].map(invitations)
            + [
                MVScreenshotEntry(
                    id: "c8-3-set-aside", destination: .route(.calendarInvitations),
                    prepare: { env, conn in
                        let store = await listed(env, conn)
                        guard let first = store.counted.first else { return }
                        let change = await store.setAside(first)
                        env.toasts.show(
                            MVToast(
                                variant: .success, message: change.message, duration: 0, actionTitle: "Undo",
                                action: {}))
                        try? await Task.sleep(for: .milliseconds(600))
                    })
            ]
            + [
                MVScreenshotEntry(
                    id: "c8-3-reply-obstacle", destination: .route(.calendarInvitations),
                    prepare: { env, conn in
                        _ = await listed(env, conn)
                        // A sheet that never appears holds the screen back from reporting ready.
                        for _ in 0..<200 {
                            if CalendarAnswerFixtures.sheetShown { break }
                            try? await Task.sleep(for: .milliseconds(50))
                        }
                        guard CalendarAnswerFixtures.sheetShown else {
                            try? await Task.sleep(for: .seconds(3600))
                            return
                        }
                        try? await Task.sleep(for: .milliseconds(900))
                    }),
                MVScreenshotEntry(
                    id: "c8-3-bring-back", destination: .route(.calendarInvitations),
                    prepare: { env, conn in
                        let store = await listed(env, conn)
                        _ = await store.setAllAside()
                        try? await Task.sleep(for: .milliseconds(500))
                    }),
            ]
            + ["c9-6", "c9-6-none", "c9-6-truncated", "c9-6-offline", "c9-6-page-failed", "c9-6-birthday"].map(search)
            + [
                settings("c8-4", authorization: .authorized),
                settings(
                    "c8-4-last-pick", authorization: .authorized, pick: CalendarContactsFixtureCorpus.workCalendarId),
                settings("c8-6", authorization: .denied),
            ]

        private static func invitations(_ id: String) -> MVScreenshotEntry {
            MVScreenshotEntry(
                id: id, destination: .route(.calendarInvitations),
                prepare: { env, conn in
                    _ = await listed(env, conn)
                    try? await Task.sleep(for: .milliseconds(500))
                })
        }

        private static func search(_ id: String) -> MVScreenshotEntry {
            MVScreenshotEntry(
                id: id, destination: .route(.calendarSearch),
                prepare: { env, conn in
                    _ = await CalendarScreenshots.settled(env, conn)
                    if id == "c9-6-birthday" {
                        let contacts = ContactsStoreHolder.shared.store(for: conn, serverURL: env.backendURL)
                        await contacts.load()
                        await contacts.settle()
                    }
                    // The screen types its query and searches; the fixture server answers at once.
                    try? await Task.sleep(for: .milliseconds(1200))
                })
        }

        /// c8-6: notifications are off for the app, so nothing either switch promises can show.
        /// `pick`: the calendar a new event on this phone went to last.
        private static func settings(_ id: String, authorization: PushAuthorization, pick: UUID? = nil)
            -> MVScreenshotEntry
        {
            MVScreenshotEntry(
                id: id, destination: .route(.calendarSettings),
                prepare: { env, conn in
                    await PushScreenshots.installCalendar(
                        authorization: authorization, answered: true, environment: env)
                    let store = await CalendarScreenshots.settled(env, conn)
                    if let pick { store.calendarPicked(pick) }
                    await conn.calendarServers.load()
                    try? await Task.sleep(for: .milliseconds(800))
                })
        }

        /// The list once its first read ended, the calendar's calendars read for the dots.
        @MainActor
        private static func listed(_ environment: AppEnvironment, _ connection: AppEnvironment.Connection) async
            -> MVInvitationsStore
        {
            _ = await CalendarScreenshots.settled(environment, connection)
            let store = CalendarListsHolder.shared.invitations(for: connection, serverURL: environment.backendURL)
            await store.load()
            return store
        }
    }

#endif
