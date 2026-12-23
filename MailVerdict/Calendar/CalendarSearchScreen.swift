import MailVerdictKit
import SwiftUI

/// Searching events: a field on top, the hits under it, upcoming before past, the searched words
/// marked and the line saying where a hit matched when that is not its title. Lines above the hits
/// say what the result may lack: the server ran out of time, or offline only the months on the
/// phone were searched. Before two characters, the last five searches. Pages of thirty are read
/// as the end comes into view; a new search is a new list, which starts at the top.
struct CalendarSearchScreen: View {
    let environment: AppEnvironment
    let connection: AppEnvironment.Connection

    @State private var store: MVEventSearchStore
    @State private var calendarStore: MVCalendarStore
    @State private var text = ""
    @FocusState private var focused: Bool

    init(environment: AppEnvironment, connection: AppEnvironment.Connection) {
        self.environment = environment
        self.connection = connection
        let calendar = CalendarStoreHolder.shared.store(for: connection, serverURL: environment.backendURL)
        _calendarStore = State(initialValue: calendar)
        var recents: any MVEventSearchRecents = MVEventSearchRecentsDefaults()
        #if DEBUG
            if MVFixtureLaunch.isEnabled() { recents = MVMemoryEventSearchRecents(["dentist", "standup", "Lisbon"]) }
        #endif
        _store = State(
            initialValue: MVEventSearchStore(
                backend: CalendarListsHolder.shared.searchBackend(connection), calendarStore: calendar,
                recents: recents))
    }

    var body: some View {
        content
            .safeAreaInset(edge: .top, spacing: 0) { field }
            .navigationTitle("Search events")
            .navigationBarTitleDisplayMode(.inline)
            .onChange(of: text) { _, latest in store.queryChanged(latest) }
            .task {
                await calendarStore.load()
                #if DEBUG
                    if let fixture = CalendarSearchFixture.query, store.query != fixture {
                        text = fixture
                        await store.submit(fixture)
                        return
                    }
                #endif
                if store.query.isEmpty { focused = true }
            }
            #if DEBUG
                .screenshotReady(route: .calendarSearch, environment: environment, connection: connection)
            #endif
    }

    private var field: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
            TextField("Title, place, notes or a guest", text: $text)
                .focused($focused)
                .submitLabel(.search)
                .autocorrectionDisabled()
                .onSubmit { Task { await store.submit() } }
            if !text.isEmpty {
                Button {
                    text = ""
                    focused = true
                } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear")
            }
        }
        .padding(.horizontal, 12)
        .frame(minHeight: 44)
        .background(Color(uiColor: .secondarySystemFill), in: Capsule())
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(.bar)
    }

    @ViewBuilder
    private var content: some View {
        if store.showsRecent {
            recentList
        } else {
            results.id(store.searchedQuery ?? "")
        }
    }

    private var recentList: some View {
        List {
            if !store.recent.isEmpty {
                Section("Recent searches") {
                    ForEach(store.recent, id: \.self) { query in
                        Button {
                            text = query
                            Task { await store.submit(query) }
                        } label: {
                            Label(query, systemImage: "clock.arrow.circlepath").foregroundStyle(.primary)
                        }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .overlay {
            if store.recent.isEmpty {
                ContentUnavailableView(
                    "Search every calendar", systemImage: "magnifyingglass",
                    description: Text("Titles, places, notes and guests, in every year."))
            }
        }
    }

    private var sections: MVEventSearchSections {
        MVEventSearchList.sections(
            store.hits, query: store.searchedQuery ?? store.query, calendars: calendarStore.calendars,
            now: calendarStore.now, clock: calendarStore.clock)
    }

    private var results: some View {
        let sections = self.sections
        let complete = store.nextCursor == nil
        return List {
            CalendarSearchLines(store: store, clock: calendarStore.clock, today: calendarStore.today)
            hitsSection("Upcoming", sections.upcoming, complete: complete)
            hitsSection("Past", sections.past, complete: complete)
            if store.nextCursor != nil {
                ProgressView()
                    .frame(maxWidth: .infinity)
                    .onAppear { Task { await store.loadMore() } }
            }
        }
        .listStyle(.plain)
        .scrollDismissesKeyboard(.immediately)
        .overlay { emptyState }
    }

    @ViewBuilder
    private func hitsSection(_ title: String, _ rows: [MVEventSearchRow], complete: Bool) -> some View {
        if !rows.isEmpty {
            Section {
                ForEach(rows) { row in
                    Button {
                        store.opened()
                        environment.navigationPath.append(.calendarEvent(row.key))
                    } label: {
                        CalendarSearchRowView(row: row)
                    }
                    .buttonStyle(.plain)
                }
            } header: {
                Text(MVEventSearchList.header(title, count: rows.count, complete: complete))
            }
        }
    }

    @ViewBuilder
    private var emptyState: some View {
        if store.hits.isEmpty, let searched = store.searchedQuery, !store.isSearching, store.failure == nil,
            !store.isUnsupported
        {
            ContentUnavailableView.search(text: searched)
        } else if store.hits.isEmpty, store.isSearching {
            ProgressView()
        }
    }
}

/// What the result may lack, above the hits, each only while true: the server ran out of time;
/// offline, only the saved months were searched; the server has no event search; it failed.
struct CalendarSearchLines: View {
    let store: MVEventSearchStore
    let clock: MVCalendarClock
    let today: MVCalendarDay

    var body: some View {
        if let line {
            Section {
                VStack(alignment: .leading, spacing: 4) {
                    Label(line.text, systemImage: line.symbol)
                        .font(.subheadline)
                        .foregroundStyle(line.warns ? MVPalette.calendarWaits : .secondary)
                    if let action = line.action {
                        Button(action) { Task { await store.submit() } }
                            .font(.subheadline.weight(.semibold))
                            .buttonStyle(.borderless)
                            .frame(minHeight: 44)
                    }
                }
            }
        }
    }

    private var line: (text: String, symbol: String, warns: Bool, action: String?)? {
        if store.isUnsupported {
            return ("Searching events needs a newer MailVerdict server.", "info.circle", false, nil)
        }
        if let failure = store.failure {
            return ("Could not search: \(failure)", "exclamationmark.triangle", true, "Try again")
        }
        if case .phone(let saved) = store.source {
            let when = saved.map { " (saved \(clock.savedTime($0, today: today)))" } ?? ""
            return (
                "Offline: only the months this phone has saved\(when) were searched. Events in other months are not listed.",
                MVSymbols.offline, false, "Search again"
            )
        }
        if store.truncated {
            return (
                "The search ran out of time: some events may be missing.", "exclamationmark.triangle", true,
                "Search again"
            )
        }
        return nil
    }
}

/// One hit: day and time on the left, the calendar's bar, the title with the searched words marked,
/// and the line saying where it matched or where it is.
struct CalendarSearchRowView: View {
    let row: MVEventSearchRow

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .trailing, spacing: 2) {
                Text(row.dayText).font(.subheadline.weight(.semibold))
                Text(row.secondText).font(.subheadline).foregroundStyle(.secondary)
            }
            .frame(minWidth: 64, alignment: .trailing)
            RoundedRectangle(cornerRadius: 2)
                .fill(MVPalette.calendarColor(hex: row.colorHex))
                .frame(width: 4)
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline) {
                    Text(Self.marked(row.title)).font(.headline).strikethrough(row.isStruck)
                    Spacer(minLength: 4)
                    if let pill = row.pill { pillView(pill) }
                }
                ForEach(Array(row.details.enumerated()), id: \.offset) { _, detail in
                    Label {
                        Text(Self.marked(detail.text)).lineLimit(2)
                    } icon: {
                        Image(systemName: detail.symbol)
                    }
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                }
                if row.inHiddenCalendar {
                    Label("In a hidden calendar", systemImage: "eye.slash")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .opacity(row.isPast ? 0.6 : 1)
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }

    private func pillView(_ text: String) -> some View {
        let color = row.isRunning ? MVPalette.calendarNow : MVPalette.calendarSoon
        return Text(text)
            .font(.caption.weight(.semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(color.opacity(0.12), in: Capsule())
            .fixedSize()
    }

    /// The searched words on the search highlight, the rest as it is.
    static func marked(_ text: MVMarkedText) -> AttributedString {
        var result = AttributedString()
        for piece in text.pieces {
            var part = AttributedString(piece.text)
            if piece.marked { part.backgroundColor = MVPalette.searchMatch }
            result += part
        }
        return result
    }
}

#if DEBUG

    /// What a fixture run of search has typed.
    enum CalendarSearchFixture {
        static var query: String? {
            switch MVFixtureLaunch.targetScreenId() {
            case "c9-6", "c9-6-truncated", "c9-6-offline": return "dentist"
            case "c9-6-none": return "piano"
            default: return nil
            }
        }
    }

#endif
