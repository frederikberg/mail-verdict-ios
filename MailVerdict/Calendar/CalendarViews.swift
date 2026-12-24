import MailVerdictKit
import SwiftUI

/// The view choice and the moves of the signed-in connection, kept while the app runs so the
/// screen finds them again: the chosen view is remembered on this phone (a fixture run starts
/// from the List every launch), and a move still being saved survives the screen being rebuilt.
@MainActor
final class CalendarViewsHolder {
    static let shared = CalendarViewsHolder()

    private(set) lazy var choice = MVCalendarViewChoice(defaults: Self.defaults)
    private var moves: MVCalendarMoveStore?
    private weak var movesFor: MVCalendarStore?

    private static var defaults: UserDefaults {
        #if DEBUG
            if MVFixtureLaunch.isEnabled(), let fixture = UserDefaults(suiteName: "fixture-calendar-view") {
                fixture.removePersistentDomain(forName: "fixture-calendar-view")
                return fixture
            }
        #endif
        return .standard
    }

    func moves(for store: MVCalendarStore, connection: AppEnvironment.Connection) -> MVCalendarMoveStore {
        if let moves, movesFor === store { return moves }
        var backend: any MVCalendarMoveBackend = connection.apiClient
        #if DEBUG
            if MVFixtureLaunch.isEnabled() { backend = CalendarGridFixtures.MoveBackend(store: store) }
        #endif
        let made = MVCalendarMoveStore(store: store, backend: backend)
        moves = made
        movesFor = store
        return made
    }
}

/// The view menu: List, Day, 3 Days, Week, Month, each with its own symbol, the one shown ticked;
/// its button names the view shown ("Week ⌄"), so the button says what is on and that it opens a
/// choice.
struct CalendarViewMenu: View {
    let choice: MVCalendarViewChoice
    let store: MVCalendarStore

    var body: some View {
        Menu {
            Picker("View", selection: selection) {
                ForEach(MVCalendarView.allCases) { view in
                    Label(view.title, systemImage: view.symbol).tag(view)
                }
            }
            .pickerStyle(.inline)
        } label: {
            HStack(spacing: 3) {
                Text(choice.current.title)
                Image(systemName: "chevron.down").font(.caption.weight(.semibold))
            }
            .lineLimit(1)
        }
        .accessibilityLabel("View")
        .accessibilityValue(choice.current.title)
        #if DEBUG
            .task(id: choice.current) { CalendarGridDebugState.shared.recordChoice(choice.current) }
        #endif
    }

    private var selection: Binding<MVCalendarView> {
        Binding(get: { choice.current }, set: { choice.select($0, store: store) })
    }
}

/// Day, 3 Days, Week and Month under the calendar's top: the month (in Month the month in view,
/// with no strip to open), the week strip in Day (the month strip in every grid while open), the
/// lines that say what waits, then the grid or the month. The List is the screen's own. On a short
/// window the bar's row names the month or the day, and nothing but the grid's own column headers
/// and all-day area stand above the hours (`MVCalendarChrome`).
struct CalendarTimeViews<Lines: View>: View {
    let environment: AppEnvironment
    let connection: AppEnvironment.Connection
    let store: MVCalendarStore
    let choice: MVCalendarViewChoice
    let chrome: MVCalendarChrome
    /// The height of the slot the screen draws over the bottom.
    let slotHeight: CGFloat
    @Binding var today: MVTodayDirection
    let lines: Lines

    @State private var moves: MVCalendarMoveStore
    @State private var showsMonth = false
    /// The month the month view shows, the screen's, which names it in the bar on a short window.
    @Binding var monthInView: MVCalendarMonth?
    /// What covers the bottom edge from the outside: the home indicator, and the bar's row while
    /// the bar shows; with the slot, the grid's and the month's bottom inset, as the List's.
    @State private var bottomSafeArea: CGFloat = 0
    /// A drop waiting for the one question's answer.
    @State private var asking: CalendarDropQuestion? = CalendarTimeViews.initialQuestion
    /// The event the open question is about, until it is answered.
    @State private var unanswered: MVEventKey?
    /// Told whether the open question's move is made, so the grid scrolls only for one that is.
    @State private var afterAnswer: (@MainActor (Bool) -> Void)?

    init(
        environment: AppEnvironment, connection: AppEnvironment.Connection, store: MVCalendarStore,
        choice: MVCalendarViewChoice, chrome: MVCalendarChrome, slotHeight: CGFloat,
        today: Binding<MVTodayDirection>, monthInView: Binding<MVCalendarMonth?>, @ViewBuilder lines: () -> Lines
    ) {
        self.environment = environment
        self.connection = connection
        self.store = store
        self.choice = choice
        self.chrome = chrome
        self.slotHeight = slotHeight
        _today = today
        _monthInView = monthInView
        self.lines = lines()
        _moves = State(initialValue: CalendarViewsHolder.shared.moves(for: store, connection: connection))
    }

    var body: some View {
        VStack(spacing: 0) {
            if !chrome.titleInBar {
                header
            }
            if chrome.showsStrip(monthOpen: showsMonth) {
                CalendarStripView(store: store, showsMonth: $showsMonth) {
                    environment.navigationPath.append(store.destination(for: $0))
                }
            }
            lines
            if choice.current == .month {
                CalendarWeekdayHeader(store: store)
            }
            Divider()
            content(bottomInset: bottomSafeArea + slotHeight)
                .ignoresSafeArea(.container, edges: .bottom)
                .onGeometryChange(for: CGFloat.self) { proxy in
                    proxy.safeAreaInsets.bottom
                } action: { inset in
                    bottomSafeArea = inset
                }
        }
        .sheet(item: $asking, onDismiss: withdrawUnanswered) { drop in
            EventQuestionSheet(
                question: drop.question,
                onConfirm: { mail, whole in answer(drop, mail: mail, wholeSeries: whole) },
                onCancel: { asking = nil })
        }
    }

    @ViewBuilder
    private var header: some View {
        if choice.current == .month {
            CalendarMonthTitle(title: store.title(of: monthInView ?? store.selectedDay.calendarMonth))
        } else {
            CalendarMonthHeader(title: store.title, isOpen: showsMonth, back: back) {
                showsMonth.toggle()
            }
        }
    }

    /// The way back from a day opened in Week, 3 Days or Month.
    private var back: CalendarDrillBack? {
        guard let title = choice.backTitle else { return nil }
        return CalendarDrillBack(title: title) { choice.back(store: store) }
    }

    #if DEBUG
        /// A screenshot of the question over a grid after a drop: the Design review, of a series
        /// with guests, dropped an hour later.
        @MainActor static var initialQuestion: CalendarDropQuestion? { CalendarGridFixtures.question }
    #else
        static var initialQuestion: CalendarDropQuestion? { nil }
    #endif

    @ViewBuilder
    private func content(bottomInset: CGFloat) -> some View {
        if choice.current == .month {
            CalendarMonthView(
                store: store, callbacks: monthCallbacks, bottomInset: bottomInset, isShort: chrome.isShort)
        } else {
            CalendarGridView(
                store: store, moves: moves, view: choice.current, callbacks: gridCallbacks, bottomInset: bottomInset,
                compactHeaders: chrome.compactDayHeaders
            )
            .id(choice.current)
        }
    }

    private var gridCallbacks: CalendarGridController.Callbacks {
        CalendarGridController.Callbacks(
            open: { environment.navigationPath.append(store.destination(for: $0)) },
            openDay: { choice.open($0, in: .day, store: store) },
            drop: { event, start, end, made in drop(event, start: start, end: end, made: made) },
            refuse: { reason in environment.toasts.show(MVToast(variant: .info, message: reason, duration: 4)) },
            reachability: { connection.reachability },
            create: { day, minute in newEvent(MVQuickEventStore.Context(day: day, minute: minute)) },
            today: { today = $0 })
    }

    private var monthCallbacks: CalendarMonthController.Callbacks {
        CalendarMonthController.Callbacks(
            openDay: { choice.open($0, store: store) },
            create: { day in newEvent(MVQuickEventStore.Context(day: day)) },
            position: { direction, month in
                today = direction
                monthInView = month
            })
    }

    /// The quick sheet, at the day (and time) pressed; nothing exists until its Return.
    private func newEvent(_ context: MVQuickEventStore.Context) {
        CalendarEditing.shared.openQuick(context, connection: connection, serverURL: environment.backendURL)
    }

    /// A drop of an event of a series, or with guests, asks first; any other is saved at once.
    private func drop(_ event: EventInstance, start: Date, end: Date, made: @escaping @MainActor (Bool) -> Void) {
        if let question = moves.question(for: event, start: start, end: end) {
            unanswered = event.id
            afterAnswer = made
            asking = CalendarDropQuestion(event: event, start: start, end: end, question: question)
        } else {
            save(event, start: start, end: end, mail: false, wholeSeries: false)
            made(true)
        }
    }

    private func answer(_ drop: CalendarDropQuestion, mail: Bool, wholeSeries: Bool) {
        unanswered = nil
        asking = nil
        afterAnswer?(true)
        afterAnswer = nil
        let moves = moves
        let toasts = environment.toasts
        Task {
            let outcome = await moves.move(
                drop.event, start: drop.start, end: drop.end, answering: drop.question, mail: mail,
                wholeSeries: wholeSeries)
            CalendarMoveToast.show(outcome, moves: moves, toasts: toasts)
        }
    }

    /// Closed without an answer (Cancel or a swipe down): the event goes back where it was.
    private func withdrawUnanswered() {
        if let key = unanswered { moves.withdraw(key) }
        unanswered = nil
        afterAnswer?(false)
        afterAnswer = nil
    }

    /// Saves the move and says what happened, with Undo while nobody was mailed.
    private func save(_ event: EventInstance, start: Date, end: Date, mail: Bool, wholeSeries: Bool) {
        let moves = moves
        let toasts = environment.toasts
        Task {
            let outcome = await moves.move(event, start: start, end: end, mail: mail, wholeSeries: wholeSeries)
            CalendarMoveToast.show(outcome, moves: moves, toasts: toasts)
        }
    }
}

/// A dropped event and the question its drop asks.
struct CalendarDropQuestion: Identifiable {
    let event: EventInstance
    let start: Date
    let end: Date
    let question: MVEventQuestion

    var id: MVEventKey { event.id }
}

/// The toast after a drop: what happened, and Undo when the move can be taken back. The Undo
/// takes back the move it stands beside, never a later one.
@MainActor
enum CalendarMoveToast {
    static func show(_ outcome: MVCalendarMoveOutcome, moves: MVCalendarMoveStore, toasts: MVToastStore) {
        var undo: (@Sendable () -> Void)?
        if let record = outcome.undo {
            undo = {
                Task { @MainActor in
                    let back = await moves.undo(record)
                    toasts.show(
                        MVToast(
                            variant: back.failed ? .error : .info, message: back.message,
                            duration: back.failed ? 0 : 4))
                }
            }
        }
        // A refused move stays until it is closed; a move done offers its Undo for `MVToast.undoSeconds`.
        toasts.show(
            MVToast(
                variant: outcome.failed ? .error : .info, message: outcome.message,
                duration: outcome.failed ? 0 : MVToast.undoSeconds, actionTitle: undo == nil ? nil : "Undo",
                action: undo))
    }
}

/// The month view's month, large and on the left: in Month the name has no strip to open.
struct CalendarMonthTitle: View {
    let title: (month: String, year: String?)

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(title.month).font(.largeTitle.weight(.bold))
            if let year = title.year {
                Text(year).font(.title2).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.6)
        .frame(minHeight: 44)
        .padding(.horizontal, 16)
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

/// The weekday names over the month view's columns, from the phone's week start.
struct CalendarWeekdayHeader: View {
    let store: MVCalendarStore

    var body: some View {
        let start = MVCalendarMonthIndex.weekStart(of: store.today, firstWeekday: store.clock.firstWeekday)
        HStack(spacing: 0) {
            Color.clear.frame(width: CalendarMonthWeekRow.numberColumn, height: 1)
            ForEach(0..<7, id: \.self) { offset in
                Text(String(start.adding(days: offset).weekday.name.prefix(3)))
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
            }
        }
        .padding(.vertical, 6)
        .dynamicTypeSize(...DynamicTypeSize.large)
        .accessibilityHidden(true)
    }
}
