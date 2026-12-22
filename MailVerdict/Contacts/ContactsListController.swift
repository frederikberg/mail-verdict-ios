import MailVerdictKit
import SwiftUI
import UIKit

/// The contacts list's scrolling surface: a plain `UITableView` whose rows share one height and
/// whose letter headers share another, both measured from the real views once per text size, so
/// every position is arithmetic (`MVContactsListGeometry`) and nothing is ever estimated. The
/// alphabet on the right edge is the table's own section index.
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
    }

    private static let cellIdentifier = "ContactRow"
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
    private var anchorsByIdentity: [String: MVContactsAnchor] = [:]
    private var measuredSizeCategory: UIContentSizeCategory?
    private var isOnScreen = false
    private var hasQueuedApply = false
    private var isApplying = false
    private var isFlinging = false
    /// Rows that have drawn their photo keep it at any speed.
    private var photoShown: Set<MVContactsItem> = []
    /// The row of faces above the list, while the book offers one.
    private var recentHost: UIHostingController<RecentlyMailedRow>?
    private var appliedRecent: [UUID] = []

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
        tableView.separatorInset = UIEdgeInsets(top: 0, left: 72, bottom: 0, right: 0)
        tableView.keyboardDismissMode = .onDrag
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: Self.cellIdentifier)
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
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        updateHeights()
        if hasQueuedApply { applyFromStore() }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        isOnScreen = true
        updateHeights()
        applyFromStore()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        if let identity = appliedIdentity, let anchor = currentAnchor() { anchorsByIdentity[identity] = anchor }
        isOnScreen = false
    }

    // MARK: - Store

    private func observeStore() {
        withObservationTracking {
            _ = store.sections
            _ = store.recentHits
            _ = store.contacts
            _ = store.recentlyMailed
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
        let recent = store.recentlyMailed
        guard
            identity != appliedIdentity || sections != appliedSections || rows != renderedRows
                || recent.map(\.id) != appliedRecent
        else {
            syncSelection()
            return
        }

        let before = geometry()
        let offset = Double(tableView.contentOffset.y)
        let anchor = before.anchor(offsetY: offset, in: appliedSections)
        // The row of faces changes the space above the first section, so positions are worked out
        // against the list as it will be.
        updateRecentRow(recent)
        let after = geometry()
        var target: Double
        if identity != appliedIdentity {
            if let applied = appliedIdentity, let anchor { anchorsByIdentity[applied] = anchor }
            target =
                anchorsByIdentity[identity].flatMap { after.offsetY(restoring: $0, in: sections) }
                ?? after.minOffsetY()
        } else {
            target = anchor.flatMap { after.offsetY(restoring: $0, in: sections) } ?? offset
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

    /// Puts the row of faces above the list, takes it away, or refills it; its height is fixed.
    private func updateRecentRow(_ recent: [ContactResponse]) {
        guard recent.map(\.id) != appliedRecent || (recent.isEmpty != (tableView.tableHeaderView == nil)) else {
            return
        }
        appliedRecent = recent.map(\.id)
        guard !recent.isEmpty else {
            tableView.tableHeaderView = nil
            recentHost = nil
            return
        }
        let faces = recent.map { RecentlyMailedRow.Face(contact: $0) }
        let open: (UUID) -> Void = { [weak self] id in self?.actions.openContact?(id) }
        let row = RecentlyMailedRow(faces: faces, open: open)
        let host = recentHost ?? UIHostingController(rootView: row)
        host.rootView = row
        host.view.backgroundColor = .clear
        let height = host.sizeThatFits(in: CGSize(width: tableView.bounds.width, height: .greatestFiniteMagnitude))
            .height
        host.view.frame = CGRect(x: 0, y: 0, width: tableView.bounds.width, height: ceil(height))
        recentHost = host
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
        var recentSample = ContactRowView.measurementSample
        recentSample = MVContactRowData(
            item: recentSample.item, avatarIdentity: recentSample.avatarIdentity, title: recentSample.title,
            titleSegments: recentSample.titleSegments, subtitleSegments: recentSample.subtitleSegments,
            subtitleSymbol: nil, birthdayPill: nil, birthdayIsToday: false, photo: nil, isRecent: true)
        let rowHeight = max(
            measure(ContactRowView(data: ContactRowView.measurementSample), width: width, dynamicType: dynamicType),
            measure(ContactRowView(data: recentSample), width: width, dynamicType: dynamicType), 56)
        let headerHeight = max(
            measure(ContactsSectionHeader(title: "Contacts · 3"), width: width, dynamicType: dynamicType), 24)
        tableView.rowHeight = rowHeight
        tableView.sectionHeaderHeight = headerHeight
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
        guard let data = renderedRows[item] ?? store.rowData(for: item) else { return }
        let loadsPhoto = !isFlinging || photoShown.contains(item)
        if loadsPhoto, data.photo != nil { photoShown.insert(item) }
        let add = actions.add.map { add in { add(item) } }
        cell.contentConfiguration = UIHostingConfiguration {
            ContactRowView(data: data, loadsPhoto: loadsPhoto, onAdd: add)
        }
        .margins(.all, 0)
        cell.clipsToBounds = true
        cell.accessibilityIdentifier = "contacts-row-\(data.title)"
    }

    func tableView(_ tableView: UITableView, viewForHeaderInSection section: Int) -> UIView? {
        guard section < appliedSections.count else { return nil }
        let header = UITableViewHeaderFooterView()
        header.contentConfiguration = UIHostingConfiguration {
            ContactsSectionHeader(title: appliedSections[section].title)
        }
        .margins(.all, 0)
        header.clipsToBounds = true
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

/// The diffable source with the table's section titles and the alphabet on the right edge, which
/// only the browsing list has.
@MainActor
final class ContactsDataSource: UITableViewDiffableDataSource<String, MVContactsItem> {
    var sections: [MVContactsSection] = []
    var showsIndex = true

    override func sectionIndexTitles(for tableView: UITableView) -> [String]? {
        guard showsIndex else { return nil }
        let titles = sections.compactMap(\.indexTitle)
        return titles.isEmpty ? nil : titles
    }

    override func tableView(_ tableView: UITableView, sectionForSectionIndexTitle title: String, at index: Int) -> Int {
        sections.firstIndex { $0.indexTitle == title } ?? index
    }
}

/// A letter header, or a search result group's title with its count.
struct ContactsSectionHeader: View {
    let title: String

    var body: some View {
        Text(title)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
            .background(Color(uiColor: .systemBackground))
    }
}

/// The contacts last mailed with, as a row of faces above the list; a face opens the person.
struct RecentlyMailedRow: View {
    struct Face: Identifiable {
        let id: UUID
        let name: String
        let shortName: String
        let photo: MVAvatarPhotoSource?

        init(contact: ContactResponse) {
            id = contact.id
            name = MVContactNames.shownName(contact)
            shortName = MVContactNames.shortName(contact)
            photo = contact.photo?.avatarSource(contactId: contact.id)
        }
    }

    let faces: [Face]
    let open: (UUID) -> Void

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
                                    identity: face.id.uuidString, displayName: face.name, photo: face.photo,
                                    diameter: 52)
                                Text(face.shortName).font(.caption).lineLimit(1).frame(width: 64)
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

/// Hosts the controller in the SwiftUI screen.
struct ContactsListView: UIViewControllerRepresentable {
    let store: MVContactsStore
    var selection: MVContactsSelection?
    let actions: ContactsListController.Actions

    func makeUIViewController(context: Context) -> ContactsListController {
        ContactsListController(store: store, selection: selection, actions: actions)
    }

    func updateUIViewController(_ controller: ContactsListController, context: Context) {
        controller.actions = actions
    }
}
