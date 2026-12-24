import MailVerdictKit
import SwiftUI
import UIKit

/// The calendar List's scrolling surface: a plain `UITableView` whose rows take one height per
/// kind, each measured once per text size from the real row view, so every position is arithmetic
/// (`MVCalendarListGeometry`) and nothing is ever estimated.
///
/// The store owns the rows and the jumps it owes; this controller owns the viewport. Every new row
/// array (a range arriving above the reader, the now line moving, a live change) keeps the row at
/// the top of the screen where it was, by its identity, in the same frame. A jump (a strip tap,
/// Today) is one immediate write, held until the day's month is known and released by the reader's
/// first drag. The strip's selected day follows the List only while the reader's own finger moves
/// it. The List runs to the bottom edge of the screen, and its last row scrolls clear of the slot
/// the screen draws over it (`bottomInset`). A tap on the status bar goes to today, the start of a
/// calendar, never to the far top of the List 24 months back.
///
/// Each row is hosted with no safe area of its own (`CalendarRowCell`), so a row passing under the
/// home indicator is drawn where its cell is. When something above the List appears or leaves
/// while the reader's finger is on it, the List scrolls by the same amount, so the rows stay under
/// the finger; otherwise the rows move with the List's top, the top row staying the top row.
@MainActor
final class CalendarListController: UIViewController, UITableViewDelegate {
    struct Callbacks {
        var open: (MVEventKey) -> Void
        var retry: (MVCalendarMonth) -> Void
        /// Whether any of today's rows is on screen, and the month at the top of the viewport.
        /// Where today lies, the top row's month, and whether the List is at its end with the
        /// selected day's row in view.
        var position: (_ today: MVTodayDirection, _ topMonth: MVCalendarMonth?, _ selectedAtEnd: Bool) -> Void
    }

    private static let cellIdentifier = "CalendarRow"

    private let store: MVCalendarStore
    var callbacks: Callbacks

    private let tableView = UITableView(frame: .zero, style: .plain)
    private var dataSource: UITableViewDiffableDataSource<Int, MVCalendarRowID>?
    private var appliedRows: [MVCalendarRow] = []
    private var rowsById: [MVCalendarRowID: MVCalendarRow] = [:]
    private var heights: [MVCalendarRowKind: Double] = [:]
    private var timeColumnWidth: CGFloat = 64
    private var measuredFor: (UIContentSizeCategory, CGFloat)?
    /// The height of everything over the List's bottom edge: the home indicator, the bar's row
    /// while it shows, and the slot of the Today pill and the offline capsule.
    var bottomInset: CGFloat = 0 {
        didSet { if bottomInset != oldValue { applyInsets() } }
    }
    private var isApplying = false
    /// The reader's finger is on the List, or the List is coasting from it.
    private var isReaderScrolling = false
    private var lastReported: (MVTodayDirection, MVCalendarMonth?, Bool)?
    /// Where the List's top edge was on screen at the last layout.
    private var lastTopOnScreen: CGFloat?

    init(store: MVCalendarStore, callbacks: Callbacks) {
        self.store = store
        self.callbacks = callbacks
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
        tableView.estimatedRowHeight = 0
        tableView.estimatedSectionHeaderHeight = 0
        tableView.estimatedSectionFooterHeight = 0
        tableView.sectionHeaderTopPadding = 0
        // The insets are this controller's: the List runs under the home indicator and the slot.
        tableView.contentInsetAdjustmentBehavior = .never
        tableView.register(CalendarRowCell.self, forCellReuseIdentifier: Self.cellIdentifier)
        tableView.accessibilityIdentifier = "calendar-list"
        view.addSubview(tableView)
        dataSource = makeDataSource()
        observeStore()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        holdRowsUnderTheFinger()
        applyInsets()
        measureIfNeeded()
        apply()
    }

    /// A line above the List appearing or leaving moves the List's top edge. Under the reader's
    /// finger the rows must not move with it: the offset takes the same number of points, in the
    /// layout pass that moved the edge, so no frame shows them moved.
    private func holdRowsUnderTheFinger() {
        guard view.window != nil else { return }
        let top = view.convert(CGPoint.zero, to: nil).y
        defer { lastTopOnScreen = top }
        guard let last = lastTopOnScreen, isReaderScrolling, !appliedRows.isEmpty else { return }
        let moved = top - last
        guard abs(moved) > 0.5 else { return }
        let target = geometry().clamped(offsetY + Double(moved), contentHeight: geometry().tops(appliedRows).last ?? 0)
        // A plain assignment: the reader's drag or coast goes on from the new offset.
        tableView.contentOffset.y = CGFloat(target)
    }

    /// The last row scrolls clear of everything over the bottom edge, with a little air above.
    private func applyInsets() {
        let bottom = bottomInset + 8
        guard tableView.contentInset.bottom != bottom else { return }
        tableView.contentInset.bottom = bottom
        tableView.verticalScrollIndicatorInsets.bottom = bottom
    }

    // MARK: - Store

    private func observeStore() {
        withObservationTracking {
            _ = store.rows
            _ = store.jump
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.apply()
                self.observeStore()
            }
        }
    }

    private func geometry() -> MVCalendarListGeometry {
        MVCalendarListGeometry(
            heights: heights, topInset: Double(tableView.adjustedContentInset.top),
            bottomInset: Double(tableView.adjustedContentInset.bottom), viewportHeight: Double(tableView.bounds.height))
    }

    private func apply() {
        guard !isApplying, let dataSource, measuredFor != nil else { return }
        isApplying = true
        defer { isApplying = false }

        let rows = store.rows
        if rows != appliedRows {
            let geometry = geometry()
            let anchor = appliedRows.isEmpty ? nil : geometry.anchor(offsetY: offsetY, in: appliedRows)
            var snapshot = NSDiffableDataSourceSnapshot<Int, MVCalendarRowID>()
            snapshot.appendSections([0])
            snapshot.appendItems(rows.map(\.id))
            let byId = Dictionary(rows.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            let changed = rows.map(\.id).filter { id in rowsById[id].map { $0 != byId[id] } ?? false }
            // A row that changed kind (a pill came, a loading month became not saved) changed
            // height: only a reload asks the table for it again.
            let resized = changed.filter { rowsById[$0]?.kind != byId[$0]?.kind }
            let redrawn = changed.filter { rowsById[$0]?.kind == byId[$0]?.kind }
            if !resized.isEmpty { snapshot.reloadItems(resized) }
            if !redrawn.isEmpty { snapshot.reconfigureItems(redrawn) }
            appliedRows = rows
            rowsById = byId
            UIView.performWithoutAnimation {
                dataSource.apply(snapshot, animatingDifferences: false)
                tableView.layoutIfNeeded()
                if let anchor, let target = geometry.offsetY(restoring: anchor, in: rows) {
                    write(target)
                }
            }
        }
        landJump()
        reportPosition()
        publishDebugState()
    }

    /// One immediate write to the day the store owes; repeated with every new row array until the
    /// day's month is known, so nothing arriving above can move it after it landed.
    private func landJump() {
        guard let jump = store.jump, !appliedRows.isEmpty else { return }
        // A new day arriving while the reader's finger is on the List leaves them where they are.
        if jump.isNewDay, isReaderScrolling {
            store.cancelJump()
            return
        }
        if let key = jump.reveal {
            revealRow(key, of: jump)
            return
        }
        guard let target = geometry().offsetY(jumpingTo: jump.day, in: appliedRows) else { return }
        UIView.performWithoutAnimation { write(target) }
        if MVCalendarListGeometry.jumpIsFinal(jump.day, in: appliedRows) { store.jumpLanded(jump) }
    }

    /// An event brought into view: the List brings its row to the top, with its day's heading
    /// above it where both fit. Waits for the row while its month is still being read.
    private func revealRow(_ key: MVEventKey, of jump: MVCalendarStore.Jump) {
        if let target = geometry().offsetY(revealing: key, in: appliedRows, from: offsetY) {
            UIView.performWithoutAnimation { write(target) }
            store.jumpLanded(jump)
        } else if MVCalendarListGeometry.jumpIsFinal(jump.day, in: appliedRows),
            !store.loadingMonths.contains(jump.day.calendarMonth)
        {
            // Read and not listed (a hidden calendar, a declined invitation): the List still goes
            // to the selected day, so it agrees with the strip.
            if let target = geometry().offsetY(jumpingTo: jump.day, in: appliedRows) {
                UIView.performWithoutAnimation { write(target) }
            }
            store.jumpLanded(jump)
        }
    }

    private var offsetY: Double { Double(tableView.contentOffset.y) }

    private func write(_ target: Double) {
        guard abs(offsetY - target) > 0.01 else { return }
        // A write ends any coasting it interrupts, and is never the reader's own movement.
        tableView.setContentOffset(CGPoint(x: 0, y: CGFloat(target)), animated: false)
    }

    // MARK: - Heights

    /// Each kind's height from its fullest sample, laid out by the real view at the table's width
    /// and text size; re-measured when either changes, the reader's row put back after.
    private func measureIfNeeded() {
        let category = traitCollection.preferredContentSizeCategory
        let width = tableView.bounds.width
        guard width > 0, measuredFor.map({ $0.0 != category || $0.1 != width }) ?? true else { return }
        let anchor = appliedRows.isEmpty ? nil : geometry().anchor(offsetY: offsetY, in: appliedRows)
        measuredFor = (category, width)
        let dynamicType = DynamicTypeSize(category) ?? .large
        timeColumnWidth = measureTimeColumn(dynamicType: dynamicType)
        var measured: [MVCalendarRowKind: Double] = [:]
        for kind in MVCalendarRowKind.allCases {
            measured[kind] =
                CalendarRowView.measurementSamples(for: kind)
                .map { Double(measure(rowView($0), width: width, dynamicType: dynamicType)) }
                .max() ?? 44
        }
        heights = measured
        guard let dataSource, !appliedRows.isEmpty else { return }
        dataSource.applySnapshotUsingReloadData(dataSource.snapshot())
        tableView.layoutIfNeeded()
        if let anchor, let target = geometry().offsetY(restoring: anchor, in: appliedRows) {
            UIView.performWithoutAnimation { write(target) }
        }
    }

    private func measure<Content: View>(_ content: Content, width: CGFloat, dynamicType: DynamicTypeSize) -> CGFloat {
        let host = UIHostingController(rootView: content.environment(\.dynamicTypeSize, dynamicType))
        host.safeAreaRegions = []
        let size = host.sizeThatFits(in: CGSize(width: width, height: .greatestFiniteMagnitude))
        let scale = max(traitCollection.displayScale, 1)
        return (size.height * scale).rounded(.up) / scale
    }

    /// The time column as wide as the widest time this phone writes at this text size, so no time
    /// is shrunk and every title starts at the same place.
    private func measureTimeColumn(dynamicType: DynamicTypeSize) -> CGFloat {
        let samples = store.clock.timeColumnSamples
        let lines =
            samples.top.map { AnyView(Text($0).font(CalendarRowMetrics.timeTopFont)) }
            + samples.bottom.map { AnyView(Text($0).font(CalendarRowMetrics.timeBottomFont)) }
        let unbounded = CGSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        let widest =
            lines.map { line -> CGFloat in
                let host = UIHostingController(
                    rootView: line.lineLimit(1).fixedSize().environment(\.dynamicTypeSize, dynamicType))
                return host.sizeThatFits(in: unbounded).width
            }.max() ?? 64
        let scale = max(traitCollection.displayScale, 1)
        return (widest * scale).rounded(.up) / scale
    }

    /// A row as the List draws it, with the column width every row shares.
    private func rowView(_ row: MVCalendarRow) -> CalendarHostedRow {
        CalendarHostedRow(row: row, timeColumnWidth: timeColumnWidth)
    }

    func tableView(_ tableView: UITableView, heightForRowAt indexPath: IndexPath) -> CGFloat {
        guard indexPath.row < appliedRows.count else { return 0 }
        return CGFloat(heights[appliedRows[indexPath.row].kind] ?? 44)
    }

    // MARK: - Cells

    private func makeDataSource() -> UITableViewDiffableDataSource<Int, MVCalendarRowID> {
        let source = UITableViewDiffableDataSource<Int, MVCalendarRowID>(tableView: tableView) {
            [weak self] tableView, indexPath, id in
            MainActor.assumeIsolated {
                let cell = tableView.dequeueReusableCell(
                    withIdentifier: CalendarListController.cellIdentifier, for: indexPath)
                self?.configure(cell, id: id)
                return cell
            }
        }
        source.defaultRowAnimation = .none
        return source
    }

    private func configure(_ cell: UITableViewCell, id: MVCalendarRowID) {
        guard let row = rowsById[id], let cell = cell as? CalendarRowCell else { return }
        cell.show(CalendarHostedRow(row: row, timeColumnWidth: timeColumnWidth), in: self)
        cell.selectionStyle = isTappable(row) ? .default : .none
        cell.accessibilityIdentifier = "calendar-row-\(id)"
    }

    private func isTappable(_ row: MVCalendarRow) -> Bool {
        switch row {
        case .event, .truncated: return true
        case .notLoaded(let notLoaded): return notLoaded.state == .failed
        default: return false
        }
    }

    func tableView(_ tableView: UITableView, shouldHighlightRowAt indexPath: IndexPath) -> Bool {
        indexPath.row < appliedRows.count && isTappable(appliedRows[indexPath.row])
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        guard indexPath.row < appliedRows.count else { return }
        let row = appliedRows[indexPath.row]
        if case .event(let event) = row {
            callbacks.open(event.key)
        } else if case .notLoaded(let notLoaded) = row, notLoaded.state == .failed {
            callbacks.retry(notLoaded.month)
        } else if case .truncated(let month, _) = row {
            callbacks.retry(month)
        }
    }

    // MARK: - Scrolling

    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        isReaderScrolling = true
        store.cancelJump()
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        if !decelerate { isReaderScrolling = false }
        publishDebugState()
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        isReaderScrolling = false
        publishDebugState()
    }

    /// The status bar's "back to the start" goes to today, the start of a calendar; the List's own
    /// top is 24 months back.
    func scrollViewShouldScrollToTop(_ scrollView: UIScrollView) -> Bool {
        isReaderScrolling = false
        store.goToToday()
        return false
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard !isApplying else { return }
        if isReaderScrolling, let day = geometry().topDay(offsetY: offsetY, in: appliedRows) {
            store.follow(day)
        }
        reportPosition()
    }

    /// A row scrolled under the strip and the invitations line above the List is out of sight, so
    /// VoiceOver does not read it either.
    private func hideCoveredRows() {
        let visibleTop = tableView.contentOffset.y + tableView.adjustedContentInset.top
        for cell in tableView.visibleCells {
            cell.accessibilityElementsHidden = cell.frame.maxY <= visibleTop + 1
        }
    }

    /// Tells the store which months lie within two screens of the viewport either way, so their
    /// ranges are read before the reader arrives; and tells the screen whether today is in view.
    private func reportPosition() {
        hideCoveredRows()
        guard !appliedRows.isEmpty else { return }
        let geometry = geometry()
        let tops = geometry.tops(appliedRows)
        let viewport = max(Double(tableView.bounds.height), 1)
        let from = offsetY - 2 * viewport
        let to = offsetY + 3 * viewport
        var months: Set<MVCalendarMonth> = []
        var todayVisible = false
        var selectedVisible = false
        let today = store.today
        let selected = store.selectedDay
        let visibleTop = offsetY + geometry.topInset
        let visibleBottom = offsetY + viewport - geometry.bottomInset
        for (index, row) in appliedRows.enumerated() {
            let top = tops[index]
            let bottom = tops[index + 1]
            if bottom < from { continue }
            if top > to { break }
            months.formUnion(MVCalendarListGeometry.months(of: row))
            if MVCalendarListGeometry.standsForToday(row, today: today), bottom > visibleTop, top < visibleBottom {
                todayVisible = true
            }
            if MVCalendarListGeometry.standsForToday(row, today: selected), bottom > visibleTop, top < visibleBottom {
                selectedVisible = true
            }
        }
        let highest = tableView.contentSize.height + tableView.adjustedContentInset.bottom - tableView.bounds.height
        let selectedAtEnd = selectedVisible && tableView.contentOffset.y >= highest - 1
        store.ensureLoaded(months)
        let topDay = geometry.topDay(offsetY: offsetY, in: appliedRows)
        let topMonth = topDay?.calendarMonth
        // Out of view, today lies below when the top row is a day before it, else above.
        let direction: MVTodayDirection
        if todayVisible {
            direction = .inView
        } else if let topDay, topDay < today {
            direction = .later
        } else {
            direction = .earlier
        }
        if lastReported.map({ $0.0 != direction || $0.1 != topMonth || $0.2 != selectedAtEnd }) ?? true {
            lastReported = (direction, topMonth, selectedAtEnd)
            // Reported on the next turn: this can run inside a SwiftUI update (a layout pass), where
            // changing the screen's state is not allowed.
            Task { @MainActor [weak self] in self?.callbacks.position(direction, topMonth, selectedAtEnd) }
        }
    }

    // MARK: - Debug

    private func publishDebugState() {
        #if DEBUG
            let geometry = geometry()
            let anchor = appliedRows.isEmpty ? nil : geometry.anchor(offsetY: offsetY, in: appliedRows)
            let visible = (tableView.indexPathsForVisibleRows ?? []).compactMap { path in
                path.row < appliedRows.count ? appliedRows[path.row] : nil
            }
            // The height each visible row's own view asks for at the table's width, against the
            // height its kind was given: any difference is a row drawn past or short of its cell.
            let width = tableView.bounds.width
            let dynamicType = DynamicTypeSize(traitCollection.preferredContentSizeCategory) ?? .large
            let worst = visible.map { row -> Double in
                let wanted = Double(measure(rowView(row), width: width, dynamicType: dynamicType))
                return abs(wanted - geometry.height(row.kind))
            }.max()
            CalendarDebugState.shared.record(
                CalendarDebugSnapshot(
                    rowCount: appliedRows.count,
                    heights: Dictionary(uniqueKeysWithValues: heights.map { ($0.key.rawValue, $0.value) }),
                    contentHeight: geometry.tops(appliedRows).last ?? 0, offsetY: offsetY,
                    anchorRow: anchor.map { "\($0.id)" }, anchorDelta: anchor?.delta,
                    firstVisibleRows: visible.prefix(8).map { "\($0.id)" }, worstHeightDifference: worst,
                    selectedDay: "\(store.selectedDay)", pendingJump: store.jump.map { "\($0.day)" },
                    knownMonths: store.cache.months.keys.sorted().map(\.description),
                    loadingMonths: store.loadingMonths.sorted().map(\.description),
                    failedMonths: store.failedMonths.keys.sorted().map(\.description),
                    queued: store.queue.count, savedCopyAt: store.savedCopyAt))
        #endif
    }
}

/// Hosts the controller in the SwiftUI screen.
struct CalendarListView: UIViewControllerRepresentable {
    let store: MVCalendarStore
    let callbacks: CalendarListController.Callbacks
    /// Everything over the List's bottom edge: home indicator, bar row, slot.
    let bottomInset: CGFloat

    func makeUIViewController(context: Context) -> CalendarListController {
        let controller = CalendarListController(store: store, callbacks: callbacks)
        controller.bottomInset = bottomInset
        return controller
    }

    func updateUIViewController(_ controller: CalendarListController, context: Context) {
        controller.callbacks = callbacks
        controller.bottomInset = bottomInset
    }
}

/// A List row with the column width every row shares: what a cell hosts and what each kind's
/// height is measured from, so the two cannot differ.
struct CalendarHostedRow: View {
    let row: MVCalendarRow
    let timeColumnWidth: CGFloat

    var body: some View {
        CalendarRowView(row: row).environment(\.calendarTimeColumnWidth, timeColumnWidth)
    }
}

/// A List row's cell. The row is hosted by a `UIHostingController` with no safe area regions,
/// never by a `UIHostingConfiguration`: a hosted SwiftUI view keeps its content out of the safe
/// area on its own, so a row passing under the home indicator would lay out in the shortened
/// space and draw shifted up inside its clipped cell, cut through its letters. The table alone
/// decides where a row is.
final class CalendarRowCell: UITableViewCell {
    private var host: UIHostingController<CalendarHostedRow>?

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        // Measured heights are trusted; a row that disagrees shows as a cut edge on itself rather
        // than painting over its neighbour.
        clipsToBounds = true
        backgroundColor = .clear
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func show(_ row: CalendarHostedRow, in parent: UIViewController) {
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
