import MailVerdictKit
import SwiftUI

/// The contacts list: the whole address book from the copy on the phone, the contacts last mailed
/// with as a row of faces, group chips above it, the alphabet on the right edge, a search over
/// every field that also finds people from the mail who are not contacts yet, and selecting
/// several to mail, group or delete them.
struct ContactsScreen: View {
    let environment: AppEnvironment
    let connection: AppEnvironment.Connection

    @State private var store: MVContactsStore
    @State private var selection: MVContactsSelection
    @State private var searchText = ""
    @State private var formRequest: ContactFormRequest?

    init(environment: AppEnvironment, connection: AppEnvironment.Connection) {
        self.environment = environment
        self.connection = connection
        let store = ContactsStoreHolder.shared.store(for: connection, serverURL: environment.backendURL)
        _store = State(initialValue: store)
        _selection = State(initialValue: MVContactsSelection(contacts: store))
    }

    var body: some View {
        content
            .navigationTitle(selection.isActive ? selection.title : "Contacts")
            .navigationSubtitle(selection.isActive ? "" : subtitle)
            .navigationBarBackButtonHidden(selection.isActive)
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
            .toolbar { toolbar }
            .modifier(
                ContactsSelectionActions(
                    selection: selection, groups: store.categoryNames,
                    mail: { recipients in
                        guard environment.presentedCompose == nil else { return }
                        environment.presentedCompose = ComposeIntent(kind: .mailto(MailtoLink(to: recipients)))
                    })
            )
            .sheet(item: $formRequest) { request in
                ContactFormScreen(request: request, connection: connection, serverURL: environment.backendURL) {
                    outcome in
                    if case .saved(let contact) = outcome, case .new = request.mode {
                        environment.navigationPath.append(.person(.contact(contact.id)))
                    }
                }
            }
            #if DEBUG
                .onReceive(NotificationCenter.default.publisher(for: ContactsDebugState.openForm)) { note in
                    formRequest = note.object as? ContactFormRequest
                }
                .screenshotReady(route: .contacts, environment: environment, connection: connection)
                .onChange(of: debugSummary, initial: true) {
                    ContactsDebugState.shared.recordBook(
                        count: store.contacts.count, isReading: store.isReading, progress: store.progressLine,
                        failure: store.lastFailure.map { "\($0)" })
                }
            #endif
            .task {
                #if DEBUG
                    ContactsFixtures.activeSelection = selection
                #endif
                await store.load()
            }
            .onChange(of: store.filter) { _, _ in selection.clearOutcome() }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        if selection.isActive {
            ToolbarItem(placement: .topBarLeading) {
                Button(selection.allShownSelected ? "Deselect all" : "Select all") {
                    if selection.allShownSelected { selection.begin() } else { selection.selectAll() }
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button("Done") { selection.end() }.fontWeight(.semibold)
            }
        } else {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button {
                        formRequest = ContactFormRequest(mode: .new(prefill: MVContactForm()))
                    } label: {
                        Label("New Contact", systemImage: "person.badge.plus")
                    }
                    .disabled(store.writableAddressbooks.isEmpty)
                    Button {
                        selection.begin()
                    } label: {
                        Label("Select", systemImage: "checkmark.circle")
                    }
                    .disabled(store.contacts.isEmpty)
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
            ContactsListView(
                store: store, selection: selection,
                actions: ContactsListController.Actions(
                    open: open, add: add, beginSelection: { id in selection.begin(with: id) },
                    openContact: { id in environment.navigationPath.append(.person(.contact(id))) })
            )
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
            if let outcome = selection.outcome {
                Text(outcome)
                    .font(.footnote)
                    .foregroundStyle(MVPalette.destructive)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 4)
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
            Button {
                formRequest = ContactFormRequest(mode: .new(prefill: MVContactForm()))
            } label: {
                Label("Add a contact", systemImage: "person.badge.plus")
            }
            .buttonStyle(.borderedProminent)
            .disabled(store.writableAddressbooks.isEmpty)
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

    /// Add on someone from the mail: a new contact with their name split and their address.
    private var add: (MVContactsItem) -> Void {
        { item in
            guard case .recent(let email) = item else { return }
            let hit = store.recentHit(email)
            formRequest = ContactFormRequest(
                mode: .new(prefill: .newContact(name: hit?.name, email: hit?.email ?? email, addressbookId: nil)))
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

/// Select mode's bar and questions: Mail to everyone selected, Add to group, Delete with its
/// question. Kept apart from the screen's body so its presentation modifiers stay few.
private struct ContactsSelectionActions: ViewModifier {
    let selection: MVContactsSelection
    let groups: [String]
    let mail: ([String]) -> Void
    @State private var askDelete = false
    @State private var pickGroup = false

    func body(content: Content) -> some View {
        content
            .toolbar {
                if selection.isActive {
                    ToolbarItemGroup(placement: .bottomBar) {
                        let recipients = selection.mailRecipients
                        Button {
                            mail(recipients)
                        } label: {
                            Label(recipients.isEmpty ? "Mail" : "Mail \(recipients.count)", systemImage: "envelope")
                                .labelStyle(.titleAndIcon)
                        }
                        .disabled(recipients.isEmpty || selection.isWorking)
                        Spacer()
                        Button {
                            pickGroup = true
                        } label: {
                            Label("Add to group", systemImage: "tag").labelStyle(.titleAndIcon)
                        }
                        .disabled(selection.selected.isEmpty || selection.isWorking)
                        Spacer()
                        Button(role: .destructive) {
                            askDelete = true
                        } label: {
                            Label("Delete", systemImage: "trash").labelStyle(.titleAndIcon)
                        }
                        .tint(MVPalette.destructive)
                        .disabled(selection.selected.isEmpty || selection.isWorking)
                    }
                }
            }
            .confirmationDialog(
                selection.deleteQuestion.title, isPresented: $askDelete, titleVisibility: .visible
            ) {
                Button(selection.deleteQuestion.confirm, role: .destructive) {
                    Task { await selection.deleteSelected() }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(selection.deleteQuestion.message)
            }
            .sheet(isPresented: $pickGroup) {
                ContactGroupPicker(groups: groups) { group in
                    Task { await selection.addSelected(toGroup: group) }
                }
            }
    }
}
