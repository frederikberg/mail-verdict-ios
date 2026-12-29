import MailVerdictKit
import SwiftUI

/// The app's root screen, one tap away from everything else. The Assistant, unified views plus
/// one collapsible section per account, the dead-outbox banner, and entry rows to Spam Review,
/// Accounts and Settings.
struct MailboxesScreen: View {
    let environment: AppEnvironment
    let connection: AppEnvironment.Connection

    @State private var store: MailboxesStore
    @State private var scrollTarget: String?
    @State private var createFolderContext: FolderCreateContext?
    @State private var pendingEmptyFolder: PendingEmptyFolder?
    @State private var pendingDeleteFolder: PendingDeleteFolder?

    init(environment: AppEnvironment, connection: AppEnvironment.Connection) {
        self.environment = environment
        self.connection = connection
        self._store = State(
            initialValue: MailboxesStore(
                apiClient: connection.apiClient, ledger: connection.intentLedger,
                diskCache: connection.offlineCache?.mailboxesSnapshot, membership: connection.membership,
                deviceBadge: connection.deviceBadge))
    }

    var body: some View {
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
                    "Empty \(pending.folderName)? This permanently deletes \(pending.messageCount) messages "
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
                    "Delete \(pending.folderName)? This destroys \(pending.messageCount) messages on the mail "
                        + "server. It cannot be undone."
                )
            }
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
            #endif
    }

    /// The overview, or for a person with no mail account the one field that starts the first.
    @ViewBuilder
    private var content: some View {
        if store.hasAnyAccount {
            List {
                if let bannerText = store.deadOutboxBannerText {
                    DeadOutboxBannerRow(text: bannerText) { environment.navigationPath.append(.accounts) }
                }

                // One thing at a time: the question about AI providers goes first.
                if connection.aiProviders.open.isEmpty {
                    WaysInCard(environment: environment, waysIn: connection.waysIn)
                } else {
                    Section { AiProviderQuestion(store: connection.aiProviders) }
                }
                assistantSection
                calendarSetupSection
                unifiedSection
                ForEach(store.accountSections) { section in
                    accountSection(section)
                }
                mailVerdictSection
            }
            .scrollPosition(id: $scrollTarget, anchor: .top)
            .refreshable { await store.load() }
            .safeAreaInset(edge: .top, spacing: 0) { catchingUpLine }
        } else {
            FirstOpenView(environment: environment, connection: connection)
        }
    }

    /// The overview shows the numbers it last had while the server is catching up, and says since when.
    @ViewBuilder
    private var catchingUpLine: some View {
        if case .catchingUp = connection.reachability,
            let notice = MVOfflineNotice.make(reachability: connection.reachability, savedAt: nil)
        {
            OfflineCapsule(notice: notice)
                // Clear of the first row, which it stands above here rather than over.
                .padding(.bottom, 12)
                .accessibilityIdentifier("mailboxes-catching-up")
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
                    HStack {
                        Label("Assistant", systemImage: AssistantSymbols.assistant)
                        Spacer()
                        if assistant.waitingChats > 0 {
                            Text("\(assistant.waitingChats) waiting")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.orange)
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
            Button("Sync Now") { Task { try? await store.triggerSync(accountId: section.id) } }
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
        Button("Mark All as Read") {
            if folder.badgeCount > 0 {
                environment.toasts.show(
                    MVToast(
                        variant: .info,
                        message: "Marking \(folder.badgeCount) messages — this can take a while"
                    )
                )
            }
            Task { try? await store.markAllAsRead(accountId: accountId, folderId: folder.id) }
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

private struct PendingDeleteFolder {
    let accountId: UUID
    let folderId: UUID
    let folderName: String
    let messageCount: Int
}

private struct UnifiedRowLabel: View {
    let row: MailboxesUnifiedRow
    let showTotal: Bool

    var body: some View {
        HStack {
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
            Spacer()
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
        HStack {
            Image(systemName: MVSymbols.folderIcon(specialUse: folder.specialUse, kind: folder.kind))
            Text(folder.displayName)
            Spacer()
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
            .frame(minWidth: 34, alignment: .trailing)
            .accessibilityLabel("\(count) messages")
    }
}

private struct DeadOutboxBannerRow: View {
    let text: String
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            HStack(alignment: .top) {
                Image(systemName: "exclamationmark.triangle.fill")
                Text(text)
                Spacer()
            }
        }
        .listRowBackground(MVPalette.deadBannerBackground)
        .foregroundStyle(MVPalette.deadBannerText)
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
        }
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
