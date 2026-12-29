import Foundation

/// What a page shows unfolded, and what reading it marks read. A mail nobody saw is never marked
/// read: the opened one counts when its page settles, every other one once it was on the screen.
public enum ReaderReadPolicy {

    /// The opened message is marked read when its page settles, except a draft (about to be
    /// edited, not read) and the one message someone explicitly marked unread while looking at it
    /// — otherwise the reader would undo that action the moment it lands.
    public static func shouldMarkRead(_ message: MessageDetail, explicitlyUnreadId: UUID?) -> Bool {
        !message.isDraft && !message.isSeen && message.id != explicitlyUnreadId
    }

    /// The messages a page starts with unfolded: the opened one, and for a row grouped by conversation
    /// every unread one it counts, which are the ones in the list's own folders. `folderIds` is `nil`
    /// where a row is a single message.
    public static func unfoldedIds(
        thread: [MessageDetail], openedId: UUID, folderIds: [UUID]?
    ) -> Set<UUID> {
        let scope = Set(folderIds ?? [])
        let unread = thread.filter { scope.contains($0.folderId) && !$0.isSeen && !$0.isDraft }
        return Set(unread.map(\.id)).union([openedId])
    }
}

/// Where one message block of a page lies, in CSS pixels from the document's top.
public struct ReaderMessageExtent: Sendable, Equatable {
    public let elementId: String
    public let top: Double
    public let height: Double
    public let isUnfolded: Bool

    public init(elementId: String, top: Double, height: Double, isUnfolded: Bool) {
        self.elementId = elementId
        self.top = top
        self.height = height
        self.isUnfolded = isUnfolded
    }

    /// The unfolded messages a person has in front of them: all of a message, or as much of a long one
    /// as fills half the screen. A header showing at the bottom edge is no mail read.
    public static func onScreen(
        _ extents: [ReaderMessageExtent], visibleTop: Double, visibleHeight: Double, zoomScale: Double
    ) -> [String] {
        guard visibleHeight > 0 else { return [] }
        return extents.filter { extent in
            let top = extent.top * zoomScale
            let bottom = top + extent.height * zoomScale
            let shown = min(bottom, visibleTop + visibleHeight) - max(top, visibleTop)
            return extent.isUnfolded && shown > 0 && shown >= min(bottom - top - 1, visibleHeight / 2)
        }.map(\.elementId)
    }
}
