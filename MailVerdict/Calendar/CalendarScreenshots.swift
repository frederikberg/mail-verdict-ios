import Foundation
import MailVerdictKit

#if DEBUG

    /// The calendar screens' screenshot entries, named by the design's screen ids: the List on
    /// today (c1-1; c1-3 is the same screen for the dark sweep), scrolled away from today with the
    /// Today pill (c1-4), the month strip open (c2-1), the set-up page (c9-1), the first sync
    /// (c9-2), offline with a waiting and a refused event (c9-3), nothing saved and the server
    /// failing (c9-4), a month the server could not finish with a free day opened (c9-5), a day
    /// whose month is loading (c9-7), the same offline (c9-8), the end of the List (c9-9); and the
    /// List while its first range loads (c1-loading) and after a refresh failed over the copy
    /// (c1-failed).
    ///
    /// Which server each state meets is chosen when the store is made
    /// (`CalendarFixtures.backendAndStorage`), before the screen's first read.
    enum CalendarScreenshots {
        static let entries: [MVScreenshotEntry] = [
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
            MVScreenshotEntry(id: "c9-1", destination: .route(.calendarSetup)),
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
        ]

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
        private static func settled(_ environment: AppEnvironment, _ connection: AppEnvironment.Connection) async
            -> MVCalendarStore
        {
            let store = await opened(environment, connection)
            await store.settle()
            return store
        }

        /// Until the List has written its jump, plus a turn of the main loop for the rows to lay out.
        @MainActor
        private static func landed(_ store: MVCalendarStore) async {
            _ = await poll { store.jump == nil ? true : nil }
            try? await Task.sleep(for: .milliseconds(300))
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
