import Foundation
import Observation

/// What a page slot shows for one row.
public enum ReaderPageState: Sendable, Equatable {
    case loading
    case loaded(ReaderConversation)
    case failed(String)
}

/// A change a page applies to its web view.
public enum ReaderPageUpdate: Sendable, Equatable {
    /// A whole new document. `revealsOpened` scrolls the opened message to the top once it loads.
    case document(html: String, revealsOpened: Bool)
    /// The conversation gained or lost messages, or the theme changed: the page notes its reading
    /// position and which messages are expanded, asks `rebuiltDocument(for:expandedElementIds:)`
    /// for the new document, and puts the position back.
    case rebuild
    /// One block swapped in place — scroll, zoom and find all survive.
    case replaceBlock(elementId: String, html: String)
    /// An adaptive body's host takes another scheme (`--mv-flow`): only colours change, so nothing
    /// moves and find survives.
    case setFlow(elementId: String, scheme: MVCanvas)
    /// A message became read or unread: the mark on its folded row follows, and nothing else moves.
    case setUnread(elementId: String, Bool)
}

/// What the screen does after an action on the current message.
public enum ReaderActionOutcome: Sendable, Equatable {
    case stay
    case advance(to: UUID, direction: MVAutoAdvanceDirection)
    case close
}

/// Everything behind a reader screen that is not a view: the conversation per page, the
/// reference data, the per-message scheme choices and invitation cards, the rules that run when a
/// page settles, every message action, and live updates. Actions are intents on the connection's
/// `MVIntentLedger`, and every conversation is read through it, so the reader and the list it came
/// from show the same state from the same place.
@Observable
@MainActor
public final class ReaderSession {
    public let context: ReaderContext
    public let paging: ReaderPagingStore
    public private(set) var pages: [UUID: ReaderPageState] = [:]
    /// The app's theme: the page's own chrome and plain-text bodies follow it.
    public private(set) var theme: MVCanvas
    /// Whether the dark theme also draws mail dark (Settings > Appearance); off, every mail keeps
    /// its original colours unless switched one by one.
    public private(set) var darkensMail: Bool
    /// Changes whenever something the Options menu or the bars read changes — read and star
    /// state, a folder's role, a message's scheme.
    public private(set) var revision = 0
    /// Pages showing the offline cache's copy because the server could not be reached, with when
    /// each copy was saved. A page leaves once the server answers for it.
    private var savedCopies: [UUID: Date] = [:]

    @ObservationIgnored public var onPageUpdate: (@MainActor (_ rowId: UUID, ReaderPageUpdate) -> Void)?
    @ObservationIgnored public var onToast: (@MainActor (MVToast) -> Void)?
    /// The current row turned out not to exist any more — the pager slides on or closes.
    @ObservationIgnored public var onCurrentRemoved: (@MainActor (ReaderRemoval) -> Void)?

    @ObservationIgnored public let api: MVApiClient
    /// Serves a page's inline images and sender photos, from the offline cache when need be.
    @ObservationIgnored public let resources: MVReaderResourceLoader
    @ObservationIgnored private let ledger: MVIntentLedger
    /// The ledger's sequence when each page's conversation was read.
    @ObservationIgnored private var pageSequences: [UUID: Int] = [:]
    @ObservationIgnored public let lookups: ReaderLookups
    /// The app's one \"where is this message now\" resolver — shared, so Show in Folder answers from
    /// the same unified-view membership the rest of the app uses.
    @ObservationIgnored private let placeResolver: MVMessagePlaceResolver
    @ObservationIgnored private weak var source: (any ReaderListSource)?
    @ObservationIgnored private let registry: ReaderSourceRegistry
    @ObservationIgnored private let tracker: MVExplicitUnreadTracker
    @ObservationIgnored private let schemeStore: MVMessageSchemeStore
    @ObservationIgnored private var schemeChoices: MVMessageSchemeChoices
    @ObservationIgnored private var folderRoles: [UUID: String] = [:]
    @ObservationIgnored private var avatarSources: [UUID: [String: String]] = [:]
    @ObservationIgnored private var invitations: [UUID: InvitationStore] = [:]
    @ObservationIgnored private var loadTasks: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored private var settledRowId: UUID?
    /// The folder each page's own message was in when the page first showed it.
    @ObservationIgnored private var openedInFolders: [UUID: UUID] = [:]
    @ObservationIgnored private var readRulesApplied: Set<UUID> = []
    /// The messages each page has unfolded when it is first drawn.
    @ObservationIgnored private var unfolded: [UUID: Set<UUID>] = [:]
    /// Messages a drawn page has yet to unfold: the server said unread where a saved copy said read.
    @ObservationIgnored private var toUnfold: [UUID: Set<UUID>] = [:]
    /// The unfolded messages each page last had on the screen.
    @ObservationIgnored private var onScreen: [UUID: Set<UUID>] = [:]
    /// The messages each page has dealt with once, so one marked unread by hand while it is on the
    /// screen stays unread.
    @ObservationIgnored private var readHere: [UUID: Set<UUID>] = [:]
    /// The unread marks each page shows.
    @ObservationIgnored private var markedUnread: [UUID: Set<UUID>] = [:]
    /// Pages drawn from a cached copy whose revalidation has not answered yet. Their read rules
    /// wait for it: the copy can say read when the message is not.
    @ObservationIgnored private var awaitingRevalidation: Set<UUID> = []
    @ObservationIgnored private let cacheDirectory: URL
    /// Conversations fetched ahead of the reader (`MVThreadCache`): a page with a recent copy is
    /// drawn from it at once and revalidated behind it.
    @ObservationIgnored private let threadCache: MVThreadCache?
    /// Where every conversation this reader reads is kept for reading offline, when there is one.
    @ObservationIgnored private let offlineCache: MVOfflineCache?
    /// Whether the live stream is up, as the hub last said; `nil` before it has said anything.
    @ObservationIgnored private var isConnected: Bool?
    /// Reads saved pages again while the live stream is up, which no reconnect would.
    @ObservationIgnored private let savedCopyRetry: MVSavedCopyRetry

    public init(
        context: ReaderContext, api: MVApiClient, ledger: MVIntentLedger, placeResolver: MVMessagePlaceResolver,
        theme: MVCanvas, darkensMail: Bool = true, registry: ReaderSourceRegistry = .shared,
        tracker: MVExplicitUnreadTracker = .shared, schemeStore: MVMessageSchemeStore = MVMessageSchemeStore(),
        cacheDirectory: URL = FileManager.default.temporaryDirectory, threadCache: MVThreadCache? = nil,
        referenceCache: MVReferenceCache? = nil, offlineCache: MVOfflineCache? = nil,
        savedCopyRetryDelays: [TimeInterval] = MVSavedCopyRetry.defaultDelays
    ) {
        self.context = context
        self.api = api
        self.ledger = ledger
        self.placeResolver = placeResolver
        self.theme = theme
        self.darkensMail = darkensMail
        self.registry = registry
        self.tracker = tracker
        self.schemeStore = schemeStore
        self.schemeChoices = schemeStore.load()
        self.threadCache = threadCache
        self.offlineCache = offlineCache
        self.savedCopyRetry = MVSavedCopyRetry(delays: savedCopyRetryDelays)
        self.resources = MVReaderResourceLoader(api: api, offlineCache: offlineCache)
        self.lookups = ReaderLookups(api: api, cache: referenceCache)
        self.cacheDirectory = cacheDirectory.appendingPathComponent("attachments", isDirectory: true)
        let source = registry.source(for: context.source)
        self.source = source
        self.paging = ReaderPagingStore(
            openedId: context.messageId, source: source, hiddenIds: { [weak ledger] in ledger?.hiddenMessageIds ?? [] })
        paging.onCurrentLeft = { [weak self] in self?.sayWhereItWent() }
        paging.startObservingSource()
        ledger.addObserver(self)
    }

    // MARK: Reading state

    public var title: String? {
        source?.readerTitle
    }

    public var currentRowId: UUID { paging.currentId }

    /// A page's conversation as it stands, with every outstanding change applied.
    public func conversation(for rowId: UUID) -> ReaderConversation? {
        guard var conversation = storedConversation(for: rowId) else { return nil }
        let sequence = pageSequences[rowId] ?? 0
        conversation.messages = conversation.messages.map { ledger.project(message: $0, baseSequence: sequence) }
        return conversation
    }

    /// As the server last gave it — what every write to `pages` starts from.
    private func storedConversation(for rowId: UUID) -> ReaderConversation? {
        if case .loaded(let conversation) = pages[rowId] { return conversation }
        return nil
    }

    /// Whether a change to the current message is waiting on the network, or was refused.
    public var currentActionState: MVIntentRowState {
        currentPrimary.map { ledger.rowState(for: $0.id) } ?? .none
    }

    /// The capsule saying the current page is not live, or `nil` while it is.
    public func offlineNotice(reachability: MVReachability, now: Date = Date()) -> MVOfflineNotice? {
        MVOfflineNotice.make(reachability: reachability, savedAt: savedCopies[currentRowId], now: now)
    }

    public var currentActionStatusText: String? {
        switch currentActionState {
        case .none: return nil
        case .waiting: return "Waiting for the network"
        case .failed: return "A change was not saved"
        }
    }

    public var currentPrimary: MessageDetail? {
        conversation(for: currentRowId)?.primary
    }

    public func folderRole(of message: MessageDetail) -> String? {
        folderRoles[message.folderId]
    }

    /// Which mail the buttons are for, where the page shows several: "Open: Bob Keller · 3 mails".
    public var openMailLine: String? {
        guard let conversation = conversation(for: currentRowId), let primary = conversation.primary,
            conversation.mailCount > 1
        else { return nil }
        return "Open: \(extractSenderName(primary.fromAddr)) · \(conversation.mailCount) mails"
    }

    public var isCurrentInArchive: Bool {
        currentPrimary.map { folderRole(of: $0) == "archive" } ?? false
    }

    public var isCurrentInTrash: Bool {
        currentPrimary.map { folderRole(of: $0) == "trash" } ?? false
    }

    /// A glaciered message is the only copy that exists, the same reason Trash's own "Delete"
    /// turns into "Delete Forever" — checked directly on the model rather than through
    /// `folderRole(of:)`, which looks up the folder's `special_use` and the glacier's own
    /// synthetic folder carries none.
    public var isCurrentInGlacier: Bool {
        currentPrimary?.isGlacier ?? false
    }

    /// The Options menu's input for the current message, or `nil` until it has loaded. The two
    /// flags say what the app around the reader offers: the calendar and contacts areas, and a quick
    /// sheet for a new event.
    public func optionsContext(
        offersCalendarAndContacts: Bool = false, offersNewEvent: Bool = false
    ) -> MVMessageContext? {
        guard let message = currentPrimary else { return nil }
        let role = folderRole(of: message)
        let actionSource: MVMessageActionSource
        switch context.source {
        case .list: actionSource = .list
        case .search: actionSource = .search
        case .spamReview: actionSource = .spamReview
        case .order: actionSource = .order
        }
        return MVMessageContext(
            surface: .readerOptionsMenu, source: actionSource, isRead: message.isSeen, isStarred: message.isFlagged,
            isInTrash: role == "trash", isInJunk: role == "junk", isInGlacier: message.isGlacier,
            verdict: message.verdict.map { MVMessageVerdictContext(isSpam: $0.isSpam, modelUsed: $0.modelUsed) },
            hasBlockedImages: !message.isTruncated && message.hasBlockedImages && !message.imagesAllowed,
            scheme: schemeContext(of: message), offersCalendarAndContacts: offersCalendarAndContacts,
            offersNewEvent: offersNewEvent, isInArchive: role == "archive",
            mailsInConversation: conversationMembers(in: message.folderId).count)
    }

    /// The mails of the open conversation in one folder, which is what an action on the conversation takes.
    private func conversationMembers(in folderId: UUID) -> [MessageDetail] {
        (conversation(for: currentRowId)?.messages ?? []).filter {
            $0.folderId == folderId && !$0.isGlacier && !$0.isDraft
        }
    }

    /// What an adaptive body shows in without a choice of its own: dark when the theme is dark and
    /// darkens mail.
    public var themeScheme: MVCanvas {
        theme == .dark && darkensMail ? .dark : .light
    }

    /// The scheme `message`'s body shows in, when it is an adaptive body the reader draws.
    func adaptiveScheme(of message: MessageDetail) -> MVCanvas? {
        guard isDrawnHTML(message), message.bodyAppearance == .adaptive else { return nil }
        return schemeChoices.choice(for: message.id) ?? themeScheme
    }

    private func isDrawnHTML(_ message: MessageDetail) -> Bool {
        !(message.bodyHtml ?? "").isEmpty && !message.isTruncated
    }

    private func schemeContext(of message: MessageDetail) -> MVMessageSchemeContext {
        if let scheme = adaptiveScheme(of: message) { return .adaptive(scheme) }
        // `nil` is a copy from before the server said (a saved page), not a body it could not adapt.
        if isDrawnHTML(message), message.bodyAppearance == .plain, themeScheme == .dark { return .originalOnly }
        return .none
    }

    /// Whether a page may show remote images at all — the content rule list it loads under.
    public func imagesAllowed(for rowId: UUID) -> Bool {
        conversation(for: rowId)?.messages.contains { $0.imagesAllowed } ?? false
    }

    // MARK: Pages

    /// The document a slot shows for a row right now; starts loading the row when needed.
    public func document(for rowId: UUID) -> (html: String, revealsOpened: Bool) {
        ensureLoaded(rowId)
        switch pages[rowId] {
        case .loaded(let conversation):
            return (draw(conversation, options: options(for: rowId), rowId: rowId), true)
        case .failed(let message):
            return (ConversationDocumentBuilder.errorDocument(message: message, theme: theme), false)
        case .loading, nil:
            return (ConversationDocumentBuilder.loadingDocument(theme: theme), false)
        }
    }

    public func rebuiltDocument(for rowId: UUID, expandedElementIds: [String]) -> String {
        guard let conversation = conversation(for: rowId) else { return document(for: rowId).html }
        let open = Set(expandedElementIds)
        var options = options(for: rowId)
        let expanded = conversation.messages.filter {
            open.contains(ConversationDocumentBuilder.messageElementId($0.id))
        }
        if !expanded.isEmpty {
            options.expandedIds = Set(expanded.map(\.id)).union(toUnfold[rowId] ?? [])
        }
        toUnfold[rowId] = nil
        return draw(conversation, options: options, rowId: rowId)
    }

    /// A page's whole document, noting the unread marks it shows.
    private func draw(_ conversation: ReaderConversation, options: ReaderDocumentOptions, rowId: UUID) -> String {
        markedUnread[rowId] = Self.unreadIds(conversation)
        return ConversationDocumentBuilder.document(for: conversation, options: options)
    }

    private static func unreadIds(_ conversation: ReaderConversation) -> Set<UUID> {
        Set(conversation.messages.filter { !$0.isSeen }.map(\.id))
    }

    /// Brings the unread marks a drawn page shows in line with the conversation as it stands.
    private func updateUnreadMarks(_ rowId: UUID) {
        guard let shown = markedUnread[rowId], let conversation = conversation(for: rowId) else { return }
        let unread = Self.unreadIds(conversation)
        markedUnread[rowId] = unread
        for message in conversation.messages where unread.contains(message.id) != shown.contains(message.id) {
            emit(
                rowId,
                .setUnread(
                    elementId: ConversationDocumentBuilder.messageElementId(message.id), unread.contains(message.id)))
        }
    }

    /// Starts loading `rowId` unless it already is. A recent copy in the thread cache, with the
    /// folders and photos it needs also cached, is drawn in the same call — the page's first
    /// document is then the conversation itself rather than a loading placeholder — and
    /// revalidated behind it.
    public func ensureLoaded(_ rowId: UUID) {
        guard pages[rowId] == nil else { return }
        if let cached = threadCache?.cached(rowId), !cached.messages.isEmpty,
            applyReferenceDataIfCached(for: cached.messages, rowId: rowId)
        {
            awaitingRevalidation.insert(rowId)
            show(cached, for: rowId, readAt: 0)
            refresh(rowId) { [weak self] in
                guard let self, self.awaitingRevalidation.remove(rowId) != nil else { return }
                if rowId == self.settledRowId { self.applyReadRules(rowId) }
            }
            return
        }
        load(rowId)
    }

    public func retry(_ rowId: UUID) {
        pages[rowId] = nil
        ensureLoaded(rowId)
        emit(rowId, .document(html: ConversationDocumentBuilder.loadingDocument(theme: theme), revealsOpened: false))
    }

    public func setTheme(_ newTheme: MVCanvas) {
        guard newTheme != theme else { return }
        theme = newTheme
        redrawAllPages()
    }

    public func setDarkensMail(_ darkens: Bool) {
        guard darkens != darkensMail else { return }
        darkensMail = darkens
        redrawAllPages()
    }

    private func redrawAllPages() {
        revision += 1
        for rowId in pages.keys {
            emit(
                rowId,
                conversation(for: rowId) != nil
                    ? .rebuild : .document(html: document(for: rowId).html, revealsOpened: false))
        }
    }

    private func load(_ rowId: UUID) {
        pages[rowId] = .loading
        loadTasks[rowId]?.cancel()
        loadTasks[rowId] = Task { [weak self] in
            guard let self else { return }
            // A thread cache may hand over a fetch that began before this one, at a sequence
            // unknown here; 0 keeps every intent not yet retired applying over it.
            let readAt = self.threadCache == nil ? self.ledger.sequence : 0
            do {
                let thread = try await self.fetchThread(rowId)
                guard !Task.isCancelled else { return }
                await self.apply(thread, to: rowId, readAt: readAt)
            } catch {
                guard !Task.isCancelled else { return }
                if error.mvIsServerUnreachable, await self.showOfflineCopy(rowId) { return }
                self.loadFailed(rowId, error: error)
            }
        }
    }

    /// Through the thread cache when there is one, joining a prefetch already in flight and
    /// keeping the answer for the next open.
    private func fetchThread(_ rowId: UUID) async throws -> ThreadResponse {
        guard let threadCache else { return try await api.getThread(messageId: rowId, appearance: .adaptive) }
        return try await threadCache.thread(for: rowId)
    }

    private func apply(_ thread: ThreadResponse, to rowId: UUID, readAt: Int) async {
        guard !thread.messages.isEmpty else {
            loadFailed(rowId, error: MVError.http(statusCode: 404, reason: "Not Found"))
            return
        }
        await prepareReferenceData(for: thread.messages, rowId: rowId)
        guard pages[rowId] != nil else { return }
        show(thread, for: rowId, readAt: readAt)
        saveOfflineCopy(thread, for: rowId)
    }

    /// The copy the offline cache holds for `rowId`, drawn in place of a read the server could not
    /// answer. Its read rules wait for the server, like any cached copy's: the copy can say unread
    /// when the message has been read since. `false` when there is no copy, or the page was let go
    /// meanwhile.
    private func showOfflineCopy(_ rowId: UUID) async -> Bool {
        guard let offlineCache, let saved = await offlineCache.conversation(for: rowId) else { return false }
        let savedRoles = await offlineCache.folderRoles()
        guard !Task.isCancelled, pages[rowId] != nil else { return false }
        // Folder roles and photos from memory when there; otherwise the roles kept on disk, so
        // Delete still reads Delete Forever in Trash.
        if !applyReferenceDataIfCached(for: saved.thread.messages, rowId: rowId) {
            for (folderId, role) in savedRoles where folderRoles[folderId] == nil { folderRoles[folderId] = role }
        }
        savedCopies[rowId] = saved.savedAt
        awaitingRevalidation.insert(rowId)
        show(saved.thread, for: rowId, readAt: 0)
        retrySavedCopiesWhileConnected()
        return true
    }

    private func saveOfflineCopy(_ thread: ThreadResponse, for rowId: UUID) {
        guard let offlineCache else { return }
        Task { await offlineCache.saveConversation(thread, for: rowId) }
    }

    /// Back online: every page drawn from the offline cache is read again, and every page that
    /// had nothing saved loads.
    private func revalidateSavedCopies() {
        for rowId in savedCopies.keys { refresh(rowId) }
        for (rowId, state) in pages where state == .failed(Self.notSavedOfflineMessage) { retry(rowId) }
    }

    /// A saved page shown while the live stream is up has no reconnect coming to replace it; every
    /// one is read again on `MVSavedCopyRetry`'s schedule until the server answers for it.
    private func retrySavedCopiesWhileConnected() {
        savedCopyRetry.start(
            while: { [weak self] in self.map { !$0.savedCopies.isEmpty && $0.isConnected == true } ?? false },
            attempt: { [weak self] in
                guard let self else { return }
                for rowId in self.savedCopies.keys {
                    await withCheckedContinuation { continuation in
                        self.refresh(rowId) { continuation.resume() }
                    }
                }
            })
    }

    /// The server answered for a page drawn from the offline cache — whichever refresh asked —
    /// so the page is live again and its read rules may run.
    private func savedCopyRevalidated(_ rowId: UUID) {
        guard savedCopies.removeValue(forKey: rowId) != nil else { return }
        if awaitingRevalidation.remove(rowId) != nil, rowId == settledRowId { applyReadRules(rowId) }
    }

    /// `readAt` is the ledger's sequence when `thread` was read; a cached copy's is unknown, so 0.
    private func show(_ thread: ThreadResponse, for rowId: UUID, readAt: Int) {
        let conversation = ReaderConversation(messages: thread.messages, openedId: rowId)
        pages[rowId] = .loaded(conversation)
        pageSequences[rowId] = readAt
        if openedInFolders[rowId] == nil {
            openedInFolders[rowId] = thread.messages.first { $0.id == rowId }?.folderId
        }
        unfolded[rowId] = ReaderReadPolicy.unfoldedIds(
            thread: thread.messages, openedId: rowId, folderIds: groupedFolderIds(for: rowId))
        revision += 1
        emit(
            rowId,
            .document(html: draw(conversation, options: options(for: rowId), rowId: rowId), revealsOpened: true))
        loadInvitations(for: conversation, rowId: rowId)
        if rowId == settledRowId { applyReadRules(rowId) }
    }

    /// The folders a row counts its unread mails in, where rows are whole conversations.
    private func groupedFolderIds(for rowId: UUID) -> [UUID]? {
        (source as? any ReaderConversationScopedSource)?.conversationFolderIds(for: rowId)
    }

    private func loadFailed(_ rowId: UUID, error: Error) {
        if error.mvIsNotFound {
            pages[rowId] = .failed("That message no longer exists")
            if rowId == currentRowId {
                onToast?(MVToast(variant: .info, message: "That message no longer exists"))
                if let removal = paging.remove(rowId) { onCurrentRemoved?(removal) }
            } else {
                _ = paging.remove(rowId)
            }
        } else if offlineCache != nil, error.mvIsServerUnreachable {
            pages[rowId] = .failed(Self.notSavedOfflineMessage)
        } else {
            pages[rowId] = .failed(error.mvUserMessage)
        }
        emit(rowId, .document(html: document(for: rowId).html, revealsOpened: false))
    }

    /// Folder roles and sender photos, fetched before the first document so it already carries
    /// the right Delete/Junk labels and avatars rather than redrawing a moment later.
    private func prepareReferenceData(for messages: [MessageDetail], rowId: UUID) async {
        var folders: [UUID: [FolderResponse]] = [:]
        var indexes: [UUID: ContactPhotoIndexResponse] = [:]
        for accountId in Set(messages.map(\.accountId)) {
            async let accountFolders = lookups.folders(accountId: accountId)
            async let index = lookups.photoIndex(accountId: accountId)
            folders[accountId] = await accountFolders
            indexes[accountId] = await index
        }
        applyReferenceData(folders: folders, indexes: indexes, messages: messages, rowId: rowId)
    }

    /// The synchronous half of `prepareReferenceData`: `false`, changing nothing, unless every
    /// account's folders and photo index are already cached.
    private func applyReferenceDataIfCached(for messages: [MessageDetail], rowId: UUID) -> Bool {
        var folders: [UUID: [FolderResponse]] = [:]
        var indexes: [UUID: ContactPhotoIndexResponse] = [:]
        for accountId in Set(messages.map(\.accountId)) {
            guard let accountFolders = lookups.cachedFolders(accountId: accountId),
                let index = lookups.cachedPhotoIndex(accountId: accountId)
            else { return false }
            folders[accountId] = accountFolders
            indexes[accountId] = index
        }
        applyReferenceData(folders: folders, indexes: indexes, messages: messages, rowId: rowId)
        return true
    }

    private func applyReferenceData(
        folders: [UUID: [FolderResponse]], indexes: [UUID: ContactPhotoIndexResponse], messages: [MessageDetail],
        rowId: UUID
    ) {
        for folder in folders.values.joined() {
            if let role = folder.specialUse { folderRoles[folder.id] = role }
        }
        var sources: [String: String] = [:]
        for message in messages {
            let email = extractEmail(message.fromAddr).lowercased()
            if let src = ReaderLookups.avatarSource(
                for: email, in: indexes[message.accountId], imagesAllowed: message.imagesAllowed)
            {
                sources[email] = src
            }
        }
        avatarSources[rowId] = sources
    }

    private func options(for rowId: UUID) -> ReaderDocumentOptions {
        var options = ReaderDocumentOptions(
            theme: theme, themeScheme: themeScheme, avatarSources: avatarSources[rowId] ?? [:],
            expandedIds: unfolded[rowId], now: Date())
        if let conversation = conversation(for: rowId) {
            for message in conversation.messages {
                if let choice = schemeChoices.choice(for: message.id) { options.schemeChoices[message.id] = choice }
                if let card = invitations[message.id], card.model != nil {
                    options.invitationCards[message.id] = card.slotHTML
                }
            }
        }
        return options
    }

    private func emit(_ rowId: UUID, _ update: ReaderPageUpdate) {
        onPageUpdate?(rowId, update)
    }

    // MARK: Moved by somebody else

    /// The list dropped the open message: another device moved it, or a rule sorted it a moment after it
    /// came. It stays open, and what became of it is said. A row that only gave its place to a newer
    /// message of its conversation has moved nowhere, and nothing is said.
    private func sayWhereItWent() {
        let rowId = currentRowId
        guard let before = openedInFolders[rowId] else { return }
        Task { [weak self, api, lookups] in
            do {
                let message = try await api.getMessage(id: rowId)
                guard message.folderId != before else { return }
                lookups.invalidateFolders()
                let folder = await lookups.folders(accountId: message.accountId).first { $0.id == message.folderId }
                let name = folder.map {
                    folderDisplayName(imapName: $0.imapName, displayName: $0.displayName, specialUse: $0.specialUse)
                }
                self?.onToast?(
                    MVToast(variant: .info, message: "This mail was moved to \(name ?? "another folder")"))
            } catch  where error.mvIsNotFound {
                self?.onToast?(MVToast(variant: .info, message: "This mail was deleted"))
            } catch {
                // Without an answer there is nothing certain to say.
            }
        }
    }

    // MARK: Settling

    /// The pager came to rest on `rowId` — the only moment reading counts: a neighbour loaded in
    /// the background is never marked read.
    public func didSettle(on rowId: UUID) {
        settledRowId = rowId
        registry.recordSettled(rowId, for: context.source)
        ensureLoaded(rowId)
        var keep: Set<UUID> = [rowId]
        for case .message(let id)? in [paging.older, paging.newer] {
            ensureLoaded(id)
            keep.insert(id)
        }
        evictPages(keeping: keep)
        if conversation(for: rowId) != nil { applyReadRules(rowId) }
        Task { [paging] in await paging.loadMoreIfNeeded() }
    }

    private func evictPages(keeping keep: Set<UUID>) {
        for rowId in pages.keys where !keep.contains(rowId) {
            loadTasks[rowId]?.cancel()
            loadTasks[rowId] = nil
            if let conversation = conversation(for: rowId) {
                for message in conversation.messages { invitations[message.id] = nil }
            }
            pages[rowId] = nil
            pageSequences[rowId] = nil
            avatarSources[rowId] = nil
            openedInFolders[rowId] = nil
            readRulesApplied.remove(rowId)
            unfolded[rowId] = nil
            toUnfold[rowId] = nil
            onScreen[rowId] = nil
            readHere[rowId] = nil
            markedUnread[rowId] = nil
            awaitingRevalidation.remove(rowId)
            savedCopies[rowId] = nil
        }
    }

    private func applyReadRules(_ rowId: UUID) {
        guard !readRulesApplied.contains(rowId), !awaitingRevalidation.contains(rowId),
            let conversation = conversation(for: rowId),
            let primary = conversation.primary
        else { return }
        readRulesApplied.insert(rowId)
        readHere[rowId, default: []].insert(primary.id)
        Task { [weak self] in
            guard let self else { return }
            await self.markReadIfNeeded(primary)
            self.updateUnreadMarks(rowId)
            await self.dismissAlerts(for: [primary.id])
        }
        readWhatIsOnScreen(rowId)
    }

    /// A page says which unfolded messages the person has in front of them. They count as read then,
    /// and not before: one further down, or folded, stays unread.
    public func messagesOnScreen(_ ids: Set<UUID>, for rowId: UUID) {
        onScreen[rowId] = ids
        readWhatIsOnScreen(rowId)
    }

    private func readWhatIsOnScreen(_ rowId: UUID) {
        guard rowId == settledRowId, readRulesApplied.contains(rowId), let conversation = conversation(for: rowId)
        else { return }
        let new = (onScreen[rowId] ?? []).subtracting(readHere[rowId] ?? [])
        let messages = conversation.messages.filter { new.contains($0.id) && !$0.isDraft }
        guard !messages.isEmpty else { return }
        readHere[rowId, default: []].formUnion(new)
        Task { [weak self] in
            guard let self else { return }
            var unread: [MessageDetail] = []
            for message in messages {
                let explicit = await self.tracker.isExplicit(message.id) ? message.id : nil
                if ReaderReadPolicy.shouldMarkRead(message, explicitlyUnreadId: explicit) { unread.append(message) }
            }
            if let accountId = unread.first?.accountId {
                self.ledger.enqueue(
                    MVIntentRequest(
                        accountId: accountId, action: .markRead, messageIds: unread.map(\.id),
                        delivery: unread.count == 1 ? .message : .bulk(expandThreads: false)))
                self.updateUnreadMarks(rowId)
            }
            await self.dismissAlerts(for: new)
        }
    }

    /// Marks one message read, unless it is a draft or someone explicitly marked it unread while
    /// looking at it — shared by settling on a row's own primary and by switching to another
    /// message of the same conversation.
    private func markReadIfNeeded(_ message: MessageDetail) async {
        let explicit = await tracker.isExplicit(message.id)
        if !explicit { await tracker.clear() }
        if ReaderReadPolicy.shouldMarkRead(message, explicitlyUnreadId: explicit ? message.id : nil) {
            ledger.enqueue(MVIntentRequest(accountId: message.accountId, action: .markRead, messageIds: [message.id]))
        }
    }

    /// Dismisses every undismissed alert for messages that were read here.
    private func dismissAlerts(for messageIds: Set<UUID>) async {
        guard let alerts = try? await api.listAlerts(limit: 200, unseenOnly: true) else { return }
        for alert in alerts where alert.dismissedAt == nil && alert.messageId.map(messageIds.contains) == true {
            try? await api.dismissAlert(id: alert.id)
        }
    }

    /// Switches the conversation's open message to another one of the same thread — the header
    /// control on an expanded message that is not already open. Every action, the reply box and
    /// the newly-open message's own read state follow it; the rest of the thread collapses above
    /// it, the same as a freshly loaded page.
    public func openMessage(_ id: UUID) {
        guard let rowId = row(containing: id), var conversation = storedConversation(for: rowId),
            conversation.openedId != id
        else { return }
        conversation.openedId = id
        pages[rowId] = .loaded(conversation)
        // What is still unread stays unfolded; the rest folds around the message now open.
        unfolded[rowId] = ReaderReadPolicy.unfoldedIds(
            thread: self.conversation(for: rowId)?.messages ?? conversation.messages, openedId: id,
            folderIds: groupedFolderIds(for: rowId))
        readHere[rowId, default: []].insert(id)
        revision += 1
        emit(
            rowId,
            .document(
                html: draw(self.conversation(for: rowId) ?? conversation, options: options(for: rowId), rowId: rowId),
                revealsOpened: true))
        if let message = self.conversation(for: rowId)?.messages.first(where: { $0.id == id }) {
            Task { [weak self] in
                guard let self else { return }
                await self.markReadIfNeeded(message)
                self.updateUnreadMarks(rowId)
                await self.dismissAlerts(for: [message.id])
            }
        }
    }

    // MARK: Actions leaving the list

    /// Archive, Delete, Delete Forever, a spam or not-spam ruling and Move (with `targetFolderId`, and its
    /// name for the message saying so). A ruling that moves nothing stays on the page. When the
    /// primary is the row's own message, the page slides on to the neighbour in the direction last
    /// paged straight away — the list it came from has already dropped the row. But `openMessage`
    /// can make the primary a different message than the row — acting on it then only takes that
    /// one message out of its folder; the row, and the rest of the pager, stay exactly where they
    /// are, the same as the web, where the conversation row survives and only the message leaves
    /// it. Undo, and a refused request, put the message back wherever it showed.
    public func remove(
        with action: MVMessageAction, targetFolderId: UUID? = nil, targetName: String? = nil,
        targetIsGlacier: Bool = false
    ) -> ReaderActionOutcome {
        guard let message = currentPrimary, let bulk = MVBulkAction(rawValue: action.rawValue) else { return .stay }
        let rowId = currentRowId
        let stays = bulk.staysInPlace(folderRole: folderRole(of: message))
        let reread: @MainActor (MVIntentOutcome) -> Void = { [weak self] _ in
            if stays { self?.refresh(rowId) }
        }
        let intentId = ledger.enqueue(
            MVIntentRequest(
                accountId: message.accountId, action: bulk, targetFolderId: targetFolderId, messageIds: [message.id],
                originFolderIds: [message.id: message.folderId],
                // Only ever read server-side for a permanent delete of a message already in the
                // glacier -- ignored everywhere else, and this action always reaches here from
                // its own already-confirmed "Delete Forever" alert.
                confirm: action == .expunge, targetIsGlacier: targetIsGlacier, staysInPlace: stays),
            onSettled: reread)
        if stays {
            onToast?(
                MVToast(
                    variant: .success, message: bulk == .spam ? "Marked as spam" : "Marked as not spam", duration: 3))
            return .stay
        }
        // Where the page shows several mails, the message says that it was this one alone.
        let subject = (conversation(for: rowId)?.mailCount ?? 1) > 1 ? "This mail" : nil
        if let sentence = bulk.movedSentence(targetName: targetName, subject: subject) {
            if targetIsGlacier { ledger.say(sentence) } else { ledger.showUndo(sentence, for: [intentId]) }
        }
        return message.id == rowId ? leave(rowId) : .stay
    }

    /// Archive Conversation and Delete Conversation: every mail of it in the open mail's folder, as the
    /// conversation's own row in a grouped list does it. Its replies filed elsewhere stay where they are.
    public func removeConversation(with action: MVBulkAction) -> ReaderActionOutcome {
        guard let primary = currentPrimary else { return .stay }
        let rowId = currentRowId
        let members = conversationMembers(in: primary.folderId)
        // Named by the page's own row where it can be, which then leaves the list at once.
        let anchor = members.first { $0.id == rowId } ?? primary
        let intentId = ledger.enqueue(
            MVIntentRequest(
                accountId: anchor.accountId, action: action, messageIds: [anchor.id],
                delivery: .bulk(expandThreads: true), originFolderIds: [anchor.id: anchor.folderId],
                // A mail that arrives before this is sent was never seen. The phone's dates are cut to the
                // millisecond, so the newest shown needs one more to be included.
                seenThrough: members.map(\.createdAt).max()?.addingTimeInterval(0.001),
                alsoTaken: members.map(\.id).filter { $0 != anchor.id }))
        if let sentence = action.movedSentence(subject: "Conversation") { ledger.showUndo(sentence, for: [intentId]) }
        return anchor.id == rowId ? leave(rowId) : .stay
    }

    /// The page's own row is gone from the list: on to its neighbour, or back.
    private func leave(_ rowId: UUID) -> ReaderActionOutcome {
        switch paging.remove(rowId) {
        case .advance(let target, let direction)?: return .advance(to: target, direction: direction)
        case .exhausted?: return .close
        case nil: return .stay
        }
    }

    // MARK: Actions on the message

    public func setRead(_ read: Bool) async {
        guard let message = currentPrimary else { return }
        if read {
            if await tracker.isExplicit(message.id) { await tracker.clear() }
        } else {
            await tracker.markExplicit(message.id)
        }
        ledger.enqueue(
            MVIntentRequest(
                accountId: message.accountId, action: read ? .markRead : .markUnread, messageIds: [message.id]))
        updateUnreadMarks(currentRowId)
    }

    public func setStarred(_ starred: Bool) async {
        guard let message = currentPrimary else { return }
        ledger.enqueue(
            MVIntentRequest(accountId: message.accountId, action: starred ? .flag : .unflag, messageIds: [message.id]))
    }

    /// "Load for this message". The server restores remote images only for an allowlisted sender,
    /// so for anyone else the body comes back still stripped — said so, rather than hiding the
    /// banner over a body that never changed.
    public func loadImagesOnce(messageId: UUID) async {
        guard let rowId = row(containing: messageId) else { return }
        do {
            let detail = try await api.getMessage(id: messageId, loadImages: true, appearance: .adaptive)
            if detail.hasBlockedImages && !detail.imagesAllowed {
                onToast?(
                    MVToast(
                        variant: .info,
                        message:
                            "This server only loads remote images for allowed senders — choose Always Load from the sender or domain."
                    ))
                return
            }
            replaceMessage(detail, in: rowId)
        } catch {
            onToast?(
                MVToast(variant: .error, message: "Could not load images: \(error.mvUserMessage)", duration: 0))
        }
    }

    public func alwaysLoadImages(messageId: UUID, from choice: MVReaderLink.ImageChoice) async {
        guard let rowId = row(containing: messageId),
            let message = conversation(for: rowId)?.messages.first(where: { $0.id == messageId })
        else { return }
        let email = extractEmail(message.fromAddr)
        let value = choice == .domain ? String(email.split(separator: "@").last ?? "") : email
        guard !value.isEmpty else { return }
        do {
            _ = try await api.createImageException(
                accountId: message.accountId,
                ImageExceptionCreate(type: choice == .domain ? .domain : .sender, value: value))
            for rowId in pages.keys { refresh(rowId) }
        } catch {
            onToast?(
                MVToast(variant: .error, message: "Could not allow images: \(error.mvUserMessage)", duration: 0))
        }
    }

    /// The per-message switch: the message's adaptive body in the other scheme, remembered for
    /// that message only while it differs from what the theme shows.
    public func toggleScheme(messageId: UUID) {
        guard let rowId = row(containing: messageId),
            let message = conversation(for: rowId)?.messages.first(where: { $0.id == messageId }),
            let next = adaptiveScheme(of: message)?.toggled
        else { return }
        schemeChoices.set(next == themeScheme ? nil : next, for: messageId)
        schemeStore.save(schemeChoices)
        revision += 1
        emit(rowId, .setFlow(elementId: ConversationDocumentBuilder.bodyElementId(messageId), scheme: next))
    }

    /// Reply, Reply All and Forward answer the conversation's open message — the one `openMessage`
    /// last switched to, or its newest message otherwise.
    public func composeIntent(for action: MVMessageUIAction) -> ComposeIntent? {
        guard let primary = currentPrimary else { return nil }
        switch action {
        case .reply: return ComposeIntent(kind: .reply(messageId: primary.id))
        case .replyAll: return ComposeIntent(kind: .replyAll(messageId: primary.id))
        case .forward: return ComposeIntent(kind: .forward(messageId: primary.id))
        default: return nil
        }
    }

    /// "Show in Folder": the list the message lives in now, opened around it.
    public func showInFolderRoute() async -> Route? {
        guard let message = currentPrimary else { return nil }
        switch await placeResolver.resolve(messageId: message.id) {
        case .route(let routes): return routes.first
        case .notFound(let text):
            onToast?(MVToast(variant: .info, message: text))
            return nil
        }
    }

    /// The address a header link names as the header writes it ("Lena Hofmann <lena@…>"), its bare
    /// address, and every address on the same line — "Copy All To/Cc".
    public func addresses(
        messageId: UUID, field: MVReaderLink.AddressField, index: Int
    ) -> (written: String, address: String, line: [String])? {
        guard let rowId = row(containing: messageId),
            let message = conversation(for: rowId)?.messages.first(where: { $0.id == messageId })
        else { return nil }
        let line: [String]
        switch field {
        case .from: line = message.fromAddr.map { [$0] } ?? []
        case .to: line = message.toAddrs?.addresses ?? []
        case .cc: line = message.ccAddrs?.addresses ?? []
        }
        guard index < line.count else { return nil }
        return (line[index], extractEmail(line[index]), line.map { extractEmail($0) })
    }

    // MARK: Files

    /// "Share Message File…": the message's raw source as a `.eml` file.
    public func rawMessageFile() async throws -> URL {
        guard let message = currentPrimary else { throw MVError.transport("No message is open") }
        let result = try await api.getRawMessage(id: message.id)
        let name = Self.safeFilename(result.suggestedFilename ?? "\(message.subject ?? "message").eml")
        return try write(result.data, messageId: message.id, name: name.hasSuffix(".eml") ? name : name + ".eml")
    }

    /// An attachment downloaded for QuickLook or the share sheet. Kept only while the reader is
    /// open — `cleanUp()` removes it.
    public func attachmentFile(messageId: UUID, attachmentId: UUID) async throws -> URL {
        let summary = conversation(for: row(containing: messageId) ?? currentRowId)?.messages
            .first { $0.id == messageId }?.attachments.first { $0.id == attachmentId }
        let name = Self.safeFilename(summary?.filename ?? "attachment")
        let url = directory(for: messageId).appendingPathComponent(
            attachmentId.uuidString.lowercased(), isDirectory: true
        )
        .appendingPathComponent(name)
        if FileManager.default.fileExists(atPath: url.path) { return url }
        let result = try await api.getAttachment(messageId: messageId, attachmentId: attachmentId)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try result.data.write(to: url, options: .atomic)
        return url
    }

    /// Removes the downloaded files. Called whenever the reader leaves the screen — another screen
    /// pushed over it included — so a later preview simply downloads again.
    public func cleanUp() {
        try? FileManager.default.removeItem(at: cacheDirectory)
    }

    private func write(_ data: Data, messageId: UUID, name: String) throws -> URL {
        let directory = directory(for: messageId)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent(name)
        try data.write(to: url, options: .atomic)
        return url
    }

    private func directory(for messageId: UUID) -> URL {
        cacheDirectory.appendingPathComponent(messageId.uuidString.lowercased(), isDirectory: true)
    }

    static func safeFilename(_ name: String) -> String {
        let cleaned = name.map { "/\\:\n\r\0".contains($0) ? "_" : $0 }
        let result = String(cleaned).trimmingCharacters(in: .whitespaces)
        return result.isEmpty || result == "." || result == ".." ? "attachment" : result
    }

    // MARK: Invitations

    public func invitationStore(for messageId: UUID) -> InvitationStore? {
        invitations[messageId]
    }

    private func loadInvitations(for conversation: ReaderConversation, rowId: UUID) {
        for message in conversation.messages where ConversationDocumentBuilder.hasCalendarAttachment(message) {
            let store = invitations[message.id] ?? InvitationStore(messageId: message.id, api: api, lookups: lookups)
            invitations[message.id] = store
            store.onChange = { [weak self, weak store] in
                guard let self, let store else { return }
                self.emit(
                    rowId,
                    .replaceBlock(
                        elementId: InvitationCardBuilder.slotId(messageId: store.messageId), html: store.slotHTML))
            }
            Task { await store.load() }
        }
    }

    // MARK: Live updates

    /// The reader's share of the live event stream: a conversation that changed is re-read — in
    /// place when only a message's content changed, rebuilt around the reading position when
    /// messages joined or left it — and invitation cards re-read when the calendar side moved.
    /// Read and star changes never touch the page; they only relabel the Options menu.
    public func handle(_ invalidations: [MVLiveInvalidation]) {
        var rows: Set<UUID> = []
        var invitationsChanged = false
        for invalidation in invalidations {
            switch invalidation {
            case .resync:
                lookups.invalidateFolders()
                rows.formUnion(pages.keys)
            case .mailNew:
                rows.formUnion(pages.keys)
            case .mailUpdated(_, _, let messageId?, _), .mailDeleted(_, _, let messageId?),
                .verdictIssued(_, let messageId?, _):
                rows.formUnion(pages.keys.filter { conversation(for: $0)?.messageIds.contains(messageId) ?? false })
            case .foldersChanged:
                lookups.invalidateFolders()
            case .identitiesChanged:
                lookups.invalidateCalendarData()
            case .invitationOrEventChanged, .calendarObjectChanged:
                invitationsChanged = true
            default:
                break
            }
        }
        for rowId in rows { refresh(rowId) }
        if invitationsChanged {
            for store in invitations.values { Task { await store.load() } }
        }
    }

    /// Re-reads one page's conversation and applies the difference.
    /// `completion` runs once the answer is applied, or once it is known there is none to apply.
    public func refresh(_ rowId: UUID, then completion: (@MainActor () -> Void)? = nil) {
        guard let previous = conversation(for: rowId) else {
            completion?()
            return
        }
        Task { [weak self] in
            guard let self else { return }
            defer { completion?() }
            let readAt = self.ledger.sequence
            let thread: ThreadResponse
            do {
                thread = try await self.api.getThread(messageId: rowId, appearance: .adaptive)
            } catch {
                // A live page keeps what it shows until the next change says otherwise; a saved
                // copy of a message the server says no longer exists leaves the screen.
                if error.mvIsNotFound, self.savedCopies[rowId] != nil {
                    self.savedCopies[rowId] = nil
                    self.awaitingRevalidation.remove(rowId)
                    self.loadFailed(rowId, error: error)
                }
                return
            }
            self.threadCache?.store(thread, for: rowId)
            self.saveOfflineCopy(thread, for: rowId)
            guard let current = self.storedConversation(for: rowId),
                current == previous || current.messageIds == previous.messageIds
            else { return }
            // `openMessage` may have moved `current.openedId` off the row's own id — carry it
            // forward whenever the re-fetched thread still holds it, or a new reply arriving over
            // SSE, or a cached copy revalidated one message short, would silently snap Reply and
            // the toolbar back to the row's own message.
            let openedId = thread.messages.contains { $0.id == current.openedId } ? current.openedId : rowId
            let next = ReaderConversation(messages: thread.messages, openedId: openedId)
            guard !next.messages.isEmpty else { return }
            if next.messageIds != current.messageIds {
                await self.prepareReferenceData(for: next.messages, rowId: rowId)
                self.pages[rowId] = .loaded(next)
                self.pageSequences[rowId] = readAt
                self.revision += 1
                _ = self.unfoldsMore(next, rowId: rowId)
                self.emit(rowId, .rebuild)
                self.loadInvitations(for: next, rowId: rowId)
                self.savedCopyRevalidated(rowId)
                return
            }
            for message in next.messages {
                self.replaceMessage(message, in: rowId)
            }
            self.pageSequences[rowId] = readAt
            if self.unfoldsMore(next, rowId: rowId) { self.emit(rowId, .rebuild) }
            self.updateUnreadMarks(rowId)
            self.savedCopyRevalidated(rowId)
        }
    }

    /// A saved copy may have said read where the mail is unread: what it kept folded is to unfold with the
    /// server's first answer. A mail arriving later stays folded, with its dot, and moves nothing.
    private func unfoldsMore(_ conversation: ReaderConversation, rowId: UUID) -> Bool {
        guard awaitingRevalidation.contains(rowId) else { return false }
        let wanted = ReaderReadPolicy.unfoldedIds(
            thread: conversation.messages, openedId: conversation.openedId, folderIds: groupedFolderIds(for: rowId))
        let folded = wanted.subtracting(unfolded[rowId] ?? [])
        guard !folded.isEmpty else { return false }
        unfolded[rowId, default: []].formUnion(folded)
        toUnfold[rowId, default: []].formUnion(folded)
        return true
    }

    /// Swaps one message's model, redrawing its content block only when something the page shows
    /// changed — a read or star flip alone leaves the page untouched.
    private func replaceMessage(_ message: MessageDetail, in rowId: UUID) {
        guard var conversation = storedConversation(for: rowId),
            let index = conversation.messages.firstIndex(where: { $0.id == message.id })
        else { return }
        let old = conversation.messages[index]
        conversation.messages[index] = message
        pages[rowId] = .loaded(conversation)
        revision += 1
        guard Self.pageContentDiffers(old, message) else { return }
        emit(
            rowId,
            .replaceBlock(
                elementId: ConversationDocumentBuilder.contentElementId(message.id),
                html: ConversationDocumentBuilder.content(message, options: options(for: rowId))))
    }

    static func pageContentDiffers(_ lhs: MessageDetail, _ rhs: MessageDetail) -> Bool {
        lhs.bodyHtml != rhs.bodyHtml || lhs.bodyText != rhs.bodyText || lhs.verdict != rhs.verdict
            || lhs.hasBlockedImages != rhs.hasBlockedImages || lhs.imagesAllowed != rhs.imagesAllowed
            || lhs.isTruncated != rhs.isTruncated || lhs.attachments != rhs.attachments
    }

    // MARK: Helpers

    private func row(containing messageId: UUID) -> UUID? {
        if conversation(for: currentRowId)?.messageIds.contains(messageId) == true { return currentRowId }
        return pages.keys.first { conversation(for: $0)?.messageIds.contains(messageId) ?? false }
    }

    static let notSavedOfflineMessage =
        "This message is not saved on this device. Messages you opened recently can be read without a connection."
}

extension ReaderSession: MVIntentObserver {
    /// A page read before these settled keeps their read and star changes.
    public func intentsWillRetire(_ intents: [MVMailIntent]) {
        for rowId in pages.keys {
            guard var conversation = storedConversation(for: rowId) else { continue }
            let sequence = pageSequences[rowId] ?? 0
            conversation.messages = conversation.messages.map {
                MVIntentProjection.message($0, applying: intents, baseSequence: sequence)
            }
            pages[rowId] = .loaded(conversation)
        }
        revision += 1
    }

    /// A message that left its folder can change the conversation around it; the page reads it
    /// again once the server has the move.
    public func intentsDidSettle(_ intents: [MVMailIntent]) {
        let moved = Set(intents.filter(\.leavesFolder).flatMap(\.messageIds))
        guard !moved.isEmpty else { return }
        for rowId in pages.keys where !moved.isDisjoint(with: storedConversation(for: rowId)?.messageIds ?? []) {
            refresh(rowId)
        }
    }
}

extension ReaderSession: LiveEventSubscriber {
    public func apply(_ invalidations: [MVLiveInvalidation]) {
        handle(invalidations)
    }

    public func setConnected(_ connected: Bool) {
        isConnected = connected
        guard connected else {
            savedCopyRetry.stop()
            return
        }
        revalidateSavedCopies()
        retrySavedCopiesWhileConnected()
    }

    /// A loss too short to drop the live stream reaches the reader only as the path returning; a
    /// read during it may have fallen back to a saved copy.
    public func networkPathRestored() {
        revalidateSavedCopies()
    }
}
