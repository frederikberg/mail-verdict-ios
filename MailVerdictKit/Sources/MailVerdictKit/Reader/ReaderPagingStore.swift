import Foundation
import Observation

/// What sits in the pager's side slot.
public enum ReaderSlot: Sendable, Equatable {
    case message(UUID)
    /// The loaded window ends here but the source has more rows to fetch — a spinner page while
    /// it loads.
    case loadingMore
}

/// Where the reader goes after the current message leaves the list.
public enum ReaderRemoval: Sendable, Equatable {
    case advance(to: UUID, direction: MVAutoAdvanceDirection)
    /// Nothing is left on either side — back to the list.
    case exhausted
}

/// Neighbours in list order (index + 1 is the row below: older).
public enum ReaderNeighbourResolver {

    /// Rows the reader has removed itself (an archive, say) are skipped before the list has
    /// caught up. When `current` has left the list entirely — deleted elsewhere — its place is
    /// found in the rows as they were before, and its nearest surviving rows become the
    /// neighbours.
    public static func neighbours(
        of current: UUID, rows: [UUID], previousRows: [UUID], removed: Set<UUID>
    ) -> (older: UUID?, newer: UUID?) {
        let present = Set(rows)
        let usable = { (id: UUID) in present.contains(id) && !removed.contains(id) && id != current }
        let ordered: [UUID]
        if rows.contains(current) {
            ordered = rows
        } else if previousRows.contains(current) {
            ordered = previousRows
        } else {
            return (nil, nil)
        }
        guard let index = ordered.firstIndex(of: current) else { return (nil, nil) }
        let newer = ordered[..<index].reversed().first(where: usable)
        let older = ordered[(index + 1)...].first(where: usable)
        return (older, newer)
    }
}

/// The pager's position in the list it pages through: the current row, what sits either side of
/// it, and the direction last paged in. A list that projects intents already leaves out what an
/// intent took from it; for any other, the rows `hiddenIds` names are skipped.
///
/// Only identities, never indices — a row inserted or archived above the current one re-derives
/// the neighbours without ever moving the pager.
@Observable
@MainActor
public final class ReaderPagingStore {
    public private(set) var currentId: UUID
    public private(set) var older: ReaderSlot?
    public private(set) var newer: ReaderSlot?
    public private(set) var lastDirection: MVAutoAdvanceDirection = .older

    /// Called when the list itself dropped the current row (a live delete, a move from another
    /// client). The pager stays: nobody asked for another mail, and one opened by itself would count
    /// as read. The row keeps its place between its neighbours until the person pages on.
    @ObservationIgnored public var onCurrentLeft: (@MainActor () -> Void)?

    @ObservationIgnored private weak var source: (any ReaderListSource)?
    @ObservationIgnored private let hiddenIds: @MainActor () -> Set<UUID>
    /// Rows the reader removed itself — the list catching up with one is not a second removal.
    @ObservationIgnored private var removedByReader: Set<UUID> = []
    @ObservationIgnored private var knownRows: [UUID]
    /// The rows as they were when the current one was last among them.
    @ObservationIgnored private var rowsAroundCurrent: [UUID]
    @ObservationIgnored private var loadingOlder = false
    @ObservationIgnored private var loadingNewer = false

    public init(
        openedId: UUID, source: (any ReaderListSource)?, hiddenIds: @escaping @MainActor () -> Set<UUID> = { [] }
    ) {
        self.currentId = openedId
        self.source = source
        self.hiddenIds = hiddenIds
        self.knownRows = source?.rowIds ?? []
        self.rowsAroundCurrent = knownRows
        recomputeNeighbours()
    }

    /// What neighbours skip: nothing extra for a list that projects intents itself.
    public var removedIds: Set<UUID> {
        source?.projectsIntents == true ? [] : hiddenIds()
    }

    public var olderId: UUID? {
        if case .message(let id) = older { return id }
        return nil
    }

    public var newerId: UUID? {
        if case .message(let id) = newer { return id }
        return nil
    }

    /// Re-reads the source. Returns whether the list just dropped the current row on its own.
    @discardableResult
    public func refresh() -> Bool {
        let wasThere = knownRows.contains(currentId)
        knownRows = source?.rowIds ?? []
        recomputeNeighbours()
        // A row the reader removed itself has already been left, or closed on.
        return source != nil && wasThere && !knownRows.contains(currentId) && !removedByReader.contains(currentId)
    }

    /// The pager settled on a side slot. Returns whether the current row changed.
    @discardableResult
    public func move(_ direction: MVAutoAdvanceDirection) -> Bool {
        guard let target = direction == .older ? olderId : newerId else { return false }
        currentId = target
        lastDirection = direction
        recomputeNeighbours()
        return true
    }

    /// The reader took `id` out of its folder (archive, delete, junk, move) and `hiddenIds`
    /// already holds it. Removing the current row advances in the last direction paged, falling
    /// back to the other side — the web's `neighbourInCache`.
    public func remove(_ id: UUID) -> ReaderRemoval? {
        removedByReader.insert(id)
        guard id == currentId else {
            recomputeNeighbours()
            return nil
        }
        return advanceAway(from: id)
    }

    /// Fetches the next page of the source when a side slot is waiting on one.
    public func loadMoreIfNeeded() async {
        guard let source else { return }
        if older == .loadingMore, !loadingOlder {
            loadingOlder = true
            await source.loadOlder()
            loadingOlder = false
            refresh()
        }
        if newer == .loadingMore, !loadingNewer {
            loadingNewer = true
            await source.loadNewer()
            loadingNewer = false
            refresh()
        }
    }

    /// Re-derives the neighbours whenever an observable source's rows, or the hidden rows,
    /// change — an undone or refused removal makes its row a neighbour again. A source that is
    /// not `@Observable` is simply never re-read on its own; paging still re-reads it on settle.
    public func startObservingSource() {
        guard let source else { return }
        withObservationTracking {
            _ = source.rowIds
            _ = removedIds
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if self.refresh() { self.onCurrentLeft?() }
                self.startObservingSource()
            }
        }
    }

    private func advanceAway(from id: UUID) -> ReaderRemoval {
        // The neighbours as of now: the action may have taken one of those shown until a moment ago.
        if source != nil {
            knownRows = source?.rowIds ?? []
            recomputeNeighbours()
        }
        let target = MailActionService.autoAdvanceTarget(
            neighbours: (olderId, newerId), lastDirection: lastDirection)
        guard let target else { return .exhausted }
        let direction: MVAutoAdvanceDirection = target == olderId ? .older : .newer
        currentId = target
        recomputeNeighbours()
        return .advance(to: target, direction: direction)
    }

    private func recomputeNeighbours() {
        if knownRows.contains(currentId) { rowsAroundCurrent = knownRows }
        guard source != nil else {
            older = nil
            newer = nil
            return
        }
        let found = ReaderNeighbourResolver.neighbours(
            of: currentId, rows: knownRows, previousRows: rowsAroundCurrent, removed: removedIds)
        older = found.older.map(ReaderSlot.message) ?? (source?.hasOlder == true ? .loadingMore : nil)
        newer = found.newer.map(ReaderSlot.message) ?? (source?.hasNewer == true ? .loadingMore : nil)
    }
}
