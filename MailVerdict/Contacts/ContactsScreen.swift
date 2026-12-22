import MailVerdictKit
import SwiftUI

/// The contacts list: the whole address book from the copy on the phone, group chips above it,
/// the alphabet on the right edge, and a search over every field that also finds people from the
/// mail who are not contacts yet.
struct ContactsScreen: View {
    let environment: AppEnvironment
    let connection: AppEnvironment.Connection

    @State private var store: MVContactsStore
    @State private var searchText = ""

    init(environment: AppEnvironment, connection: AppEnvironment.Connection) {
        self.environment = environment
        self.connection = connection
        _store = State(
            initialValue: ContactsStoreHolder.shared.store(for: connection, serverURL: environment.backendURL))
    }

    var body: some View {
        content
            .navigationTitle("Contacts")
            .navigationSubtitle(subtitle)
            .safeAreaInset(edge: .top, spacing: 0) { topBar }
            .overlay(alignment: .top) {
                if let notice = MVOfflineNotice.make(reachability: connection.reachability, savedAt: store.savedCopyAt)
                {
                    OfflineCapsule(notice: notice)
                }
            }
            .searchable(
                text: $searchText, placement: .navigationBarDrawer(displayMode: .always),
                prompt: "Name, mail, phone, company, notes"
            )
            .onChange(of: searchText) { _, text in store.setQuery(text) }
            .onChange(of: store.query, initial: true) { _, query in
                if query != searchText { searchText = query }
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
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
            #if DEBUG
                .screenshotReady(route: .contacts, environment: environment, connection: connection)
                .onChange(of: debugSummary, initial: true) {
                    ContactsDebugState.shared.recordBook(
                        count: store.contacts.count, isReading: store.isReading, progress: store.progressLine,
                        failure: store.lastFailure.map { "\($0)" })
                }
            #endif
            .task { await store.load() }
    }

    /// "318 contacts", or how far the first read has come.
    private var subtitle: String {
        if let progress = store.progressLine { return progress }
        guard store.completedAt != nil || !store.contacts.isEmpty else { return "" }
        return store.contacts.count == 1 ? "1 contact" : "\(store.contacts.count) contacts"
    }

    #if DEBUG
        private var debugSummary: String {
            "\(store.contacts.count) \(store.isReading) \(store.progressLine ?? "") \(String(describing: store.lastFailure))"
        }
    #endif

    @ViewBuilder
    private var content: some View {
        if !store.contacts.isEmpty || (store.isSearching && !store.sections.isEmpty) {
            // One list for browsing and searching, so it keeps where the reader was in each.
            ContactsListView(store: store, actions: ContactsListController.Actions(open: open, add: nil))
                .overlay {
                    if store.isSearching && store.sections.isEmpty {
                        ContentUnavailableView.search(text: searchText)
                    }
                }
        } else if store.isEmptyBook {
            emptyBook
        } else if let failure = store.lastFailure, !store.isReading {
            failureState(failure)
        } else {
            ProgressView(store.progressLine ?? "Fetching contacts…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    /// The chips, and under them the one quiet line a failed read leaves over a list still shown.
    @ViewBuilder
    private var topBar: some View {
        VStack(spacing: 0) {
            if !store.isSearching, store.chips.count > 1 {
                ContactsChipsBar(chips: store.chips, selected: store.filter) { filter in
                    Task { await store.setFilter(filter) }
                }
            }
            if let line = store.refreshFailureLine ?? store.groupFailure {
                HStack(spacing: 6) {
                    Text(line)
                    Button("Retry") { Task { await store.refresh() } }
                }
                .font(.footnote)
                .foregroundStyle(.secondary)
                .padding(.vertical, 4)
            }
        }
        .background(.bar)
    }

    private var emptyBook: some View {
        ContentUnavailableView {
            Label("No contacts yet", systemImage: "person.2")
        } description: {
            Text(store.emptyBookText)
        } actions: {
            // Greyed: the app has no contact form to open.
            Button {
            } label: {
                Label("Add a contact", systemImage: "person.badge.plus")
            }
            .buttonStyle(.borderedProminent)
            .disabled(true)
        }
    }

    @ViewBuilder
    private func failureState(_ failure: MVContactsStore.Failure) -> some View {
        switch failure {
        case .unreachable:
            ContentUnavailableView {
                Label("Contacts are not on this phone yet", systemImage: MVSymbols.offline)
            } description: {
                Text("They load when the server can be reached.")
            } actions: {
                Button("Try Again") { Task { await store.refresh() } }
            }
        case .failed(let message):
            ErrorStateView(message: message) { Task { await store.refresh() } }
        }
    }

    private func open(_ item: MVContactsItem) {
        switch item {
        case .contact(let id):
            environment.navigationPath.append(.person(.contact(id)))
        case .recent(let email):
            let hit = store.recentHit(email)
            environment.navigationPath.append(.person(.address(email: hit?.email ?? email, name: hit?.name)))
        }
    }
}

/// All, each group with its count, and the address books when there are several. A group card of
/// the server carries a lock: it narrows the list but cannot be changed here.
struct ContactsChipsBar: View {
    let chips: [MVContactsChip]
    let selected: MVContactsFilter
    let choose: (MVContactsFilter) -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(chips) { chip in
                    Button {
                        choose(chip.filter)
                    } label: {
                        HStack(spacing: 4) {
                            if chip.isLocked { Image(systemName: "lock.fill").font(.caption2) }
                            Text(chip.title)
                            if let count = chip.count { Text("\(count)").foregroundStyle(.secondary) }
                        }
                        .font(.subheadline.weight(.medium))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .foregroundStyle(chip.filter == selected ? MVPalette.tint : .primary)
                        .background(
                            Capsule().fill(
                                chip.filter == selected
                                    ? MVPalette.tint.opacity(0.15) : Color(uiColor: .secondarySystemFill)))
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(chip.filter == selected ? .isSelected : [])
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        }
    }
}
