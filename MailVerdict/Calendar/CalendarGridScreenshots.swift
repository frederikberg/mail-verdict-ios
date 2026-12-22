import Foundation
import MailVerdictKit

#if DEBUG

    /// The time grids' and the month view's screenshot entries, named by the design's screen ids:
    /// the month view (c2-2), the view menu (c2-4: a fixture cannot open a menu, so the screen is
    /// the calendar under it and `/calendar/grid/state` lists the menu with the view ticked), Day on
    /// today (c3-1), the Dentist lifted and dragged to 16:45 (c3-2), the Dentist dropped there with
    /// the Undo toast (c3-3), 3 Days (c3-4) and Week (c3-5). Each opens the calendar, chooses its
    /// view as the view menu would, and waits for the months it shows.
    enum CalendarGridScreenshots {
        static let entries: [MVScreenshotEntry] = [
            view("c2-2", .month),
            view("c2-4", .list),
            view("c3-1", .day),
            MVScreenshotEntry(
                id: "c3-2", destination: .route(.calendar),
                prepare: { env, conn in
                    let store = await settled(env, conn)
                    if let dentist = dentist(store) {
                        CalendarGridFixtures.lifted = MVCalendarDragPreview(
                            key: dentist.id, start: dentist.dtstart.addingTimeInterval(105 * 60),
                            end: dentist.dtend.addingTimeInterval(105 * 60))
                    }
                    await choose(.day, store)
                }),
            MVScreenshotEntry(
                id: "c3-3", destination: .route(.calendar),
                prepare: { env, conn in
                    let store = await settled(env, conn)
                    await choose(.day, store)
                    guard let dentist = dentist(store) else { return }
                    let moves = CalendarViewsHolder.shared.moves(for: store, connection: conn)
                    let outcome = await moves.move(
                        dentist, start: dentist.dtstart.addingTimeInterval(105 * 60),
                        end: dentist.dtend.addingTimeInterval(105 * 60))
                    CalendarMoveToast.show(outcome, moves: moves, toasts: env.toasts)
                    try? await Task.sleep(for: .milliseconds(400))
                }),
            view("c3-4", .threeDays),
            view("c3-5", .week),
        ]

        /// The calendar in `view`, once the months it shows are read.
        private static func view(_ id: String, _ view: MVCalendarView) -> MVScreenshotEntry {
            MVScreenshotEntry(
                id: id, destination: .route(.calendar),
                prepare: { env, conn in
                    let store = await settled(env, conn)
                    await choose(view, store)
                })
        }

        /// The Dentist, today at 15:00: the event the design moves.
        @MainActor
        private static func dentist(_ store: MVCalendarStore) -> EventInstance? {
            store.cache.events.values.first { $0.objectId == CalendarContactsFixtureCorpus.nextObjectId }
        }

        @MainActor
        private static func choose(_ view: MVCalendarView, _ store: MVCalendarStore) async {
            CalendarViewsHolder.shared.choice.select(view, store: store)
            // The grid or the month lays out on the next turns and asks for its months.
            try? await Task.sleep(for: .milliseconds(300))
            await store.settle()
            try? await Task.sleep(for: .milliseconds(500))
        }

        @MainActor
        private static func settled(_ environment: AppEnvironment, _ connection: AppEnvironment.Connection) async
            -> MVCalendarStore
        {
            let store = CalendarStoreHolder.shared.store(for: connection, serverURL: environment.backendURL)
            await store.load()
            store.showSelectedDayOnce()
            await store.settle()
            return store
        }
    }

#endif
