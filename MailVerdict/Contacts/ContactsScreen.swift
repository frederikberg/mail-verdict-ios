import Combine
import MailVerdictKit
import SwiftUI

/// The contacts list: the whole address book from the copy on the phone, the contacts last mailed
/// with as a row of faces, group chips above it, the alphabet on the right edge, a search over
/// every field that also finds people from the mail who are not contacts yet, and selecting
/// several to mail, group or delete them. What lies over the list (the first read under way,
/// offline, a failed refresh, the outcome of acting on several) sits in one slot at the bottom,
/// never on the chips or rows. The book's size is on the All chip, not under the title: a large
/// title with a line under it is cut at its top wherever the bar has no scroll view to grow with.
struct ContactsScreen: View {
    /// Where the list stands: under the shell's bar as an area's root, pushed (from Settings), or
    /// pushed with its search open by the bar's search.
    enum Placement { case root, pushed, search }

    let environment: AppEnvironment
    let connection: AppEnvironment.Connection
    let placement: Placement

    @State private var store: MVContactsStore
    @State private var selection: MVContactsSelection
    @State private var formRequest: ContactFormRequest?
    @State private var bottomSlotHeight: CGFloat = 0
    /// The screen's bottom safe area under the list: the home indicator, and the shell's bar row
    /// while it shows.
    @State private var bottomSafeArea: CGFloat = 0
    @State private var askDeleteSelected = false
    @State private var pickGroupForSelected = false
    @State private var searchPresented = false
    /// Bumped by the Contacts tab pressed again: the list goes back to its top.
    @State private var topRequest = 0
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    init(environment: AppEnvironment, connection: AppEnvironment.Connection, placement: Placement = .pushed) {
        self.environment = environment
        self.connection = connection
        self.placement = placement
        _searchPresented = State(initialValue: placement == .search)
        let store = ContactsStoreHolder.shared.store(for: connection, serverURL: environment.backendURL)
        _store = State(initialValue: store)
        _selection = State(initialValue: MVContactsSelection(contacts: store))
    }

    var body: some View {
        content
            .navigationTitle(selection.isActive ? selection.title : "Contacts")
            .navigationBarBackButtonHidden(selection.isActive)
            .overlay(alignment: .bottom) {
                bottomSlot.onGeometryChange(for: CGFloat.self) {
                    $0.size.height
                } action: {
                    bottomSlotHeight = $0
                }
            }
            .modifier(
                ContactsSearchField(
                    text: queryBinding, isPresented: $searchPresented, shows: showsSearchField, displayMode: searchMode)
            )
            .toolbar { toolbar }
            .modifier(
                ContactsSelectionActions(
                    selection: selection, groups: store.categoryNames, askDelete: $askDeleteSelected,
                    pickGroup: $pickGroupForSelected, added: announce)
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
                .screenshotReady(
                    route: placement == .search ? .contactsSearch : .contacts, environment: environment,
                    connection: connection
                )
                .onChange(of: debugSummary, initial: true) {
                    ContactsDebugState.shared.recordBook(
                        count: store.contacts.count, isReading: store.isReading, progress: store.progressLine,
                        failure: store.lastFailure.map { "\($0)" })
                }
                .onChange(of: store.query, initial: true) { _, query in ContactsDebugState.shared.recordQuery(query) }
            #endif
            .task {
                #if DEBUG
                    ContactsFixtures.activeSelection = selection
                #endif
                await store.load()
            }
            .onChange(of: store.filter) { _, _ in selection.clearOutcome() }
            .onChange(of: selection.isActive, initial: true) { _, active in
                environment.shell.rootSelectionActive = active
            }
            .onDisappear { environment.shell.rootSelectionActive = false }
            // Initial too: a shortcut asks for the new-contact form before this root first shows.
            .onChange(of: environment.shell.request, initial: true) { _, request in take(request) }
            // Back from the search the root lists the whole book again.
            .onChange(of: environment.navigationPath) { _, path in
                if placement == .root, !path.contains(.contactsSearch), !store.query.isEmpty { store.setQuery("") }
            }
    }

    /// Under the shell's bar the list has no field of its own: the system would stand it at the
    /// screen's bottom and lift the bar above it, so the bar would not stand where it does on the
    /// other roots. The bar's search opens the list with its field (`Route.contactsSearch`), as
    /// Calendar's opens event search.
    private var showsSearchField: Bool {
        placement != .root || !environment.shell.areasAreReachable
    }

    private var searchMode: SearchFieldPlacement.NavigationBarDrawerDisplayMode { .always }

    /// The field reads and writes the store's query itself, never a copy of it. The root and the
    /// pushed search share one store; a copy per screen, mirrored both ways a render apart, would
    /// write an older query back into the field while letters are still arriving. Something else
    /// emptying the query (Back from the search) shows in the field the same way.
    private var queryBinding: Binding<String> {
        Binding(get: { store.query }, set: { store.setQuery($0) })
    }

    /// The bar's search, create and back-to-the-top, while Contacts is the root on show.
    private func take(_ request: MVShellRequest?) {
        guard placement == .root, let request, request.area == .contacts else { return }
        environment.shell.finish(request)
        switch request.kind {
        case .search: environment.navigationPath.append(.contactsSearch)
        case .create:
            // Without an address book to save in, the form is never opened: the reason is said.
            if let refusal = store.newContactRefusal {
                environment.toasts.show(MVToast(variant: .warning, message: refusal, duration: 0))
            } else {
                formRequest = ContactFormRequest(mode: .new(prefill: MVContactForm()))
            }
        case .returnToTop: topRequest += 1
        }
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
                    mailGroupItem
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

    /// "Mail Climbing" first in "…" while a group's chip is chosen: one mail to everyone in it.
    @ViewBuilder
    private var mailGroupItem: some View {
        if let group = store.chosenCategory, !store.mailRecipients(group: group).isEmpty {
            Button {
                mailSelected(store.mailRecipients(group: group))
            } label: {
                Label("Mail \(group)", systemImage: "envelope")
            }
        }
    }

    /// "Added 3 to Family", in the slot for a few seconds, with Undo.
    private func announce(_ addition: MVContactsSelection.GroupAddition) {
        let toasts = environment.toasts
        let selection = selection
        let undo: @Sendable () -> Void = {
            Task { @MainActor in
                // A refusal stays until it is closed, as the person page's do.
                if let failure = await selection.undo(addition) {
                    toasts.show(MVToast(variant: .error, message: failure, duration: 0))
                }
            }
        }
        environment.toasts.show(
            MVToast(
                variant: .success, message: addition.message, duration: MVToast.undoSeconds, actionTitle: "Undo",
                action: undo))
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
                store: store, selection: selection, actions: listActions,
                bottomInset: bottomSafeArea + bottomSlotHeight, topRequest: topRequest
            )
            // Under the bars and the home indicator, rows scrolling on behind them: the last one
            // scrolls clear of the home indicator, the bar and the slot together, as the calendar's.
            .ignoresSafeArea()
            .onGeometryChange(for: CGFloat.self) { proxy in
                proxy.safeAreaInsets.bottom
            } action: { inset in
                bottomSafeArea = inset
            }
            .overlay { searchState }
        } else if store.isEmptyBook {
            emptyBook
        } else if let failure = store.lastFailure, !store.isReading {
            failureState(failure)
        } else {
            ProgressView(store.progressLine ?? "Fetching contacts…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var listActions: ContactsListController.Actions {
        ContactsListController.Actions(
            open: open, add: add, beginSelection: { id in selection.begin(with: id) },
            openContact: { id in environment.navigationPath.append(.person(.contact(id))) },
            chooseFilter: { filter in Task { await store.setFilter(filter) } })
    }

    /// A search that found nothing: while the mail is still being looked through, it says so
    /// rather than "No Results", which the people from the mail would replace a moment later.
    @ViewBuilder
    private var searchState: some View {
        if store.isSearching && store.sections.isEmpty {
            if store.isLookingThroughMail {
                ProgressView("Looking through your mail…").frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ContentUnavailableView.search(text: store.query)
            }
        }
    }

    /// The one slot over the list's bottom edge (`ShellSlot`): the outcome of acting on several, a
    /// failed refresh with Retry, and the offline capsule, stepping aside while a toast shows. The
    /// list keeps room for it below its last row.
    private var bottomSlot: some View {
        VStack(spacing: 0) {
            ShellSlot(toasts: environment.toasts) { _ in
                slotLines
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 8)
            if selection.isActive {
                ContactsSelectionBar(
                    selection: selection, mail: mailSelected, addToGroup: { pickGroupForSelected = true },
                    delete: { askDeleteSelected = true })
            }
        }
    }

    /// At the accessibility sizes the quiet lines take their short forms (the count, "Not
    /// refreshed", the time beside the offline symbol), so none lies over a whole row.
    private var slotLines: some View {
        let short = dynamicTypeSize.isAccessibilitySize
        return VStack(spacing: 8) {
            if let outcome = selection.outcome { slotText(outcome, tint: MVPalette.destructive) }
            if selection.isActive, let line = selection.notShownLine { slotText(line, tint: .secondary) }
            if let progress = store.progressLine(short: short), !store.contacts.isEmpty {
                slotText(progress, tint: .secondary)
            }
            if let line = (short ? store.refreshFailureShortLine : store.refreshFailureLine) ?? store.groupFailure {
                failureLine(line)
            }
            offlineCapsule(short: short)
        }
    }

    @ViewBuilder
    private func offlineCapsule(short: Bool) -> some View {
        if let capsule = store.offlineCapsuleText(reachability: connection.reachability, short: short) {
            ContactsOfflineCapsule(
                text: capsule, spoken: store.offlineCapsuleText(reachability: connection.reachability) ?? capsule)
        }
    }

    private func mailSelected(_ recipients: [String]) {
        guard environment.presentedCompose == nil else { return }
        environment.presentedCompose = ComposeIntent(kind: .mailto(MailtoLink(to: recipients)))
    }

    private func slotText(_ text: String, tint: Color) -> some View {
        Text(text)
            .font(.footnote)
            .foregroundStyle(tint)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(.regularMaterial, in: Capsule())
    }

    private func failureLine(_ line: String) -> some View {
        HStack(spacing: 10) {
            Text(line).foregroundStyle(.secondary)
            Button("Retry") { Task { await store.refresh() } }
                .fontWeight(.semibold)
                .foregroundStyle(MVPalette.tint)
        }
        .font(.footnote)
        .padding(.leading, 14)
        .padding(.trailing, 8)
        .padding(.vertical, 4)
        .frame(minHeight: 44)
        .background(.regularMaterial, in: Capsule())
    }

    @ViewBuilder
    private var emptyBook: some View {
        if store.writableAddressbooks.isEmpty {
            ContentUnavailableView(
                store.emptyBookTitle, systemImage: "person.2", description: Text(store.emptyBookText))
        } else {
            ContentUnavailableView {
                Label(store.emptyBookTitle, systemImage: "person.2")
            } description: {
                Text(store.emptyBookText)
            } actions: {
                Button {
                    formRequest = ContactFormRequest(mode: .new(prefill: MVContactForm()))
                } label: {
                    Label("Add a Contact", systemImage: "person.badge.plus")
                }
                .buttonStyle(.borderedProminent)
            }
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
/// the server and a read-only address book carry a lock: they narrow the list but cannot be
/// changed here. The chosen chip is brought into view when the list opens on it and whenever the
/// choice changes, by the least scroll that shows it, so a row that already shows it stays still.
struct ContactsChipsBar: View {
    let chips: [MVContactsChip]
    let selected: MVContactsFilter
    let choose: (MVContactsFilter) -> Void

    var body: some View {
        ScrollViewReader { proxy in
            row
                .onAppear { proxy.scrollTo(selected) }
                .onChange(of: selected) { _, chosen in
                    withAnimation { proxy.scrollTo(chosen) }
                }
        }
    }

    private var row: some View {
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
                    .id(chip.filter)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        }
    }
}

/// The list's search field where the list has one: always standing, its keyboard up when the bar's
/// search opened it.
private struct ContactsSearchField: ViewModifier {
    @Binding var text: String
    @Binding var isPresented: Bool
    let shows: Bool
    let displayMode: SearchFieldPlacement.NavigationBarDrawerDisplayMode

    func body(content: Content) -> some View {
        if shows {
            content.searchable(
                text: $text, isPresented: $isPresented, placement: .navigationBarDrawer(displayMode: displayMode),
                prompt: "Name, mail, phone, company, notes")
        } else {
            content
        }
    }
}

/// The offline capsule over the list: the app's offline look, with the time by the phone's clock.
/// VoiceOver reads the whole sentence also where the capsule shows its short form.
private struct ContactsOfflineCapsule: View {
    let text: String
    let spoken: String

    var body: some View {
        // The calendar's capsule: opaque, so no row reads through it.
        Label(text, systemImage: MVSymbols.offline)
            .font(.subheadline.weight(.semibold))
            .lineLimit(2)
            .foregroundStyle(Color(uiColor: .systemBackground))
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(Color(uiColor: .label), in: Capsule())
            .allowsHitTesting(false)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(spoken)
    }
}

/// Select mode's questions: Delete with its question, and the group picker. Kept apart from the
/// screen's body so its presentation modifiers stay few.
private struct ContactsSelectionActions: ViewModifier {
    let selection: MVContactsSelection
    let groups: [String]
    @Binding var askDelete: Bool
    @Binding var pickGroup: Bool
    /// Told when every selected contact went into the group, for the line with Undo.
    let added: (MVContactsSelection.GroupAddition) -> Void

    func body(content: Content) -> some View {
        content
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
                    Task {
                        if let addition = await selection.addSelected(toGroup: group) { added(addition) }
                    }
                }
            }
    }
}

/// Select mode's actions under the list, each a symbol over its word, so "Mail 3" keeps its count:
/// the system's bottom toolbar draws a labelled button as a bare symbol.
private struct ContactsSelectionBar: View {
    let selection: MVContactsSelection
    let mail: ([String]) -> Void
    let addToGroup: () -> Void
    let delete: () -> Void

    var body: some View {
        let recipients = selection.mailRecipients
        let cannotAct = selection.selected.isEmpty || selection.isWorking
        HStack(spacing: 0) {
            item(
                recipients.isEmpty ? "Mail" : "Mail \(recipients.count)", symbol: "envelope", tint: MVPalette.tint,
                enabled: !recipients.isEmpty && !selection.isWorking
            ) { mail(recipients) }
            item("Add to Group", symbol: "tag", tint: MVPalette.tint, enabled: !cannotAct, action: addToGroup)
            item("Delete", symbol: "trash", tint: MVPalette.destructive, enabled: !cannotAct, action: delete)
        }
        .padding(.top, 6)
        .background(.bar, ignoresSafeAreaEdges: .bottom)
    }

    private func item(
        _ title: String, symbol: String, tint: Color, enabled: Bool, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(spacing: 2) {
                Image(systemName: symbol).font(.title3)
                // Two lines at the large sizes rather than "Add to Gr…".
                Text(title).font(.caption.weight(.medium)).lineLimit(2).multilineTextAlignment(.center)
                    .minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(enabled ? tint : Color.secondary)
        .disabled(!enabled)
    }
}
