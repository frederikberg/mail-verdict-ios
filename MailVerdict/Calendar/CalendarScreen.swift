import MailVerdictKit
import SwiftUI

/// The calendar's main screen in its List view: the month and the two menus on top, the week
/// strip (or the month strip) under them, the lines that say what waits or what failed, and the
/// List of days from the copy on the phone. The offline capsule and the Today pill share the slot
/// at the bottom. Nothing above the List depends on where the reader is: what belongs to one month
/// (not saved, incomplete) is a row of the List at that month, and the open month always has six
/// weeks, so scrolling never changes the List's height under the finger. In a short window (a
/// phone on its side) only the bar's row stands above the content (`MVCalendarChrome`): the title
/// small in it, the way back from a drilled-down day at its leading end.
struct CalendarScreen: View {
    let environment: AppEnvironment
    let connection: AppEnvironment.Connection

    @State private var store: MVCalendarStore
    @State private var showsMonth = false
    @State private var today: MVTodayDirection = .inView
    @State private var topMonth: MVCalendarMonth?
    /// The List is at its end with the selected day's row in view.
    @State private var selectedAtEnd = false
    /// The month the month view shows, which the bar's title names on a short window.
    @State private var monthViewMonth: MVCalendarMonth?
    @State private var slotHeight: CGFloat = 0
    /// What covers the List's bottom edge from the outside: the home indicator, and the bar's
    /// row while the bar shows.
    @State private var bottomSafeArea: CGFloat = 0
    @State private var editing = CalendarEditing.shared
    @State private var manage: MVCalendarManageStore
    @State private var showsCalendars = false
    @Environment(\.scenePhase) private var scenePhase

    init(environment: AppEnvironment, connection: AppEnvironment.Connection) {
        self.environment = environment
        self.connection = connection
        let store = CalendarStoreHolder.shared.store(for: connection, serverURL: environment.backendURL)
        _store = State(initialValue: store)
        _manage = State(
            initialValue: MVCalendarManageStore(calendarStore: store, backend: CalendarWrites.backend(connection)))
        #if DEBUG
            _showsMonth = State(initialValue: MVFixtureLaunch.targetScreenId() == "c2-1")
            let calendarsIds: Set<String> = ["c8-1", "c8-1-refused"]
            _showsCalendars = State(
                initialValue: MVFixtureLaunch.targetScreenId().map { calendarsIds.contains($0) } ?? false)
        #endif
    }

    /// Which view shows: the List here, the others in `CalendarTimeViews`.
    private var views: MVCalendarViewChoice { CalendarViewsHolder.shared.choice }

    private var chrome: MVCalendarChrome {
        MVCalendarChrome(view: views.current, isShort: environment.shell.isShortWindow)
    }

    var body: some View {
        Group {
            if views.current == .list {
                VStack(spacing: 0) {
                    if !chrome.titleInBar {
                        CalendarMonthHeader(title: store.title(of: monthInView), isOpen: showsMonth, back: back) {
                            showsMonth.toggle()
                        }
                    }
                    if chrome.showsStrip(monthOpen: showsMonth) {
                        CalendarStripView(store: store, showsMonth: $showsMonth) {
                            environment.navigationPath.append(store.destination(for: $0))
                        }
                    }
                    lines
                    Divider()
                    content
                }
            } else {
                CalendarTimeViews(
                    environment: environment, connection: connection, store: store, choice: views, chrome: chrome,
                    slotHeight: slotHeight, today: $today, monthInView: $monthViewMonth
                ) { lines }
            }
        }
        .overlay(alignment: .bottom) { slot }
        .navigationTitle(titleText)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { toolbar }
        .modifier(
            CalendarScreenExtras(
                store: store, manage: manage, environment: environment, connection: connection,
                showsCalendars: $showsCalendars)
        )
        .modifier(CalendarReminderQuestion(environment: environment))
        #if DEBUG
            .screenshotReady(route: .calendar, environment: environment, connection: connection)
        #endif
        .task {
            await store.load()
            store.showSelectedDayOnce()
        }
        .task {
            while !Task.isCancelled {
                store.tick()
                try? await Task.sleep(for: .seconds(15))
            }
        }
        .onChange(of: scenePhase) { _, phase in
            // Back in front after the night: the clock is read at once, not at the next tick.
            if phase == .active { store.tick() }
        }
        .onChange(of: environment.shell.request, initial: true) { _, request in
            // The Calendar tab tapped again: back to today. The bar's + and the New Event shortcut
            // open the quick sheet on the selected day; a shortcut's request can be waiting from
            // before the screen first showed. The bar's search opens event search.
            guard let request, request.area == .calendar else { return }
            environment.shell.finish(request)
            if request.kind == .returnToTop { store.goToToday() }
            if request.kind == .create { newEvent() }
            if request.kind == .search { environment.navigationPath.append(.calendarSearch) }
        }
    }

    /// The way back from a day opened in Month.
    private var back: CalendarDrillBack? {
        guard let title = views.backTitle else { return nil }
        return CalendarDrillBack(title: title) { views.back(store: store) }
    }

    /// The quick sheet, on the day selected in the strip.
    private func newEvent() {
        editing.openQuick(
            MVQuickEventStore.Context(day: store.selectedDay), connection: connection,
            serverURL: environment.backendURL)
    }

    /// The title in the bar's row on a short window: the month in view, or in Day the day.
    private var barTitle: String {
        let month: MVCalendarMonth
        switch views.current {
        case .list: month = monthInView
        case .month: month = monthViewMonth ?? store.selectedDay.calendarMonth
        default: month = store.selectedDay.calendarMonth
        }
        return chrome.barTitle(month: month, selectedDay: store.selectedDay, today: store.today)
    }

    private var titleText: String {
        let title = store.title(of: monthInView)
        return [title.month, title.year].compactMap { $0 }.joined(separator: " ")
    }

    /// The month in view, which the title names: the List's top row's, or the selected day's
    /// while the List has not reported one or the day's month is not known
    /// (`MVCalendarStore.listMonthInView`).
    private var monthInView: MVCalendarMonth {
        store.listMonthInView(top: topMonth, selectedShownAtEnd: selectedAtEnd)
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        // The month is drawn large under the bar (`CalendarMonthHeader`); the bar's own title stays
        // empty so it is not said twice, and still names the screen for the page pushed above it.
        // On a short window the title stands small in the bar's row instead.
        ToolbarItem(placement: .principal) {
            if chrome.titleInBar {
                Text(barTitle)
                    .font(.headline)
                    .lineLimit(1)
                    .accessibilityAddTraits(.isHeader)
            } else {
                Color.clear.frame(width: 1, height: 1).accessibilityHidden(true)
            }
        }
        if chrome.titleInBar, let back {
            ToolbarItem(placement: .topBarLeading) {
                Button(action: back.action) {
                    Label(back.title, systemImage: "chevron.left").labelStyle(.titleAndIcon)
                }
                .accessibilityLabel("Back to \(back.title)")
            }
        }
        ToolbarItemGroup(placement: .topBarTrailing) {
            CalendarViewMenu(choice: views, store: store)
            Menu {
                Button {
                    showsCalendars = true
                } label: {
                    Label("Calendars", systemImage: "circle.grid.2x1")
                }
                Button(MVCalendarChrome.invitationsMenuTitle(count: store.invitationCount), systemImage: "envelope") {
                    environment.navigationPath.append(.calendarInvitations)
                }
                Button("Calendar settings", systemImage: "gearshape") {
                    environment.navigationPath.append(.calendarSettings)
                }
                Button {
                    Task { await store.refresh() }
                } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
            } label: {
                Image(systemName: MVSymbols.options)
            }
            .accessibilityLabel("More")
        }
    }

    /// The fixed lines between the strip and the List, each only while it has something to say,
    /// each one line where it can be. None depends on the month in view; when one appears or
    /// leaves while the reader's finger is on the List, the List keeps its rows where they are.
    @ViewBuilder
    private var lines: some View {
        // Above "The calendar could not be loaded" a count of invitations reads as if something
        // had loaded. Drawn with the List's first rows, never above a List still to come.
        if chrome.showsInvitationsLine, store.hasLoadedCopy, store.blockingFailure == nil,
            let invitations = store.invitationsLine
        {
            CalendarInvitationsLine(text: invitations) { environment.navigationPath.append(.calendarInvitations) }
        }
        if store.isFirstSyncRunning {
            CalendarLine(
                symbol: "arrow.triangle.2.circlepath", tint: .secondary,
                background: Color(uiColor: .secondarySystemFill),
                bold: "Fetching your calendars.", text: "Events appear as they arrive.")
        }
        failureLine
    }

    @ViewBuilder
    private var failureLine: some View {
        if let failure = store.refreshFailureLine(for: monthInView) {
            CalendarLine(
                symbol: "exclamationmark.arrow.triangle.2.circlepath", tint: .secondary,
                background: Color(uiColor: .secondarySystemFill), bold: failure, text: nil,
                action: ("Retry", { Task { await store.refresh() } }), actionTrails: true)
        }
    }

    @ViewBuilder
    private var content: some View {
        if let failure = store.blockingFailure {
            CalendarBlockingFailureView(failure: failure) { Task { await store.refresh() } }
        } else if !store.hasLoadedCopy {
            // The copy on the phone is read in a moment: until then an empty page, so the List's
            // first frame is the saved List, not months still to load that the copy then replaces
            // under the reader.
            Color(uiColor: .systemBackground)
        } else {
            // The List runs to the screen's bottom edge, under the home indicator and the bar; its
            // last row scrolls clear of both and of the slot drawn over it. The rows themselves
            // are drawn without a safe area (`CalendarRowCell`), so none is cut down there.
            CalendarListView(store: store, callbacks: listCallbacks, bottomInset: bottomSafeArea + slotHeight)
                .ignoresSafeArea(.container, edges: .bottom)
                .onGeometryChange(for: CGFloat.self) { proxy in
                    proxy.safeAreaInsets.bottom
                } action: { inset in
                    bottomSafeArea = inset
                }
        }
    }

    private var listCallbacks: CalendarListController.Callbacks {
        CalendarListController.Callbacks(
            open: { environment.navigationPath.append(store.destination(for: $0)) },
            retry: { store.retry($0) },
            position: { direction, month, atEnd in
                today = direction
                topMonth = month
                selectedAtEnd = atEnd
            })
    }

    private var showsToday: Bool { today != .inView && store.blockingFailure == nil }

    /// The shared slot: the offline capsule and the Today pill side by side, the capsule in its
    /// short form beside Today, both stepping aside for a toast. It keeps the pill's height while
    /// the pill is away, so the List's bottom inset does not change as today scrolls in and out.
    private var slot: some View {
        ZStack {
            CalendarTodayPill(symbol: nil) {}.hidden()
            ShellSlot(toasts: environment.toasts, todayWanted: showsToday) { besideToday in
                // Under the quick sheet it would show only as a smear behind the sheet's field.
                if editing.quickSheet == nil, let capsule = capsuleText(besideToday: besideToday) {
                    CalendarCapsule(text: capsule)
                }
            } today: {
                CalendarTodayPill(symbol: today.symbol(in: views.current)) { store.goToToday() }
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 12)
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.height
        } action: { height in
            slotHeight = height
        }
    }

    private func capsuleText(besideToday: Bool) -> String? {
        MVCalendarCapsule.text(
            reachability: connection.reachability, serverUnreachable: store.isServerUnreachable,
            savedAt: store.offlineSavedAt(monthInView), waiting: store.waitingCount, besideToday: besideToday,
            clock: store.clock, today: store.today)
    }
}

/// The way back from a day opened in another view: "‹ Week", "‹ Month".
struct CalendarDrillBack {
    let title: String
    let action: () -> Void
}

/// The month in view, large and on the left under the bar, the way the calendar is drawn: a tap
/// opens or closes the month strip. A day opened from another view has the way back before it.
struct CalendarMonthHeader: View {
    let title: (month: String, year: String?)
    let isOpen: Bool
    var back: CalendarDrillBack?
    let toggle: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            if let back { backButton(back) }
            monthButton
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }

    private func backButton(_ back: CalendarDrillBack) -> some View {
        Button(action: back.action) {
            HStack(spacing: 2) {
                Image(systemName: "chevron.left").fontWeight(.semibold)
                Text(back.title)
            }
            .font(.body)
            .lineLimit(1)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(MVPalette.tint)
        .fixedSize()
        .accessibilityLabel("Back to \(back.title)")
    }

    private var monthButton: some View {
        HStack(spacing: 0) {
            Button(action: toggle) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(title.month).font(.largeTitle.weight(.bold))
                    if let year = title.year {
                        Text(year).font(.title2).foregroundStyle(.secondary)
                    }
                    Image(systemName: "chevron.down")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(isOpen ? 180 : 0))
                }
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel([title.month, title.year].compactMap { $0 }.joined(separator: " "))
            .accessibilityHint(isOpen ? "Closes the month" : "Opens the month")
            .accessibilityAddTraits(.isHeader)
        }
    }
}

/// "Today", in the slot at the bottom whenever today is off screen, its arrow pointing where
/// today is (`MVTodayDirection`).
struct CalendarTodayPill: View {
    let symbol: String?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label("Today", systemImage: symbol ?? "chevron.up")
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(.regularMaterial, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .foregroundStyle(MVPalette.tint)
    }
}

/// The offline capsule: dark, opaque and as wide as its words, so it reads as a state, not as a
/// button, and no List text shows through it.
struct CalendarCapsule: View {
    let text: String

    var body: some View {
        Label(text, systemImage: MVSymbols.offline)
            .font(.subheadline.weight(.semibold))
            .lineLimit(2)
            .foregroundStyle(Color(uiColor: .systemBackground))
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(Color(uiColor: .label), in: Capsule())
            .allowsHitTesting(false)
    }
}

/// One fixed line under the strip: a symbol, a bold sentence, an optional second sentence and an
/// optional action.
struct CalendarLine: View {
    let symbol: String
    let tint: Color
    let background: Color
    let bold: String
    let text: String?
    var action: (String, () -> Void)?
    /// The action at the end of the line instead of under it, so a short line stays one line.
    var actionTrails = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: symbol).foregroundStyle(tint)
            VStack(alignment: .leading, spacing: 2) {
                Text(bold).fontWeight(.semibold).foregroundStyle(tint == .secondary ? .primary : tint)
                if let text { Text(text).foregroundStyle(.primary) }
                if !actionTrails { actionButton }
            }
            // Beside a trailing action the words keep their own margin, so a sentence that wraps
            // to two lines never touches the line's edge.
            .padding(.vertical, trailingAction ? 9 : 0)
            Spacer(minLength: 0)
            if actionTrails { actionButton }
        }
        .font(.subheadline)
        .padding(.horizontal, 12)
        .padding(.vertical, trailingAction ? 0 : 9)
        .background(background, in: RoundedRectangle(cornerRadius: 14))
        .padding(.horizontal, 12)
        .padding(.bottom, 6)
    }

    private var trailingAction: Bool { action != nil && actionTrails }

    /// Tinted and at least 44 points high, so it reads as something to press and is easy to hit.
    @ViewBuilder
    private var actionButton: some View {
        if let action {
            Button(action: action.1) {
                Text(action.0)
                    .fontWeight(.semibold)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(MVPalette.tint)
        }
    }
}

/// Nothing is on this phone and the server could not be read: the reason, that nothing is lost,
/// and Try again.
struct CalendarBlockingFailureView: View {
    let failure: MVCalendarStore.Failure
    let retry: () -> Void

    var body: some View {
        ContentUnavailableView {
            Label("The calendar could not be loaded", systemImage: "exclamationmark.triangle")
        } description: {
            Text(description)
        } actions: {
            Button("Try again", action: retry).buttonStyle(.borderedProminent)
        }
    }

    private var description: String {
        switch failure {
        case .unreachable:
            return
                "The server cannot be reached. Nothing of yours is lost; this phone has no saved copy of this month yet."
        case .failed(let message):
            return "\(message) Nothing of yours is lost; this phone has no saved copy of this month yet."
        }
    }
}
