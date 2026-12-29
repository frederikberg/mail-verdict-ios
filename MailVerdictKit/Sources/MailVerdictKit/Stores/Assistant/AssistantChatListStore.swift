import Foundation
import Observation

/// The chat list: the person's chats, newest activity first, paged by cursor, kept current by the
/// assistant's live events, filtered by title.
///
/// Deleting is immediate on the server; the Undo toast is this store holding the request back for
/// `deleteGrace` with the row hidden, so Undo only has to show the row again.
@Observable
@MainActor
public final class AssistantChatListStore {
    public enum LoadState: Equatable {
        case loading
        case loaded
        case failed(String)
    }

    /// Today, This week, Earlier.
    public struct Section: Equatable, Identifiable {
        public let title: String
        public let chats: [ChatSummary]
        public var id: String { title }
    }

    public static let deleteGrace: TimeInterval = 5

    public private(set) var chats: [ChatSummary] = []
    public private(set) var loadState: LoadState = .loading
    public private(set) var nextCursor: String?
    public private(set) var isLoadingMore = false
    /// Chats deleted on this device whose request waits out the Undo window.
    public private(set) var pendingDeletes: Set<UUID> = []
    public var query = ""

    /// Told why a chat is back in the list.
    @ObservationIgnored public var onDeleteFailed: (@MainActor (String) -> Void)?
    private let apiClient: MVApiClient
    private let now: @Sendable () -> Date
    private var loadGeneration = 0
    private var deleteTasks: [UUID: Task<Void, Never>] = [:]
    private var liveSubscriptionToken: MVSubscriptionToken?

    public init(apiClient: MVApiClient, now: @escaping @Sendable () -> Date = { Date() }) {
        self.apiClient = apiClient
        self.now = now
    }

    /// The chats to show: every loaded one but those waiting out a delete.
    public var visibleChats: [ChatSummary] {
        chats.filter { !pendingDeletes.contains($0.id) }
    }

    public func sections(calendar: Calendar = .current) -> [Section] {
        let today = calendar.startOfDay(for: now())
        let weekStart = calendar.date(byAdding: .day, value: -6, to: today) ?? today
        var groups: [(String, [ChatSummary])] = [("Today", []), ("This week", []), ("Earlier", [])]
        for chat in visibleChats {
            let index = chat.updatedAt >= today ? 0 : chat.updatedAt >= weekStart ? 1 : 2
            groups[index].1.append(chat)
        }
        return groups.filter { !$0.1.isEmpty }.map { Section(title: $0.0, chats: $0.1) }
    }

    public func load() async {
        loadGeneration += 1
        let generation = loadGeneration
        let query = self.query.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            let page = try await apiClient.listChats(query: query.isEmpty ? nil : query)
            guard generation == loadGeneration else { return }
            chats = page.chats
            nextCursor = page.nextCursor
            loadState = .loaded
        } catch {
            guard generation == loadGeneration, !error.mvIsCancellation else { return }
            if chats.isEmpty { loadState = .failed(error.mvUserMessage) }
        }
    }

    /// The next page, asked for when the last row comes into view.
    public func loadMore() async {
        guard let cursor = nextCursor, !isLoadingMore else { return }
        isLoadingMore = true
        defer { isLoadingMore = false }
        let generation = loadGeneration
        let query = self.query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let page = try? await apiClient.listChats(query: query.isEmpty ? nil : query, cursor: cursor),
            generation == loadGeneration
        else { return }
        let known = Set(chats.map(\.id))
        chats.append(contentsOf: page.chats.filter { !known.contains($0.id) })
        nextCursor = page.nextCursor
    }

    public func rename(_ chatId: UUID, to title: String) async throws {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        upsert(try await apiClient.renameChat(id: chatId, title: String(trimmed.prefix(200))))
    }

    /// Hides the row and sends the delete once the Undo window has passed. Returns the toast to
    /// show.
    public func delete(_ chatId: UUID) -> MVToast {
        pendingDeletes.insert(chatId)
        deleteTasks[chatId]?.cancel()
        let grace = UInt64(Self.deleteGrace * 1_000_000_000)
        deleteTasks[chatId] = Task { [weak self, apiClient] in
            try? await Task.sleep(nanoseconds: grace)
            guard !Task.isCancelled else { return }
            do {
                try await apiClient.deleteChat(id: chatId)
                self?.chats.removeAll { $0.id == chatId }
            } catch {
                // Not deleted after all: the row comes back, and it is said, since a message a
                // moment ago said the opposite.
                self?.onDeleteFailed?("The chat was not deleted: \(error.mvUserMessage)")
            }
            self?.pendingDeletes.remove(chatId)
            self?.deleteTasks[chatId] = nil
        }
        return MVToast(
            variant: .info, message: "Chat deleted", duration: Self.deleteGrace, actionTitle: "Undo",
            action: { [weak self] in Task { @MainActor in self?.undoDelete(chatId) } })
    }

    public func undoDelete(_ chatId: UUID) {
        deleteTasks[chatId]?.cancel()
        deleteTasks[chatId] = nil
        pendingDeletes.remove(chatId)
    }

    /// A chat's row as it is now, placed by its newest activity.
    func upsert(_ chat: ChatSummary) {
        chats.removeAll { $0.id == chat.id }
        let query = self.query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard query.isEmpty || chat.title.localizedCaseInsensitiveContains(query) else { return }
        let index = chats.firstIndex { $0.updatedAt < chat.updatedAt } ?? chats.endIndex
        // A chat older than the last loaded one belongs to a page not read yet.
        if index == chats.endIndex, nextCursor != nil { return }
        chats.insert(chat, at: index)
    }

    // MARK: - Live updates

    public func subscribeToLive(_ hub: LiveEventHub) {
        guard liveSubscriptionToken == nil else { return }
        liveSubscriptionToken = hub.subscribe(self)
    }

    public func unsubscribeFromLive(_ hub: LiveEventHub) {
        guard let token = liveSubscriptionToken else { return }
        hub.unsubscribe(token)
        liveSubscriptionToken = nil
    }
}

extension AssistantChatListStore: LiveEventSubscriber {
    public func apply(_ invalidations: [MVLiveInvalidation]) {
        var reload = false
        for invalidation in invalidations {
            switch invalidation {
            case .assistantChat(let chat): upsert(chat)
            case .assistantChatDeleted(let chatId): chats.removeAll { $0.id == chatId }
            case .resync, .assistantStale(chatId: nil): reload = true
            default: break
            }
        }
        if reload { Task { await self.load() } }
    }

    public func setConnected(_ connected: Bool) {
        guard connected, loadState != .loading else { return }
        Task { await self.load() }
    }
}
