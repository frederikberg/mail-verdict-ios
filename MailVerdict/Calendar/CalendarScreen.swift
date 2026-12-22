import MailVerdictKit
import SwiftUI

/// The calendar's main screen in its List view: the month and the two menus on top, the week
/// strip (or the month strip) under them, the lines that say what waits or what is missing, and
/// the List of days from the copy on the phone. The offline capsule and the Today pill share the
/// slot at the bottom.
struct CalendarScreen: View {
    let environment: AppEnvironment
    let connection: AppEnvironment.Connection

    @State private var store: MVCalendarStore
    @State private var showsMonth = false
    @State private var todayVisible = true
    @State private var topMonth: MVCalendarMonth?

    init(environment: AppEnvironment, connection: AppEnvironment.Connection) {
        self.environment = environment
        self.connection = connection
        _store = State(
            initialValue: CalendarStoreHolder.shared.store(for: connection, serverURL: environment.backendURL))
        #if DEBUG
            _showsMonth = State(initialValue: MVFixtureLaunch.targetScreenId() == "c2-1")
        #endif
    }

    var body: some View {
        VStack(spacing: 0) {
            CalendarStripView(store: store, showsMonth: $showsMonth)
            lines
            Divider()
            content
        }
        .overlay(alignment: .bottom) { slot }
        .navigationTitle(titleText)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { toolbar }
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
    }

    private var titleText: String {
        let title = store.title
        return [title.month, title.year].compactMap { $0 }.joined(separator: " ")
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .principal) {
            Button {
                showsMonth.toggle()
            } label: {
                HStack(spacing: 4) {
                    Text(store.title.month).font(.headline)
                    if let year = store.title.year {
                        Text(year).font(.headline).foregroundStyle(.secondary)
                    }
                    Image(systemName: showsMonth ? "chevron.up" : "chevron.down")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(showsMonth ? "\(titleText), close the month" : "\(titleText), open the month")
        }
        ToolbarItemGroup(placement: .topBarTrailing) {
            Menu {
                Button {
                } label: {
                    Label("List", systemImage: "checkmark")
                }
                Button("Day") {}.disabled(true)
                Button("3 Days") {}.disabled(true)
                Button("Week") {}.disabled(true)
                Button("Month") {}.disabled(true)
            } label: {
                Image(systemName: "list.bullet.rectangle")
            }
            .accessibilityLabel("View")
            Menu {
                Button("Calendars") {}.disabled(true)
                Button("Invitations") {}.disabled(true)
                Button("Calendar settings") {}.disabled(true)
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

    /// The fixed lines between the strip and the List, each only while it has something to say.
    @ViewBuilder
    private var lines: some View {
        if store.isFirstSyncRunning {
            CalendarLine(
                symbol: "arrow.triangle.2.circlepath", tint: .secondary,
                background: Color(uiColor: .secondarySystemFill),
                bold: "Fetching your calendars.", text: "Events appear as they arrive; you can use what is here.")
        }
        if let invitations = store.invitationsLine {
            // The invitations list is not built yet: the line counts and opens nothing.
            CalendarLine(
                symbol: "envelope", tint: MVPalette.calendarWaits, background: MVPalette.calendarWaits.opacity(0.12),
                bold: invitations, text: nil)
        }
        let month = topMonth ?? store.selectedDay.calendarMonth
        if let missing = store.truncationLine(for: month) {
            CalendarLine(
                symbol: "exclamationmark.triangle", tint: MVPalette.calendarWaits,
                background: MVPalette.calendarWaits.opacity(0.12), bold: missing,
                text: "The server ran out of time working out repeating events.",
                action: ("Load again", { store.retry(month) }))
        }
        if let failure = store.refreshFailureLine {
            HStack(spacing: 6) {
                Text(failure)
                Button("Retry") { Task { await store.refresh() } }
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
            .padding(.vertical, 4)
        }
    }

    @ViewBuilder
    private var content: some View {
        if let failure = store.blockingFailure {
            CalendarBlockingFailureView(failure: failure) { Task { await store.refresh() } }
        } else {
            CalendarListView(
                store: store,
                callbacks: CalendarListController.Callbacks(
                    open: { environment.navigationPath.append(.calendarEvent($0)) },
                    retry: { store.retry($0) },
                    position: { visible, month in
                        todayVisible = visible
                        topMonth = month
                    }))
        }
    }

    /// The offline capsule and the Today pill side by side; with both, the capsule shortens to its
    /// symbol and the saved time so Today stays.
    private var slot: some View {
        HStack(spacing: 8) {
            if let capsule = capsuleText {
                Label(capsule, systemImage: MVSymbols.offline)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(.regularMaterial, in: Capsule())
                    .allowsHitTesting(false)
            }
            if !todayVisible, store.blockingFailure == nil {
                Button {
                    store.goToToday()
                } label: {
                    Label("Today", systemImage: "chevron.up")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                        .background(.regularMaterial, in: Capsule())
                }
                .buttonStyle(.plain)
                .foregroundStyle(MVPalette.tint)
            }
        }
        .padding(.bottom, 12)
    }

    private var capsuleText: String? {
        MVCalendarCapsule.text(
            notice: MVOfflineNotice.make(reachability: connection.reachability, savedAt: store.savedCopyAt),
            savedAt: store.savedCopyAt, waiting: store.waitingCount,
            besideToday: !todayVisible && store.blockingFailure == nil)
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

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: symbol).foregroundStyle(tint)
            VStack(alignment: .leading, spacing: 2) {
                Text(bold).fontWeight(.semibold).foregroundStyle(tint == .secondary ? .primary : tint)
                if let text { Text(text).foregroundStyle(.primary) }
                if let action {
                    Button(action.0, action: action.1).fontWeight(.semibold)
                }
            }
            Spacer(minLength: 0)
        }
        .font(.subheadline)
        .padding(12)
        .background(background, in: RoundedRectangle(cornerRadius: 14))
        .padding(.horizontal, 12)
        .padding(.bottom, 8)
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
