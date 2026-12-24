import MailVerdictKit
import SwiftUI

/// Everything that waits for the person's answer, in one list worked through in place: answers
/// owed (Accept, Tentative, Decline through the reply confirmation an event's page uses), changes
/// the organizer mailed, invitations in no calendar; "Not now" on each, with Undo; the items set
/// aside and those from mail marked as spam folded at the end. Its count is the line's and the
/// tab's (`MVInvitationsStore`). A short list of cards, so a plain SwiftUI `List` draws it whole.
struct CalendarInvitationsScreen: View {
    let environment: AppEnvironment
    let connection: AppEnvironment.Connection

    @State private var store: MVInvitationsStore
    @State private var calendarStore: MVCalendarStore
    @State private var answering: MVInvitationAnswering?
    @State private var filing: InvitationItem?
    @State private var showsSetAside = false
    @State private var showsSpam = false

    init(environment: AppEnvironment, connection: AppEnvironment.Connection) {
        self.environment = environment
        self.connection = connection
        _store = State(
            initialValue: CalendarListsHolder.shared.invitations(for: connection, serverURL: environment.backendURL))
        _calendarStore = State(
            initialValue: CalendarStoreHolder.shared.store(for: connection, serverURL: environment.backendURL))
        #if DEBUG
            _showsSetAside = State(initialValue: MVFixtureLaunch.targetScreenId() == "c8-3-set-aside")
        #endif
    }

    var body: some View {
        content
            .navigationTitle("Invitations")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbar }
            .modifier(
                CalendarInvitationsSheets(
                    answering: $answering, filing: $filing, calendars: calendarStore.writableCalendars,
                    add: add, finished: answered)
            )
            .task {
                await calendarStore.load()
                await store.load()
                #if DEBUG
                    // The reply confirmation over the list, for the picture of its reminder line.
                    if MVFixtureLaunch.targetScreenId() == "c8-3-reply-obstacle",
                        let first = store.counted.first(where: { $0.eventKey != nil })
                    {
                        answer(first, .accepted)
                    }
                #endif
            }
            .refreshable { await store.refresh() }
            #if DEBUG
                .screenshotReady(route: .calendarInvitations, environment: environment, connection: connection)
            #endif
    }

    @ViewBuilder
    private var content: some View {
        switch store.phase {
        case .loading:
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        case .unavailable(let failure):
            CalendarListUnavailableView(
                title: "The invitations could not be read", failure: failure,
                retry: { Task { await store.refresh() } })
        case .shown:
            list
        }
    }

    private var sections: MVInvitationSections {
        MVInvitationsList.sections(
            store.items, calendars: calendarStore.calendars,
            places: MVInvitationsList.places(in: calendarStore.cache.events.values), now: calendarStore.now,
            clock: calendarStore.clock)
    }

    private var list: some View {
        ScrollViewReader { proxy in
            rows.onChange(of: store.targetRow?.item, initial: true) { _, item in
                guard let item else { return }
                scroll(to: item, proxy: proxy)
            }
        }
    }

    /// A notification about one invitation opened the list: its fold opens and its row comes into
    /// view, once the list has it.
    private func scroll(to item: String, proxy: ScrollViewProxy) {
        let sections = self.sections
        if sections.setAside.contains(where: { $0.id == item }) { showsSetAside = true }
        if sections.spam.contains(where: { $0.id == item }) { showsSpam = true }
        Task {
            try? await Task.sleep(for: .milliseconds(100))
            proxy.scrollTo(item, anchor: .center)
            store.targetShown()
        }
    }

    private var rows: some View {
        let sections = self.sections
        return List {
            stateLine
            if store.isUnsupported {
                Text("This server has no invitations list yet. Invitations are answered from their mail.")
                    .foregroundStyle(.secondary)
            } else if sections.count == 0 {
                emptyRow(setAside: sections.setAside.count)
            }
            rowsSection("Waiting for your answer", sections.waiting)
            rowsSection("Changed by the organizer", sections.changed)
            rowsSection("Not in a calendar", sections.unfiled)
            foldSection("Set aside", sections.setAside, isOpen: $showsSetAside)
            foldSection("From mail marked as spam", sections.spam, isOpen: $showsSpam)
        }
        .listStyle(.insetGrouped)
        // While a toast shows, the last card's buttons scroll clear of it.
        .contentMargins(.bottom, environment.toasts.current == nil ? 0 : 96, for: .scrollContent)
    }

    /// Offline: the list is the copy read at a time, and answering waits; a read that failed for
    /// another reason says so with Retry. Said at the top, where the person is looking before
    /// pressing anything.
    @ViewBuilder
    private var stateLine: some View {
        if store.refreshFailed {
            Section {
                CalendarLine(
                    symbol: "exclamationmark.arrow.triangle.2.circlepath", tint: .secondary,
                    background: Color(uiColor: .secondarySystemFill),
                    bold: MVCalendarCapsule.refreshFailed(
                        savedAt: store.savedAt, clock: calendarStore.clock, today: calendarStore.today),
                    text: nil, action: ("Retry", { Task { await store.refresh() } }), actionTrails: true
                )
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
            }
        } else if store.isOffline, let saved = store.savedAt {
            Section {
                Label {
                    Text(
                        "Offline · list from \(calendarStore.clock.savedTime(saved, today: calendarStore.today)). Answering and Not now need a connection."
                    )
                } icon: {
                    Image(systemName: MVSymbols.offline)
                }
                .font(.subheadline)
                .foregroundStyle(.secondary)
            }
        }
    }

    private func emptyRow(setAside: Int) -> some View {
        let words = MVInvitationsList.emptyText(setAside: setAside)
        return Section {
            VStack(spacing: 6) {
                Image(systemName: "envelope.open").font(.largeTitle).foregroundStyle(.secondary)
                Text(words.title).font(.headline)
                if let detail = words.detail {
                    Text(detail).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 24)
        }
    }

    @ViewBuilder
    private func rowsSection(_ title: String, _ rows: [MVInvitationRow]) -> some View {
        if !rows.isEmpty {
            Section {
                ForEach(rows) { row in rowView(row) }
            } header: {
                Text(MVInvitationsList.header(title, count: rows.count))
            }
        }
    }

    @ViewBuilder
    private func foldSection(_ title: String, _ rows: [MVInvitationRow], isOpen: Binding<Bool>) -> some View {
        if !rows.isEmpty {
            Section {
                CalendarFoldRow(title: MVInvitationsList.header(title, count: rows.count), isOpen: isOpen)
                if isOpen.wrappedValue {
                    ForEach(rows) { row in rowView(row) }
                }
            }
        }
    }

    private func rowView(_ row: MVInvitationRow) -> some View {
        let mine = answering?.item.item == row.id
        return CalendarInvitationRow(
            row: row, offline: store.isOffline, working: store.working.contains(row.id), answering: mine,
            preparing: mine ? answering?.preparing : nil, answersWait: answering != nil && !mine,
            act: { act($0, on: row) }, open: { open(row) })
    }

    /// "…" only while it holds something to do: setting everything aside, or bringing back what
    /// was set aside.
    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        if store.count > 0 || !store.setAsideItems.isEmpty {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    menuEntries
                } label: {
                    Image(systemName: MVSymbols.options)
                }
                .accessibilityLabel("More")
            }
        }
    }

    @ViewBuilder
    private var menuEntries: some View {
        if store.count > 0 {
            Button("Set all aside", systemImage: "tray.and.arrow.down") { setAllAside() }
                .disabled(store.isOffline)
        }
        if !store.setAsideItems.isEmpty {
            Button("Bring all back", systemImage: "tray.and.arrow.up") { bringAllBack() }
                .disabled(store.isOffline)
        }
    }

    // MARK: - Acting

    private func act(_ button: MVInvitationRow.Button, on row: MVInvitationRow) {
        switch button {
        case .accept: answer(row.item, .accepted)
        case .tentative: answer(row.item, .tentative)
        case .decline: answer(row.item, .declined)
        case .acceptChange, .confirmCancellation:
            Task { if let change = await store.confirm(row.item) { show(change) } }
        case .addToCalendar: filing = row.item
        case .openMail(let messageId): openMail(messageId)
        case .notNow: Task { show(await store.setAside(row.item)) }
        case .bringBack: Task { show(await store.setAside(row.item, false)) }
        }
    }

    private func setAllAside() {
        Task { if let change = await store.setAllAside() { show(change) } }
    }

    private func bringAllBack() {
        Task { if let change = await store.bringAllBack() { show(change) } }
    }

    private func add(_ item: InvitationItem, _ calendar: MVCalendar) {
        Task { if let change = await store.add(item, to: calendar) { show(change) } }
    }

    private func answer(_ item: InvitationItem, _ reply: RespondRequest.Reply) {
        guard answering == nil, let key = item.eventKey else { return }
        let holder = CalendarStoreHolder.shared
        let made = MVInvitationAnswering(
            item: item, key: key, calendarStore: calendarStore, readBackend: holder.backend ?? connection.apiClient,
            writeBackend: CalendarWrites.backend(connection), mail: CalendarWrites.mail(connection),
            now: holder.clock)
        answering = made
        Task {
            if let reason = await made.start(reply) {
                answering = nil
                environment.toasts.show(MVToast(variant: .warning, message: reason, duration: 0))
            } else if made.ownSide.asking == nil {
                // Answered at once: nobody organizes the event, so there was nobody to ask about.
                answered()
            }
        }
    }

    /// The confirmation closed: an answer the server took leaves the list at once, and the toast
    /// says what became of the reply.
    private func answered() {
        guard let done = answering else { return }
        answering = nil
        guard done.isAnswered else { return }
        if let status = done.ownSide.status {
            environment.toasts.show(MVToast(variant: .success, message: status.text))
        }
        Task { await store.answered(done.item) }
    }

    private func open(_ row: MVInvitationRow) {
        switch row.opens {
        case .event(let key): environment.navigationPath.append(.calendarEvent(key))
        case .mail(let messageId): openMail(messageId)
        case .nothing: break
        }
    }

    private func openMail(_ messageId: UUID) {
        Task {
            switch await connection.placeResolver.resolve(messageId: messageId) {
            case .route(let path):
                if let reader = path.last { environment.navigationPath.append(reader) }
            case .notFound(let message):
                environment.toasts.show(MVToast(variant: .warning, message: message))
            }
        }
    }

    /// The change's own words; Undo where it can be taken back.
    private func show(_ change: MVInvitationsChange) {
        guard change.undo != nil else {
            environment.toasts.show(
                MVToast(
                    variant: change.failed ? .warning : .success, message: change.message,
                    duration: change.failed ? 0 : 5))
            return
        }
        let store = self.store
        let toasts = environment.toasts
        environment.toasts.show(
            MVToast(
                variant: .success, message: change.message, duration: MVToast.undoSeconds, actionTitle: "Undo",
                action: {
                    Task { @MainActor in
                        if let undone = await store.undo(change) {
                            toasts.show(
                                MVToast(
                                    variant: undone.failed ? .warning : .info, message: undone.message,
                                    duration: undone.failed ? 0 : 5))
                        }
                    }
                }))
    }
}

/// The reply confirmation of the item being answered, and the calendar picker of "Add to
/// calendar…", hung on the list itself so a row that leaves does not take them with it.
@MainActor
struct CalendarInvitationsSheets: ViewModifier {
    @Binding var answering: MVInvitationAnswering?
    @Binding var filing: InvitationItem?
    let calendars: [MVCalendar]
    let add: (InvitationItem, MVCalendar) -> Void
    let finished: () -> Void

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: confirmationShown, onDismiss: finished) { confirmation }
            .confirmationDialog(
                "Add to which calendar?", isPresented: filingShown, titleVisibility: .visible, presenting: filing
            ) { item in
                ForEach(calendars) { calendar in
                    Button(calendar.displayName) { add(item, calendar) }
                }
            }
    }

    private var confirmationShown: Binding<Bool> {
        Binding(
            get: { answering?.ownSide.asking != nil },
            set: { shown in if !shown { answering?.ownSide.cancelConfirmation() } })
    }

    private var filingShown: Binding<Bool> {
        Binding(get: { filing != nil }, set: { shown in if !shown { filing = nil } })
    }

    @ViewBuilder
    private var confirmation: some View {
        if let answering, let asking = answering.ownSide.asking {
            EventReplyConfirmationSheet(ownSide: answering.ownSide, model: asking.model)
        }
    }
}

/// "Set aside · 2" with a chevron: opens and closes the rows under it.
struct CalendarFoldRow: View {
    let title: String
    @Binding var isOpen: Bool

    var body: some View {
        Button {
            isOpen.toggle()
        } label: {
            HStack {
                Text(title).foregroundStyle(.primary)
                Spacer(minLength: 8)
                Image(systemName: "chevron.down")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .rotationEffect(.degrees(isOpen ? 180 : 0))
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint(isOpen ? "Hides them" : "Shows them")
    }
}

/// Nothing on the phone and the server could not answer: why, and Try again.
struct CalendarListUnavailableView: View {
    let title: String
    let failure: MVCalendarStore.Failure
    let retry: () -> Void

    var body: some View {
        ContentUnavailableView {
            Label(title, systemImage: "exclamationmark.triangle")
        } description: {
            Text(description)
        } actions: {
            Button("Try again", action: retry).buttonStyle(.borderedProminent)
        }
    }

    private var description: String {
        switch failure {
        case .unreachable: return "The server cannot be reached, and this phone has no saved copy yet."
        case .failed(let message): return message
        }
    }
}
