import MailVerdictKit
import SwiftUI
import UIKit

/// The month view: a plain `UITableView` of week rows over a fixed range of two hundred years of
/// weeks, every row one height, measured once per text size from the real row, so a week's
/// position is its index times that height and nothing is ever inserted above the reader. It
/// opens with the selected day's week a third down, follows a jump (Today) with one write, reads
/// the months near the reader as they come, and names the month in view for the title.
@MainActor
final class CalendarMonthController: UIViewController, UITableViewDataSource, UITableViewDelegate {
    struct Callbacks {
        var openDay: (MVCalendarDay) -> Void
        /// A long press on a day: a new event that day; `nil` until the quick sheet can take it.
        var create: ((MVCalendarDay) -> Void)?
        var position: (_ today: MVTodayDirection, _ month: MVCalendarMonth) -> Void
    }

    private static let cellIdentifier = "CalendarWeek"

    private let store: MVCalendarStore
    var callbacks: Callbacks
    var bottomInset: CGFloat = 0 {
        didSet { if bottomInset != oldValue { applyInsets() } }
    }
    /// A short window: the rows show as many lanes as let three weeks stand in sight.
    var isShort = false {
        didSet { if isShort != oldValue { viewIfLoaded?.setNeedsLayout() } }
    }

    private let tableView = UITableView(frame: .zero, style: .plain)
    private let index: MVCalendarMonthIndex
    private var rowHeight: CGFloat = 116
    private var measuredFor: (UIContentSizeCategory, CGFloat, Int)?
    private var lanes = MVCalendarMonthWeek.lanes
    private var hasOpened = false
    /// The month the rows grey everything else against: the month in view.
    private(set) var focus: MVCalendarMonth
    private var lastReported: (MVTodayDirection, MVCalendarMonth)?
    private var lastJump: MVCalendarStore.Jump?
    /// The month of the day the view opened on or jumped to, named until the reader scrolls.
    private var heldMonth: MVCalendarMonth?

    init(store: MVCalendarStore, callbacks: Callbacks) {
        self.store = store
        self.callbacks = callbacks
        index = MVCalendarMonthIndex(around: store.today, firstWeekday: store.clock.firstWeekday)
        focus = store.selectedDay.calendarMonth
        heldMonth = store.selectedDay.calendarMonth
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        tableView.frame = view.bounds
        tableView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        tableView.dataSource = self
        tableView.delegate = self
        tableView.separatorStyle = .none
        tableView.estimatedRowHeight = 0
        tableView.estimatedSectionHeaderHeight = 0
        tableView.estimatedSectionFooterHeight = 0
        tableView.sectionHeaderTopPadding = 0
        tableView.contentInsetAdjustmentBehavior = .never
        tableView.allowsSelection = false
        tableView.scrollsToTop = false
        tableView.register(CalendarWeekCell.self, forCellReuseIdentifier: Self.cellIdentifier)
        tableView.accessibilityIdentifier = "calendar-month"
        view.addSubview(tableView)
        observeJumps()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        applyInsets()
        measureIfNeeded()
        openOnce()
    }

    private func applyInsets() {
        let bottom = bottomInset + 8
        guard tableView.contentInset.bottom != bottom else { return }
        tableView.contentInset.bottom = bottom
        tableView.verticalScrollIndicatorInsets.bottom = bottom
    }

    /// One height for every week row, from the fullest sample: every lane and a "+3". The rows run
    /// under the slot and the home indicator, so the lanes are fitted to the view's whole height.
    private func measureIfNeeded() {
        let category = traitCollection.preferredContentSizeCategory
        let width = tableView.bounds.width
        let wanted = MVCalendarChrome(view: .month, isShort: isShort).monthLanes(
            visible: Double(tableView.bounds.height), fixed: Double(CalendarMonthWeekRow.fixedHeight),
            lane: Double(CalendarMonthWeekRow.laneHeight))
        guard width > 0, measuredFor.map({ $0.0 != category || $0.1 != width || $0.2 != wanted }) ?? true
        else { return }
        let top = topWeek
        measuredFor = (category, width, wanted)
        lanes = wanted
        let dynamicType = DynamicTypeSize(category) ?? .large
        let host = UIHostingController(
            rootView: CalendarMonthWeekRow.sample(store: store, lanes: lanes).environment(
                \.dynamicTypeSize, dynamicType))
        host.safeAreaRegions = []
        let size = host.sizeThatFits(in: CGSize(width: width, height: .greatestFiniteMagnitude))
        let scale = max(traitCollection.displayScale, 1)
        rowHeight = (size.height * scale).rounded(.up) / scale
        tableView.rowHeight = rowHeight
        tableView.reloadData()
        if hasOpened { scroll(toWeek: top, fraction: 0) }
    }

    private func openOnce() {
        guard !hasOpened, tableView.bounds.height > 0 else { return }
        hasOpened = true
        scroll(toWeek: index.week(of: store.selectedDay), fraction: 1.0 / 3)
        report()
    }

    /// One immediate write: the week's row about `fraction` of the way down what is visible, on a
    /// row boundary, so the top row is always whole and never a sliver of the week before.
    private func scroll(toWeek week: Int, fraction: CGFloat) {
        let visible = tableView.bounds.height - tableView.contentInset.bottom
        let rowsAbove = ((visible - rowHeight) * fraction / max(rowHeight, 1)).rounded(.down)
        let wanted = CGFloat(week) * rowHeight - rowsAbove * rowHeight
        let highest = max(tableView.contentSize.height + tableView.contentInset.bottom - tableView.bounds.height, 0)
        tableView.setContentOffset(CGPoint(x: 0, y: min(max(wanted, 0), highest)), animated: false)
    }

    /// A scroll comes to rest on a row boundary, every row the same height, so the top row is
    /// whole wherever the reader stops.
    func scrollViewWillEndDragging(
        _ scrollView: UIScrollView, withVelocity velocity: CGPoint, targetContentOffset: UnsafeMutablePointer<CGPoint>
    ) {
        guard rowHeight > 0 else { return }
        let highest = max(scrollView.contentSize.height + scrollView.contentInset.bottom - scrollView.bounds.height, 0)
        let target = targetContentOffset.pointee.y
        guard target > 0, target < highest else { return }
        targetContentOffset.pointee.y = min((target / rowHeight).rounded() * rowHeight, highest)
    }

    private var topWeek: Int { Int(tableView.contentOffset.y / max(rowHeight, 1)) }

    /// Today (or any jump) moves the view onto its day's week, unless that week is in view already,
    /// and names the day's month.
    private func observeJumps() {
        withObservationTracking {
            _ = store.jump
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.followJump()
                self.observeJumps()
            }
        }
    }

    private func followJump() {
        guard let jump = store.jump, jump != lastJump, hasOpened else { return }
        lastJump = jump
        let day = jump.day
        let week = index.week(of: day)
        let first = topWeek
        let last = Int(
            (tableView.contentOffset.y + tableView.bounds.height - tableView.contentInset.bottom) / rowHeight)
        heldMonth = day.calendarMonth
        if week <= first || week >= last { scroll(toWeek: week, fraction: 1.0 / 3) }
        report()
    }

    // MARK: - Rows

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { index.weekCount }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: Self.cellIdentifier, for: indexPath)
        (cell as? CalendarWeekCell)?.show(row(indexPath.row), in: self)
        return cell
    }

    func tableView(_ tableView: UITableView, heightForRowAt indexPath: IndexPath) -> CGFloat { rowHeight }

    private func row(_ week: Int) -> CalendarMonthWeekRow {
        CalendarMonthWeekRow(
            store: store, week: week, index: index, focus: focus,
            openDay: { [weak self] day in self?.callbacks.openDay(day) },
            create: callbacks.create, lanes: lanes)
    }

    // MARK: - Scrolling

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        report()
    }

    /// The reader's finger takes over from the day opened: the month follows the rows.
    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        heldMonth = nil
    }

    func scrollViewShouldScrollToTop(_ scrollView: UIScrollView) -> Bool {
        store.goToToday()
        return false
    }

    /// Reads the months two screens either way, and names the month in view
    /// (`MVCalendarMonthBuilder.monthInView`).
    private func report() {
        guard hasOpened, rowHeight > 0 else { return }
        let visible = tableView.bounds.height - tableView.contentInset.bottom
        let first = max(topWeek, 0)
        let rows = Int(visible / rowHeight) + 1
        let last = min(first + rows, index.weekCount - 1)
        let near = max(first - 2 * rows, 0)...min(last + 2 * rows, index.weekCount - 1)
        store.show(months: MVCalendarMonthBuilder.months(weeks: near, in: index))

        let month = MVCalendarMonthBuilder.monthInView(
            firstVisibleWeek: first, visibleRows: rows, held: heldMonth, in: index)
        let today = index.week(of: store.today)
        let direction: MVTodayDirection = today < first ? .earlier : today > last ? .later : .inView
        if month != focus {
            focus = month
            for path in tableView.indexPathsForVisibleRows ?? [] {
                (tableView.cellForRow(at: path) as? CalendarWeekCell)?.show(row(path.row), in: self)
            }
        }
        if lastReported.map({ $0.0 != direction || $0.1 != month }) ?? true {
            lastReported = (direction, month)
            // On the next turn: this can run inside a SwiftUI update.
            Task { @MainActor [weak self] in self?.callbacks.position(direction, month) }
        }
        publishDebugState(first: first, last: last)
    }

    private func publishDebugState(first: Int, last: Int) {
        #if DEBUG
            CalendarGridDebugState.shared.recordMonth(
                CalendarMonthDebugSnapshot(
                    rowHeight: Double(rowHeight), focus: "\(focus)", firstVisibleWeek: "\(index.weekStart(first))",
                    lastVisibleWeek: "\(index.weekStart(last))", offsetY: Double(tableView.contentOffset.y),
                    bottomInset: Double(tableView.contentInset.bottom)))
        #endif
    }
}

/// A week row's cell, hosted with no safe area of its own (as the List's rows are), so a row
/// under the home indicator is drawn where its cell is.
final class CalendarWeekCell: UITableViewCell {
    private var host: UIHostingController<CalendarMonthWeekRow>?

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        clipsToBounds = true
        backgroundColor = .clear
        selectionStyle = .none
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func show(_ row: CalendarMonthWeekRow, in parent: UIViewController) {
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

/// Hosts the month view in the SwiftUI screen.
struct CalendarMonthView: UIViewControllerRepresentable {
    let store: MVCalendarStore
    let callbacks: CalendarMonthController.Callbacks
    let bottomInset: CGFloat
    let isShort: Bool

    func makeUIViewController(context: Context) -> CalendarMonthController {
        let controller = CalendarMonthController(store: store, callbacks: callbacks)
        controller.bottomInset = bottomInset
        controller.isShort = isShort
        return controller
    }

    func updateUIViewController(_ controller: CalendarMonthController, context: Context) {
        controller.callbacks = callbacks
        controller.bottomInset = bottomInset
        controller.isShort = isShort
    }
}
