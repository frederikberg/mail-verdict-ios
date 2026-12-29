import Foundation
import Observation

/// What the contacts list is narrowed to: everything, one group, or one address book.
public enum MVContactsFilter: Hashable, Sendable {
    case all
    /// A `ContactGroupOut.id`: `category:<name>` or `group_card:<id>`.
    case group(String)
    case addressbook(UUID)
}

/// One chip above the list.
public struct MVContactsChip: Equatable, Sendable, Identifiable {
    public let filter: MVContactsFilter
    public let title: String
    /// How many contacts the chip shows; `nil` while that is not known yet (All during the first
    /// read of a server that names no total).
    public let count: Int?
    /// A group card of the server, or a read-only address book: shown, never changed here.
    public let isLocked: Bool

    public var id: MVContactsFilter { filter }
}

/// One row of the list: a stored contact, or someone from the person's mail who is not one.
public enum MVContactsItem: Hashable, Sendable {
    case contact(UUID)
    /// A recent correspondent, by lower-cased address.
    case recent(String)
}

public struct MVContactsSection: Equatable, Sendable, Identifiable {
    public let id: String
    public let title: String
    /// The letter on the alphabet edge; `nil` for search results, which have none.
    public let indexTitle: String?
    public let items: [MVContactsItem]
}

/// Everything one row draws. The row's height never depends on it: every row has the same two
/// lines' room, filled or not.
public struct MVContactRowData: Equatable, Sendable {
    public let item: MVContactsItem
    /// The tint and initials of the avatar follow this, so a person keeps one colour.
    public let avatarIdentity: String
    public let title: String
    public let titleSegments: [MVTextSegment]
    public let subtitleSegments: [MVTextSegment]
    /// A symbol before the second line naming the field a search matched in; `nil` otherwise.
    public let subtitleSymbol: String?
    public let birthdayPill: String?
    public let birthdayIsToday: Bool
    public let photo: MVAvatarPhotoSource?
    /// A recent correspondent, whose row offers Add.
    public let isRecent: Bool

    public init(
        item: MVContactsItem, avatarIdentity: String, title: String, titleSegments: [MVTextSegment],
        subtitleSegments: [MVTextSegment], subtitleSymbol: String?, birthdayPill: String?,
        birthdayIsToday: Bool, photo: MVAvatarPhotoSource?, isRecent: Bool
    ) {
        self.item = item
        self.avatarIdentity = avatarIdentity
        self.title = title
        self.titleSegments = titleSegments
        self.subtitleSegments = subtitleSegments
        self.subtitleSymbol = subtitleSymbol
        self.birthdayPill = birthdayPill
        self.birthdayIsToday = birthdayIsToday
        self.photo = photo
        self.isRecent = isRecent
    }
}

/// The whole address book, kept on the phone and current: read page by page from the server once,
/// kept under Application Support, updated by the live stream and, after a reconnect, a cold start
/// or an address book change, by one ask for what changed since the last sync; searched and
/// sectioned on the phone.
@Observable
@MainActor
public final class MVContactsStore {
    /// The book as the list shows it, in list order.
    public private(set) var contacts: [ContactResponse] = []
    public private(set) var groups: [ContactGroupOut] = []
    public private(set) var addressbooks: [AddressbookSummaryResponse] = []
    /// When the server last confirmed the whole book; `nil` until the first read finished.
    public private(set) var completedAt: Date?
    public private(set) var isReading = false
    /// Contacts gathered by the read under way.
    public private(set) var fetchedInPass = 0
    public private(set) var lastFailure: Failure?
    public private(set) var hasLoadedCopy = false

    public private(set) var filter: MVContactsFilter = .all
    public private(set) var query = ""
    public private(set) var sections: [MVContactsSection] = []
    public private(set) var recentHits: [ContactSearchHitOut] = []
    /// The server is being asked for people from the mail matching the search text on screen; until
    /// it answers, an empty result is not yet "no results".
    public private(set) var isLookingThroughMail = false
    /// The members of each group card, read from the server when its chip is chosen.
    public private(set) var groupCardMembers: [String: Set<UUID>] = [:]
    public private(set) var isLoadingGroup = false
    /// A group card's members could not be read.
    public private(set) var groupFailure: String?

    /// The contacts the person last exchanged mail with, newest first, as the server last said.
    private var recentlyMailedIds: [UUID] = []
    private var recentlyMailedRead: [UUID: ContactResponse] = [:]

    /// The row of faces above the list: the contacts last mailed with, as the book on the phone
    /// holds them now. Empty while a group chip or a search narrows the list, and when the server
    /// has none to offer.
    public var recentlyMailed: [ContactResponse] {
        guard filter == .all, !isSearching else { return [] }
        return recentlyMailedIds.compactMap { id in byId[id] ?? (completedAt == nil ? recentlyMailedRead[id] : nil) }
    }

    public static let recentlyMailedLimit = 12

    public enum Failure: Equatable, Sendable {
        /// No network or no server: what the saved copy stands in for.
        case unreachable
        case failed(String)
    }

    public static let pageSize = 200
    /// An unfinished read older than this starts over instead of resuming: what it gathered is
    /// too old to trust to have missed nothing.
    static let resumeWindow: TimeInterval = 60 * 60

    private let backend: any MVContactsBackend
    private let storage: any MVContactsCopyStorage
    private let now: @Sendable () -> Date
    private let calendar: Calendar
    private let recentDebounce: Duration
    private let saveDelay: Duration

    private var byId: [UUID: ContactResponse] = [:]
    private var byEmail: [String: UUID] = [:]
    private var index = MVContactSearchIndex([])
    private var matches: [UUID: MVContactMatch] = [:]
    private var pass: MVContactsCopy.Pass?
    private var syncToken: String?
    private var passTask: Task<Void, Never>?
    private var passRequestedAgain = false
    private var touchedDuringPass: Set<UUID> = []
    /// Removed by the live stream while a read ran: never brought back by a page read earlier.
    private var removedDuringPass: Set<UUID> = []
    private var loadTask: Task<Void, Never>?
    private var recentTask: Task<Void, Never>?
    private var recentGeneration = 0
    private var saveTask: Task<Void, Never>?
    private var liveToken: MVSubscriptionToken?
    private var wasConnected: Bool?

    public init(
        backend: any MVContactsBackend, storage: any MVContactsCopyStorage,
        now: @escaping @Sendable () -> Date = { Date() }, calendar: Calendar = .current,
        recentDebounce: Duration = .milliseconds(250), saveDelay: Duration = .milliseconds(500)
    ) {
        self.backend = backend
        self.storage = storage
        self.now = now
        self.calendar = calendar
        self.recentDebounce = recentDebounce
        self.saveDelay = saveDelay
    }

    // MARK: - Reading

    /// Opens the saved copy and starts reading the book from the server in the background.
    /// Called by every screen that shows contacts; only the first call reads the copy, and every
    /// call returns once it is on screen, never waiting for the server.
    public func load() async {
        if let loadTask { return await loadTask.value }
        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            if let copy = await self.storage.load() {
                self.groups = copy.groups
                self.addressbooks = copy.addressbooks
                self.completedAt = copy.completedAt
                self.syncToken = copy.syncToken
                if let pass = copy.pass, self.now().timeIntervalSince(pass.startedAt) < Self.resumeWindow {
                    self.pass = pass
                }
                // A first read cut short shows what it had gathered.
                let shown = copy.completedAt == nil ? (self.pass?.gathered ?? []) : copy.contacts
                self.replaceContacts(shown)
            }
            self.hasLoadedCopy = true
            self.startPass()
        }
        loadTask = task
        await task.value
    }

    /// Brings the book up to date and waits for it: what changed since the last sync, or the whole
    /// book when there is nothing to ask from; when a read is already under way, one more follows it.
    public func refresh() async {
        let opening = loadTask == nil
        await load()
        if opening { return await settle() }
        await startPass().value
    }

    /// Waits for the read under way, if any.
    public func settle() async {
        await passTask?.value
    }

    /// Single flight: a request while a read runs asks for one more read after it.
    @discardableResult
    func startPass() -> Task<Void, Never> {
        if let passTask {
            passRequestedAgain = true
            return passTask
        }
        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            var runs = 0
            repeat {
                self.passRequestedAgain = false
                await self.runPass()
                runs += 1
            } while self.passRequestedAgain && self.lastFailure == nil && runs < 3
            self.passTask = nil
            if self.lastFailure == nil { await self.readRecentlyMailed() }
        }
        passTask = task
        return task
    }

    private func runPass() async {
        isReading = true
        lastFailure = nil
        touchedDuringPass = []
        removedDuringPass = []
        defer { isReading = false }

        let booksBefore = Set(addressbooks.map(\.id))
        do {
            let books = try await backend.addressbooks()
            addressbooks = books
            groups = try await backend.contactGroups().groups
        } catch {
            fail(error)
            return
        }

        // A book holding nobody, or whose address books changed since, is read whole: a server
        // that lost the address books and found them again names none of their contacts as changed.
        let booksChanged = booksBefore != Set(addressbooks.map(\.id))
        if pass == nil, completedAt != nil, let token = syncToken, !contacts.isEmpty, !booksChanged {
            do {
                let changes = try await backend.contactChanges(since: token)
                await applyChanges(changes)
                return
            } catch  where Self.mustReadWhole(error) {
                // Too old, the address books changed, or too much changed: the whole book is read.
                syncToken = nil
            } catch {
                fail(error)
                return
            }
        }

        var current = pass ?? MVContactsCopy.Pass(startedAt: now())
        fetchedInPass = current.gathered.count
        while true {
            let page: ContactListResponse
            do {
                page = try await backend.contactsPage(group: nil, cursor: current.cursor, limit: Self.pageSize)
            } catch  where current.cursor != nil && Self.mustReadWhole(error) {
                // The place an earlier read stopped at means nothing to the server any more.
                current = MVContactsCopy.Pass(startedAt: now())
                continue
            } catch {
                pass = current
                fail(error)
                // Kept at once: the app may be closed before it reads on, and the next read resumes here.
                await saveNow()
                return
            }
            if current.cursor == nil {
                current.syncToken = page.syncToken
                current.total = page.total
            }
            current.gathered = Self.merged(current.gathered, page.contacts)
            current.cursor = page.nextCursor
            pass = current
            fetchedInPass = current.gathered.count
            if completedAt == nil { replaceContacts(withLiveChanges(current.gathered)) }
            saveSoon()
            if !page.hasMore || page.nextCursor == nil { break }
        }

        // The finished read replaces the book whole: a contact it did not return was removed.
        replaceContacts(withLiveChanges(current.gathered))
        pass = nil
        syncToken = current.syncToken
        completedAt = now()
        fetchedInPass = 0
        // A change announced while the read was under way may have landed on a page already read;
        // reading those contacts again confirms what the live stream already showed.
        let touched = touchedDuringPass
        touchedDuringPass = []
        removedDuringPass = []
        for id in touched { await reread(id) }
        await saveNow()
    }

    /// What a read gathered, with what the live stream changed meanwhile laid over it, so a contact
    /// changed or removed during a read never shows its older state again. The contacts reread
    /// after the read settle on the same state; this keeps the older one from showing in between.
    private func withLiveChanges(_ gathered: [ContactResponse]) -> [ContactResponse] {
        let kept = gathered.filter { !removedDuringPass.contains($0.id) }
        return Self.merged(kept, touchedDuringPass.compactMap { byId[$0] })
    }

    /// Applies one answer of the changes feed: every changed contact replaces the one with its id,
    /// every removed id leaves. An entry can repeat across answers; applying it twice changes nothing.
    private func applyChanges(_ changes: ContactChangesResponse) async {
        let removed = Set(changes.removed)
        var all = Self.merged(contacts.filter { !removed.contains($0.id) }, changes.changed)
        all.removeAll { removed.contains($0.id) }
        let gone = contacts.filter { removed.contains($0.id) }
        if all != contacts { replaceContacts(all) }
        for contact in gone { onRemoved?(contact) }
        syncToken = changes.syncToken
        completedAt = now()
        await saveNow()
    }

    /// 410: the token is too old, the caller's address books changed, or too much changed; 400: a
    /// token this server never minted. Either way only reading the whole book again is right.
    static func mustReadWhole(_ error: Error) -> Bool {
        [400, 410].contains((error as? MVError)?.statusCode)
    }

    /// The row of faces; a server without the route, or one that fails, leaves it as it was.
    private func readRecentlyMailed() async {
        guard let recent = try? await backend.recentContacts(limit: Self.recentlyMailedLimit) else { return }
        recentlyMailedIds = recent.map(\.id)
        recentlyMailedRead = Dictionary(recent.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    private func fail(_ error: Error) {
        guard !error.mvIsCancellation else { return }
        lastFailure = error.mvIsServerUnreachable ? .unreachable : .failed(error.mvUserMessage)
    }

    /// A page's contacts replace the gathered ones with the same id; new ones are added.
    static func merged(_ gathered: [ContactResponse], _ page: [ContactResponse]) -> [ContactResponse] {
        var result = gathered
        var position = Dictionary(gathered.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
        for contact in page {
            if let at = position[contact.id] {
                result[at] = contact
            } else {
                position[contact.id] = result.count
                result.append(contact)
            }
        }
        return result
    }

    // MARK: - Single contacts

    public func contact(id: UUID) -> ContactResponse? { byId[id] }

    /// The contact carrying this mail address, as the book on the phone knows it.
    public func contact(forEmail email: String) -> ContactResponse? {
        byEmail[email.lowercased()].flatMap { byId[$0] }
    }

    /// The contact the book on the phone gives this number to, the number written any way, and the
    /// label it has there: what the reader's call question names. `nil` for a number no contact
    /// has, and before the book is on the phone.
    public func owner(ofPhone number: String) -> MVPhoneOwner? {
        let digits = MVContactSearchIndex.digits(number)
        guard !digits.isEmpty else { return nil }
        for contact in contacts {
            if let phone = contact.phones.first(where: { MVContactSearchIndex.digits($0.number) == digits }) {
                return MVPhoneOwner(
                    contactId: contact.id, name: MVContactNames.shownName(contact),
                    label: MVContactLabels.phoneTitle(phone.type))
            }
        }
        return nil
    }

    /// Reads one contact again and puts the answer in the book; a 404 removes it.
    func reread(_ id: UUID) async {
        do {
            let fresh = try await backend.contact(id: id)
            upsert(fresh)
        } catch  where error.mvIsNotFound {
            remove(id)
        } catch {
            // Left as it is; the next full read settles it.
        }
    }

    private func upsert(_ contact: ContactResponse) {
        guard byId[contact.id] != contact else { return }
        var all = contacts.filter { $0.id != contact.id }
        all.append(contact)
        replaceContacts(all)
        saveSoon()
    }

    /// `announce` is false for a removal this phone made itself, which leaves no draft to offer.
    private func remove(_ id: UUID, announce: Bool = true) {
        guard let gone = byId[id] else { return }
        if isReading { removedDuringPass.insert(id) }
        replaceContacts(contacts.filter { $0.id != id })
        saveSoon()
        if announce { onRemoved?(gone) }
    }

    /// Called with a contact as it was, once the book learns it was removed: a form draft for it
    /// is offered as a new contact instead.
    public var onRemoved: (@MainActor (ContactResponse) -> Void)?

    // MARK: - Writing

    /// Saves a new contact and shows it everywhere at once. The live event the save causes reads
    /// it again and finds nothing new to draw.
    public func create(_ request: ContactCreateRequest) async throws -> ContactResponse {
        let saved = try await backend.createContact(request)
        upsert(saved)
        return saved
    }

    /// Saves a change to a contact, as `create` does.
    public func update(_ id: UUID, _ request: ContactUpdateRequest) async throws -> ContactResponse {
        let saved = try await backend.updateContact(id: id, request)
        upsert(saved)
        return saved
    }

    /// Deletes a contact on the server; it leaves the book once the server confirms. A contact the
    /// server no longer has counts as deleted.
    public func delete(_ id: UUID) async throws {
        do {
            try await backend.deleteContact(id: id)
        } catch  where error.mvIsNotFound {
            // Already gone.
        }
        remove(id, announce: false)
    }

    /// "Add to a contact…": the address goes to the end of that contact's mail addresses, every
    /// other one left as stored.
    public func addEmail(_ email: String, to id: UUID) async throws -> ContactResponse {
        guard let contact = byId[id] else { throw MVError.detail("This contact no longer exists.", statusCode: 404) }
        let address = email.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !contact.emails.contains(where: { $0.email.lowercased() == address.lowercased() }) else { return contact }
        return try await update(id, ContactUpdateRequest(emails: contact.emails + [ContactEmailIO(email: address)]))
    }

    /// A number found in a mail, given to a contact: it goes to the end of their numbers, every
    /// other one left as stored. A number they already have, written any other way, adds nothing.
    public func addPhone(_ number: String, to id: UUID) async throws -> ContactResponse {
        guard let contact = byId[id] else { throw MVError.detail("This contact no longer exists.", statusCode: 404) }
        let written = number.trimmingCharacters(in: .whitespacesAndNewlines)
        let digits = MVContactSearchIndex.digits(written)
        guard !digits.isEmpty else { throw MVError.detail("This is not a phone number.", statusCode: 422) }
        guard !contact.phones.contains(where: { MVContactSearchIndex.digits($0.number) == digits }) else {
            return contact
        }
        return try await update(id, ContactUpdateRequest(phones: contact.phones + [ContactPhoneIO(number: written)]))
    }

    /// Undo of "Add to a contact…": the address leaves that contact again, every other one left as
    /// stored. An address the contact no longer has is nothing to undo.
    public func removeEmail(_ email: String, from id: UUID) async throws {
        guard let contact = byId[id] else { return }
        let address = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let kept = contact.emails.filter { $0.email.lowercased() != address }
        guard kept.count != contact.emails.count else { return }
        _ = try await update(id, ContactUpdateRequest(emails: kept))
    }

    /// Undo of "Add to a contact…" for a number from a mail: it leaves that contact again, written
    /// any way, every other number left as stored. A number the contact no longer has is nothing to
    /// undo.
    public func removePhone(_ number: String, from id: UUID) async throws {
        guard let contact = byId[id] else { return }
        let digits = MVContactSearchIndex.digits(number)
        let kept = contact.phones.filter { MVContactSearchIndex.digits($0.number) != digits }
        guard !digits.isEmpty, kept.count != contact.phones.count else { return }
        _ = try await update(id, ContactUpdateRequest(phones: kept))
    }

    /// Undo of putting contacts into a group: each leaves it again, the rest of its groups as they
    /// are. Those this phone could not take out are named in the answer.
    public func removeFromGroup(_ group: String, ids: [UUID]) async -> [String] {
        var failed: [String] = []
        for id in ids {
            guard let contact = byId[id], contact.categories.contains(group) else { continue }
            do {
                _ = try await update(id, ContactUpdateRequest(categories: contact.categories.filter { $0 != group }))
            } catch {
                failed.append(MVContactNames.shownName(contact))
            }
        }
        return failed
    }

    /// The contacts a person can be added to, matching what is typed: writable ones only, best
    /// match first; every writable contact while nothing is typed.
    public func writableContacts(matching query: String) -> [ContactResponse] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let writable = contacts.filter { !$0.readOnly }
        guard !trimmed.isEmpty else { return writable }
        return index.search(trimmed, in: writable.map(\.id)).compactMap { byId[$0.id] }
    }

    /// Reads a contact from the server, for a form opened before the book on the phone had it.
    public func fetch(_ id: UUID) async throws -> ContactResponse {
        try await backend.contact(id: id)
    }

    /// Every group a contact can be put in (the server's categories and those on contacts), by name.
    public var categoryNames: [String] {
        var names = Set(groups.filter { !$0.isGroupCard }.map(\.name))
        for contact in contacts { names.formUnion(contact.categories) }
        return names.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    /// The address books a contact can be saved in.
    public var writableAddressbooks: [AddressbookSummaryResponse] {
        addressbooks.filter { !$0.readOnly }
    }

    private func replaceContacts(_ list: [ContactResponse]) {
        var seen = Set<UUID>()
        contacts = MVContactNames.sorted(list.filter { seen.insert($0.id).inserted })
        byId = Dictionary(contacts.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var emails: [String: UUID] = [:]
        for contact in contacts {
            for email in contact.emails where emails[email.email.lowercased()] == nil {
                emails[email.email.lowercased()] = contact.id
            }
        }
        byEmail = emails
        index = MVContactSearchIndex(contacts)
        rebuildSections()
    }

    // MARK: - Saving

    private var currentCopy: MVContactsCopy {
        MVContactsCopy(
            contacts: completedAt == nil ? [] : contacts, groups: groups, addressbooks: addressbooks,
            completedAt: completedAt, pass: pass, syncToken: syncToken)
    }

    /// Changes in quick succession (pages, a burst of live updates) are written once.
    private func saveSoon() {
        saveTask?.cancel()
        saveTask = Task { @MainActor [weak self, saveDelay] in
            try? await Task.sleep(for: saveDelay)
            guard !Task.isCancelled, let self else { return }
            await self.storage.save(self.currentCopy)
        }
    }

    /// Signing out: deletes the copy, and every save still on its way is ignored.
    public func discardCopy() async {
        saveTask?.cancel()
        saveTask = nil
        await storage.discard()
    }

    private func saveNow() async {
        saveTask?.cancel()
        saveTask = nil
        await storage.save(currentCopy)
    }

    // MARK: - What the list shows

    public func setFilter(_ filter: MVContactsFilter) async {
        guard filter != self.filter else { return }
        self.filter = filter
        rebuildSections()
        guard case .group(let id) = filter, id.hasPrefix("group_card:"), groupCardMembers[id] == nil else { return }
        isLoadingGroup = true
        groupFailure = nil
        defer { isLoadingGroup = false }
        var members: Set<UUID> = []
        var cursor: String?
        do {
            repeat {
                let page = try await backend.contactsPage(group: id, cursor: cursor, limit: Self.pageSize)
                members.formUnion(page.contacts.map(\.id))
                cursor = page.hasMore ? page.nextCursor : nil
            } while cursor != nil
            groupCardMembers[id] = members
            rebuildSections()
        } catch {
            if !error.mvIsCancellation { groupFailure = error.mvUserMessage }
        }
    }

    /// Takes what the search field shows. The contacts on the phone are searched at once; the
    /// server's recent correspondents follow when typing pauses.
    public func setQuery(_ text: String) {
        guard text != query else { return }
        query = text
        rebuildSections()
        recentTask?.cancel()
        recentGeneration += 1
        let generation = recentGeneration
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        isLookingThroughMail = !trimmed.isEmpty
        guard !trimmed.isEmpty else {
            if !recentHits.isEmpty {
                recentHits = []
                rebuildSections()
            }
            return
        }
        recentTask = Task { @MainActor [weak self, recentDebounce, backend] in
            try? await Task.sleep(for: recentDebounce)
            guard !Task.isCancelled else { return }
            let hits = (try? await backend.recentCorrespondents(query: trimmed)) ?? []
            guard let self, generation == self.recentGeneration else { return }
            self.recentHits = hits
            self.isLookingThroughMail = false
            self.rebuildSections()
        }
    }

    public var isSearching: Bool { !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    /// The contacts the chosen chip leaves.
    private var filtered: [ContactResponse] {
        switch filter {
        case .all:
            return contacts
        case .addressbook(let id):
            return contacts.filter { $0.addressbookId == id }
        case .group(let id):
            if id.hasPrefix("category:") {
                let name = String(id.dropFirst("category:".count))
                return contacts.filter { $0.categories.contains(name) }
            }
            let members = groupCardMembers[id] ?? []
            return contacts.filter { members.contains($0.id) }
        }
    }

    private func rebuildSections() {
        if isSearching {
            let found = index.search(query, in: contacts.map(\.id))
            matches = Dictionary(found.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            var result: [MVContactsSection] = []
            if !found.isEmpty {
                result.append(
                    MVContactsSection(
                        id: "contacts", title: "\(filter == .all ? "Contacts" : "All contacts") · \(found.count)",
                        indexTitle: nil,
                        items: found.map { .contact($0.id) }))
            }
            let recent = visibleRecentHits
            if !recent.isEmpty {
                result.append(
                    MVContactsSection(
                        id: "recent", title: "From your mail, not in Contacts · \(recent.count)", indexTitle: nil,
                        items: recent.map { .recent($0.email.lowercased()) }))
            }
            sections = result
            return
        }
        matches = [:]
        sections = Self.letterSections(filtered)
    }

    /// Contacts in list order under their letter headers.
    static func letterSections(_ contacts: [ContactResponse]) -> [MVContactsSection] {
        var order: [String] = []
        var grouped: [String: [MVContactsItem]] = [:]
        for contact in contacts {
            let key = MVContactNames.sectionKey(contact)
            if grouped[key] == nil { order.append(key) }
            grouped[key, default: []].append(.contact(contact.id))
        }
        return order.map { MVContactsSection(id: $0, title: $0, indexTitle: $0, items: grouped[$0] ?? []) }
    }

    /// The contacts of one group, under their letter headers: the list a group on a person's page
    /// opens, which leaves the main list's chip and search as they are.
    public func groupSections(_ name: String) -> [MVContactsSection] {
        Self.letterSections(contacts.filter { $0.categories.contains(name) })
    }

    /// The group whose chip is chosen, when it is one the person keeps (a category, not a group
    /// card of the server).
    public var chosenCategory: String? {
        guard case .group(let id) = filter, id.hasPrefix("category:") else { return nil }
        return String(id.dropFirst("category:".count))
    }

    /// One new mail to a whole group: each member's first mail address, in list order. Members
    /// without one are left out, so the button says how many it writes to.
    public func mailRecipients(group name: String) -> [String] {
        contacts.filter { $0.categories.contains(name) }.compactMap { contact in
            contact.emails.lazy.map { $0.email.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty }
        }
    }

    /// Recent correspondents whose address no contact on the phone carries, once each.
    private var visibleRecentHits: [ContactSearchHitOut] {
        var seen = Set<String>()
        return recentHits.filter { hit in
            let email = hit.email.lowercased()
            return byEmail[email] == nil && seen.insert(email).inserted
        }
    }

    public func recentHit(_ email: String) -> ContactSearchHitOut? {
        recentHits.first { $0.email.lowercased() == email }
    }

    /// The chips: All, every group with its count, and the address books when there are several.
    public var chips: [MVContactsChip] {
        // All carries the book's size: the whole book once read, the server's total while the
        // first read is under way, never a count of what has arrived so far.
        let allCount = completedAt == nil ? pass?.total : contacts.count
        var result = [MVContactsChip(filter: .all, title: "All", count: allCount, isLocked: false)]
        for group in groups {
            let count: Int
            if group.isGroupCard {
                count =
                    groupCardMembers[group.id].map { members in contacts.filter { members.contains($0.id) }.count }
                    ?? group.count
            } else if completedAt == nil {
                // While the first read is under way the book on the phone is partial; the server's
                // count is the group's size, a count of what has arrived is not.
                count = group.count
            } else {
                count = contacts.filter { $0.categories.contains(group.name) }.count
            }
            result.append(
                MVContactsChip(filter: .group(group.id), title: group.name, count: count, isLocked: group.isGroupCard))
        }
        if addressbooks.count > 1 {
            for book in addressbooks {
                result.append(
                    MVContactsChip(
                        filter: .addressbook(book.id), title: book.displayName,
                        count: contacts.filter { $0.addressbookId == book.id }.count, isLocked: book.readOnly))
            }
        }
        return result
    }

    /// `searchMarks` false draws the row as browsing does, for a list apart from the search on screen.
    public func rowData(for item: MVContactsItem, searchMarks: Bool = true) -> MVContactRowData? {
        switch item {
        case .contact(let id):
            guard let contact = byId[id] else { return nil }
            return Self.rowData(contact, match: searchMarks ? matches[id] : nil, now: now(), calendar: calendar)
        case .recent(let email):
            guard let hit = recentHit(email) else { return nil }
            let name = hit.name.trimmingCharacters(in: .whitespaces).isEmpty ? hit.email : hit.name
            let words = MVContactSearchIndex.words(of: query)
            let last = hit.lastExchangedAt.map {
                "last mail \(MVDateFormat.relativeDate($0, now: now(), calendar: calendar))"
            }
            // The date first: the address is cut at the row's end and is on the person's page.
            let line = [last, hit.email].compactMap { $0 }.joined(separator: " · ")
            return MVContactRowData(
                item: item, avatarIdentity: email, title: name, titleSegments: MVHighlight.segments(name, words: words),
                subtitleSegments: MVHighlight.segments(line, words: words), subtitleSymbol: nil, birthdayPill: nil,
                birthdayIsToday: false, photo: nil, isRecent: true)
        }
    }

    static func rowData(
        _ contact: ContactResponse, match: MVContactMatch?, now: Date, calendar: Calendar
    ) -> MVContactRowData {
        let title = MVContactNames.shownName(contact)
        let words = match?.words ?? []
        let usualLine =
            [contact.organization ?? "", contact.emails.first?.email ?? "", contact.phones.first?.number ?? ""]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.first { !$0.isEmpty && $0 != title } ?? ""
        let subtitle: [MVTextSegment]
        let symbol: String?
        if let match, match.field != .name, let segments = match.lineSegments {
            subtitle = segments
            // The symbol says why the row is there: only on a line the row does not usually show.
            let isUsualLine = match.text?.trimmingCharacters(in: .whitespacesAndNewlines) == usualLine
            symbol = isUsualLine ? nil : match.field.symbol
        } else {
            subtitle = usualLine.isEmpty ? [] : MVHighlight.segments(usualLine, words: words)
            symbol = nil
        }
        let birthday = MVContactBirthday(contact.birthday)
        return MVContactRowData(
            item: .contact(contact.id), avatarIdentity: MVContactNames.avatarIdentity(contact), title: title,
            titleSegments: MVHighlight.segments(title, words: words), subtitleSegments: subtitle,
            subtitleSymbol: symbol, birthdayPill: birthday?.listPill(now: now, calendar: calendar),
            birthdayIsToday: birthday?.nearness(now: now, calendar: calendar) == .today,
            photo: contact.photo?.avatarSource(contactId: contact.id), isRecent: false)
    }

    /// The quiet line in the slot over the list while the first read of the book is under way.
    public var progressLine: String? { progressLine(short: false) }

    /// `short` is the form for the accessibility text sizes, where the full line would lie over a
    /// whole row: the count alone with its noun.
    public func progressLine(short: Bool) -> String? {
        guard isReading, completedAt == nil else { return nil }
        return MVContactsProgress.text(fetched: fetchedInPass, total: pass?.total, short: short)
    }

    /// When the list on screen was last confirmed by the server, for the offline capsule: set
    /// only while the server cannot be reached.
    public var savedCopyAt: Date? {
        lastFailure == .unreachable ? completedAt : nil
    }

    /// The offline capsule over the list: what is wrong and how old the list on screen is, by the
    /// phone's clock ("Offline · list from 13:48", "Server unreachable · list from Mon 21 Dec,
    /// 13:48"), the words the failed-refresh line uses for the same fact. `short`, for the
    /// accessibility text sizes, is the time alone beside the capsule's offline symbol. `nil` while
    /// the server answers.
    public func offlineCapsuleText(reachability: MVReachability, short: Bool = false) -> String? {
        let state: String
        switch reachability {
        case .offline: state = "Offline"
        case .serverUnreachable: state = "Server unreachable"
        case .catchingUp: return reachability.stateText(now: now(), calendar: calendar)
        case .online:
            guard lastFailure == .unreachable else { return nil }
            state = "Server unreachable"
        }
        let moment = savedCopyAt.map { MVContactsClock.moment($0, now: now(), calendar: calendar) }
        if short, let moment { return "\(state) · \(moment)" }
        return [state, moment.map { "list from \($0)" }].compactMap { $0 }.joined(separator: " · ")
    }

    /// The failed-refresh line at the accessibility text sizes, where the whole sentence would lie
    /// over a row: "Not refreshed", beside its Retry.
    public var refreshFailureShortLine: String? {
        refreshFailureLine == nil ? nil : "Not refreshed"
    }

    /// A failed read that is not the server being unreachable, over a list still on screen.
    /// Says what the failure means for the list on screen: it is the one last confirmed then.
    public var refreshFailureLine: String? {
        guard case .failed = lastFailure, !contacts.isEmpty else { return nil }
        guard let completedAt else { return "Could not refresh." }
        // The same day reads as its time alone; another day as that day and the time it was read.
        // The time is the contacts screens' clock, the one the offline capsule above it reads.
        let time = MVContactsClock.time(completedAt, calendar: calendar)
        guard !calendar.isDate(completedAt, inSameDayAs: now()) else {
            return "Could not refresh. Showing the list from \(time)."
        }
        let day = MVDateFormat.relativeDate(completedAt, now: now(), calendar: calendar)
        return "Could not refresh. Showing the list from \(day == "Yesterday" ? "yesterday" : day), \(time)."
    }

    /// What the empty address book says, naming the book when there is one to add to.
    /// Names only what works: adding is offered only with a book that takes new contacts.
    public var emptyBookText: String {
        let writable = writableAddressbooks
        guard !addressbooks.isEmpty else { return Self.noAddressbookText }
        guard !writable.isEmpty else {
            return "Your address books are empty and read-only, so contacts cannot be added from this phone."
        }
        let place =
            writable.count == 1
            ? "Your address book “\(writable[0].displayName)” on \(writable[0].davAccountName) is empty."
            : "Your address books are empty."
        return
            "\(place) Add someone here, or use Add on a person found by the search, which also looks through your mail."
    }

    /// The empty book's heading: a server listing no address book is not an empty one.
    public var emptyBookTitle: String {
        addressbooks.isEmpty ? "No address book found" : "No contacts yet"
    }

    static let noAddressbookText =
        "Your calendar server lists no address book right now, so nothing can be added here. If it had one before, the server may no longer let MailVerdict in: try Sync now under Calendar settings, or change its password on the web."

    /// Why a new contact cannot be begun here, said instead of opening a form that cannot be
    /// saved (the bar's create button, the New Contact shortcut); `nil` while one can, or while
    /// the server has not yet said which address books there are.
    public var newContactRefusal: String? {
        guard completedAt != nil, writableAddressbooks.isEmpty else { return nil }
        guard !addressbooks.isEmpty else { return "No address book found. \(Self.noAddressbookText)" }
        return "Your address books are read-only, so contacts cannot be added from this phone."
    }

    /// The book holds nothing at all, as the server confirmed.
    public var isEmptyBook: Bool {
        completedAt != nil && contacts.isEmpty
    }
}

extension MVContactSearchIndex.Field {
    /// The SF Symbol naming this field before a search hit's second line.
    public var symbol: String? {
        switch self {
        case .name: nil
        case .organization: "building.2"
        case .title: "briefcase"
        case .email: "envelope"
        case .phone: "phone"
        case .address: "mappin.and.ellipse"
        case .url: "link"
        case .notes: "note.text"
        case .group: "tag"
        }
    }
}

/// Whose number a mail's phone number is: "Lena Hofmann · mobile".
public struct MVPhoneOwner: Equatable, Sendable {
    public let contactId: UUID
    public let name: String
    public let label: String

    public var line: String { "\(name) · \(label)" }
}

/// "Fetching contacts, 400 of 1,180": the count gathered by the first read and the total its first
/// page named; without a total, "Fetching contacts… 200 so far", so the number carries its noun.
/// The short form, for the accessibility text sizes, is "400 of 1,180 fetched" or "200 fetched".
public enum MVContactsProgress {
    public static func text(fetched: Int, total: Int?, short: Bool = false) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.usesGroupingSeparator = true
        formatter.groupingSeparator = ","
        let shown = formatter.string(from: NSNumber(value: fetched)) ?? String(fetched)
        guard fetched > 0 else { return "Fetching contacts…" }
        guard let total else { return short ? "\(shown) fetched" : "Fetching contacts… \(shown) so far" }
        let all = formatter.string(from: NSNumber(value: total)) ?? String(total)
        return short ? "\(shown) of \(all) fetched" : "Fetching contacts, \(shown) of \(all)"
    }
}

extension MVContactsStore: LiveEventSubscriber {
    public func apply(_ invalidations: [MVLiveInvalidation]) {
        for invalidation in invalidations {
            switch invalidation {
            case .contactObjectChanged(let id, _, let op):
                guard let id else {
                    startPass()
                    continue
                }
                if isReading { touchedDuringPass.insert(id) }
                if op == "delete" {
                    remove(id)
                } else {
                    Task { await self.reread(id) }
                }
            case .contactCollectionChanged, .resync:
                guard hasLoadedCopy else { continue }
                startPass()
            default:
                continue
            }
        }
    }

    /// The stream coming back after a drop may have missed changes: read the book again.
    public func setConnected(_ connected: Bool) {
        defer { wasConnected = connected }
        guard connected, wasConnected == false, hasLoadedCopy else { return }
        startPass()
    }

    public func networkPathRestored() {
        guard lastFailure == .unreachable else { return }
        startPass()
    }

    public func subscribeToLive(_ hub: LiveEventHub) {
        guard liveToken == nil else { return }
        liveToken = hub.subscribe(self)
    }
}
