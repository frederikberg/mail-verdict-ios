import Foundation
import MailVerdictKit
import UIKit

#if DEBUG

    /// The time grids' and the month view's screenshot entries, named by the design's screen ids:
    /// the month view (c2-2), the view menu (c2-4: a fixture cannot open a menu, so the screen is
    /// the calendar under it and `/calendar/grid/state` lists the menu with the view ticked), Day on
    /// today (c3-1), the Dentist lifted and dragged to 16:45 (c3-2), the Dentist dropped there with
    /// the Undo toast (c3-3), 3 Days (c3-4) and Week (c3-5). Beyond the design's ids: Day opened at
    /// 15:00 on the Dentist beside the quarterly planning it overlaps (c3-overlap), the Dentist
    /// lifted in Week with its new times in the hour column (c3-drag-week), the question over Day
    /// after the design review was dropped an hour later (c3-question), a day opened from Week
    /// (c3-drilled, "‹ Week") and from Month (c2-drilled, "‹ Month"), and Month opened on the last day
    /// of this month, whose week ends in the next one (c2-month-end). Today is Clara's birthday
    /// in the corpus, so every view shows one. The all-day area full: the three days of the
    /// corpus' all-day stack (2, 4 and 6 all-day events, one over all three, one over two, a
    /// birthday) in Day on the day of six (c3-allday-day), 3 Days from the day of two
    /// (c3-allday-3days), Week (c3-allday-week), and 3 Days with the area scrolled to its last
    /// lane (c3-allday-scrolled). Day after an event at 21:30 was added from the quick sheet,
    /// the hours moved so it stands an hour below the top (c3-revealed). The phone on its side:
    /// the List (c1-landscape), Day (c3-landscape-day), Week (c3-landscape-week) and Month
    /// (c2-landscape-month); these turn the screen, so they are dispatched on their own. Each
    /// opens the calendar, chooses its view as the view menu would, and waits for the months it
    /// shows.
    enum CalendarGridScreenshots {
        static let entries: [MVScreenshotEntry] = [
            view("c2-2", .month),
            MVScreenshotEntry(
                id: "c2-month-end", destination: .route(.calendar),
                prepare: { env, conn in
                    let store = await settled(env, conn)
                    let month = store.today.calendarMonth
                    store.open(
                        MVCalendarDay(
                            year: month.year, month: month.month,
                            day: MVCalendarDay.daysIn(year: month.year, month: month.month)))
                    await choose(.month, store)
                }),
            view("c2-4", .list),
            view("c3-1", .day),
            MVScreenshotEntry(
                id: "c3-2", destination: .route(.calendar),
                prepare: { env, conn in
                    let store = await settled(env, conn)
                    liftDentist(store)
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
            MVScreenshotEntry(
                id: "c3-overlap", destination: .route(.calendar),
                prepare: { env, conn in
                    let store = await settled(env, conn)
                    CalendarGridFixtures.openingMinute = 15 * 60 + 30
                    await choose(.day, store)
                }),
            MVScreenshotEntry(
                id: "c3-drag-week", destination: .route(.calendar),
                prepare: { env, conn in
                    let store = await settled(env, conn)
                    liftDentist(store)
                    await choose(.week, store)
                }),
            MVScreenshotEntry(
                id: "c3-question", destination: .route(.calendar),
                prepare: { env, conn in
                    let store = await settled(env, conn)
                    let moves = CalendarViewsHolder.shared.moves(for: store, connection: conn)
                    if let review = store.cache.events.values.first(where: {
                        $0.objectId == CalendarContactsFixtureCorpus.designReviewObjectId
                            && MVWallClock($0.dtstart, in: store.clock.timeZone).day == store.today
                    }) {
                        let start = review.dtstart.addingTimeInterval(3600)
                        let end = review.dtend.addingTimeInterval(3600)
                        if let question = moves.question(for: review, start: start, end: end) {
                            CalendarGridFixtures.question = CalendarDropQuestion(
                                event: review, start: start, end: end, question: question)
                        }
                    }
                    await choose(.day, store)
                }),
            MVScreenshotEntry(
                id: "c3-drilled", destination: .route(.calendar),
                prepare: { env, conn in
                    let store = await settled(env, conn)
                    await choose(.week, store)
                    CalendarViewsHolder.shared.choice.open(store.today.adding(days: 1), in: .day, store: store)
                    try? await Task.sleep(for: .milliseconds(300))
                    await store.settle()
                    try? await Task.sleep(for: .milliseconds(500))
                }),
            allDay("c3-allday-day", .day, dayOfStack: 2),
            allDay("c3-allday-3days", .threeDays, dayOfStack: 0),
            allDay("c3-allday-week", .week, dayOfStack: 1),
            allDay("c3-allday-scrolled", .threeDays, dayOfStack: 0, scrolledToEnd: true),
            MVScreenshotEntry(
                id: "c3-revealed", destination: .route(.calendar),
                prepare: { env, conn in
                    let store = await settled(env, conn)
                    await choose(.day, store)
                    CalendarEditing.shared.openQuick(
                        MVQuickEventStore.Context(day: store.today), connection: conn, serverURL: env.backendURL)
                    guard let sheet = CalendarEditing.shared.quickSheet?.store else { return }
                    for _ in 0..<100 where !sheet.isOpen { try? await Task.sleep(for: .milliseconds(50)) }
                    sheet.setLine("Run 21:30")
                    await sheet.add()
                    try? await Task.sleep(for: .milliseconds(700))
                    CalendarEditing.shared.quickSheet = nil
                    for _ in 0..<100 where store.jump != nil { try? await Task.sleep(for: .milliseconds(50)) }
                    try? await Task.sleep(for: .milliseconds(600))
                }),
            onItsSide("c1-landscape", .list),
            onItsSide("c3-landscape-day", .day),
            onItsSide("c3-landscape-week", .week),
            onItsSide("c2-landscape-month", .month),
            MVScreenshotEntry(
                id: "c2-drilled", destination: .route(.calendar),
                prepare: { env, conn in
                    let store = await settled(env, conn)
                    await choose(.month, store)
                    CalendarViewsHolder.shared.choice.open(store.today, in: .list, store: store)
                    try? await Task.sleep(for: .milliseconds(300))
                    await store.settle()
                    try? await Task.sleep(for: .milliseconds(500))
                }),
        ]

        /// `view` on a day of the corpus' all-day stack (`CalendarContactsFixtureCorpus
        /// .allDayStackDay`; the corpus holds it for these ids only), `dayOfStack` days into it.
        private static func allDay(
            _ id: String, _ view: MVCalendarView, dayOfStack: Int, scrolledToEnd: Bool = false
        ) -> MVScreenshotEntry {
            MVScreenshotEntry(
                id: id, destination: .route(.calendar),
                prepare: { env, conn in
                    let store = await settled(env, conn)
                    let first = CalendarContactsFixtureCorpus.allDayStackDay(now: CalendarFixtures.now)
                    CalendarGridFixtures.allDayScrolledToEnd = scrolledToEnd
                    store.open(store.today.adding(days: first + dayOfStack))
                    await choose(view, store)
                })
        }

        /// The Dentist lifted and dragged to 16:45, as the grid opens.
        @MainActor
        private static func liftDentist(_ store: MVCalendarStore) {
            guard let dentist = dentist(store) else { return }
            CalendarGridFixtures.lifted = MVCalendarDragPreview(
                key: dentist.id, start: dentist.dtstart.addingTimeInterval(105 * 60),
                end: dentist.dtend.addingTimeInterval(105 * 60))
        }

        /// The calendar in `view`, once the months it shows are read.
        private static func view(_ id: String, _ view: MVCalendarView) -> MVScreenshotEntry {
            MVScreenshotEntry(
                id: id, destination: .route(.calendar),
                prepare: { env, conn in
                    let store = await settled(env, conn)
                    await choose(view, store)
                })
        }

        /// The calendar in `view` with the phone turned on its side, the way a person holds it.
        private static func onItsSide(_ id: String, _ view: MVCalendarView) -> MVScreenshotEntry {
            MVScreenshotEntry(
                id: id, destination: .route(.calendar),
                prepare: { env, conn in
                    let store = await settled(env, conn)
                    if let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first {
                        scene.requestGeometryUpdate(.iOS(interfaceOrientations: .landscapeRight))
                    }
                    try? await Task.sleep(for: .milliseconds(800))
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
