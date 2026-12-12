import MailVerdictKit
import SwiftUI
import UIKit

/// The chat transcript: a `UITableView` whose every row is measured from the real row view before
/// it is placed (no estimated heights), with the newest item at the bottom.
///
/// - Following the end is `AssistantEdgeFollow`: on while the reader sits at the very end, off the
///   moment their own gesture moves them away, so a growing answer never drags a reader who
///   scrolled up.
/// - Any change applied while not following keeps the first visible row where the reader saw it,
///   corrected by exactly what that row moved (`AssistantScrollAnchor`) — an older page arriving
///   above, an item above changing size.
/// - Older items load when the reader nears the top, well before they reach it.
struct AssistantTranscriptView: UIViewControllerRepresentable {
    let store: AssistantChatStore
    let actions: AssistantItemActions
    let follow: AssistantFollowState

    func makeUIViewController(context: Context) -> AssistantTranscriptController {
        AssistantTranscriptController(store: store, actions: actions, follow: follow)
    }

    func updateUIViewController(_ controller: AssistantTranscriptController, context: Context) {
        controller.actions = actions
    }
}

/// Whether the transcript follows the end, for the jump button over it, and the button's request.
@Observable
@MainActor
final class AssistantFollowState {
    var isFollowing = true
    var jumpRequests = 0

    func jumpToEnd() { jumpRequests += 1 }
}

final class AssistantTranscriptController: UIViewController, UITableViewDelegate {
    private static let cellIdentifier = "AssistantItem"
    /// Older items load this far from the top, in points: a couple of screens ahead of the reader.
    private static let olderPageDistance: CGFloat = 1600

    private let store: AssistantChatStore
    var actions: AssistantItemActions
    private let followState: AssistantFollowState
    private var handledJumpRequest = 0

    private let tableView = UITableView(frame: .zero, style: .plain)
    private let olderSpinner = UIActivityIndicatorView(style: .medium)
    private var dataSource: UITableViewDiffableDataSource<Int, UUID>?
    private var follow = AssistantEdgeFollow()
    private var itemsById: [UUID: AssistantItem] = [:]
    private var appliedIds: [UUID] = []
    private var renderedKeys: [UUID: Int] = [:]
    private var heights: [UUID: (key: Int, width: CGFloat, height: CGFloat)] = [:]
    private var handledStoreJump = 0
    private var measuredCategory: UIContentSizeCategory?
    private var measuredWidth: CGFloat = 0
    private var isApplying = false
    /// True while the reader's finger or the fling it started moves the list.
    private var readerIsScrolling = false
    private var isRequestingOlder = false

    init(store: AssistantChatStore, actions: AssistantItemActions, follow: AssistantFollowState) {
        self.store = store
        self.actions = actions
        self.followState = follow
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        tableView.frame = view.bounds
        tableView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        tableView.delegate = self
        tableView.separatorStyle = .none
        tableView.allowsSelection = false
        tableView.keyboardDismissMode = .interactive
        tableView.estimatedRowHeight = 0
        tableView.estimatedSectionHeaderHeight = 0
        tableView.estimatedSectionFooterHeight = 0
        tableView.sectionHeaderTopPadding = 0
        tableView.selfSizingInvalidation = .disabled
        tableView.register(AssistantItemCell.self, forCellReuseIdentifier: Self.cellIdentifier)
        tableView.accessibilityIdentifier = "assistant-transcript"
        #if DEBUG
            AssistantDebugState.shared.transcriptTable = tableView
        #endif
        let header = UIView(frame: CGRect(x: 0, y: 0, width: 0, height: 36))
        olderSpinner.translatesAutoresizingMaskIntoConstraints = false
        olderSpinner.hidesWhenStopped = true
        header.addSubview(olderSpinner)
        NSLayoutConstraint.activate([
            olderSpinner.centerXAnchor.constraint(equalTo: header.centerXAnchor),
            olderSpinner.centerYAnchor.constraint(equalTo: header.centerYAnchor),
        ])
        tableView.tableHeaderView = header
        view.addSubview(tableView)
        dataSource = makeDataSource()
        observeStore()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let category = traitCollection.preferredContentSizeCategory
        let width = tableView.bounds.width
        guard width > 0 else { return }
        if category != measuredCategory || width != measuredWidth {
            // Every height was measured for another width or text size: measure again, keeping
            // the reader's row where it was.
            measuredCategory = category
            measuredWidth = width
            heights = [:]
            apply(reloadAll: true)
        } else if follow.isFollowing && !readerIsScrolling {
            // The table changed height (the keyboard, the composer growing) under a reader at the
            // end; a finger dragging the keyboard away keeps the list it is holding.
            scrollToEnd()
        }
    }

    // MARK: - Store

    private func observeStore() {
        withObservationTracking {
            _ = store.items
            _ = store.busyItems
            _ = store.itemErrors
            _ = store.unfolded
            _ = store.chosenSender
            _ = store.showsTechnicalDetails
            _ = store.isLoadingOlder
            _ = store.jumpToEndRequests
            _ = followState.jumpRequests
            for item in store.items where item.content.isConfirmation { _ = store.tickedRows(of: item) }
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.apply(reloadAll: false)
                self.observeStore()
            }
        }
        apply(reloadAll: false)
    }

    private func apply(reloadAll: Bool) {
        guard !isApplying, let dataSource, tableView.bounds.width > 0 else { return }
        isApplying = true
        defer { isApplying = false }

        if store.isLoadingOlder { olderSpinner.startAnimating() } else { olderSpinner.stopAnimating() }
        if store.jumpToEndRequests != handledStoreJump || followState.jumpRequests != handledJumpRequest {
            handledStoreJump = store.jumpToEndRequests
            handledJumpRequest = followState.jumpRequests
            setFollowing(true)
            scrollToEnd()
        }

        let items = store.items
        let ids = items.map(\.id)
        let keys = Dictionary(items.map { ($0.id, store.renderKey(of: $0)) }, uniquingKeysWith: { a, _ in a })
        let changed = ids.filter { id in renderedKeys[id].map { $0 != keys[id] } ?? false }
        guard reloadAll || ids != appliedIds || !changed.isEmpty else { return }

        let anchor = follow.isFollowing ? nil : currentAnchor()
        itemsById = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { _, b in b })
        for id in changed { heights[id] = nil }
        renderedKeys = keys
        appliedIds = ids

        var snapshot = NSDiffableDataSourceSnapshot<Int, UUID>()
        snapshot.appendSections([0])
        snapshot.appendItems(ids, toSection: 0)
        if reloadAll {
            snapshot.reloadItems(ids)
        } else if !changed.isEmpty {
            snapshot.reconfigureItems(changed)
        }
        UIView.performWithoutAnimation {
            dataSource.apply(snapshot, animatingDifferences: false)
            if !changed.isEmpty || reloadAll {
                // Heights of rows whose content changed are asked for again.
                tableView.beginUpdates()
                tableView.endUpdates()
            }
            tableView.layoutIfNeeded()
            if follow.isFollowing {
                scrollToEnd()
            } else if let anchor, let index = ids.firstIndex(of: anchor.itemId) {
                let after = Double(tableView.rectForRow(at: IndexPath(row: index, section: 0)).minY)
                setOffset(CGFloat(anchor.correctedOffset(Double(tableView.contentOffset.y), minYAfter: after)))
            }
        }
        checkOlder()
    }

    private func currentAnchor() -> AssistantScrollAnchor? {
        let top = Double(tableView.contentOffset.y + tableView.adjustedContentInset.top)
        let rows = (tableView.indexPathsForVisibleRows ?? []).compactMap {
            path -> (id: UUID, minY: Double, maxY: Double)? in
            guard path.row < appliedIds.count else { return nil }
            let rect = tableView.rectForRow(at: path)
            return (appliedIds[path.row], Double(rect.minY), Double(rect.maxY))
        }
        return AssistantScrollAnchor.choose(rows: rows, viewportTop: top)
    }

    // MARK: - Following the end

    private func setFollowing(_ value: Bool) {
        if value { follow.jumpedToEnd() } else { follow.readerMoved(distanceFromEnd: .greatestFiniteMagnitude) }
        publishFollowing()
    }

    private func publishFollowing() {
        if followState.isFollowing != follow.isFollowing { followState.isFollowing = follow.isFollowing }
    }

    private var endOffset: CGFloat {
        max(
            -tableView.adjustedContentInset.top,
            tableView.contentSize.height - tableView.bounds.height + tableView.adjustedContentInset.bottom)
    }

    private func scrollToEnd() {
        readerIsScrolling = false
        setOffset(endOffset)
    }

    private func setOffset(_ y: CGFloat) {
        let clamped = min(max(y, -tableView.adjustedContentInset.top), endOffset)
        guard abs(tableView.contentOffset.y - clamped) > 0.5 else { return }
        tableView.setContentOffset(CGPoint(x: 0, y: clamped), animated: false)
    }

    // MARK: - Scrolling

    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        readerIsScrolling = true
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        if !decelerate { readerIsScrolling = false }
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        readerIsScrolling = false
    }

    func scrollViewShouldScrollToTop(_ scrollView: UIScrollView) -> Bool {
        setFollowing(false)
        return true
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard !isApplying else { return }
        if readerIsScrolling {
            follow.readerMoved(distanceFromEnd: Double(endOffset - scrollView.contentOffset.y))
            publishFollowing()
        }
        checkOlder()
    }

    private func checkOlder() {
        guard store.hasOlder, !isRequestingOlder, !appliedIds.isEmpty,
            tableView.contentOffset.y + tableView.adjustedContentInset.top < Self.olderPageDistance
        else { return }
        isRequestingOlder = true
        Task { [weak self] in
            await self?.store.loadOlder()
            self?.isRequestingOlder = false
        }
    }

    // MARK: - Rows

    private func makeDataSource() -> UITableViewDiffableDataSource<Int, UUID> {
        UITableViewDiffableDataSource<Int, UUID>(tableView: tableView) { [weak self] tableView, indexPath, itemId in
            MainActor.assumeIsolated {
                let dequeued = tableView.dequeueReusableCell(
                    withIdentifier: AssistantTranscriptController.cellIdentifier, for: indexPath)
                guard let cell = dequeued as? AssistantItemCell, let self, let item = self.itemsById[itemId]
                else { return dequeued }
                cell.show(AssistantItemRow(item: item, store: self.store, actions: self.actions), in: self)
                cell.accessibilityIdentifier = "assistant-item-\(item.base.kind ?? "unknown")"
                return cell
            }
        }
    }

    func tableView(_ tableView: UITableView, heightForRowAt indexPath: IndexPath) -> CGFloat {
        guard indexPath.row < appliedIds.count, let item = itemsById[appliedIds[indexPath.row]] else { return 0 }
        let key = renderedKeys[item.id] ?? 0
        let width = tableView.bounds.width
        if let cached = heights[item.id], cached.key == key, cached.width == width { return cached.height }
        let height = measure(item, width: width)
        heights[item.id] = (key, width, height)
        return height
    }

    /// The row view itself, laid out at the table's width with the current text size.
    private func measure(_ item: AssistantItem, width: CGFloat) -> CGFloat {
        let dynamicType = DynamicTypeSize(traitCollection.preferredContentSizeCategory) ?? .large
        let host = UIHostingController(
            rootView: AssistantItemRow(item: item, store: store, actions: actions)
                .environment(\.dynamicTypeSize, dynamicType))
        host.safeAreaRegions = []
        let size = host.sizeThatFits(in: CGSize(width: width, height: .greatestFiniteMagnitude))
        let scale = max(traitCollection.displayScale, 1)
        return (size.height * scale).rounded(.up) / scale
    }
}

/// A transcript row's cell. The row is hosted by a `UIHostingController` with no safe area
/// regions, never by a `UIHostingConfiguration`: a hosted SwiftUI view moves its content out of
/// the keyboard's way on its own, and a row the keyboard overlaps would then draw shifted inside
/// its clipped cell, cut off at both ends or blank. The table alone decides where a row is.
final class AssistantItemCell: UITableViewCell {
    private var host: UIHostingController<AssistantItemRow>?

    /// The item this cell shows.
    var itemId: UUID? { host?.rootView.item.id }

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        // Measured heights are trusted; a row that disagrees shows as a cut edge on itself rather
        // than painting over its neighbour.
        clipsToBounds = true
        backgroundColor = .clear
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func show(_ row: AssistantItemRow, in parent: UIViewController) {
        if let host {
            host.rootView = row
            return
        }
        let host = UIHostingController(rootView: row)
        host.safeAreaRegions = []
        host.view.backgroundColor = .clear
        host.view.translatesAutoresizingMaskIntoConstraints = false
        parent.addChild(host)
        contentView.addSubview(host.view)
        NSLayoutConstraint.activate([
            host.view.topAnchor.constraint(equalTo: contentView.topAnchor),
            host.view.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            host.view.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
        ])
        host.didMove(toParent: parent)
        self.host = host
    }
}

extension AssistantItem.Content {
    var isConfirmation: Bool {
        if case .confirmation = self { return true }
        return false
    }
}
