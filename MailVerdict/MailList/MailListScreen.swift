import MailVerdictKit
import SwiftUI

/// The message list: one folder or unified view, the way Mail shows it. The rows are a UIKit
/// table (`MailListViewController`) for its swipes, context menu, two-finger selection and exact
/// scroll anchoring; everything around them — bars, filters, sheets, confirmations — is here.
struct MailListScreen: View {
    let scope: ListScope
    let aroundMessageId: UUID?
    let environment: AppEnvironment
    let connection: AppEnvironment.Connection

    @State private var store: MVMailListStore
    @State private var proxy = MailListControllerProxy()
    @State private var liveToken: MVSubscriptionToken?
    @State private var now = Date()
    @State private var searchText = ""
    @State private var optionsRow: MessageSummary?
    @State private var pendingOptionsAction: PendingRowAction?
    @State private var movePicker: MovePickerRequest?
    @State private var pendingMove: PendingMove?
    @State private var deleteForeverRow: MessageSummary?
    @State private var bulkConfirmation: BulkConfirmation?
    @State private var glacierMoveConfirmation: GlacierMoveConfirmation?
    @State private var pendingGlacierRestore: PendingGlacierRestore?
    @State private var glacierBulkExpungeConfirmation: GlacierBulkExpungeConfirmation?
    @State private var emptyFolderSnapshot: SelectionSnapshotResponse?
    @State private var reviewingActions = false
    @State private var askingToMarkRead = false

    init(scope: ListScope, aroundMessageId: UUID?, environment: AppEnvironment, connection: AppEnvironment.Connection) {
        self.scope = scope
        self.aroundMessageId = aroundMessageId
        self.environment = environment
        self.connection = connection
        let list = MVMailListStore(
            scope: scope, aroundMessageId: aroundMessageId, backend: connection.apiClient,
            ledger: connection.intentLedger, toasts: environment.toasts, referenceCache: connection.referenceCache,
            offlineCache: connection.offlineCache
        )
        list.takenOutboxIds = { [unsent = connection.unsent] in unsent.takenOutboxIds }
        _store = State(initialValue: list)
    }

    // The screen is built in stages, each its own property, so no single modifier chain grows
    // past what the type checker resolves in reasonable time.
    var body: some View {
        withLifecycle
    }

    private var table: some View {
        MailListTable(store: store, proxy: proxy, actions: tableActions)
            .ignoresSafeArea()
            .overlay { stateOverlay }
            .overlay(alignment: .top) {
                VStack(spacing: 0) {
                    offlineCapsule
                    newMessagesCapsule
                }
            }
            .overlay(alignment: .bottom) { actionAttentionCapsule }
            .animation(.default, value: store.newMessagesCapsuleCount)
    }

    private var withChrome: some View {
        table
            .navigationTitle(navigationTitle)
            .navigationSubtitle(navigationSubtitle)
            .navigationBarTitleDisplayMode(.inline)
            .navigationBarBackButtonHidden(store.isSelecting)
            .toolbar { toolbarContent }
            .searchable(text: $searchText, prompt: "Search")
            .searchSuggestions { searchSuggestions }
            .onChange(of: searchText) { _, text in store.setFilterText(text) }
    }

    private var withSheets: some View {
        withChrome
            .sheet(item: $optionsRow, onDismiss: runPendingOptionsAction) { row in optionsSheetContent(for: row) }
            .sheet(item: $movePicker, onDismiss: runPendingMove) { request in movePickerContent(for: request) }
    }

    private var withRowConfirmations: some View {
        withSheets
            .alert(
                "Delete this message forever?", isPresented: isPresented($deleteForeverRow),
                presenting: deleteForeverRow
            ) { (row: MessageSummary) in
                Button("Delete Forever", role: .destructive) { store.perform(.deleteForever, on: row.id) }
                Button("Cancel", role: .cancel) {}
            } message: { (row: MessageSummary) in
                Text(row.isGlacier ? GlacierDeleteWarning.message(count: 1) : Self.deleteForeverMessage)
            }
    }

    private var withBulkConfirmations: some View {
        withRowConfirmations
            .alert(bulkConfirmationTitle, isPresented: isPresented($bulkConfirmation), presenting: bulkConfirmation) {
                (confirmation: BulkConfirmation) in
                Button(confirmation.label, role: .destructive) { confirmBulk(confirmation) }
                Button("Cancel", role: .cancel) {}
            } message: { (_: BulkConfirmation) in
                Text(Self.bulkConfirmationMessage)
            }
    }

    private var withGlacierMoveConfirmation: some View {
        withBulkConfirmations
            .alert(
                glacierMoveConfirmationTitle, isPresented: isPresented($glacierMoveConfirmation),
                presenting: glacierMoveConfirmation
            ) { (confirmation: GlacierMoveConfirmation) in
                Button("Move to Glacier", role: .destructive) { performMove(confirmation.pending) }
                Button("Cancel", role: .cancel) {}
            } message: { (confirmation: GlacierMoveConfirmation) in
                Text(GlacierMoveWarning.message(count: confirmation.count))
            }
    }

    private var withGlacierRestoreConfirmation: some View {
        withGlacierMoveConfirmation
            .alert(
                pendingGlacierRestore.map { GlacierRestoreWarning.title(action: $0.action, count: $0.count) } ?? "",
                isPresented: isPresented($pendingGlacierRestore), presenting: pendingGlacierRestore
            ) { (confirmation: PendingGlacierRestore) in
                Button(GlacierRestoreWarning.confirmLabel(confirmation.action), role: .destructive) {
                    confirmation.perform()
                }
                Button("Cancel", role: .cancel) {}
            } message: { (confirmation: PendingGlacierRestore) in
                Text(GlacierRestoreWarning.message(count: confirmation.count))
            }
            .alert(
                glacierBulkExpungeTitle, isPresented: isPresented($glacierBulkExpungeConfirmation),
                presenting: glacierBulkExpungeConfirmation
            ) { (_: GlacierBulkExpungeConfirmation) in
                Button("Delete Forever", role: .destructive) {
                    Task { await store.performBulk(.expunge, confirmed: true) }
                }
                Button("Cancel", role: .cancel) {}
            } message: { (confirmation: GlacierBulkExpungeConfirmation) in
                Text(GlacierDeleteWarning.message(count: confirmation.count))
            }
    }

    private var glacierBulkExpungeTitle: String {
        let count = glacierBulkExpungeConfirmation?.count ?? 1
        return "Delete \(count) \(count == 1 ? "Message" : "Messages") Forever?"
    }

    private var withFolderConfirmations: some View {
        withGlacierRestoreConfirmation
            .alert(emptyFolderTitle, isPresented: isPresented($emptyFolderSnapshot), presenting: emptyFolderSnapshot) {
                (snapshot: SelectionSnapshotResponse) in
                Button("Empty Folder", role: .destructive) { confirmEmptyFolder(snapshot) }
                Button("Cancel", role: .cancel) {}
            } message: { (snapshot: SelectionSnapshotResponse) in
                Text(emptyFolderMessage(snapshot))
            }
    }

    private var withMarkReadQuestion: some View {
        withFolderConfirmations
            .alert("Mark all as read?", isPresented: $askingToMarkRead) {
                Button("Mark All as Read") { Task { await store.markAllAsRead() } }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Every message in \(folderName). This cannot be undone.")
            }
    }

    private var withLifecycle: some View {
        withMarkReadQuestion
            .task { await start() }
            .task { await tickClock() }
            .onDisappear { stopLiveUpdatesIfPopped() }
            #if DEBUG
                .onChange(of: MailListScreenshotStage.shared.optionsRowId) { _, rowId in
                    if let rowId, let row = store.row(id: rowId) { optionsRow = row }
                }
                .onChange(of: MailListScreenshotStage.shared.movePickerRowId) { _, rowId in
                    guard let rowId, let row = store.row(id: rowId) else { return }
                    movePicker = MovePickerRequest(
                        source: .folders(accountId: row.accountId, excludingFolderId: row.folderId), rowId: row.id
                    )
                }
                .screenshotReady(
                    route: .list(scope, aroundMessageId: aroundMessageId), environment: environment,
                    connection: connection
                )
            #endif
    }

    // MARK: - Stage pieces

    private var navigationTitle: String {
        store.isSelecting ? store.selectionTitle : store.title
    }

    private var navigationSubtitle: String {
        if store.isSelecting { return store.selectionScopeNote ?? "" }
        return store.subtitle(now: now, reachability: connection.reachability)
    }

    @ViewBuilder
    private var offlineCapsule: some View {
        if let notice = store.offlineNotice(reachability: connection.reachability, now: now) {
            OfflineCapsule(notice: notice)
                .accessibilityIdentifier("maillist-offline")
        }
    }

    private func optionsSheetContent(for row: MessageSummary) -> some View {
        optionsSheet(for: row)
            #if DEBUG
                .onAppear { MailListScreenshotStage.shared.isOptionsSheetVisible = true }
            #endif
    }

    private func movePickerContent(for request: MovePickerRequest) -> some View {
        MovePickerSheet(source: request.source, backend: connection.apiClient) { target in
            pendingMove = PendingMove(request: request, target: target)
        }
        #if DEBUG
            .onAppear { MailListScreenshotStage.shared.isMovePickerVisible = true }
        #endif
    }

    private static let deleteForeverMessage = "This removes it from the mail server. It cannot be undone."
    private static let bulkConfirmationMessage =
        "This acts on the whole selection as it stood when you selected it, resolved again at the moment you "
        + "confirm. It cannot be undone."

    private var bulkConfirmationTitle: String {
        bulkConfirmation?.title ?? ""
    }

    private var glacierMoveConfirmationTitle: String {
        GlacierMoveWarning.title(count: glacierMoveConfirmation?.count ?? 1)
    }

    private func confirmBulk(_ confirmation: BulkConfirmation) {
        Task { await store.performBulk(confirmation.action, target: confirmation.target) }
    }

    private var emptyFolderTitle: String {
        "Empty \(folderName)?"
    }

    private func emptyFolderMessage(_ snapshot: SelectionSnapshotResponse) -> String {
        "This permanently deletes \(MVCount.messages(snapshot.count)) from the mail server. It cannot be undone."
    }

    private func confirmEmptyFolder(_ snapshot: SelectionSnapshotResponse) {
        Task { await store.emptyFolder(confirmed: snapshot) }
    }

    /// Keeps "Updated … ago" current while the list stays on screen.
    private func tickClock() async {
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(30))
            now = Date()
        }
    }

    // MARK: - Bars

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        if store.isSelecting {
            ToolbarItem(placement: .topBarLeading) {
                Button(store.effectiveSelection.isEmpty ? "Select All" : "Deselect All") {
                    if store.effectiveSelection.isEmpty {
                        Task { await store.selectAll() }
                    } else {
                        store.deselectAll()
                    }
                }
                .accessibilityIdentifier("maillist-select-all")
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Done") { store.setSelecting(false) }
                    .accessibilityIdentifier("maillist-done")
            }
            // The reader's own bar: Archive and Delete, then everything else under Options.
            ToolbarItem(placement: .bottomBar) {
                Button {
                    bulk(.archive)
                } label: {
                    Label(MVMessageUIAction.archive.title, systemImage: MVSymbols.archive)
                }
                .disabled(store.effectiveSelection.isEmpty)
                .accessibilityIdentifier("maillist-bulk-archive")
            }
            ToolbarItem(placement: .bottomBar) {
                Button {
                    bulk(.trash)
                } label: {
                    Label(MVMessageUIAction.delete.title, systemImage: MVSymbols.delete)
                }
                .disabled(store.effectiveSelection.isEmpty)
                .accessibilityIdentifier("maillist-bulk-trash")
            }
            ToolbarSpacer(.flexible, placement: .bottomBar)
            ToolbarItem(placement: .bottomBar) { selectionOptionsMenu }
        } else {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Select") { store.setSelecting(true) }
                    .accessibilityIdentifier("maillist-select")
            }
            ToolbarItem(placement: .topBarTrailing) { moreMenu }
            ToolbarItem(placement: .bottomBar) { unreadFilterButton }
            ToolbarSpacer(.flexible, placement: .bottomBar)
            DefaultToolbarItem(kind: .search, placement: .bottomBar)
            ToolbarSpacer(.flexible, placement: .bottomBar)
            ToolbarItem(placement: .bottomBar) { composeButton }
        }
    }

    /// Everything the selection can do besides Archive and Delete, the way the reader's Options
    /// menu holds everything besides those two.
    private var selectionOptionsMenu: some View {
        Menu {
            Section {
                bulkButton(.markRead, .markRead)
                bulkButton(.markUnread, .markUnread)
                bulkButton(.star, .flag)
                bulkButton(.unstar, .unflag)
            }
            Section {
                Button {
                    presentBulkMove()
                } label: {
                    Label(MVMessageUIAction.moveTo.title, systemImage: MVMessageUIAction.moveTo.symbol)
                }
                .accessibilityIdentifier("maillist-bulk-move")
                // Spam/not-spam rulings against a glaciered selection are not supported
                // server-side yet -- everything else in this menu already works against it.
                if isJunkFolder {
                    bulkButton(.notJunk, .notSpam)
                } else if !isGlacierFolder {
                    bulkButton(.moveToJunk, .spam)
                }
            }
            // The glacier's own permanent delete -- unlike Archive/Trash on this same
            // selection, which restore it to the mail server, this destroys it. The only
            // copy that exists, the same reason a single glaciered row's own Delete becomes
            // Delete Forever.
            if isGlacierFolder {
                Section {
                    Button(role: .destructive) {
                        presentBulkExpunge()
                    } label: {
                        Label("Delete Forever", systemImage: MVSymbols.deleteForever)
                    }
                    .accessibilityIdentifier("maillist-bulk-delete-forever")
                }
            }
        } label: {
            Label("Options", systemImage: MVSymbols.options)
        }
        .disabled(store.effectiveSelection.isEmpty)
        .accessibilityIdentifier("maillist-bulk-options")
    }

    private func presentBulkExpunge() {
        let count = store.effectiveSelection.count
        guard count > 0 else { return }
        glacierBulkExpungeConfirmation = GlacierBulkExpungeConfirmation(count: count)
    }

    private func bulkButton(_ action: MVMessageUIAction, _ bulkAction: MVBulkAction) -> some View {
        Button {
            bulk(bulkAction)
        } label: {
            Label(action.title, mvSymbol: action.symbol)
        }
    }

    private var isJunkFolder: Bool {
        guard case .folder(_, let folderId) = scope else { return false }
        return store.context.folders[folderId]?.specialUse == "junk"
    }

    /// The account's own glacier folder — bulk actions now resolve a glacier id or scope
    /// correctly server-side, but spam/not-spam rulings against it are still refused, the same
    /// gate the single-message action set already has.
    private var isGlacierFolder: Bool {
        guard case .folder(_, let folderId) = scope else { return false }
        return store.context.folders[folderId]?.kind == "glacier"
    }

    private var moreMenu: some View {
        Menu {
            Toggle(
                isOn: Binding(get: { store.threaded }, set: { grouped in Task { await store.setThreaded(grouped) } })
            ) {
                Label("Group by Conversation", systemImage: MVSymbols.groupByConversation)
            }
            if isFolderScope {
                // Mark All as Read only ever needs `mint_selection`'s timestamp, never its
                // count -- which still resolves against the live `messages` table alone and
                // always reads 0 for the glacier -- so it works against it already.
                Button {
                    askingToMarkRead = true
                } label: {
                    Label("Mark All as Read…", systemImage: MVSymbols.markRead)
                }
                // Empty Folder… is not offered for the glacier: its confirmation count comes
                // from that same still-broken `mint_selection`, so it would always show 0 and
                // the bulk request that followed would be refused for not matching what
                // actually resolves. Revisit once that endpoint gets its own glacier branch.
                if !isGlacierFolder {
                    Button(role: .destructive) {
                        Task { emptyFolderSnapshot = await store.prepareEmptyFolder() }
                    } label: {
                        Label("Empty Folder…", systemImage: MVSymbols.delete)
                    }
                }
            }
        } label: {
            Image(systemName: MVSymbols.options)
        }
        .accessibilityLabel("More")
        .accessibilityIdentifier("maillist-more")
    }

    private var unreadFilterButton: some View {
        Button {
            Task { await store.setUnreadOnly(!store.unreadOnly) }
        } label: {
            Image(systemName: store.unreadOnly ? MVSymbols.filterUnreadFilled : MVSymbols.filterUnread)
        }
        .accessibilityLabel(store.unreadOnly ? "Show All Messages" : "Show Only Unread")
        .accessibilityIdentifier("maillist-unread-filter")
    }

    private var composeButton: some View {
        Button {
            environment.presentedCompose = ComposeIntent(kind: .new(accountId: folderAccountId))
        } label: {
            Image(systemName: MVSymbols.compose)
        }
        .accessibilityLabel("Compose")
        .accessibilityIdentifier("maillist-compose")
    }

    @ViewBuilder
    private var searchSuggestions: some View {
        let query = MVMailListStore.effectiveFilterQuery(searchText)
        if !query.isEmpty {
            Button {
                environment.navigationPath.append(.search(initialQuery: query))
            } label: {
                Label("Search all mail for “\(query)”", systemImage: "magnifyingglass")
            }
            .accessibilityIdentifier("maillist-search-all-mail")
        }
    }

    // MARK: - States

    @ViewBuilder
    private var stateOverlay: some View {
        if let error = store.context.neverConnectedError {
            ContentUnavailableView {
                Label(error, systemImage: "exclamationmark.triangle")
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(uiColor: .systemBackground))
        } else {
            switch store.phase {
            case .loading:
                if store.rows.isEmpty { skeleton }
            case .failed(let message, let detail):
                errorState(message: message, detail: detail)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color(uiColor: .systemBackground))
            case .loaded:
                if store.isFilterLoading {
                    ProgressView()
                        .padding(.top, 24)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                } else if store.rows.isEmpty {
                    EmptyStateView(
                        systemImage: "tray", message: store.emptyStateMessage,
                        actionTitle: offersShowAll ? "Show All Messages" : nil,
                        action: offersShowAll ? { Task { await store.setUnreadOnly(false) } } : nil
                    )
                }
            }
        }
    }

    private var offersShowAll: Bool {
        store.unreadOnly && !store.isFilterActive
    }

    private var skeleton: some View {
        VStack(spacing: 0) {
            ForEach(0..<8, id: \.self) { _ in
                MailListRowContent(data: .measurementSample)
                    .redacted(reason: .placeholder)
                Divider().padding(.leading, 68)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Color(uiColor: .systemBackground))
        .allowsHitTesting(false)
        .accessibilityIdentifier("maillist-loading")
    }

    /// Actions that will not go out on their own — held past their expiry, or failed — with the
    /// choice of sending, retrying or discarding them.
    @ViewBuilder
    private var actionAttentionCapsule: some View {
        if let summary = store.actionAttentionSummary, !store.isSelecting {
            Button {
                reviewingActions = true
            } label: {
                Label(summary, systemImage: MVSymbols.actionFailed)
                    .font(.subheadline.weight(.semibold))
            }
            .buttonStyle(.glass)
            .padding(.bottom, 12)
            .accessibilityIdentifier("maillist-action-attention")
            .confirmationDialog(summary, isPresented: $reviewingActions, titleVisibility: .visible) {
                if store.hasUnsentActions {
                    Button("Send Now") { store.sendUnsentActions() }
                }
                if store.hasFailedActions {
                    Button("Retry") { store.retryFailedActions() }
                }
                Button("Discard", role: .destructive) { store.discardAttentionActions() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(
                    "These changes have not reached the server. Discarding one puts the message back where it was."
                )
            }
        }
    }

    @ViewBuilder
    private var newMessagesCapsule: some View {
        let count = store.newMessagesCapsuleCount
        if count > 0 && !store.isSelecting {
            Button {
                if store.hasNewer {
                    Task { await store.jumpToLatest() }
                } else {
                    proxy.scrollToTop()
                }
            } label: {
                Label(count == 1 ? "1 New Message" : "\(count) New Messages", systemImage: "arrow.up")
                    .font(.subheadline.weight(.semibold))
            }
            .buttonStyle(.glass)
            .padding(.top, 8)
            .transition(.move(edge: .top).combined(with: .opacity))
            .accessibilityIdentifier("maillist-new-messages")
        }
    }

    // MARK: - Row actions

    private var tableActions: MailListViewController.Actions {
        MailListViewController.Actions(
            open: { row in open(row) },
            perform: { action, row in route(action, row) },
            showOptions: { row in optionsRow = row },
            openAccounts: { environment.navigationPath.append(.accounts) },
            openUnsent: { environment.reopenUnsent($0) },
            lastSettledMessageId: { ReaderSourceRegistry.shared.lastSettledMessageId(for: .list(scope)) },
            prefetch: { [threadCache = connection.threadCache] rowIds, urgent in
                if urgent {
                    for rowId in rowIds { threadCache.prefetchUrgently(rowId) }
                } else {
                    threadCache.prefetch(rowIds)
                }
            }
        )
    }

    private func open(_ row: MessageSummary) {
        if store.isDraft(row) {
            environment.presentedCompose = ComposeIntent(kind: .draft(messageId: row.id))
            return
        }
        environment.navigationPath.append(.reader(ReaderContext(source: .list(scope), messageId: row.id)))
    }

    /// Every Options surface — swipe sheet, context menu — routes through here: actions that
    /// need the composer, a picker or a confirmation are presented; everything else goes to the
    /// store.
    private func route(_ action: MVMessageUIAction, _ row: MessageSummary) {
        switch action {
        case .reply: environment.presentedCompose = ComposeIntent(kind: .reply(messageId: row.id))
        case .replyAll: environment.presentedCompose = ComposeIntent(kind: .replyAll(messageId: row.id))
        case .forward: environment.presentedCompose = ComposeIntent(kind: .forward(messageId: row.id))
        case .archive where row.isGlacier:
            pendingGlacierRestore = PendingGlacierRestore(action: .archive, count: 1) {
                store.perform(.archive, on: row.id)
            }
        case .moveTo:
            movePicker = MovePickerRequest(
                source: .folders(accountId: row.accountId, excludingFolderId: row.folderId), rowId: row.id
            )
        case .deleteForever: deleteForeverRow = row
        default: store.perform(action, on: row.id)
        }
    }

    private func optionsSheet(for row: MessageSummary) -> some View {
        MailOptionsSheet(
            header: store.rowData(for: row),
            groups: MessageActionSet.actions(for: store.actionContext(for: row, surface: .swipeSheet)),
            actsOnLatestInConversation: store.identity.threaded && (row.threadCount ?? 1) > 1,
            verdictIsSpam: row.verdictIsSpam
        ) { action in
            pendingOptionsAction = PendingRowAction(action: action, row: row)
        }
    }

    private func runPendingOptionsAction() {
        guard let pending = pendingOptionsAction else { return }
        pendingOptionsAction = nil
        route(pending.action, pending.row)
    }

    private func runPendingMove() {
        guard let pending = pendingMove else { return }
        pendingMove = nil
        // The glacier is the one Move-picker target that is not on the mail server at all —
        // confirmed before it happens, naming the count, rather than performed straight away like
        // every other target.
        if pending.target.isGlacier {
            let count = pending.request.rowId != nil ? 1 : store.effectiveSelection.count
            glacierMoveConfirmation = GlacierMoveConfirmation(pending: pending, count: count)
            return
        }
        // The reverse direction: moving out of the glacier to an ordinary folder restores the
        // message (or the whole selection) to the mail server, the same consequence Archive and
        // Trash have from there -- confirmed the same way, rather than performed straight away.
        if isMoveSourceGlacier(pending) {
            let count = pending.request.rowId != nil ? 1 : store.effectiveSelection.count
            pendingGlacierRestore = PendingGlacierRestore(action: .move, count: count) {
                performMove(pending)
            }
            return
        }
        performMove(pending)
    }

    private func isMoveSourceGlacier(_ pending: PendingMove) -> Bool {
        if let rowId = pending.request.rowId {
            return store.row(id: rowId)?.isGlacier ?? false
        }
        return isGlacierFolder
    }

    private func performMove(_ pending: PendingMove) {
        if let rowId = pending.request.rowId {
            store.perform(.moveTo, on: rowId, target: pending.target)
        } else {
            bulk(.move, target: pending.target)
        }
    }

    // MARK: - Bulk actions

    private func bulk(_ action: MVBulkAction, target: MVMoveTarget? = nil) {
        let selection = store.effectiveSelection
        guard !selection.isEmpty else { return }
        // Archive and Trash on a selection sitting in the glacier restore it to the mail
        // server -- the bottom bar offers both unconditionally, so this is the one place that
        // distinguishes the glacier's "leave the folder" from every other folder's.
        if isGlacierFolder, action == .archive || action == .trash {
            let restoreAction: GlacierRestoreWarning.Action = action == .archive ? .archive : .trash
            pendingGlacierRestore = PendingGlacierRestore(action: restoreAction, count: selection.count) {
                Task { await store.performBulk(action, target: target) }
            }
            return
        }
        if MVBulkRequestBuilder.needsConfirmation(selection, action: action) {
            bulkConfirmation = BulkConfirmation(action: action, target: target, count: selection.count)
        } else {
            Task { await store.performBulk(action, target: target) }
        }
    }

    /// A unified view's selection spans accounts, so its destinations are the unified views;
    /// a folder's are the folders of its own account.
    private func presentBulkMove() {
        switch scope {
        case .folder(let accountId, let folderId):
            movePicker = MovePickerRequest(
                source: .folders(accountId: accountId, excludingFolderId: folderId), rowId: nil)
        case .unified:
            movePicker = MovePickerRequest(source: .unifiedViews, rowId: nil)
        }
    }

    // MARK: - Lifecycle

    private func start() async {
        #if DEBUG
            if MVFixtureLaunch.isEnabled() { MVMailListFixtures.register() }
        #endif
        #if DEBUG
            MailListScreenshotStage.shared.store = store
        #endif
        // Before any row can push the reader, which finds this store here; held weakly, so
        // the screen keeps owning it.
        ReaderSourceRegistry.shared.register(store, for: .list(scope))
        subscribeToLiveUpdates()
        await store.start()
    }

    /// Kept for as long as the list is on the navigation stack — including while the reader
    /// covers it, since the list stays mounted there and must stay current for Back.
    private func subscribeToLiveUpdates() {
        guard liveToken == nil else { return }
        liveToken = connection.liveEventHub.subscribe(store)
    }

    private func stopLiveUpdatesIfPopped() {
        guard !environment.navigationPath.contains(.list(scope, aroundMessageId: aroundMessageId)),
            let liveToken
        else { return }
        connection.liveEventHub.unsubscribe(liveToken)
        self.liveToken = nil
    }

    // MARK: - Helpers

    private var isFolderScope: Bool {
        if case .folder = scope { return true }
        return false
    }

    private var folderAccountId: UUID? {
        if case .folder(let accountId, _) = scope { return accountId }
        return nil
    }

    private var folderName: String {
        guard case .folder(_, let folderId) = scope, let folder = store.context.folders[folderId] else {
            return "Folder"
        }
        return folderDisplayName(
            imapName: folder.imapName, displayName: folder.displayName, specialUse: folder.specialUse)
    }

    private func errorState(message: String, detail: String) -> some View {
        var view = ErrorStateView(message: message) { Task { await store.retry() } }
        view.technicalDetail = detail
        return view
    }

    private func isPresented<T>(_ item: Binding<T?>) -> Binding<Bool> {
        Binding(get: { item.wrappedValue != nil }, set: { if !$0 { item.wrappedValue = nil } })
    }
}

private struct PendingRowAction {
    let action: MVMessageUIAction
    let row: MessageSummary
}

/// The Move picker for one row (`rowId`) or for the selection.
private struct MovePickerRequest: Identifiable {
    let id = UUID()
    let source: MovePickerSheet.Source
    let rowId: UUID?
}

private struct PendingMove {
    let request: MovePickerRequest
    let target: MVMoveTarget
}

/// A chosen move target that is the glacier, waiting on the confirmation `GlacierMoveWarning`
/// requires before it is actually sent.
private struct GlacierMoveConfirmation: Identifiable {
    let id = UUID()
    let pending: PendingMove
    let count: Int
}

/// Archive, Trash or an explicit Move that would restore a glaciered row (or a selection sitting
/// entirely in the glacier) to the mail server, waiting on `GlacierRestoreWarning`'s confirmation
/// before `perform` is allowed to run -- one type shared by the row-level and select-mode paths,
/// since the wording and the shape of the wait are identical either way.
private struct PendingGlacierRestore: Identifiable {
    let id = UUID()
    let action: GlacierRestoreWarning.Action
    let count: Int
    let perform: () -> Void
}

/// A glacier-scoped selection's own permanent delete, waiting on `GlacierDeleteWarning`'s
/// confirmation -- the bulk counterpart of a single glaciered row's Delete Forever.
private struct GlacierBulkExpungeConfirmation: Identifiable {
    let id = UUID()
    let count: Int
}

/// A bulk action over a select-all selection that cannot be undone, waiting on confirmation.
private struct BulkConfirmation: Identifiable {
    let id = UUID()
    let action: MVBulkAction
    let target: MVMoveTarget?
    let count: Int

    var label: String {
        switch action {
        case .move: return "Move to \(target?.name ?? "Folder")"
        case .trash: return "Move to Trash"
        case .spam: return "Move to Junk"
        case .expunge: return "Delete Forever"
        default: return action.phrase.capitalized
        }
    }

    var title: String {
        "\(label) \(count) \(count == 1 ? "message" : "messages")?"
    }
}
