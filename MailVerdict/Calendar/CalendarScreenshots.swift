import Foundation
import MailVerdictKit

#if DEBUG

    /// The calendar screens' screenshot entries, named by the design's screen ids: the List on
    /// today (c1-1; c1-3 is the same screen for the dark sweep), scrolled away from today with the
    /// Today pill (c1-4), the month strip open (c2-1), the first sync (c9-2), offline with a waiting and a refused event (c9-3), nothing saved and the server
    /// failing (c9-4), a month the server could not finish with a free day opened (c9-5), a day
    /// whose month is loading (c9-7), the same offline (c9-8), the end of the List (c9-9); and the
    /// List while its first range loads (c1-loading) and after a refresh failed over the copy
    /// (c1-failed); and "Show in calendar" on the Dentist with the List two years away
    /// (c6-show-far: the strip on the Dentist's week with its day selected, the title its month, its
    /// day's heading over its row).
    ///
    /// The event's page: an own meeting with guests (c6-1), an invitation waiting for an answer
    /// (c6-2), the person's own event for its "..." menu (c6-3: a fixture cannot open a menu, so
    /// the screen is the page under it and `/calendar/event/state` lists the menu), a cancelled event of a read-only calendar in another zone (c6-4), several status
    /// lines at once over a copy saved offline (c6-5), reminders this phone will not show (c6-6),
    /// an event made on the phone the server refused (c6-queued), and the states: opening with
    /// nothing on the phone (c6-loading), deleted while open (c6-deleted), no connection and no
    /// copy (c6-no-copy), the server failing with no copy (c6-failed).
    ///
    /// Which server each state meets is chosen when the store is made
    /// (`CalendarFixtures.backendAndStorage`), before the screen's first read.
    enum CalendarScreenshots {
        static let entries: [MVScreenshotEntry] =
            [
                list("c1-1"),
                list("c1-3"),
                MVScreenshotEntry(
                    id: "c1-4", destination: .route(.calendar),
                    prepare: { env, conn in
                        let store = await settled(env, conn)
                        store.open(store.today.adding(days: 23))
                        await landed(store)
                    }),
                MVScreenshotEntry(
                    id: "c2-1", destination: .route(.calendar),
                    prepare: { env, conn in
                        let store = await settled(env, conn)
                        store.open(store.today.adding(days: 2))
                        await landed(store)
                    }),
                MVScreenshotEntry(
                    id: "c9-2", destination: .route(.calendar),
                    prepare: { env, conn in
                        let store = await opened(env, conn)
                        _ = await poll { store.cache.months.isEmpty || !store.isFirstSyncRunning ? nil : true }
                        await landed(store)
                    }),
                list("c9-3"),
                MVScreenshotEntry(
                    id: "c9-4", destination: .route(.calendar),
                    prepare: { env, conn in
                        let store = await opened(env, conn)
                        _ = await poll { store.blockingFailure == nil ? nil : true }
                    }),
                MVScreenshotEntry(
                    id: "c9-5", destination: .route(.calendar),
                    prepare: { env, conn in
                        let store = await settled(env, conn)
                        store.open(CalendarFixtures.freeSunday(from: store.today))
                        await landed(store)
                    }),
                MVScreenshotEntry(
                    id: "c9-7", destination: .route(.calendar),
                    prepare: { env, conn in
                        let store = await opened(env, conn)
                        _ = await poll { store.cache.months.isEmpty ? nil : true }
                        store.open(monthAhead(store, 3))
                        try? await Task.sleep(for: .milliseconds(400))
                    }),
                MVScreenshotEntry(
                    id: "c9-8", destination: .route(.calendar),
                    prepare: { env, conn in
                        let store = await settled(env, conn)
                        let day = monthAhead(store, 3)
                        store.open(day)
                        _ = await poll { store.failedMonths[day.calendarMonth] == nil ? nil : true }
                        await landed(store)
                    }),
                MVScreenshotEntry(
                    id: "c9-9", destination: .route(.calendar),
                    prepare: { env, conn in
                        let store = await settled(env, conn)
                        store.open(edgeDay(store))
                        await store.settle()
                        await landed(store)
                    }),
                MVScreenshotEntry(
                    id: "c1-loading", destination: .route(.calendar),
                    prepare: { env, conn in
                        _ = await opened(env, conn)
                        try? await Task.sleep(for: .milliseconds(400))
                    }),
                list("c1-failed"),
                MVScreenshotEntry(
                    id: "c6-show-far", destination: .route(.calendar),
                    prepare: { env, conn in
                        let store = await settled(env, conn)
                        store.open(store.today.adding(days: 730))
                        await landed(store)
                        await store.settle()
                        store.show(event(CalendarContactsFixtureCorpus.nextObjectId), on: store.today)
                        await store.settle()
                        await landed(store)
                    }),
                page("c6-1", event(CalendarContactsFixtureCorpus.designReviewObjectId)),
                // The invitation that overlaps the Dentist, one occurrence of its series, as drawn.
                page("c6-2", MVCalendarAnswerFixtureBackend.planningKey(now: CalendarFixtures.now, calendar: .current)),
                page("c6-3", event(MVCalendarFixtureBackend.trainObjectId)),
                page("c6-4", event(CalendarContactsFixtureCorpus.cancelledObjectId)),
                page("c6-5", event(MVCalendarFixtureBackend.familyDinnerObjectId)),
                page("c6-6", event(MVCalendarFixtureBackend.trainObjectId)),
                // The same page on a phone whose Event reminders are off: the grey line with Turn on.
                page("c6-6-phone-off", event(MVCalendarFixtureBackend.trainObjectId)),
                page("c6-queued", refusedQueuedEvent()),
                page("c6-deleted", event(CalendarContactsFixtureCorpus.nextObjectId)),
                // Ada's change and her cancellation by mail, each waiting in the invitations list.
                page("c6-held-change", event(CalendarContactsFixtureCorpus.teamLunchObjectId)),
                page("c6-held-cancellation", event(CalendarContactsFixtureCorpus.teamLunchObjectId)),
                MVScreenshotEntry(
                    id: "c6-loading",
                    destination: .route(.calendarEvent(event(CalendarContactsFixtureCorpus.nextObjectId))),
                    prepare: { _, _ in try? await Task.sleep(for: .milliseconds(400)) }),
                page("c6-no-copy", event(CalendarContactsFixtureCorpus.nextObjectId)),
                page("c6-failed", event(CalendarContactsFixtureCorpus.nextObjectId)),
            ] + CalendarAnsweringScreenshots.entries + CalendarListsScreenshots.entries

        /// An event's page, once its own read has ended (shown, deleted or unavailable).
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

        /// The key of a fixture event as the run's store will read it: dates are relative to the
        /// run, and an occurrence's key carries its start.
        static func event(_ objectId: UUID) -> MVEventKey {
            let now = CalendarFixtures.now
            let events =
                CalendarContactsFixtureCorpus.make(now: now, calendar: .current).events
                + MVCalendarFixtureBackend.pageEvents(now: now, calendar: .current)
            return events.first { $0.objectId == objectId }.map(MVEventKey.init)
                ?? MVEventKey(objectId: objectId.uuidString.lowercased(), recurrenceId: nil)
        }

        private static func refusedQueuedEvent() -> MVEventKey {
            let queued = MVCalendarFixtureBackend.queuedEvents(now: CalendarFixtures.now, calendar: .current)
            return (queued.first { $0.state != .waiting } ?? queued[0]).key
        }

        /// The List as it opens, once every read it started has ended.
        private static func list(_ id: String) -> MVScreenshotEntry {
            MVScreenshotEntry(
                id: id, destination: .route(.calendar),
                prepare: { env, conn in
                    let store = await settled(env, conn)
                    await landed(store)
                })
        }

        /// The tenth of the month `months` ahead.
        @MainActor
        private static func monthAhead(_ store: MVCalendarStore, _ months: Int) -> MVCalendarDay {
            let month = store.today.calendarMonth.adding(months: months)
            return MVCalendarDay(year: month.year, month: month.month, day: 10)
        }

        /// The last Wednesday of the List's last month, near its far edge.
        @MainActor
        private static func edgeDay(_ store: MVCalendarStore) -> MVCalendarDay {
            let last = store.span.last
            let end = MVCalendarDay(
                year: last.year, month: last.month, day: MVCalendarDay.daysIn(year: last.year, month: last.month))
            return end.adding(days: -((end.weekday.rawValue - MVWeekday.wednesday.rawValue + 7) % 7))
        }

        @MainActor
        private static func opened(_ environment: AppEnvironment, _ connection: AppEnvironment.Connection) async
            -> MVCalendarStore
        {
            let store = CalendarStoreHolder.shared.store(for: connection, serverURL: environment.backendURL)
            await store.load()
            // What the screen's own first appearance does; done here so a jump below follows it.
            store.showSelectedDayOnce()
            return store
        }

        @MainActor
        static func settled(_ environment: AppEnvironment, _ connection: AppEnvironment.Connection) async
            -> MVCalendarStore
        {
            let store = await opened(environment, connection)
            await store.settle()
            return store
        }

        /// Until the List has written its jump, plus a turn of the main loop for the rows to lay out.
        @MainActor
        static func landed(_ store: MVCalendarStore) async {
            _ = await poll { store.jump == nil ? true : nil }
            try? await Task.sleep(for: .milliseconds(300))
        }

        /// Up to five seconds, checked every 50 ms.
        @MainActor
        static func poll<Value>(_ probe: @MainActor () -> Value?) async -> Value? {
            for _ in 0..<100 {
                if let value = probe() { return value }
                try? await Task.sleep(for: .milliseconds(50))
            }
            return nil
        }
    }

#endif
