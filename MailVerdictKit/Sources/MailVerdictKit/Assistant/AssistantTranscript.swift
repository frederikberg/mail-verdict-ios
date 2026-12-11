import Foundation

/// The part of a chat's transcript the app holds: a contiguous run of items ending at the newest,
/// in `seq` order, merged by version from pages and live events.
///
/// - An item already held is replaced unless the held copy has the higher `version`, so a late or
///   repeated event never takes an item back to an earlier state.
/// - An item older than the oldest held one, while older items exist unread, is not added: that
///   would put two disjoint runs in one list. Paging back reads it as it is then.
/// - `syncedVersion` is the chat version of the last page read, the point a catch-up
///   (`since_version`) asks from. Live items do not move it, so an event lost in between is still
///   covered by the next catch-up.
public struct AssistantTranscript: Sendable, Equatable {
    public private(set) var items: [AssistantItem] = []
    /// Older items exist before the first held one.
    public private(set) var hasOlder = false
    public private(set) var syncedVersion = 0
    /// The highest item version seen from any source.
    public private(set) var highestVersion = 0

    public init() {}

    /// The newest page, replacing whatever was held.
    public mutating func replace(with page: ItemsPage) {
        items = []
        hasOlder = page.hasMore
        syncedVersion = page.version
        highestVersion = page.version
        for item in page.items { insertOrReplace(item) }
    }

    /// A page read with `before_seq`: older items, prepended.
    public mutating func prepend(older page: ItemsPage) {
        hasOlder = page.hasMore
        for item in page.items { insertOrReplace(item) }
        highestVersion = max(highestVersion, page.version)
    }

    /// A page read with `since_version`: what changed since; its version is the new baseline.
    public mutating func apply(catchUp page: ItemsPage) {
        for item in page.items { apply(item) }
        syncedVersion = max(syncedVersion, page.version)
        highestVersion = max(highestVersion, page.version)
    }

    /// One item from a live event or a response. Returns whether anything held changed.
    @discardableResult
    public mutating func apply(_ item: AssistantItem) -> Bool {
        highestVersion = max(highestVersion, item.version)
        if let index = items.firstIndex(where: { $0.id == item.id }) {
            guard item.version >= items[index].version, items[index] != item else { return false }
            items[index] = item
            return true
        }
        if hasOlder, let oldest = items.first, item.seq < oldest.seq { return false }
        insertOrReplace(item)
        return true
    }

    public var oldestSeq: Int? { items.first?.seq }

    public func item(id: UUID) -> AssistantItem? {
        items.first { $0.id == id }
    }

    /// Whether the chat holds a change newer than what this transcript has seen.
    public func isBehind(chatVersion: Int) -> Bool {
        chatVersion > highestVersion
    }

    /// The newest item that waits for the person, if any.
    public var waitingItem: AssistantItem? {
        items.last { !$0.actions.isEmpty }
    }

    private mutating func insertOrReplace(_ item: AssistantItem) {
        if let index = items.firstIndex(where: { $0.id == item.id }) {
            if item.version >= items[index].version { items[index] = item }
            return
        }
        let position = items.firstIndex { $0.seq > item.seq } ?? items.endIndex
        items.insert(item, at: position)
    }
}
