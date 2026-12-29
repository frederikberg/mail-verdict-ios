import MailVerdictKit
import SwiftUI
import UIKit

/// The time grid of Day, 3 Days and Week: a fixed hour column, the day pages beside it, and above
/// them the day headers and the all-day area, paging with the pages.
///
/// The pages are three, the shown one between its two neighbours; when a swipe settles on a
/// neighbour, the store's selected day moves by a page and the three are shown again around it,
/// in the frame the swipe ends, so nothing jumps. One vertical offset serves every page, and every
/// position in it is the hour height times the time (`MVCalendarGridGeometry`), so the grid opens
/// exactly where it should: now, or 08:00 on another day, a third down what is visible. The
/// grid's bottom inset is what the screen draws over it, so its last hour scrolls clear.
///
/// The all-day area is as many lanes high as `MVCalendarAllDayArea` says: it takes the height of
/// the page on screen when the person turns the page or a day is chosen elsewhere, animated once
/// the page has settled, and only grows while a page is read. Its lane height is measured from the
/// pill's font at the text size in use.
///
/// A long press on an event lifts it (or shakes it, with the reason it cannot move); the finger
/// then moves it in steps of a quarter hour, with a tick per step, across days, scrolling the
/// grid when held near its top or bottom edge and paging when held outside the day columns (over
/// the hour column, or at the far right edge), never while it is aimed at the first or last day.
/// The new start and end stand in the hour column while the finger is down. Dropping hands the
/// new times to the screen, which saves them.
@MainActor
final class CalendarGridController: UIViewController, UIScrollViewDelegate, UIGestureRecognizerDelegate {
    struct Callbacks {
        var open: (MVEventKey) -> Void
        /// A day header in 3 Days or Week: that day in Day.
        var openDay: (MVCalendarDay) -> Void
        /// A drop: the new times, and what to call once it is known whether the move is made
        /// (at once, or the question answered) or not (the question cancelled).
        var drop: (EventInstance, Date, Date, @escaping @MainActor (Bool) -> Void) -> Void
        var refuse: (String) -> Void
        /// Whether the server can be reached now: a move is refused at the lift without it.
        var reachability: () -> MVReachability
        /// A long press on empty time: a new event at that day and minute. `nil` until the quick
        /// sheet can take it; then empty time does nothing on a long press.
        var create: ((MVCalendarDay, Int) -> Void)?
        /// Where today is from the page on screen, for the Today pill.
        var today: (MVTodayDirection) -> Void
    }

    /// The hour column, as wide as the strip's week-number column plus its margin, so in Week the
    /// strip's days stand over the grid's columns.
    static let gutterWidth: CGFloat = 44
    static let trailingMargin: CGFloat = 8
    private static let edgeHold: TimeInterval = 0.6
    /// At the right edge the zone reaches this far into the last column, at most a quarter of it.
    private static let rightZone: CGFloat = 24
    /// The block a long press on empty time places, before it is an event.
    private static let newBlockKey = MVEventKey(objectId: "new", recurrenceId: nil)

    private let store: MVCalendarStore
    private let moves: MVCalendarMoveStore
    private let drag = CalendarGridDragModel()
    let shownView: MVCalendarView
    var callbacks: Callbacks
    /// What the screen draws over the grid's bottom: the bar, the slot, the home indicator.
    var bottomInset: CGFloat = 0 {
        didSet { if bottomInset != oldValue { applyInsets() } }
    }

    private let geometry = MVCalendarGridGeometry()
    private let vertical = UIScrollView()
    private let pager = UIScrollView()
    private let headerPager = UIScrollView()
    private var pageHosts: [UIHostingController<CalendarGridPageView>] = []
    private var headerHosts: [UIHostingController<CalendarGridHeaderPage>] = []
    private var gutterHost: UIHostingController<CalendarGridGutter>?
    private var headerGutterHost: UIHostingController<CalendarGridHeaderGutter>?
    private var headerHeight: CGFloat = 0
    private var measuredFor: (UIContentSizeCategory, CGFloat, Double, Bool)?
    /// A short window: 3 Days' and Week's day headers on one line, without dots.
    var compactHeaders = false {
        didSet {
            guard compactHeaders != oldValue, isViewLoaded else { return }
            // Day's birthdays move between the header and the all-day area with the window's shape.
            followAllDayLanes(turned: true)
            showHeaders()
            view.setNeedsLayout()
        }
    }
    private var allDayArea = MVCalendarAllDayArea()
    private var allDayRowHeight: CGFloat = CalendarAllDayPill.rowHeight(for: .large)
    /// The first day of the page on screen.
    private(set) var firstDay: MVCalendarDay
    private var hasOpened = false
    private var isSyncing = false
    private var lastToday: MVTodayDirection?
    /// The grid is paging by itself (a held drag at an edge): layout leaves its offset alone.
    private var isPaging = false

    // Dragging
    private var lift: MVCalendarDrag?
    private var liftedEvent: EventInstance?
    private var newBlockDay: MVCalendarDay?
    private var proposal: MVCalendarDrag.Proposal?
    private var newBlockMinute: Int?
    private var fingerInView: CGPoint = .zero
    private let nearTap = UITapGestureRecognizer()
    private var autoScroll: CADisplayLink?
    /// When the hours scroll under a held event: only under a finger resting at the top or bottom
    /// edge (`MVCalendarAutoScroll`), never one passing through or aiming a drop there.
    private var edgeScroll = MVCalendarAutoScroll(zone: 32, most: 6, slop: 8, dwell: 0.3)
    private var edgeTimer: Timer?
    private let selection = UISelectionFeedbackGenerator()
    private let impact = UIImpactFeedbackGenerator(style: .light)
    /// Lit while a held finger is about to turn the page, so the paging is never a surprise.
    private let edgeGlow = UIView()
    /// Under the day headers and the all-day area, across the hour column too, so the cut half
    /// row reads as more to scroll to and the hours start below a line.
    private let headerLine = UIView()
    private var lastJump: MVCalendarStore.Jump?

    init(store: MVCalendarStore, moves: MVCalendarMoveStore, view: MVCalendarView, callbacks: Callbacks) {
        self.store = store
        self.moves = moves
        shownView = view
        self.callbacks = callbacks
        firstDay = view.firstDay(selected: store.selectedDay, firstWeekday: store.clock.firstWeekday)
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private var columns: Int { shownView.gridColumns ?? 1 }
    private var stepDays: Int { columns }
    private var showsDayHeaders: Bool { shownView != .day }
    /// Birthdays stand beside their day's number above the grid instead of in the all-day area.
    private var birthdaysInHeaders: Bool {
        MVCalendarChrome(view: shownView, isShort: compactHeaders).birthdaysInDayHeaders
    }

    // MARK: - Building

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground

        for scroll in [pager, headerPager] {
            scroll.isPagingEnabled = true
            scroll.showsHorizontalScrollIndicator = false
            scroll.contentInsetAdjustmentBehavior = .never
            scroll.delegate = self
            scroll.scrollsToTop = false
        }
        // The header pages only with the pages under it; sideways swipes are the grid's.
        headerPager.isScrollEnabled = false
        headerPager.clipsToBounds = true
        vertical.contentInsetAdjustmentBehavior = .never
        vertical.delegate = self
        vertical.showsVerticalScrollIndicator = true
        vertical.scrollsToTop = false
        vertical.accessibilityIdentifier = "calendar-grid"
        allDayRowHeight = CalendarAllDayPill.rowHeight(for: traitCollection.preferredContentSizeCategory)
        allDayArea.pageTurned(lanes: allDayLanesOnScreen)

        view.addSubview(headerPager)
        view.addSubview(vertical)
        vertical.addSubview(pager)

        let gutter = host(CalendarGridGutter(store: store, drag: drag, showsNow: false, width: Self.gutterWidth))
        vertical.addSubview(gutter.view)
        gutterHost = gutter
        let headerGutter = host(headerGutterView())
        view.addSubview(headerGutter.view)
        headerGutterHost = headerGutter

        for step in -1...1 {
            let page = host(pageView(step))
            pager.addSubview(page.view)
            pageHosts.append(page)
            let header = host(headerView(step))
            headerPager.addSubview(header.view)
            headerHosts.append(header)
        }

        headerLine.backgroundColor = .separator
        headerLine.isUserInteractionEnabled = false
        view.addSubview(headerLine)

        edgeGlow.backgroundColor = UIColor.tintColor.withAlphaComponent(0.18)
        edgeGlow.isUserInteractionEnabled = false
        edgeGlow.isHidden = true
        view.addSubview(edgeGlow)

        let press = UILongPressGestureRecognizer(target: self, action: #selector(longPress(_:)))
        press.minimumPressDuration = 0.4
        press.delegate = self
        pager.addGestureRecognizer(press)

        // A tap on a block is its own button's; this one answers only a near miss of a short block.
        nearTap.addTarget(self, action: #selector(tappedNear(_:)))
        nearTap.cancelsTouchesInView = false
        nearTap.delaysTouchesEnded = false
        nearTap.delegate = self
        pager.addGestureRecognizer(nearTap)

        #if DEBUG
            drag.preview = CalendarGridFixtures.lifted
        #endif
        observeStore()
    }

    private func host<Content: View>(_ content: Content) -> UIHostingController<Content> {
        let host = UIHostingController(rootView: content)
        host.safeAreaRegions = []
        host.view.backgroundColor = .clear
        addChild(host)
        host.didMove(toParent: self)
        return host
    }

    private func day(ofPage step: Int) -> MVCalendarDay { firstDay.adding(days: step * stepDays) }

    private func pageView(_ step: Int) -> CalendarGridPageView {
        CalendarGridPageView(
            store: store, moves: moves, drag: drag, firstDay: day(ofPage: step), columns: columns,
            open: { [weak self] key in self?.callbacks.open(key) })
    }

    private func headerView(_ step: Int) -> CalendarGridHeaderPage {
        CalendarGridHeaderPage(
            store: store, drag: drag, firstDay: day(ofPage: step), columns: columns, showsDays: showsDayHeaders,
            compactDays: compactHeaders, birthdaysInHeaders: birthdaysInHeaders, allDayRows: allDayArea.rows,
            rowHeight: allDayRowHeight, allDayAnchor: allDayAnchor,
            openDay: { [weak self] day in self?.callbacks.openDay(day) },
            open: { [weak self] key in self?.callbacks.open(key) },
            refuseLift: { [weak self] key in self?.refuse(key, reason: MVCalendarLift.allDay) })
    }

    private func headerGutterView() -> CalendarGridHeaderGutter {
        CalendarGridHeaderGutter(
            store: store, firstDay: firstDay, view: shownView, allDayRows: allDayArea.rows,
            rowHeight: allDayRowHeight)
    }

    /// A screenshot of a scrolled area opens it at its last lane.
    private var allDayAnchor: UnitPoint {
        #if DEBUG
            return CalendarGridFixtures.allDayScrolledToEnd ? .bottom : .top
        #else
            return .top
        #endif
    }

    /// The lanes the all-day items of the page on screen take.
    private var allDayLanesOnScreen: Int {
        MVCalendarGridBuilder.page(
            firstDay: firstDay, columns: columns,
            input: MVCalendarGridInput(store: store, birthdaysInHeaders: birthdaysInHeaders)
        )
        .allDayLaneCount
    }

    /// The all-day area follows the page on screen: its height when the person turned to it
    /// (`turned`), else only more height when it needs more. A change is drawn on every header
    /// and the grid below moves with it, animated once the grid is open.
    private func followAllDayLanes(turned: Bool) {
        let lanes = allDayLanesOnScreen
        let changed = turned ? allDayArea.pageTurned(lanes: lanes) : allDayArea.contentChanged(lanes: lanes)
        guard changed else { return }
        showHeaders()
        guard hasOpened else {
            view.setNeedsLayout()
            return
        }
        UIView.animate(withDuration: 0.25) {
            self.view.setNeedsLayout()
            self.view.layoutIfNeeded()
        }
    }

    private func showHeaders() {
        for (index, host) in headerHosts.enumerated() { host.rootView = headerView(index - 1) }
        headerGutterHost?.rootView = headerGutterView()
    }

    /// Every page and header shown again around `firstDay`, laid out at once so the swap and
    /// the offset written with it land in the same frame.
    private func showPages() {
        for (index, host) in pageHosts.enumerated() { host.rootView = pageView(index - 1) }
        showHeaders()
        gutterHost?.rootView = CalendarGridGutter(
            store: store, drag: drag, showsNow: showsToday, width: Self.gutterWidth)
        for host in pageHosts + [gutterHost].compactMap({ $0 }) { host.view.layoutIfNeeded() }
        for host in headerHosts { host.view.layoutIfNeeded() }
        headerGutterHost?.view.layoutIfNeeded()
        store.show(months: monthsNearby)
        reportToday()
    }

    private var showsToday: Bool { todayDirection == .inView }

    private var todayDirection: MVTodayDirection {
        MVTodayDirection.of(store.today, first: firstDay, last: firstDay.adding(days: columns - 1))
    }

    /// The months of the page on screen and of a page either way: read before the reader gets there.
    private var monthsNearby: Set<MVCalendarMonth> {
        Set((-stepDays..<(2 * stepDays)).map { firstDay.adding(days: $0).calendarMonth })
    }

    // MARK: - Layout

    private var pageWidth: CGFloat {
        max(view.bounds.width - Self.gutterWidth - Self.trailingMargin, 1)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        measureHeaderIfNeeded()
        let width = view.bounds.width
        let content = CGFloat(geometry.contentHeight)
        headerPager.frame = CGRect(x: Self.gutterWidth, y: 0, width: pageWidth, height: headerHeight)
        headerGutterHost?.view.frame = CGRect(x: 0, y: 0, width: Self.gutterWidth, height: headerHeight)
        let hairline = 1 / max(traitCollection.displayScale, 1)
        headerLine.frame = CGRect(x: 0, y: headerHeight - hairline, width: width, height: hairline)
        headerLine.isHidden = !showsDayHeaders && allDayArea.rows == 0
        vertical.frame = CGRect(x: 0, y: headerHeight, width: width, height: max(view.bounds.height - headerHeight, 0))
        vertical.contentSize = CGSize(width: width, height: content)
        gutterHost?.view.frame = CGRect(x: 0, y: 0, width: Self.gutterWidth, height: content)
        pager.frame = CGRect(x: Self.gutterWidth, y: 0, width: pageWidth, height: content)
        pager.contentSize = CGSize(width: pageWidth * 3, height: content)
        headerPager.contentSize = CGSize(width: pageWidth * 3, height: headerHeight)
        for (index, host) in pageHosts.enumerated() {
            host.view.frame = CGRect(x: pageWidth * CGFloat(index), y: 0, width: pageWidth, height: content)
        }
        for (index, host) in headerHosts.enumerated() {
            host.view.frame = CGRect(x: pageWidth * CGFloat(index), y: 0, width: pageWidth, height: headerHeight)
        }
        if lift == nil, !isPaging, !pager.isDragging, !pager.isDecelerating {
            centre()
        }
        applyInsets()
        openOnce()
        publishDebugState()
    }

    /// The header's height at this width, text size and all-day height: the day headers (3 Days,
    /// Week) and the all-day area, the same on every page.
    private func measureHeaderIfNeeded() {
        let category = traitCollection.preferredContentSizeCategory
        let width = pageWidth
        let rows = allDayArea.rows
        guard width > 1,
            measuredFor.map({ $0.0 != category || $0.1 != width || $0.2 != rows || $0.3 != compactHeaders }) ?? true,
            let host = headerHosts.first
        else { return }
        measuredFor = (category, width, rows, compactHeaders)
        let rowHeight = CalendarAllDayPill.rowHeight(for: category)
        if rowHeight != allDayRowHeight {
            allDayRowHeight = rowHeight
            showHeaders()
        }
        let size = host.sizeThatFits(in: CGSize(width: width, height: .greatestFiniteMagnitude))
        let scale = max(traitCollection.displayScale, 1)
        headerHeight = (size.height * scale).rounded(.up) / scale
    }

    private func centre() {
        isSyncing = true
        pager.contentOffset.x = pageWidth
        headerPager.contentOffset.x = pageWidth
        isSyncing = false
    }

    private func applyInsets() {
        let bottom = bottomInset + 8
        guard vertical.contentInset.bottom != bottom else { return }
        vertical.contentInset.bottom = bottom
        vertical.verticalScrollIndicatorInsets.bottom = bottom
    }

    /// Opens once, on now (today) or near the page's first event (`MVCalendarGridGeometry`).
    private func openOnce() {
        guard !hasOpened, vertical.bounds.height > 0 else { return }
        hasOpened = true
        showPages()
        if let minute = fixtureOpeningMinute {
            let offset = geometry.openingOffset(
                minute: minute, viewportHeight: Double(vertical.bounds.height), topInset: 0,
                bottomInset: Double(vertical.contentInset.bottom))
            vertical.setContentOffset(CGPoint(x: 0, y: CGFloat(offset)), animated: false)
        } else {
            openPageOnScreen()
        }
        followReveal()
    }

    /// The page on screen as it opens: today on now a third down, another day with its first
    /// event an hour below the top.
    private func openPageOnScreen() {
        let page = MVCalendarGridBuilder.page(
            firstDay: firstDay, columns: columns,
            input: MVCalendarGridInput(store: store, placed: moves.placed, birthdaysInHeaders: birthdaysInHeaders))
        let offset = geometry.openingOffset(
            for: page, viewportHeight: Double(vertical.bounds.height), bottomInset: Double(vertical.contentInset.bottom)
        )
        vertical.setContentOffset(CGPoint(x: 0, y: CGFloat(offset)), animated: false)
    }

    /// A screenshot's own opening minute.
    private var fixtureOpeningMinute: Int? {
        #if DEBUG
            return CalendarGridFixtures.openingMinute
        #else
            return nil
        #endif
    }

    // MARK: - The store

    /// A day chosen elsewhere (the strip, Today, a new day) moves the pages onto it; a jump to
    /// today (Today, the tab tapped again) also brings the time now back a third down.
    private func observeStore() {
        withObservationTracking {
            _ = store.selectedDay
            _ = store.today
            _ = store.jump
            _ = allDayLanesOnScreen
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.followSelectedDay()
                self.followReveal()
                self.followJumpToToday()
                self.followAllDayLanes(turned: false)
                self.observeStore()
            }
        }
    }

    private func followJumpToToday() {
        guard let jump = store.jump, jump != lastJump else { return }
        lastJump = jump
        guard jump.reveal == nil, jump.day == store.today, showsToday, hasOpened, lift == nil else { return }
        openPageOnScreen()
    }

    /// An event brought into view (an add, "Show in calendar"): once the page on its day is
    /// drawn, the hours move so it stands an hour below the top, unless it shows already with
    /// room around it; then the store's jump has landed.
    private func followReveal() {
        guard let jump = store.jump, let key = jump.reveal, hasOpened, lift == nil else { return }
        guard !pager.isDragging, !pager.isDecelerating, !vertical.isDragging else { return }
        let page = MVCalendarGridBuilder.page(
            firstDay: firstDay, columns: columns,
            input: MVCalendarGridInput(store: store, placed: moves.placed, birthdaysInHeaders: birthdaysInHeaders))
        guard page.days.contains(jump.day) else { return }
        let outcome = geometry.reveal(
            key, on: page, from: Double(vertical.contentOffset.y), viewportHeight: Double(vertical.bounds.height),
            bottomInset: Double(vertical.contentInset.bottom))
        switch outcome {
        case .waiting:
            return
        case .inView:
            break
        case .scroll(let offset):
            vertical.setContentOffset(CGPoint(x: 0, y: CGFloat(offset)), animated: false)
        }
        store.jumpLanded(jump)
    }

    /// A day chosen elsewhere opens as the grid does: on now, or near its first event. A page
    /// turned by a swipe keeps the hours where the reader left them.
    private func followSelectedDay() {
        let wanted = shownView.firstDay(selected: store.selectedDay, firstWeekday: store.clock.firstWeekday)
        guard wanted != firstDay || lastToday != todayDirection else { return }
        guard lift == nil, !pager.isDragging, !pager.isDecelerating else { return }
        let moved = wanted != firstDay
        UIView.performWithoutAnimation {
            firstDay = wanted
            showPages()
            centre()
        }
        followAllDayLanes(turned: true)
        if moved, hasOpened {
            view.layoutIfNeeded()
            openPageOnScreen()
        }
    }

    private func reportToday() {
        let direction = todayDirection
        guard lastToday != direction else { return }
        lastToday = direction
        // On the next turn: this can run inside a SwiftUI update, where the screen's state cannot change.
        Task { @MainActor [weak self] in self?.callbacks.today(direction) }
    }

    // MARK: - Paging

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard scrollView === pager, !isSyncing else { return }
        isSyncing = true
        headerPager.contentOffset.x = pager.contentOffset.x
        isSyncing = false
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        guard scrollView === pager else { return }
        settle()
    }

    func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) {
        guard scrollView === pager else { return }
        isPaging = false
        settle()
        if lift != nil || newBlockDay != nil { track() }
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        guard scrollView === pager, !decelerate else { return }
        settle()
    }

    /// The pages came to rest: on a neighbour, the selected day moves a page and the three pages
    /// are shown again around it, the offset back on the middle one, in one frame.
    private func settle() {
        let step = Int((pager.contentOffset.x / pageWidth).rounded()) - 1
        guard step != 0 else { return }
        UIView.performWithoutAnimation {
            firstDay = firstDay.adding(days: step * stepDays)
            store.shift(days: step * stepDays)
            showPages()
            centre()
        }
        // A page turned by holding a moving event at an edge keeps the area's height, so the
        // grid stays where the finger is.
        followAllDayLanes(turned: lift == nil && newBlockDay == nil)
    }

    private func page(by step: Int) {
        isPaging = true
        pager.setContentOffset(CGPoint(x: pageWidth * CGFloat(1 + step), y: 0), animated: true)
    }

    // MARK: - Moving an event

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        !pager.isDecelerating && !vertical.isDecelerating
    }

    /// The near-miss tap runs beside the blocks' own buttons, never instead of them.
    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer
    ) -> Bool {
        gestureRecognizer === nearTap
    }

    @objc private func tappedNear(_ tap: UITapGestureRecognizer) {
        guard tap.state == .ended, lift == nil else { return }
        let spot = place(tap.location(in: pager))
        let page = MVCalendarGridBuilder.page(
            firstDay: spot.day, columns: 1,
            input: MVCalendarGridInput(store: store, placed: moves.placed, birthdaysInHeaders: birthdaysInHeaders))
        let columnWidth = Double(pageWidth) / Double(columns)
        guard let column = page.columns.first, column.known == .known,
            geometry.block(in: column, x: spot.x, minute: spot.minute, columnWidth: columnWidth) == nil,
            let near = geometry.blockNear(in: column, x: spot.x, minute: spot.minute, columnWidth: columnWidth)
        else { return }
        callbacks.open(near.key)
    }

    @objc private func longPress(_ press: UILongPressGestureRecognizer) {
        fingerInView = press.location(in: view)
        switch press.state {
        case .began: begin(at: press.location(in: pager))
        case .changed: track()
        case .ended: end(dropping: true)
        default: end(dropping: false)
        }
    }

    /// Where a point of the pager falls: the day and its minute.
    private func place(_ point: CGPoint) -> (day: MVCalendarDay, minute: Double, x: Double, column: Int) {
        let step = min(max(Int(point.x / pageWidth), 0), 2) - 1
        let xInPage = Double(point.x - pageWidth * CGFloat(step + 1))
        let column = geometry.column(x: xInPage, width: Double(pageWidth), columns: columns)
        let columnWidth = Double(pageWidth) / Double(columns)
        return (
            day(ofPage: step).adding(days: column), geometry.minute(y: Double(point.y)),
            xInPage - columnWidth * Double(column), column
        )
    }

    private func begin(at point: CGPoint) {
        let spot = place(point)
        let page = MVCalendarGridBuilder.page(
            firstDay: spot.day, columns: 1,
            input: MVCalendarGridInput(store: store, placed: moves.placed, birthdaysInHeaders: birthdaysInHeaders))
        let columnWidth = Double(pageWidth) / Double(columns)
        guard let column = page.columns.first, column.known == .known else { return }
        if let block = geometry.blockNear(in: column, x: spot.x, minute: spot.minute, columnWidth: columnWidth) {
            liftBlock(block, at: spot.day, minute: spot.minute)
        } else if callbacks.create != nil {
            newBlockDay = spot.day
            newBlockMinute = nil
            startDragging()
            track()
        }
    }

    private func liftBlock(_ block: MVCalendarGridBlock, at day: MVCalendarDay, minute: Double) {
        guard let entry = store.days[block.day]?.first(where: { $0.occurrence.key == block.key }) else { return }
        let event = store.event(block.key)
        let decision = MVCalendarLift.decide(
            entry, event: event, isQueued: store.queued(block.key) != nil, isSaving: moves.isSaving(block.key),
            rules: store.drawRules, reachability: callbacks.reachability())
        guard case .lift = decision, let event else {
            if case .refuse(let reason) = decision { refuse(block.key, reason: reason) }
            return
        }
        lift = MVCalendarDrag(
            key: block.key, start: event.dtstart, end: event.dtend, day: day, minute: minute,
            timeZone: store.clock.timeZone)
        liftedEvent = event
        impact.impactOccurred()
        startDragging()
        track()
    }

    private func refuse(_ key: MVEventKey, reason: String) {
        UINotificationFeedbackGenerator().notificationOccurred(.warning)
        drag.shakeKey = key
        withAnimation(.linear(duration: 0.35)) { drag.shakes += 1 }
        callbacks.refuse(reason)
    }

    private func startDragging() {
        pager.isScrollEnabled = false
        vertical.isScrollEnabled = false
        selection.prepare()
        edgeScroll.reset()
        let link = CADisplayLink(target: self, selector: #selector(autoScrollTick(_:)))
        link.add(to: .main, forMode: .common)
        autoScroll = link
    }

    /// The finger moved, or the grid moved under it: where the event would land now.
    private func track() {
        // Over the hour column or past the last day the finger still means the page on screen.
        var point = view.convert(fingerInView, to: pager)
        point.x = min(max(point.x, pager.contentOffset.x), pager.contentOffset.x + pageWidth - 1)
        let spot = place(point)
        if let lift {
            let next = lift.proposal(day: spot.day, minute: spot.minute, timeZone: store.clock.timeZone)
            if next.step != proposal?.step {
                if proposal != nil { selection.selectionChanged() }
                proposal = next
                drag.preview = MVCalendarDragPreview(key: lift.key, start: next.start, end: next.end)
            }
        } else if newBlockDay != nil {
            let minute = min(max(Int((spot.minute / 15).rounded()) * 15, 0), 1440 - 15)
            if minute != newBlockMinute || spot.day != newBlockDay {
                if newBlockMinute != nil { selection.selectionChanged() } else { impact.impactOccurred() }
                newBlockDay = spot.day
                newBlockMinute = minute
                let start = MVWallClock(day: spot.day, minutes: minute).instant(in: store.clock.timeZone)
                // The person's default length, as the quick sheet will use it.
                let length =
                    store.newEventDefaults.lengthMinutes
                drag.preview = MVCalendarDragPreview(
                    key: Self.newBlockKey, start: start, end: start.addingTimeInterval(TimeInterval(length * 60)),
                    newTitle: "New event")
            }
        }
        holdAtEdge()
    }

    /// Held over the hour column, or at the far right edge, the grid pages after a moment, and
    /// again while held; the edge lights while it waits. A finger aiming at the first or last day
    /// of a Week is inside its column and never pages.
    private func holdAtEdge() {
        let x = fingerInView.x
        let columnWidth = pageWidth / CGFloat(columns)
        let right = view.bounds.width - Self.trailingMargin - min(Self.rightZone, columnWidth / 4)
        let step = x < Self.gutterWidth ? -1 : x > right ? 1 : 0
        showEdgeGlow(step)
        guard step != 0 else {
            edgeTimer?.invalidate()
            edgeTimer = nil
            return
        }
        guard edgeTimer == nil else { return }
        edgeTimer = Timer.scheduledTimer(withTimeInterval: Self.edgeHold, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.edgeTimer = nil
                guard self.lift != nil || self.newBlockDay != nil else { return }
                self.page(by: step)
            }
        }
    }

    /// Held resting near the top or bottom of what is visible, the grid scrolls, faster nearer the
    /// edge. The rule's speed is per sixtieth of a second, so a faster display scrolls no faster.
    @objc private func autoScrollTick(_ link: CADisplayLink) {
        let top = vertical.frame.minY
        let bottom = vertical.frame.maxY - vertical.contentInset.bottom
        let perFrame = edgeScroll.step(
            y: Double(fingerInView.y - top), height: Double(bottom - top), now: link.timestamp)
        let speed = CGFloat(perFrame * max(link.targetTimestamp - link.timestamp, 1.0 / 120) * 60)
        guard speed != 0 else { return }
        let lowest: CGFloat = 0
        let highest = max(vertical.contentSize.height + vertical.contentInset.bottom - vertical.bounds.height, 0)
        let next = min(max(vertical.contentOffset.y + speed, lowest), highest)
        guard next != vertical.contentOffset.y else { return }
        vertical.contentOffset.y = next
        track()
    }

    private func end(dropping: Bool) {
        autoScroll?.invalidate()
        autoScroll = nil
        edgeTimer?.invalidate()
        edgeTimer = nil
        showEdgeGlow(0)
        pager.isScrollEnabled = true
        vertical.isScrollEnabled = true
        if dropping, let event = liftedEvent, let proposal, !proposal.isUnchanged {
            impact.impactOccurred()
            // The hours move only for a move that is made: a cancelled question leaves them be.
            callbacks.drop(event, proposal.start, proposal.end) { [weak self] made in
                if made { self?.reveal(proposal) }
            }
        } else if dropping, let day = newBlockDay, let minute = newBlockMinute {
            callbacks.create?(day, minute)
        }
        lift = nil
        liftedEvent = nil
        proposal = nil
        newBlockDay = nil
        newBlockMinute = nil
        drag.preview = nil
        if pager.contentOffset.x != pageWidth { settle() }
    }

    private func showEdgeGlow(_ step: Int) {
        guard step != 0 else {
            edgeGlow.isHidden = true
            return
        }
        let width: CGFloat = 6
        let x = step < 0 ? Self.gutterWidth - width : view.bounds.width - width
        edgeGlow.frame = CGRect(x: x, y: vertical.frame.minY, width: width, height: vertical.frame.height)
        edgeGlow.isHidden = false
        view.bringSubviewToFront(edgeGlow)
    }

    /// The moved event lies under the slot: the grid scrolls just enough to show it
    /// (`MVCalendarDropScroll`), 8 pt clear of the slot.
    private func reveal(_ proposal: MVCalendarDrag.Proposal) {
        let top = geometry.y(minute: Double(proposal.wallStart.minuteOfDay))
        let length = proposal.end.timeIntervalSince(proposal.start) / 60 / 60 * Double(geometry.hourHeight)
        let highest = max(vertical.contentSize.height + vertical.contentInset.bottom - vertical.bounds.height, 0)
        let target = MVCalendarDropScroll.offsetAfter(
            offset: Double(vertical.contentOffset.y), top: top, bottom: min(top + length, geometry.contentHeight),
            height: Double(vertical.bounds.height), keepClear: Double(vertical.contentInset.bottom) + 8,
            most: Double(highest))
        guard target != Double(vertical.contentOffset.y) else { return }
        vertical.setContentOffset(CGPoint(x: 0, y: target), animated: true)
    }

    // MARK: - Debug

    private func publishDebugState() {
        #if DEBUG
            let page = MVCalendarGridBuilder.page(
                firstDay: firstDay, columns: columns,
                input: MVCalendarGridInput(store: store, placed: moves.placed, birthdaysInHeaders: birthdaysInHeaders))
            CalendarGridDebugState.shared.record(
                CalendarGridDebugSnapshot(
                    view: shownView.rawValue, firstDay: "\(firstDay)", selectedDay: "\(store.selectedDay)",
                    columns: page.columns.map { column in
                        CalendarGridDebugSnapshot.Column(
                            day: "\(column.day)", known: "\(column.known)",
                            blocks: column.blocks.map {
                                "\($0.title) \($0.startMinute)-\($0.endMinute) \($0.column)/\($0.columns)"
                            })
                    },
                    allDay: page.allDay.map { "\($0.title) \($0.startColumn)-\($0.endColumn) lane \($0.lane)" },
                    gutter: MVCalendarGridBuilder.gutterLabels(
                        clock: store.clock, now: store.now, showsNow: showsToday, moving: drag.preview
                    ).filter { $0.kind != .hour }.map { "\($0.kind) \($0.text)" },
                    unknownRuns: page.unknownRuns.map { "\($0.startColumn)-\($0.endColumn) \($0.text)" },
                    allDayLanes: page.allDayLaneCount, allDayRows: allDayArea.rows,
                    allDayRowHeight: Double(allDayRowHeight), nowText: page.nowText,
                    offsetY: Double(vertical.contentOffset.y),
                    viewportHeight: Double(vertical.bounds.height), bottomInset: Double(vertical.contentInset.bottom),
                    headerHeight: Double(headerHeight), pageWidth: Double(pageWidth),
                    pagerOffsetX: Double(pager.contentOffset.x)))
        #endif
    }
}

/// Left of the header: the week number over Week's day headers, "all-day" at the top of the
/// all-day area while there is one.
struct CalendarGridHeaderGutter: View {
    let store: MVCalendarStore
    let firstDay: MVCalendarDay
    let view: MVCalendarView
    let allDayRows: Double
    let rowHeight: CGFloat

    var body: some View {
        VStack(spacing: 4) {
            if view == .week {
                Text("W\(weekNumber)")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .frame(maxHeight: .infinity)
                    .opacity(store.showsWeekNumbers ? 1 : 0)
                    .accessibilityLabel("Week \(weekNumber)")
                    .accessibilityHidden(!store.showsWeekNumbers)
            } else if view == .threeDays {
                Color.clear.frame(maxHeight: .infinity)
            }
            if allDayRows > 0 {
                allDayLabel
            }
        }
        .padding(.bottom, 4)
        .padding(.horizontal, 2)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    private var allDayLabel: some View {
        Text("all-day")
            .font(.caption2)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .frame(height: rowHeight - CalendarAllDayPill.gap)
            .frame(height: rowHeight * CGFloat(allDayRows), alignment: .top)
            .accessibilityHidden(true)
    }

    private var weekNumber: Int {
        MVWeekNumber.number(weekStart: firstDay, firstWeekday: store.clock.firstWeekday)
    }
}

/// Hosts the grid in the SwiftUI screen.
struct CalendarGridView: UIViewControllerRepresentable {
    let store: MVCalendarStore
    let moves: MVCalendarMoveStore
    let view: MVCalendarView
    let callbacks: CalendarGridController.Callbacks
    let bottomInset: CGFloat
    let compactHeaders: Bool

    func makeUIViewController(context: Context) -> CalendarGridController {
        let controller = CalendarGridController(store: store, moves: moves, view: view, callbacks: callbacks)
        controller.bottomInset = bottomInset
        controller.compactHeaders = compactHeaders
        return controller
    }

    func updateUIViewController(_ controller: CalendarGridController, context: Context) {
        controller.callbacks = callbacks
        controller.bottomInset = bottomInset
        controller.compactHeaders = compactHeaders
    }
}
