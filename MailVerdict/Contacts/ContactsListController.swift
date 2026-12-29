import MailVerdictKit
import SwiftUI
import UIKit

/// The contacts list's scrolling surface: a plain `UITableView` whose rows share one height and
/// whose letter headers share another, both measured from the real views once per text size, so
/// every position is arithmetic (`MVContactsListGeometry`) and nothing is ever estimated. The
/// alphabet on the right edge is the table's own section index. The group chips and the row of
/// faces are the table's header, so they scroll away with the list; the table runs under the bars
/// and the home indicator, and the system's insets keep its first and last rows clear of them.
///
/// The store owns the rows; this controller owns the viewport. A change to the same list keeps the
/// row at the top of the screen where it was, by its identity; a different list (another chip, a
/// new search) starts at its top, or where the reader last left that exact list.
@MainActor
final class ContactsListController: UIViewController, UITableViewDelegate {

    struct Actions {
        var open: (MVContactsItem) -> Void
        var add: ((MVContactsItem) -> Void)?
        /// A long press on a contact starts selecting, with that contact selected.
        var beginSelection: ((UUID) -> Void)?
        var openContact: ((UUID) -> Void)?
        var chooseFilter: ((MVContactsFilter) -> Void)?
    }

    private static let cellIdentifier = "ContactRow"
    private static let headerIdentifier = "ContactsHeader"
    /// Above this speed rows draw initials only; their photos load once the list settles.
    private static let flingSpeed: CGFloat = 2500

    private let store: MVContactsStore
    private let selection: MVContactsSelection?
    var actions: Actions

    private let tableView = UITableView(frame: .zero, style: .plain)
    private var dataSource: ContactsDataSource?
    private var appliedSections: [MVContactsSection] = []
    private var appliedIdentity: String?
    private var renderedRows: [MVContactsItem: MVContactRowData] = [:]
    /// Where each list was left, kept by the holder so the list opens there again after the
    /// screen was rebuilt (another area shown under the shell's bar, then this one again).
    private var anchorsByIdentity: [String: MVContactsAnchor] {
        get { ContactsStoreHolder.shared.listAnchors }
        set { ContactsStoreHolder.shared.listAnchors = newValue }
    }
    /// The last back-to-the-top request carried out.
    var topRequest = 0 {
        didSet {
            guard topRequest != oldValue, isViewLoaded, !appliedSections.isEmpty else { return }
            tableView.setContentOffset(CGPoint(x: 0, y: CGFloat(geometry().minOffsetY())), animated: true)
        }
    }
    private var measuredSizeCategory: UIContentSizeCategory?
    private var isOnScreen = false
    private var hasQueuedApply = false
    private var isApplying = false
    private var isFlinging = false
    /// Rows that have drawn their photo keep it at any speed.
    private var photoShown: Set<MVContactsItem> = []
    /// The chips and the row of faces above the list.
    private var headerHost: UIHostingController<ContactsListHeader>?
    private var appliedHeader: ContactsListHeader.Content?
    /// Everything over the list's bottom edge, as the screen measured it: the bottom safe area
    /// (the home indicator, and the shell's bar row while it shows) plus the slot.
    var bottomInset: CGFloat = 0 {
        didSet { if bottomInset != oldValue, isViewLoaded { applyInsets() } }
    }

    init(store: MVContactsStore, selection: MVContactsSelection? = nil, actions: Actions) {
        self.store = store
        self.selection = selection
        self.actions = actions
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
        tableView.estimatedRowHeight = 0
        tableView.estimatedSectionHeaderHeight = 0
        tableView.estimatedSectionFooterHeight = 0
        tableView.sectionFooterHeight = 0
        tableView.sectionHeaderTopPadding = 0
        // The letter headers structure the list; lines between rows would only add noise.
        tableView.separatorStyle = .none
        tableView.sectionIndexColor = .tintColor
        tableView.sectionIndexBackgroundColor = .clear
        // Rows scrolling up end at the bar's lower edge, as they end above the shell's bar at the
        // bottom: the soft edge let a row, and the letter header leaving, read through the bar.
        tableView.topEdgeEffect.style = .hard
        applyInsets()
        tableView.keyboardDismissMode = .onDrag
        tableView.register(ContactRowCell.self, forCellReuseIdentifier: Self.cellIdentifier)
        tableView.register(ContactsHeaderView.self, forHeaderFooterViewReuseIdentifier: Self.headerIdentifier)
        tableView.accessibilityIdentifier = "contacts-table"
        let refresh = UIRefreshControl()
        refresh.addTarget(self, action: #selector(pulledToRefresh), for: .valueChanged)
        tableView.refreshControl = refresh
        tableView.allowsMultipleSelectionDuringEditing = true
        tableView.addGestureRecognizer(
            UILongPressGestureRecognizer(target: self, action: #selector(longPressed(_:))))
        view.addSubview(tableView)
        dataSource = makeDataSource()
        observeStore()
        #if DEBUG
            NotificationCenter.default.addObserver(
                self, selector: #selector(debugScrollRequested(_:)), name: ContactsDebugState.scrollList, object: nil)
        #endif
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        applyInsets()
        updateHeights()
        if hasQueuedApply { applyFromStore() }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        isOnScreen = true
        updateHeights()
        applyFromStore()
        followedByTheBar?.setContentScrollView(tableView, for: .top)
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        if let identity = appliedIdentity { anchorsByIdentity[identity] = restorableAnchor() }
        isOnScreen = false
        // The same screen of the stack shows the calendar or Mailboxes next: their own scroll view
        // is found again as it was before this list said which one to follow.
        if followedByTheBar?.contentScrollView(for: .top) === tableView {
            followedByTheBar?.setContentScrollView(nil, for: .top)
        }
    }

    /// The last row scrolls clear of everything over the bottom edge, with a little air above it.
    /// The top is the system's (the bars and the search field, which collapse with the list); at
    /// the bottom the system adds only what it knows of, the home indicator, and the bar row may
    /// not be among it, so the table is given the rest up to the measured whole.
    private func applyInsets() {
        let wanted = bottomInset + 8
        let extra = max(0, wanted - tableView.safeAreaInsets.bottom)
        guard tableView.contentInset.bottom != extra else { return }
        tableView.contentInset.bottom = extra
        tableView.verticalScrollIndicatorInsets.bottom = extra
    }

    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        applyInsets()
    }

    override func didMove(toParent parent: UIViewController?) {
        super.didMove(toParent: parent)
        if parent != nil, isOnScreen { followedByTheBar?.setContentScrollView(tableView, for: .top) }
    }

    /// The screen of the navigation stack this list is part of. Its bar is told this table is the
    /// one it follows: hosted inside the shell's root, under the bar's inset, the table is not the
    /// first scroll view the navigation bar finds by itself, and a bar that follows nothing never
    /// collapses its large title or tucks its search field away.
    private var followedByTheBar: UIViewController? {
        var candidate: UIViewController? = self
        while let current = candidate, let parent = current.parent {
            if parent is UINavigationController { return current }
            candidate = parent
        }
        return nil
    }

    // MARK: - Store

    private func observeStore() {
        withObservationTracking {
            _ = store.sections
            _ = store.recentHits
            _ = store.contacts
            _ = store.recentlyMailed
            _ = store.chips
            _ = store.filter
            _ = selection?.isActive
            _ = selection?.selected
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.applyFromStore()
                self.observeStore()
            }
        }
    }

    /// Which list is on screen: the chip, and the search text while searching. A new search is a new
    /// list and starts at its top; clearing it returns to where the chip's list was left.
    private var identity: String {
        store.isSearching ? "search|\(store.query)" : "browse|\(store.filter)"
    }

    private func applyFromStore() {
        guard !isApplying, let dataSource else { return }
        guard isOnScreen || appliedIdentity == nil, measuredSizeCategory != nil, tableView.bounds.width > 0 else {
            hasQueuedApply = true
            return
        }
        hasQueuedApply = false
        isApplying = true
        defer { isApplying = false }

        let sections = store.sections
        let identity = identity
        let items = sections.flatMap(\.items)
        let rows = Dictionary(
            items.compactMap { item in store.rowData(for: item).map { (item, $0) } },
            uniquingKeysWith: { first, _ in first })
        let header = headerContent()
        guard
            identity != appliedIdentity || sections != appliedSections || rows != renderedRows
                || header != appliedHeader
        else {
            syncSelection()
            return
        }

        let before = geometry()
        let offset = Double(tableView.contentOffset.y)
        // A list at rest at its top stays at its top when something arrives above its first row
        // (the row of faces after its own read): keeping the first row in place would slide the
        // chips and faces up under the bars.
        let atTop = isAtTop(before)
        let anchor = atTop ? nil : before.anchor(offsetY: offset, in: appliedSections)
        // The header changes the space above the first section, so positions are worked out
        // against the list as it will be.
        updateHeader(header)
        let after = geometry()
        var target: Double
        if identity != appliedIdentity {
            if let applied = appliedIdentity { anchorsByIdentity[applied] = anchor }
            target =
                anchorsByIdentity[identity].flatMap { after.offsetY(restoring: $0, in: sections) }
                ?? after.minOffsetY()
        } else {
            target =
                atTop ? after.minOffsetY() : anchor.flatMap { after.offsetY(restoring: $0, in: sections) } ?? offset
        }

        var snapshot = NSDiffableDataSourceSnapshot<String, MVContactsItem>()
        for section in sections {
            snapshot.appendSections([section.id])
            snapshot.appendItems(section.items, toSection: section.id)
        }
        let changed = items.filter { item in renderedRows[item].map { $0 != rows[item] } ?? false }
        if !changed.isEmpty { snapshot.reconfigureItems(changed) }
        renderedRows = rows
        appliedSections = sections
        appliedIdentity = identity
        dataSource.sections = sections
        dataSource.showsIndex = !store.isSearching

        UIView.performWithoutAnimation {
            dataSource.apply(snapshot, animatingDifferences: false)
            tableView.reloadSectionIndexTitles()
            tableView.layoutIfNeeded()
            target = geometry().clamped(target, sections)
            if abs(Double(tableView.contentOffset.y) - target) > 0.01 {
                tableView.contentOffset = CGPoint(x: 0, y: CGFloat(target))
            }
        }
        syncSelection()
        publishDebugState()
    }

    /// What the header shows: the chips while browsing (All alone too, since it carries the book's
    /// size), and the row of faces, which is not about selecting and goes while selecting.
    private func headerContent() -> ContactsListHeader.Content {
        let chips = store.isSearching || store.contacts.isEmpty ? [] : store.chips
        let selecting = selection?.isActive == true
        return ContactsListHeader.Content(
            chips: chips, selected: store.filter,
            faces: selecting ? [] : store.recentlyMailed.map { RecentlyMailedRow.Face(contact: $0) })
    }

    /// Puts the header above the list, takes it away, or refills it, measured at the table's width.
    private func updateHeader(_ content: ContactsListHeader.Content) {
        guard content != appliedHeader || (content.isEmpty != (tableView.tableHeaderView == nil)) else { return }
        appliedHeader = content
        guard !content.isEmpty else {
            tableView.tableHeaderView = nil
            headerHost = nil
            return
        }
        let choose: (MVContactsFilter) -> Void = { [weak self] filter in self?.actions.chooseFilter?(filter) }
        let open: (UUID) -> Void = { [weak self] id in self?.actions.openContact?(id) }
        let header = ContactsListHeader(content: content, choose: choose, open: open)
        let host = headerHost ?? UIHostingController(rootView: header)
        host.rootView = header
        host.view.backgroundColor = .clear
        host.safeAreaRegions = []
        let height = host.sizeThatFits(in: CGSize(width: tableView.bounds.width, height: .greatestFiniteMagnitude))
            .height
        host.view.frame = CGRect(x: 0, y: 0, width: tableView.bounds.width, height: ceil(height))
        headerHost = host
        tableView.tableHeaderView = host.view
    }

    // MARK: - Selecting several

    /// The table's selection follows the store's: entering and leaving select mode, Select all, and
    /// a failed action leaving only its contacts selected.
    private func syncSelection() {
        guard let selection else { return }
        if tableView.isEditing != selection.isActive { tableView.setEditing(selection.isActive, animated: true) }
        guard selection.isActive else { return }
        for (sectionIndex, section) in appliedSections.enumerated() {
            for (row, item) in section.items.enumerated() {
                guard case .contact(let id) = item else { continue }
                let path = IndexPath(row: row, section: sectionIndex)
                let shouldBe = selection.selected.contains(id)
                let isSelected = tableView.indexPathsForSelectedRows?.contains(path) ?? false
                if shouldBe, !isSelected {
                    tableView.selectRow(at: path, animated: false, scrollPosition: .none)
                } else if !shouldBe, isSelected {
                    tableView.deselectRow(at: path, animated: false)
                }
            }
        }
    }

    @objc private func longPressed(_ gesture: UILongPressGestureRecognizer) {
        guard gesture.state == .began, selection?.isActive != true,
            let path = tableView.indexPathForRow(at: gesture.location(in: tableView)),
            case .contact(let id)? = dataSource?.itemIdentifier(for: path)
        else { return }
        actions.beginSelection?(id)
    }

    func tableView(_ tableView: UITableView, willSelectRowAt indexPath: IndexPath) -> IndexPath? {
        guard tableView.isEditing else { return indexPath }
        if case .contact? = dataSource?.itemIdentifier(for: indexPath) { return indexPath }
        return nil
    }

    func tableView(_ tableView: UITableView, didDeselectRowAt indexPath: IndexPath) {
        guard tableView.isEditing, case .contact(let id)? = dataSource?.itemIdentifier(for: indexPath) else { return }
        selection?.set(id, selected: false)
    }

    private func geometry() -> MVContactsListGeometry {
        MVContactsListGeometry(
            headerHeight: Double(tableView.sectionHeaderHeight), rowHeight: Double(tableView.rowHeight),
            leadingHeight: Double(tableView.tableHeaderView?.frame.height ?? 0),
            topInset: Double(tableView.adjustedContentInset.top),
            bottomInset: Double(tableView.adjustedContentInset.bottom),
            viewportHeight: Double(tableView.bounds.height))
    }

    private func isAtTop(_ geometry: MVContactsListGeometry) -> Bool {
        !appliedSections.isEmpty && Double(tableView.contentOffset.y) <= geometry.minOffsetY() + 0.5
    }

    /// Where to bring the list back to: nothing at its top, which is where it opens anyway, so
    /// whatever arrives above the first row meanwhile is shown.
    private func restorableAnchor() -> MVContactsAnchor? {
        isAtTop(geometry()) ? nil : currentAnchor()
    }

    private func currentAnchor() -> MVContactsAnchor? {
        geometry().anchor(offsetY: Double(tableView.contentOffset.y), in: appliedSections)
    }

    // MARK: - Heights

    /// Both heights measured once per text size from the real views, every line they reserve
    /// filled; the reader's row is put back after a change.
    private func updateHeights() {
        let category = traitCollection.preferredContentSizeCategory
        guard view.bounds.width > 0, category != measuredSizeCategory else { return }
        let anchor = currentAnchor()
        measuredSizeCategory = category
        let dynamicType = DynamicTypeSize(category) ?? .large
        let width = view.bounds.width
        let recentSample = MVContactRowData(
            item: ContactRowView.measurementSample.item, avatarIdentity: "measure",
            title: ContactRowView.measurementSample.title,
            titleSegments: ContactRowView.measurementSample.titleSegments,
            subtitleSegments: ContactRowView.measurementSample.subtitleSegments, subtitleSymbol: nil,
            birthdayPill: nil, birthdayIsToday: false, photo: nil, isRecent: true)
        let rowHeight = max(
            measure(ContactRowView(data: ContactRowView.measurementSample), width: width, dynamicType: dynamicType),
            measure(ContactRowView(data: recentSample, onAdd: {}), width: width, dynamicType: dynamicType), 56)
        let headerHeight = max(
            measure(
                ContactsSectionHeader(title: ContactsSectionHeader.measurementSample), width: width,
                dynamicType: dynamicType), 24)
        tableView.rowHeight = rowHeight
        tableView.sectionHeaderHeight = headerHeight
        // The header is measured again at the new text size, on the next apply.
        appliedHeader = nil
        hasQueuedApply = true
        guard let dataSource, !appliedSections.isEmpty else { return }
        dataSource.applySnapshotUsingReloadData(dataSource.snapshot())
        tableView.layoutIfNeeded()
        if let anchor, let offset = geometry().offsetY(restoring: anchor, in: appliedSections) {
            tableView.contentOffset = CGPoint(x: 0, y: CGFloat(offset))
        }
    }

    private func measure<Content: View>(_ content: Content, width: CGFloat, dynamicType: DynamicTypeSize) -> CGFloat {
        let host = UIHostingController(rootView: content.environment(\.dynamicTypeSize, dynamicType))
        let size = host.sizeThatFits(in: CGSize(width: width, height: .greatestFiniteMagnitude))
        let scale = max(traitCollection.displayScale, 1)
        return (size.height * scale).rounded(.up) / scale
    }

    // MARK: - Cells and headers

    private func makeDataSource() -> ContactsDataSource {
        let source = ContactsDataSource(tableView: tableView) { [weak self] tableView, indexPath, item in
            MainActor.assumeIsolated {
                let cell = tableView.dequeueReusableCell(
                    withIdentifier: ContactsListController.cellIdentifier, for: indexPath)
                self?.configure(cell, item: item)
                return cell
            }
        }
        source.defaultRowAnimation = .none
        return source
    }

    private func configure(_ cell: UITableViewCell, item: MVContactsItem) {
        guard let data = renderedRows[item] ?? store.rowData(for: item), let cell = cell as? ContactRowCell else {
            return
        }
        let loadsPhoto = !isFlinging || photoShown.contains(item)
        if loadsPhoto, data.photo != nil { photoShown.insert(item) }
        var add: (() -> Void)?
        if let addAction = actions.add { add = { addAction(item) } }
        cell.show(AnyView(ContactRowView(data: data, loadsPhoto: loadsPhoto, onAdd: add)), in: self)
        cell.accessibilityIdentifier = "contacts-row-\(data.title)"
    }

    func tableView(_ tableView: UITableView, viewForHeaderInSection section: Int) -> UIView? {
        guard section < appliedSections.count else { return nil }
        let reused = tableView.dequeueReusableHeaderFooterView(withIdentifier: Self.headerIdentifier)
        let header = reused as? ContactsHeaderView ?? ContactsHeaderView(reuseIdentifier: Self.headerIdentifier)
        header.show(AnyView(ContactsSectionHeader(title: appliedSections[section].title)), in: self)
        return header
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        guard let item = dataSource?.itemIdentifier(for: indexPath) else { return }
        if tableView.isEditing {
            if case .contact(let id) = item { selection?.set(id, selected: true) }
            return
        }
        tableView.deselectRow(at: indexPath, animated: true)
        actions.open(item)
    }

    // MARK: - Scrolling

    func scrollViewWillEndDragging(
        _ scrollView: UIScrollView, withVelocity velocity: CGPoint, targetContentOffset: UnsafeMutablePointer<CGPoint>
    ) {
        // Points per second; the delegate hands points per millisecond.
        isFlinging = abs(velocity.y) * 1000 > Self.flingSpeed
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        settled()
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        if !decelerate { settled() }
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        publishDebugState()
    }

    /// The scroll came to rest: rows drawn without their photo during a fling get it now.
    private func settled() {
        guard isFlinging else { return }
        isFlinging = false
        guard let dataSource else { return }
        let visible = (tableView.indexPathsForVisibleRows ?? []).compactMap { dataSource.itemIdentifier(for: $0) }
        let missing = visible.filter { !photoShown.contains($0) && renderedRows[$0]?.photo != nil }
        guard !missing.isEmpty else { return }
        var snapshot = dataSource.snapshot()
        snapshot.reconfigureItems(missing)
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    @objc private func pulledToRefresh() {
        Task { @MainActor in
            await store.refresh()
            tableView.refreshControl?.endRefreshing()
        }
    }

    #if DEBUG
        /// Puts a contact's row at the top of the list (`object` is its id), or the list's end
        /// (`object` is `nil`), for a screenshot of a row far down.
        @objc private func debugScrollRequested(_ note: Notification) {
            let target: Double
            if let id = note.object as? UUID {
                guard
                    let section = appliedSections.firstIndex(where: { $0.items.contains(.contact(id)) }),
                    let row = appliedSections[section].items.firstIndex(of: .contact(id))
                else { return }
                target = geometry().rowY(section: section, row: row, in: appliedSections) - geometry().topInset
            } else {
                target = geometry().maxOffsetY(appliedSections)
            }
            tableView.setContentOffset(
                CGPoint(x: 0, y: CGFloat(geometry().clamped(target, appliedSections))), animated: false)
        }
    #endif

    private func publishDebugState() {
        #if DEBUG
            let anchor = currentAnchor()
            ContactsDebugState.shared.recordList(
                identity: appliedIdentity, sectionCount: appliedSections.count,
                rowCount: appliedSections.reduce(0) { $0 + $1.items.count }, rowHeight: Double(tableView.rowHeight),
                headerHeight: Double(tableView.sectionHeaderHeight), offsetY: Double(tableView.contentOffset.y),
                anchorItem: anchor.map { "\($0.item)" }, anchorDelta: anchor?.delta)
        #endif
    }
}

/// Hosts a row's or a header's SwiftUI view with no safe area of its own. A hosted view keeps its
/// content out of the safe area by itself, so a row passing under the home indicator or the bar
/// would lay out in the shortened space and draw shifted up inside its clipped cell, cut through
/// its letters; hosted this way only the table decides where a row is.
@MainActor
private final class ContactsHost {
    private var host: UIHostingController<AnyView>?

    func show(_ content: AnyView, in container: UIView, parent: UIViewController) {
        if let host {
            host.rootView = content
            return
        }
        let host = UIHostingController(rootView: content)
        host.safeAreaRegions = []
        host.view.backgroundColor = .clear
        host.view.translatesAutoresizingMaskIntoConstraints = false
        parent.addChild(host)
        container.addSubview(host.view)
        NSLayoutConstraint.activate([
            host.view.topAnchor.constraint(equalTo: container.topAnchor),
            host.view.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            host.view.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: container.trailingAnchor),
        ])
        host.didMove(toParent: parent)
        self.host = host
    }
}

/// A contact's row.
final class ContactRowCell: UITableViewCell {
    private let host = ContactsHost()

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        // Heights are measured once and trusted; a row that disagrees shows as a cut edge on
        // itself rather than painting over its neighbour.
        clipsToBounds = true
        backgroundColor = .clear
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func show(_ content: AnyView, in parent: UIViewController) {
        host.show(content, in: contentView, parent: parent)
    }
}

/// A letter header, or a search result group's title.
final class ContactsHeaderView: UITableViewHeaderFooterView {
    private let host = ContactsHost()

    override init(reuseIdentifier: String?) {
        super.init(reuseIdentifier: reuseIdentifier)
        clipsToBounds = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func show(_ content: AnyView, in parent: UIViewController) {
        host.show(content, in: contentView, parent: parent)
    }
}

/// The diffable source with the table's section titles and the alphabet on the right edge, which
/// only the browsing list has.
@MainActor
final class ContactsDataSource: UITableViewDiffableDataSource<String, MVContactsItem> {
    var sections: [MVContactsSection] = []
    var showsIndex = true

    /// The whole alphabet, whatever the book holds; a letter without contacts goes to the next one.
    override func sectionIndexTitles(for tableView: UITableView) -> [String]? {
        guard showsIndex, !sections.isEmpty else { return nil }
        return MVContactNames.indexTitles
    }

    override func tableView(_ tableView: UITableView, sectionForSectionIndexTitle title: String, at index: Int) -> Int {
        MVContactNames.section(forIndexTitle: title, in: sections.compactMap(\.indexTitle)) ?? 0
    }
}

/// A letter header, or a search result group's title with its count.
struct ContactsSectionHeader: View {
    let title: String

    var body: some View {
        Text(title)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.secondary)
            // One line, smaller for the one long title at the largest text: a second line's room under every
            // letter tore the letters from their names.
            .lineLimit(1)
            .minimumScaleFactor(0.4)
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
            .background(Color(uiColor: .systemBackground))
    }

    /// The longest title a header carries, so its measured height holds it at every text size.
    static let measurementSample = "From your mail, not in Contacts · 12"
}

/// Above the list, scrolling with it: the group chips and the contacts last mailed with.
struct ContactsListHeader: View {
    struct Content: Equatable {
        let chips: [MVContactsChip]
        let selected: MVContactsFilter
        let faces: [RecentlyMailedRow.Face]
        var isEmpty: Bool { chips.isEmpty && faces.isEmpty }
    }

    let content: Content
    let choose: (MVContactsFilter) -> Void
    let open: (UUID) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if !content.chips.isEmpty {
                ContactsChipsBar(chips: content.chips, selected: content.selected, choose: choose)
            }
            if !content.faces.isEmpty { RecentlyMailedRow(faces: content.faces, open: open) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // The letter index lies along the edge.
        .padding(.trailing, 20)
    }
}

/// The contacts last mailed with, as a row of faces above the list; a face opens the person.
struct RecentlyMailedRow: View {
    struct Face: Identifiable, Equatable {
        let id: UUID
        let identity: String
        let name: String
        let shortName: String
        let photo: MVAvatarPhotoSource?

        init(contact: ContactResponse) {
            id = contact.id
            identity = MVContactNames.avatarIdentity(contact)
            name = MVContactNames.shownName(contact)
            shortName = MVContactNames.shortName(contact)
            photo = contact.photo?.avatarSource(contactId: contact.id)
        }
    }

    let faces: [Face]
    let open: (UUID) -> Void

    @Environment(\.dynamicTypeSize) fileprivate var dynamicTypeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Recently in your mail")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 16)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 14) {
                    ForEach(faces) { face in
                        Button {
                            open(face.id)
                        } label: {
                            VStack(spacing: 4) {
                                AvatarView(
                                    identity: face.identity, displayName: face.name, photo: face.photo,
                                    diameter: 52)
                                faceName(face)
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(face.name)
                    }
                }
                .padding(.horizontal, 16)
            }
        }
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension RecentlyMailedRow {
    /// The short name on one line; at the accessibility sizes its first word, on up to two lines
    /// of a wider column, so "Clara" is read whole rather than "Clar…".
    fileprivate func faceName(_ face: Face) -> some View {
        let large = dynamicTypeSize.isAccessibilitySize
        let name =
            large ? (face.shortName.split(separator: " ").first.map(String.init) ?? face.shortName) : face.shortName
        return Text(name)
            .font(.caption)
            .lineLimit(large ? 2 : 1)
            .multilineTextAlignment(.center)
            .frame(width: large ? 96 : 64)
    }
}

/// Hosts the controller in the SwiftUI screen.
struct ContactsListView: UIViewControllerRepresentable {
    let store: MVContactsStore
    var selection: MVContactsSelection?
    let actions: ContactsListController.Actions
    /// Room below the last row for what lies over the list's bottom edge.
    var bottomInset: CGFloat = 0
    /// Raised to send the list back to its top.
    var topRequest = 0

    func makeUIViewController(context: Context) -> ContactsListController {
        let controller = ContactsListController(store: store, selection: selection, actions: actions)
        controller.bottomInset = bottomInset
        controller.topRequest = topRequest
        return controller
    }

    func updateUIViewController(_ controller: ContactsListController, context: Context) {
        controller.actions = actions
        controller.bottomInset = bottomInset
        controller.topRequest = topRequest
    }
}
