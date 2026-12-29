import Foundation
import Observation

/// The result of a bulk All Good / All Spam run — the toast text depends on whether
/// everything succeeded.
public struct MVSpamReviewBulkResult: Sendable, Equatable {
    public let succeeded: Int
    public let failed: Int
    public let attempted: Int

    public init(succeeded: Int, failed: Int, attempted: Int) {
        self.succeeded = succeeded
        self.failed = failed
        self.attempted = attempted
    }
}

/// Everything current classifies as spam with no ruling on it yet, across every account and
/// folder including Junk — a view over verdicts, not a folder. `ReaderListSource` so a tap opens
/// the reader paging through the loaded batch in the same order.
@Observable
@MainActor
public final class SpamReviewStore {
    public private(set) var items: [SpamReviewItem] = []
    public private(set) var isLoading = false
    public private(set) var isLoadingMore = false
    public private(set) var errorMessage: String?
    public private(set) var isBulkRunning = false
    private var hasMore = false
    private var nextCursor: String?

    private let apiClient: MVApiClient
    private let ledger: MVIntentLedger
    private let toasts: MVToastStore?
    private var liveSubscriptionToken: MVSubscriptionToken?

    public init(apiClient: MVApiClient, ledger: MVIntentLedger, toasts: MVToastStore?) {
        self.apiClient = apiClient
        self.ledger = ledger
        self.toasts = toasts
    }

    public func load() async {
        isLoading = items.isEmpty
        errorMessage = nil
        do {
            // Everything already loaded, up to what one page may hold: a reader coming back to a
            // list scrolled past its first page keeps it.
            let response = try await apiClient.listSpamReview(limit: min(max(items.count, 50), 200))
            items = response.items
            hasMore = response.hasMore
            nextCursor = response.nextCursor
        } catch {
            errorMessage = error.mvUserMessage
        }
        isLoading = false
        reportDebugState()
    }

    public func loadMore() async {
        guard hasMore, !isLoadingMore else { return }
        isLoadingMore = true
        if let response = try? await apiClient.listSpamReview(before: nextCursor.flatMap(UUID.init(uuidString:))) {
            items.append(contentsOf: response.items)
            hasMore = response.hasMore
            nextCursor = response.nextCursor
        }
        isLoadingMore = false
        reportDebugState()
    }

    /// Rules the message spam or not spam, which also moves it to match, and says where it went. The row
    /// goes at once; a refused ruling (the ledger says why) and Undo read the queue again.
    public func decide(_ item: SpamReviewItem, isSpam: Bool) {
        let action: MVBulkAction = isSpam ? .spam : .notSpam
        let stays = action.staysInPlace(folderRole: item.isJunk ? "junk" : nil)
        items.removeAll { $0.messageId == item.messageId }
        reportDebugState()
        let id = ledger.enqueue(
            MVIntentRequest(
                accountId: item.accountId, action: action, messageIds: [item.messageId],
                originFolderIds: [item.messageId: item.folderId], staysInPlace: stays),
            onSettled: { [weak self] outcome in
                switch outcome {
                case .failed, .cancelled: Task { await self?.load() }
                case .done, .gone, .notApplied: break
                }
            })
        if stays {
            toasts?.show(
                MVToast(
                    variant: .success, message: isSpam ? "Marked as spam" : "Marked as not spam", duration: 3))
        } else if let sentence = action.movedSentence() {
            ledger.showUndo(sentence, for: [id])
        }
    }

    /// "Everything currently listed" — the loaded batch, not the whole matching set: verdicts are
    /// corrected one at a time server-side and there is nothing like a bulk-action scope for this
    /// query, the same reasoning `spam-review-page.tsx` documents.
    public func decideAll(isSpam: Bool) async -> MVSpamReviewBulkResult {
        let batch = items
        isBulkRunning = true
        var ruled: Set<UUID> = []
        await withTaskGroup(of: UUID?.self) { group in
            for item in batch {
                group.addTask { [apiClient] in
                    (try? await apiClient.submitFeedback(
                        messageId: item.messageId, accountId: item.accountId, isSpam: isSpam
                    )).map { _ in item.messageId }
                }
            }
            for await id in group { if let id { ruled.insert(id) } }
        }
        // One that could not be ruled on stays in the queue.
        items.removeAll { ruled.contains($0.messageId) }
        isBulkRunning = false
        reportDebugState()
        return MVSpamReviewBulkResult(
            succeeded: ruled.count, failed: batch.count - ruled.count, attempted: batch.count)
    }

    private func reportDebugState() {
        #if DEBUG
            SpamReviewDebugReporter.shared.report(
                MVSpamReviewDebugSnapshot(itemCount: items.count, hasMore: hasMore)
            )
        #endif
    }
}

extension SpamReviewStore: ReaderListSource {
    public var rowIds: [UUID] { items.map(\.messageId) }
    public var hasOlder: Bool { hasMore }
    public var hasNewer: Bool { false }

    public func loadOlder() async { await loadMore() }
    public func loadNewer() async {}

    /// The loaded count, with a trailing "+" once more is known to exist than what is currently
    /// loaded.
    public var readerTitle: String? { "\(items.count)\(hasMore ? "+" : "") to Review" }
}

extension SpamReviewStore {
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

extension SpamReviewStore: LiveEventSubscriber {
    /// A new verdict is exactly what populates or clears this queue — `resync` too, the same as
    /// every other store's live-update row.
    public func apply(_ invalidations: [MVLiveInvalidation]) {
        let shouldReload = invalidations.contains {
            switch $0 {
            case .resync, .verdictIssued: return true
            default: return false
            }
        }
        guard shouldReload else { return }
        Task { await self.load() }
    }
}
