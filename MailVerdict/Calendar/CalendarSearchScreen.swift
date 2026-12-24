import MailVerdictKit
import SwiftUI

/// Searching events: a field on top, the hits under it, upcoming before past, the searched words
/// marked and the line saying where a hit matched when that is not its title. Lines above the hits
/// say what the result may lack: the server ran out of time, or offline only the months on the
/// phone were searched. A person's next birthday is among the upcoming hits and opens the person.
/// While new words are searched over the hits of the old ones, a thin line runs along the top of
/// the list and the old hits are faded; nothing changes height. Before two characters, the last
/// five searches. Pages of thirty are read as the end comes into view; a new search goes back to
/// the top of the list.
struct CalendarSearchScreen: View {
    let environment: AppEnvironment
    let connection: AppEnvironment.Connection

    @State private var store: MVEventSearchStore
    @State private var calendarStore: MVCalendarStore
    @State private var text = ""
    @FocusState private var focused: Bool
    /// The date column's width for these hits at the text size in use: the widest of its texts.
    @State private var columnWidth: CGFloat = 0
    /// The address book Birthdays are drawn from, followed while the screen shows.
    @State private var contacts: MVContactsStore?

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
            // The Birthdays search finds are drawn from the contacts on the phone, wherever search
            // was opened from.
            .task { await feedBirthdays() }
            .onChange(of: contacts?.contacts) { _, latest in
                if let latest { calendarStore.setBirthdays(from: latest) }
            }
            #if DEBUG
                .screenshotReady(route: .calendarSearch, environment: environment, connection: connection)
            #endif
    }

    private func feedBirthdays() async {
        let book = ContactsStoreHolder.shared.store(for: connection, serverURL: environment.backendURL)
        contacts = book
        await calendarStore.feedBirthdays(from: book)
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

    /// One list for the last searches and for the hits, so the field above it keeps its focus and
    /// every typed letter: the scroll view under the field is never replaced, and only a drag
    /// lowers the keyboard (a list swapped in, or moved by the keyboard's own inset, took the field's
    /// focus mid-word). A new search goes back to the list's top.
    private var content: some View {
        ScrollViewReader { proxy in
            List {
                Color.clear.frame(height: 0)
                    .listRowInsets(EdgeInsets())
                    .listRowSeparator(.hidden)
                    .id(Self.top)
                if store.showsRecent {
                    recentSection
                } else {
                    CalendarSearchLines(store: store, clock: calendarStore.clock, today: calendarStore.today)
                    hitsSection("Upcoming", sections.upcoming, complete: store.isComplete)
                    hitsSection("Past", sections.past, complete: store.isComplete)
                    listEnd
                }
            }
            .listStyle(.plain)
            .scrollDismissesKeyboard(.interactively)
            .opacity(!store.showsRecent && searchingOverHits ? 0.45 : 1)
            .overlay(alignment: .top) {
                if !store.showsRecent, searchingOverHits { CalendarSearchingLine() }
            }
            .overlay {
                if store.showsRecent { recentEmptyState } else { emptyState }
            }
            .background {
                CalendarSearchColumnMeasure(texts: MVEventSearchList.columnTexts(sections), width: $columnWidth)
            }
            .onChange(of: store.searchedQuery) { _, _ in proxy.scrollTo(Self.top, anchor: .top) }
        }
    }

    private static let top = "top"

    @ViewBuilder
    private var recentSection: some View {
        if !store.recent.isEmpty {
            Section {
                ForEach(store.recent, id: \.self) { query in
                    Button {
                        text = query
                        Task { await store.submit(query) }
                    } label: {
                        Label(query, systemImage: "clock.arrow.circlepath").foregroundStyle(.primary)
                    }
                }
            } header: {
                recentHeader
            }
        }
    }

    @ViewBuilder
    private var recentEmptyState: some View {
        if store.recent.isEmpty {
            ContentUnavailableView(
                "Search every calendar", systemImage: "magnifyingglass",
                description: Text("Titles, places, notes and guests, in every year."))
        }
    }

    private var recentHeader: some View {
        HStack {
            Text("Recent searches")
            Spacer(minLength: 8)
            Button("Clear") { store.clearRecent() }
                .font(.subheadline)
                .textCase(nil)
        }
    }

    private var sections: MVEventSearchSections {
        MVEventSearchList.sections(
            store.hits, query: store.searchedQuery ?? store.query, calendars: calendarStore.calendars,
            now: calendarStore.now, clock: calendarStore.clock, birthdays: store.birthdays,
            birthdaysHidden: !calendarStore.showsBirthdays)
    }

    /// New words are being searched while the old words' hits are on screen.
    private var searchingOverHits: Bool {
        store.isSearching && !(store.hits.isEmpty && store.birthdays.isEmpty)
    }

    /// The next page while there is one; where one could not be read, why, with Try again for
    /// that page, where the person scrolled to.
    @ViewBuilder
    private var listEnd: some View {
        if let failure = store.moreFailure {
            CalendarLine(
                symbol: "exclamationmark.triangle", tint: MVPalette.calendarWaits,
                background: MVPalette.calendarWaits.opacity(0.12), bold: "The rest could not be read.",
                text: "\(failure). The hits above are all this list holds.",
                action: ("Try again", { Task { await store.loadMore() } })
            )
            .listRowInsets(EdgeInsets())
            .listRowSeparator(.hidden)
        } else if store.nextCursor != nil {
            ProgressView()
                .frame(maxWidth: .infinity)
                .onAppear { Task { await store.loadMore() } }
        }
    }

    @ViewBuilder
    private func hitsSection(_ title: String, _ rows: [MVEventSearchRow], complete: Bool) -> some View {
        if !rows.isEmpty {
            Section {
                ForEach(rows) { row in
                    Button {
                        store.opened()
                        environment.navigationPath.append(calendarStore.destination(for: row.key))
                    } label: {
                        CalendarSearchRowView(row: row, columnWidth: columnWidth)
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
        if store.showsNoHits, let searched = store.searchedQuery {
            if case .phone = store.source {
                // Not a spelling matter: only the saved months were looked through.
                ContentUnavailableView(
                    "Nothing in the saved months", systemImage: MVSymbols.offline,
                    description: Text("“\(searched)” may still be in other months. Search again once online."))
            } else {
                ContentUnavailableView.search(text: searched)
            }
        } else if store.hits.isEmpty, store.birthdays.isEmpty, store.isSearching {
            ProgressView()
        }
    }
}

/// A thin line running along the top of the list while a search is under way over hits already
/// shown: laid over the list, so nothing moves.
struct CalendarSearchingLine: View {
    @State private var running = false

    var body: some View {
        GeometryReader { geometry in
            Capsule()
                .fill(MVPalette.tint)
                .frame(width: geometry.size.width * 0.3, height: 2)
                .offset(x: running ? geometry.size.width : -geometry.size.width * 0.3)
        }
        .frame(height: 2)
        .clipped()
        .onAppear {
            withAnimation(.linear(duration: 1).repeatForever(autoreverses: false)) { running = true }
        }
        .accessibilityElement()
        .accessibilityLabel("Searching")
    }
}

/// What the result may lack, above the hits, each only while true: the server ran out of time;
/// offline, only the saved months were searched; the server has no event search; it failed.
struct CalendarSearchLines: View {
    let store: MVEventSearchStore
    let clock: MVCalendarClock
    let today: MVCalendarDay

    /// One tinted card, the calendar's own "Could not refresh" line, with its action in it.
    var body: some View {
        if let line {
            CalendarLine(
                symbol: line.symbol, tint: line.warns ? MVPalette.calendarWaits : .secondary,
                background: line.warns
                    ? MVPalette.calendarWaits.opacity(0.12) : Color(uiColor: .secondarySystemFill),
                bold: line.bold, text: line.text, action: action(line.action)
            )
            .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 2, trailing: 0))
            .listRowSeparator(.hidden)
        }
    }

    private func action(_ title: String?) -> (String, () -> Void)? {
        guard let title else { return nil }
        let store = store
        return (title, { Task { await store.submit() } })
    }

    private var line: (bold: String, text: String?, symbol: String, warns: Bool, action: String?)? {
        if store.isUnsupported {
            return ("Searching events needs a newer MailVerdict server.", nil, "info.circle", false, nil)
        }
        if let failure = store.failure {
            return ("Could not search.", failure, "exclamationmark.triangle", true, "Try again")
        }
        if case .phone(let saved) = store.source {
            let when = saved.map { " (saved \(clock.savedTime($0, today: today)))" } ?? ""
            return (
                "Offline: only the months this phone has saved\(when) were searched.",
                "Events in other months are not listed.", MVSymbols.offline, false, "Search again"
            )
        }
        if store.truncated {
            return (
                "The search ran out of time: some events may be missing.", "A longer word searches faster.",
                "exclamationmark.triangle", true, "Search again"
            )
        }
        return nil
    }
}

/// The date column's width: its texts laid out unseen in the column's fonts, the widest one read.
struct CalendarSearchColumnMeasure: View {
    let texts: (days: [String], seconds: [String])
    @Binding var width: CGFloat

    var body: some View {
        VStack(alignment: .trailing, spacing: 0) {
            ForEach(texts.days, id: \.self) { Text($0).font(CalendarSearchRowView.dayFont) }
            ForEach(texts.seconds, id: \.self) { Text($0).font(CalendarSearchRowView.secondFont) }
        }
        .fixedSize()
        .hidden()
        .accessibilityHidden(true)
        .onGeometryChange(for: CGFloat.self) {
            $0.size.width
        } action: {
            width = ceil($0)
        }
    }
}

/// One hit: day and time on the left in a column as wide on every row, the calendar's bar, the
/// title with the searched words marked, and the line saying where it matched or where it is.
struct CalendarSearchRowView: View {
    static var dayFont: Font { .subheadline.weight(.semibold) }
    static var secondFont: Font { .subheadline }

    let row: MVEventSearchRow
    let columnWidth: CGFloat
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .trailing, spacing: 2) {
                Text(row.dayText).font(Self.dayFont)
                Text(row.secondText).font(Self.secondFont).foregroundStyle(.secondary)
            }
            .fixedSize()
            .frame(width: max(columnWidth, 1), alignment: .trailing)
            RoundedRectangle(cornerRadius: 2)
                .fill(MVPalette.calendarColor(hex: row.colorHex))
                .frame(width: 4)
            VStack(alignment: .leading, spacing: 3) {
                titleLine
                ForEach(Array(row.details.enumerated()), id: \.offset) { _, detail in
                    detailLine(detail)
                }
                if let hidden = row.hiddenLine {
                    Text("\(Image(systemName: "eye.slash")) \(hidden)")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .opacity(row.isPast ? 0.6 : 1)
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }

    /// The symbol and the words as one text, so at large sizes the words wrap under the symbol
    /// across the whole width instead of in a narrow column beside it; more lines there.
    private func detailLine(_ detail: MVEventSearchRow.Detail) -> some View {
        Text("\(Image(systemName: detail.symbol)) \(Self.marked(detail.text))")
            .lineLimit(dynamicTypeSize.isAccessibilitySize ? 4 : 2)
            .font(.subheadline)
            .foregroundStyle(.secondary)
    }

    /// The pill beside the title while the title fits on its line whole; under it otherwise, so a
    /// title never breaks inside a word to make room for it.
    @ViewBuilder
    private var titleLine: some View {
        let title = Text(Self.marked(row.title)).font(.headline).strikethrough(row.isStruck)
        if let pill = row.pill {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline) {
                    title.fixedSize()
                    Spacer(minLength: 4)
                    pillView(pill)
                }
                VStack(alignment: .leading, spacing: 3) {
                    title.fixedSize(horizontal: false, vertical: true)
                    pillView(pill)
                }
            }
        } else {
            title.fixedSize(horizontal: false, vertical: true)
        }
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
            case "c9-6", "c9-6-truncated", "c9-6-offline", "c9-6-page-failed": return "dentist"
            case "c9-6-none": return "piano"
            case "c9-6-birthday": return "clara"
            default: return nil
            }
        }
    }

#endif
