import MailVerdictKit
import SwiftUI

/// The app's root screen, one tap away from everything else. The Assistant, unified views plus
/// one collapsible section per account, the notices about unsent mail, and entry rows to Spam Review,
/// Accounts and Settings.
struct MailboxesScreen: View {
    let environment: AppEnvironment
    let connection: AppEnvironment.Connection

    @State private var store: MailboxesStore
    @State private var scrollTarget: String?
    @State private var createFolderContext: FolderCreateContext?
    @State private var pendingEmptyFolder: PendingEmptyFolder?
    @State private var pendingDeleteFolder: PendingDeleteFolder?
    @State private var removingUnsent: UnsentMail?
    @State private var markingRead: PendingMarkRead?

    init(environment: AppEnvironment, connection: AppEnvironment.Connection) {
        self.environment = environment
        self.connection = connection
        let overview = MailboxesStore(
            apiClient: connection.apiClient, ledger: connection.intentLedger,
            diskCache: connection.offlineCache?.mailboxesSnapshot, membership: connection.membership,
            deviceBadge: connection.deviceBadge)
        overview.takenOutboxIds = { [unsent = connection.unsent] in unsent.takenOutboxIds }
        self._store = State(initialValue: overview)
    }

    // In stages, so no single modifier chain grows past what the type checker resolves in time.
    var body: some View {
        withQuestions
            .modifier(RemoveUnsentQuestion(mail: $removingUnsent, unsent: connection.unsent))
            .modifier(MarkReadQuestion(pending: $markingRead, mark: markAllRead))
            .task {
                #if DEBUG
                    MailboxesFixtures.activeStore = store
                #endif
                scrollTarget = store.topVisibleRowId
                store.subscribeToLive(connection.liveEventHub)
                await store.load()
                store.startSyncStatusPolling()
            }
            .onDisappear {
                store.stopSyncStatusPolling()
                store.unsubscribeFromLive(connection.liveEventHub)
            }
            .onChange(of: scrollTarget) { _, newValue in store.topVisibleRowId = newValue }
            .onChange(of: environment.shell.request) { _, request in returnToTop(request) }
            // Recorded from the push rather than a tap gesture on the row: a simultaneous gesture on a
            // List's NavigationLink claims taps on the label's text and icon, so the push never fires.
            .onChange(of: environment.navigationPath) { oldPath, newPath in
                if let kind = MailboxesSupport.viewedRowKind(from: oldPath, to: newPath) { store.recordViewed(kind) }
            }
            #if DEBUG
                .screenshotReadyRoot(environment: environment, connection: connection)
                .onChange(of: FixtureStage.shared.question) { _, question in
                    if question == .removeUnsent { removingUnsent = connection.unsent.mails.first }
                }
            #endif
    }

    private var withQuestions: some View {
        content
            .navigationTitle("Mailboxes")
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        environment.navigationPath.append(.notifications)
                    } label: {
                        Image(systemName: MVSymbols.bell)
                            .overlay(alignment: .topTrailing) {
                                if store.bellBadgeCount > 0 {
                                    Text(store.bellBadgeCount > 99 ? "99+" : "\(store.bellBadgeCount)")
                                        .font(.system(size: 9, weight: .bold))
                                        .padding(3)
                                        .background(Circle().fill(.red))
                                        .foregroundStyle(.white)
                                        .offset(x: 8, y: -6)
                                }
                            }
                    }
                    .accessibilityIdentifier("mailboxes-bell")
                }
            }
            .safeAreaInset(edge: .bottom) {
                // With the calendar and contacts areas the shell's bar holds Search and Compose.
                if store.hasAnyAccount && environment.shell.mailboxesKeepsItsBar { bottomBar }
            }
            .sheet(item: $createFolderContext) { context in
                FolderCreateSheet(
                    accountId: context.accountId, parentId: context.parentId, store: store
                )
            }
            .alert("Empty folder?", isPresented: isEmptyFolderAlertPresented, presenting: pendingEmptyFolder) {
                pending in
                Button("Empty Folder", role: .destructive) {
                    Task {
                        do {
                            try await store.emptyFolder(
                                accountId: pending.accountId, folderId: pending.folderId,
                                confirmMessageCount: pending.messageCount, snapshotAt: pending.snapshotAt
                            )
                        } catch {
                            showError(error)
                        }
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: { pending in
                Text(
                    "Empty \(pending.folderName)? This permanently deletes \(MVCount.messages(pending.messageCount)) "
                        + "from the mail server. It cannot be undone."
                )
            }
            .alert(
                "Delete folder?", isPresented: isDeleteFolderAlertPresented, presenting: pendingDeleteFolder
            ) { pending in
                Button("Delete", role: .destructive) {
                    Task {
                        do {
                            try await store.deleteFolder(
                                accountId: pending.accountId, folderId: pending.folderId,
                                confirmMessageCount: pending.messageCount
                            )
                        } catch {
                            showError(error)
                        }
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: { pending in
                Text(
                    "Delete \(pending.folderName)? This destroys \(MVCount.messages(pending.messageCount)) on the mail "
                        + "server. It cannot be undone."
                )
            }
    }

    /// The overview, or for a person with no mail account the one field that starts the first.
    @ViewBuilder
    private var content: some View {
        if store.hasAnyAccount {
            List {
                ForEach(store.unsentNotices) { notice in
                    UnsentNoticeView(
                        notice: notice, openAccounts: { environment.navigationPath.append(.accounts) },
                        open: { environment.reopenUnsent($0) },
                        putAway: { Task { await store.putAway(notice) } }
                    )
                    .listRowBackground(UnsentNoticeView.background(notice))
                }

                unsentSection

                // One thing at a time: the question about AI providers goes first.
                if connection.aiProviders.open.isEmpty {
                    WaysInCard(environment: environment, waysIn: connection.waysIn)
                } else {
                    Section { AiProviderQuestion(store: connection.aiProviders) }
                }
                assistantSection
                calendarSetupSection
                if store.hasLoaded {
                    unifiedSection
                    ForEach(store.accountSections) { section in
                        accountSection(section)
                    }
                } else {
                    nothingKnownSection
                }
                mailVerdictSection
            }
            .scrollPosition(id: $scrollTarget, anchor: .top)
            .refreshable { await store.load() }
            .safeAreaInset(edge: .top, spacing: 0) { stateLine }
        } else {
            FirstOpenView(environment: environment, connection: connection)
        }
    }

    /// The overview shows the numbers it last had while the server cannot be reached, did not answer or
    /// is catching up, and says so, as every list does.
    @ViewBuilder
    private var stateLine: some View {
        if let notice = MVOfflineNotice.make(reachability: connection.reachability, savedAt: store.staleSince) {
            OfflineCapsule(notice: notice)
                // Clear of the first row, which it stands above here rather than over.
                .padding(.bottom, 12)
                .accessibilityIdentifier("mailboxes-state")
        }
    }

    // MARK: - Not sent

    /// Mail begun on this phone and never sent, each by name until it is opened or removed.
    @ViewBuilder
    private var unsentSection: some View {
        if !connection.unsent.mails.isEmpty {
            Section {
                ForEach(connection.unsent.mails) { mail in
                    UnsentMailRow(
                        mail: mail, open: { environment.presentedCompose = connection.unsent.intent(for: mail) },
                        remove: { removingUnsent = mail })
                }
            } header: {
                // One that may have gone out all the same is not to be called unsent.
                if connection.unsent.mails.contains(where: { $0.unsentSource?.mayHaveArrived == true }) {
                    Text("Kept on This iPhone")
                } else {
                    Text("Not Sent")
                }
            } footer: {
                Text("Only on this iPhone.")
            }
        }
    }

    // MARK: - Assistant

    /// The assistant's chats, at the top of the app's root. A count marks chats waiting for an
    /// answer from the person.
    @ViewBuilder
    private var assistantSection: some View {
        let assistant = connection.assistant
        if assistant.state?.unavailableReason != .disabledForUser {
            Section {
                NavigationLink(value: Route.assistant) {
                    CountedRow {
                        Label("Assistant", systemImage: AssistantSymbols.assistant)
                    } counts: {
                        if assistant.waitingChats > 0 {
                            Text("\(assistant.waitingChats) waiting")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(MVPalette.calendarWaits)
                        }
                    }
                }
                .accessibilityIdentifier("mailboxes-assistant")
                .modifier(TopRowAnchor(active: !environment.shell.mailboxesKeepsItsBar))
            }
        }
    }

    // MARK: - Calendar and contacts

    /// The way in for a person without a calendar server, on the first screen under the
    /// assistant, where it is seen: a long Mailboxes would bury it before Settings. It leaves
    /// once a server exists or "Not Interested" was chosen.
    @ViewBuilder
    private var calendarSetupSection: some View {
        if environment.shell.showsSetupRow {
            Section {
                NavigationLink(value: Route.calendarSetup) {
                    HStack {
                        Label("Calendar and contacts", systemImage: "calendar")
                        Spacer()
                        Text("Set up").foregroundStyle(MVPalette.tint)
                    }
                }
                .accessibilityIdentifier("mailboxes-calendar-setup")
            }
        }
    }

    // MARK: - Before anything was read

    /// Neither the server nor a saved copy has said what there is: loading, or why not.
    private var nothingKnownSection: some View {
        Section {
            if let error = store.loadError {
                Text("Your mailboxes could not be read. \(error)")
                Button("Try Again") { Task { await store.load() } }
            } else {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("Loading your mailboxes…").foregroundStyle(.secondary)
                }
            }
        }
        .accessibilityIdentifier("mailboxes-nothing-known")
    }

    // MARK: - Unified section

    @ViewBuilder
    private var unifiedSection: some View {
        Section {
            if isUnifiedCollapsed {
                EmptyView()
            } else if store.unifiedRows.isEmpty {
                NavigationLink(value: Route.unifiedViews) {
                    Text("No unified views yet — create one")
                }
            } else {
                ForEach(store.unifiedRows) { row in
                    NavigationLink(value: Route.list(.unified(viewId: row.id, name: row.name), aroundMessageId: nil)) {
                        UnifiedRowLabel(row: row, showTotal: store.showFolderTotals)
                    }
                    .id(row.anchorId)
                }
            }
        } header: {
            Button {
                store.toggleCollapsed(MailboxesUIState.unifiedKey())
            } label: {
                HStack {
                    Text("Unified")
                    Spacer()
                    Image(systemName: isUnifiedCollapsed ? "chevron.right" : "chevron.down")
                }
            }
            .buttonStyle(.plain)
        }
    }

    private var isUnifiedCollapsed: Bool { store.isCollapsed(MailboxesUIState.unifiedKey()) }

    // MARK: - Account sections

    @ViewBuilder
    private func accountSection(_ section: MailboxesAccountSection) -> some View {
        let collapsed = store.isCollapsed(section.collapseKey)
        Section {
            if collapsed {
                EmptyView()
            } else if section.connectionState == .neverConnected {
                NavigationLink(value: Route.account(section.id)) {
                    Text(section.stateError ?? "This account has never connected")
                        .foregroundStyle(.red)
                }
            } else {
                ForEach(section.folders) { folder in
                    NavigationLink(
                        value: Route.list(
                            .folder(accountId: section.id, folderId: folder.id), aroundMessageId: nil)
                    ) {
                        FolderRowLabel(folder: folder, showTotal: store.showFolderTotals)
                    }
                    .id(folder.anchorId)
                    .contextMenu { folderContextMenu(accountId: section.id, folder: folder) }
                }
            }
        } header: {
            accountSectionHeader(section, collapsed: collapsed)
        }
    }

    private func accountSectionHeader(_ section: MailboxesAccountSection, collapsed: Bool) -> some View {
        Button {
            store.toggleCollapsed(section.collapseKey)
        } label: {
            HStack {
                if let emoji = section.emoji { Text(emoji) }
                Text(section.name)
                stateChip(for: section.connectionState)
                Spacer()
                Image(systemName: collapsed ? "chevron.right" : "chevron.down")
            }
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("Sync Now") {
                Task { await environment.toasts.sayingSync { try await store.triggerSync(accountId: section.id) } }
            }
            Button("New Folder…") { createFolderContext = FolderCreateContext(accountId: section.id, parentId: nil) }
            Button("Account Settings") { environment.navigationPath.append(.account(section.id)) }
        }
    }

    @ViewBuilder
    private func stateChip(for state: MVAccountConnectionState) -> some View {
        switch state {
        case .ok: EmptyView()
        case .retrying: Chip(text: "Retrying", tint: .secondary)
        case .neverConnected: Chip(text: "Error", tint: .red)
        }
    }

    @ViewBuilder
    private func folderContextMenu(accountId: UUID, folder: MailboxesFolderRow) -> some View {
        // Mark All as Read only ever needs the account-wide bulk-action path, which now resolves
        // a glacier scope correctly server-side — it works against the glacier row already.
        Button("Mark All as Read…") {
            markingRead = PendingMarkRead(
                accountId: accountId, folderId: folder.id, folderName: folder.displayName)
        }
        // Empty Folder… is not offered for the glacier: its confirmation count comes from
        // `mint_selection`, which still resolves against the live `messages` table alone and
        // always reads 0 for the glacier — the bulk request that followed would then be refused
        // for not matching what actually resolves. Revisit once that endpoint gets its own
        // glacier branch.
        if !folder.isGlacier {
            Button("Empty Folder…", role: .destructive) {
                Task {
                    let snapshot: SelectionSnapshotResponse
                    do {
                        snapshot = try await store.mintEmptySelection(accountId: accountId, folderId: folder.id)
                    } catch {
                        showError(error)
                        return
                    }
                    pendingEmptyFolder = PendingEmptyFolder(
                        accountId: accountId, folderId: folder.id, folderName: folder.displayName,
                        messageCount: snapshot.count, snapshotAt: snapshot.snapshotAt
                    )
                }
            }
        }
        if !folder.isGlacier {
            Button("New Folder Inside…") {
                createFolderContext = FolderCreateContext(accountId: accountId, parentId: folder.id)
            }
        }
        if folder.specialUse == nil && !folder.isGlacier {
            Button("Delete Folder…", role: .destructive) {
                if let refusal = store.folderDestructionRefusal(accountId: accountId) {
                    showError(refusal)
                    return
                }
                pendingDeleteFolder = PendingDeleteFolder(
                    accountId: accountId, folderId: folder.id, folderName: folder.displayName,
                    messageCount: folder.totalCount
                )
            }
        }
    }

    private func markAllRead(_ pending: PendingMarkRead) {
        Task {
            do {
                try await store.markAllAsRead(accountId: pending.accountId, folderId: pending.folderId)
            } catch {
                showError(error)
            }
        }
    }

    private func showError(_ error: Error) {
        environment.toasts.show(MVToast(variant: .error, message: error.mvUserMessage, duration: 0))
    }

    // MARK: - MailVerdict section

    private var mailVerdictSection: some View {
        Section("MailVerdict") {
            NavigationLink(value: Route.orders) {
                Label("Orders & Tickets", systemImage: MVSymbols.orders)
            }
            NavigationLink(value: Route.spamReview) {
                Label("Spam Review", systemImage: MVSymbols.spamReview)
            }
            NavigationLink(value: Route.accounts) {
                Label("Accounts", systemImage: MVSymbols.accounts)
            }
            NavigationLink(value: Route.settings) {
                Label("Settings", systemImage: MVSymbols.settings)
            }
        }
    }

    private var bottomBar: some View {
        HStack {
            Button {
                environment.navigationPath.append(.search(initialQuery: nil))
            } label: {
                Label("Search", systemImage: "magnifyingglass")
            }
            .accessibilityIdentifier("mailboxes-search")
            Spacer()
            Button {
                environment.presentedCompose = ComposeIntent(kind: .new(accountId: nil))
            } label: {
                Image(systemName: MVSymbols.compose)
            }
            .accessibilityIdentifier("mailboxes-compose")
        }
        .padding()
        .background(.bar)
    }

    /// The Mail tab pressed while Mailboxes shows: back to the first row.
    private func returnToTop(_ request: MVShellRequest?) {
        guard let request, request.area == .mail, request.kind == .returnToTop else { return }
        environment.shell.finish(request)
        let assistantShows = connection.assistant.state?.unavailableReason != .disabledForUser
        scrollTarget =
            assistantShows
            ? TopRowAnchor.id
            : store.unifiedRows.first?.anchorId ?? store.accountSections.first?.folders.first?.anchorId
    }

    private var isEmptyFolderAlertPresented: Binding<Bool> {
        Binding(get: { pendingEmptyFolder != nil }, set: { if !$0 { pendingEmptyFolder = nil } })
    }

    private var isDeleteFolderAlertPresented: Binding<Bool> {
        Binding(get: { pendingDeleteFolder != nil }, set: { if !$0 { pendingDeleteFolder = nil } })
    }
}

/// The first row's place for the Mail tab's "back to the top", given only where the shell's bar
/// exists.
private struct TopRowAnchor: ViewModifier {
    static let id = "mailboxes:top"
    let active: Bool

    func body(content: Content) -> some View {
        if active {
            content.id(Self.id)
        } else {
            content
        }
    }
}

private struct RemoveUnsentQuestion: ViewModifier {
    @Binding var mail: UnsentMail?
    let unsent: UnsentMailStore

    func body(content: Content) -> some View {
        content.alert(
            "Delete this message?", isPresented: Binding(get: { mail != nil }, set: { if !$0 { mail = nil } }),
            presenting: mail
        ) { mail in
            Button("Delete", role: .destructive) { unsent.remove(mail) }
            Button("Cancel", role: .cancel) {}
        } message: { mail in
            Text(mail.removalWarning)
        }
    }
}

private struct UnsentMailRow: View {
    let mail: UnsentMail
    let open: () -> Void
    let remove: () -> Void

    var body: some View {
        HStack {
            Button(action: open) {
                VStack(alignment: .leading, spacing: 2) {
                    // An address breaks after its "@" and its dots, never with a hyphen it does not have.
                    Text(MVAddressBreaks.wrappable(mail.title)).foregroundStyle(.primary)
                    Text(
                        [mail.detail, MVDateFormat.relativeDate(mail.savedAt)].filter { !$0.isEmpty }
                            .joined(separator: " · ")
                    )
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    if mail.unsentSource?.mayHaveArrived == true {
                        Text("May have been sent").font(.footnote.weight(.semibold))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("mailboxes-unsent")
            Button("Remove", systemImage: "xmark", action: remove)
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
        }
        .swipeActions { Button("Remove…", action: remove).tint(.red) }
    }
}

private struct FolderCreateContext: Identifiable {
    let accountId: UUID
    let parentId: UUID?
    var id: String { "\(accountId)-\(parentId?.uuidString ?? "top")" }
}

private struct PendingEmptyFolder {
    let accountId: UUID
    let folderId: UUID
    let folderName: String
    let messageCount: Int
    let snapshotAt: Date
}

private struct PendingMarkRead {
    let accountId: UUID
    let folderId: UUID
    let folderName: String
}

/// Which mails were unread is not remembered, so this cannot be undone.
private struct MarkReadQuestion: ViewModifier {
    @Binding var pending: PendingMarkRead?
    let mark: (PendingMarkRead) -> Void

    func body(content: Content) -> some View {
        content.alert(
            "Mark all as read?", isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
            presenting: pending
        ) { pending in
            Button("Mark All as Read") { mark(pending) }
            Button("Cancel", role: .cancel) {}
        } message: { pending in
            Text("Every message in \(pending.folderName). This cannot be undone.")
        }
    }
}

private struct PendingDeleteFolder {
    let accountId: UUID
    let folderId: UUID
    let folderName: String
    let messageCount: Int
}

/// A row of the overview: its name, and its counts at the end. At the accessibility sizes the counts go
/// under the name, where neither is broken over two lines.
private struct CountedRow<Name: View, Counts: View>: View {
    @ViewBuilder let name: Name
    @ViewBuilder let counts: Counts

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if typeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 4) {
                HStack { name }
                HStack { counts }
            }
        } else {
            HStack {
                name
                Spacer()
                counts
            }
        }
    }
}

private struct UnifiedRowLabel: View {
    let row: MailboxesUnifiedRow
    let showTotal: Bool

    var body: some View {
        CountedRow {
            Text(row.emoji ?? "")
                .opacity(row.emoji == nil ? 0 : 1)
            if row.emoji == nil { Image(systemName: MVSymbols.unifiedViewDefault) }
            Text(row.name)
            if row.contributingAccountEmojis.count > 1 {
                HStack(spacing: -4) {
                    ForEach(Array(row.contributingAccountEmojis.enumerated()), id: \.offset) { _, emoji in
                        Text(emoji).font(.caption2)
                    }
                }
            }
        } counts: {
            if row.unreadCount > 0 {
                Chip(text: "\(row.unreadCount)", tint: .secondary)
            }
            if let total = MailboxesSupport.shownTotal(
                specialUse: nil, totalCount: row.totalCount, showTotals: showTotal)
            {
                FolderTotalText(count: total)
            }
        }
        .foregroundStyle(.primary)
    }
}

private struct FolderRowLabel: View {
    let folder: MailboxesFolderRow
    let showTotal: Bool

    var body: some View {
        CountedRow {
            Image(systemName: MVSymbols.folderIcon(specialUse: folder.specialUse, kind: folder.kind))
            Text(folder.displayName)
        } counts: {
            if folder.badgeCount > 0 {
                Chip(text: "\(folder.badgeCount)", tint: .secondary)
            }
            if let total = MailboxesSupport.shownTotal(
                specialUse: folder.specialUse, totalCount: folder.totalCount, showTotals: showTotal)
            {
                FolderTotalText(count: total)
            }
        }
        .foregroundStyle(.primary)
    }
}

/// A row's total message count, dimmed, in a fixed-width trailing column so the totals of every
/// row line up whether or not an unread badge sits before them.
private struct FolderTotalText: View {
    let count: Int

    var body: some View {
        Text(MailboxesSupport.shortCount(count))
            .font(.subheadline.monospacedDigit())
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .fixedSize()
            .frame(minWidth: 34, alignment: .trailing)
            .accessibilityLabel("\(count) messages")
    }
}

private struct FolderCreateSheet: View {
    let accountId: UUID
    let parentId: UUID?
    let store: MailboxesStore

    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var isCreating = false
    @State private var errorText: String?

    var body: some View {
        NavigationStack {
            Form {
                TextField("Folder name", text: $name)
                if let errorText {
                    Text(errorText).foregroundStyle(.red)
                }
            }
            .navigationTitle("New Folder")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Create") { create() }
                        .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || isCreating)
                }
            }
            .hideKeyboardButton()
        }
        .interactiveDismissDisabled(!name.isEmpty)
    }

    private func create() {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        isCreating = true
        Task {
            do {
                _ = try await store.createFolder(accountId: accountId, name: trimmed, parentId: parentId)
                dismiss()
            } catch {
                errorText = error.mvUserMessage
            }
            isCreating = false
        }
    }
}
