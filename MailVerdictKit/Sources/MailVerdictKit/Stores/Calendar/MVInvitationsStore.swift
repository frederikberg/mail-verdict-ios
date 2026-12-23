import Foundation
import Observation

/// The server calls the invitations list makes. `MVApiClient` is the real one; a test double runs
/// the list's rules on Linux and a fixture run draws its screens.
public protocol MVInvitationsBackend: Sendable {
    func invitations() async throws -> InvitationListResponse
    /// "Not now", or its Undo; answers the new count.
    func setInvitationsAside(_ items: [String], setAside: Bool) async throws -> Int
    /// Applies an organizer's change or cancellation (an empty request), or files an invitation in
    /// the calendar named.
    func importInvitation(messageId: UUID, _ request: ImportInvitationRequest) async throws -> Invitation
}

extension MVApiClient: MVInvitationsBackend {
    public func invitations() async throws -> InvitationListResponse {
        try await listInvitations()
    }
}

/// The list as last read from the server, kept on the phone so it opens at once and reads offline.
public struct MVInvitationsCopy: Codable, Sendable, Equatable {
    public var items: [InvitationItem]
    public var savedAt: Date

    public init(items: [InvitationItem], savedAt: Date) {
        self.items = items
        self.savedAt = savedAt
    }
}

public protocol MVInvitationsStorage: Sendable {
    func load() async -> MVInvitationsCopy?
    func save(_ copy: MVInvitationsCopy) async
}

/// `invitations.json` beside the calendar's own copy, so it leaves with it on sign-out.
public actor MVInvitationsDiskStorage: MVInvitationsStorage {
    public nonisolated let url: URL

    public init(calendarDirectory: URL) {
        url = calendarDirectory.appendingPathComponent("invitations.json")
    }

    public func load() -> MVInvitationsCopy? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder.mvDefault.decode(MVInvitationsCopy.self, from: data)
    }

    public func save(_ copy: MVInvitationsCopy) {
        do {
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder.mvDefault.encode(copy).write(
                to: url, options: [.atomic, .completeFileProtectionUnlessOpen])
        } catch {
            // The server holds the list: one that could not be written is read again from it.
        }
    }
}

public actor MVMemoryInvitationsStorage: MVInvitationsStorage {
    private var copy: MVInvitationsCopy?

    public init(copy: MVInvitationsCopy? = nil) {
        self.copy = copy
    }

    public func load() -> MVInvitationsCopy? { copy }
    public func save(_ copy: MVInvitationsCopy) { self.copy = copy }
}

/// What a "Not now", its Undo or a confirmation did, in the words of the server's answer: the
/// toast's message, and the Undo that takes it back when there is one.
public struct MVInvitationsChange: Equatable, Sendable {
    public let message: String
    public let failed: Bool
    /// The items to send again with the opposite flag.
    public let undo: (items: [String], setAside: Bool)?

    public static func == (lhs: MVInvitationsChange, rhs: MVInvitationsChange) -> Bool {
        lhs.message == rhs.message && lhs.failed == rhs.failed && lhs.undo?.items == rhs.undo?.items
            && lhs.undo?.setAside == rhs.undo?.setAside
    }
}

/// Everything that waits for the person's answer, as one list: the server's items, drawn from the
/// copy on the phone at once and read again whenever something may have changed what waits (the
/// `calendar.invitations` and `calendar.object` live events, the stream or network coming back).
///
/// The count is computed here from the items the list draws, never taken from a second source, and
/// handed to the calendar store (`countChanged`) after every change of the list, so the line above
/// the List and the tab's badge say the number opening the list shows. "Not now" leaves the count
/// at once and is undone through the same route; an answer given in the list takes its row away at
/// once; a read that left before a write landed is never applied over it.
@Observable
@MainActor
public final class MVInvitationsStore {
    public enum Phase: Equatable, Sendable {
        /// Nothing on the phone yet; the server is being asked.
        case loading
        case shown
        /// Nothing on the phone and the server could not answer.
        case unavailable(MVCalendarStore.Failure)
    }

    /// The server's items as last read (or saved on the phone), every "Not now" under way already
    /// applied.
    public private(set) var items: [InvitationItem] = []
    public private(set) var hasList = false
    /// When the list on screen was read from the server.
    public private(set) var savedAt: Date?
    /// How the last read ended; `nil` after a success.
    public private(set) var lastFailure: MVCalendarStore.Failure?
    /// Items with a confirmation or a filing under way.
    public private(set) var working: Set<String> = []
    /// The server has no invitations list (an older server): the screen says so instead of
    /// showing an empty list as if nothing waited.
    public private(set) var isUnsupported = false

    /// Called with the count whenever it changes: the calendar store's line and badge.
    public var countChanged: (@MainActor (Int) -> Void)?

    private var serverItems: [InvitationItem] = []
    /// "Not now" or its Undo on its way: item key → the flag sent.
    private var pendingAside: [String: Bool] = [:]
    /// Items answered in the list, kept off it until the next read, which says what still waits.
    private var answeredHere: Set<String> = []
    private let backend: any MVInvitationsBackend
    private let storage: any MVInvitationsStorage
    private let clockSource: @Sendable () -> Date
    private var loadTask: Task<Void, Never>?
    private var readTask: Task<Void, Never>?
    private var readAskedAgain = false
    /// Counts finished writes: a read that began before the last one finished is not applied.
    private var writeSerial = 0
    private var writesInFlight = 0
    private var liveToken: MVSubscriptionToken?
    private var wasConnected: Bool?

    public init(
        backend: any MVInvitationsBackend, storage: any MVInvitationsStorage,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.backend = backend
        self.storage = storage
        clockSource = now
    }

    // MARK: - What the list shows

    public var phase: Phase {
        if hasList { return .shown }
        if readTask == nil, let lastFailure { return .unavailable(lastFailure) }
        return .loading
    }

    /// The items the list counts: neither set aside nor from mail marked as spam. Its number is the
    /// list's count, the line's and the badge's.
    public var counted: [InvitationItem] { items.filter { !$0.setAside && !$0.fromSpam } }

    public var count: Int { counted.count }

    /// The server cannot be reached and what shows is the copy read at `savedAt`.
    public var isOffline: Bool { lastFailure == .unreachable }

    /// The last read failed for another reason than the server being unreachable, over a list
    /// already on screen: the line above it says so and offers Retry.
    public var refreshFailed: Bool {
        guard hasList, case .failed = lastFailure else { return false }
        return true
    }

    /// The items set aside, which "Bring all back" returns to the list.
    public var setAsideItems: [InvitationItem] { items.filter { $0.setAside && !$0.fromSpam } }

    // MARK: - Opening on one row

    /// What the list was opened for from outside (a notification about one invitation): an item's
    /// key, or the invitation mail it came in.
    public enum Target: Equatable, Sendable {
        case item(String)
        case message(UUID)
    }

    public private(set) var target: Target?

    /// The list opens with this item in view; set before the list is pushed.
    public func reveal(_ target: Target) {
        self.target = target
    }

    /// The row the list owes a scroll to, once it is in the list.
    public var targetRow: InvitationItem? {
        guard let target else { return nil }
        return items.first { item in
            switch target {
            case .item(let key): return item.item == key
            case .message(let id): return item.messageId == id
            }
        }
    }

    /// The list scrolled to the target row.
    public func targetShown() {
        target = nil
    }

    // MARK: - Reading

    /// Opens the copy saved on the phone, then reads the server; only the first call reads the copy.
    public func load() async {
        if let loadTask { return await loadTask.value }
        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            if !self.hasList, let copy = await self.storage.load() {
                self.serverItems = copy.items
                self.savedAt = copy.savedAt
                self.hasList = true
                self.applyItems()
            }
            await self.refresh()
        }
        loadTask = task
        await task.value
    }

    /// Reads the list; one read at a time, and a request while reading reads once more after it.
    public func refresh() async {
        if let readTask {
            readAskedAgain = true
            return await readTask.value
        }
        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            repeat {
                self.readAskedAgain = false
                await self.readOnce()
            } while self.readAskedAgain
            self.readTask = nil
        }
        readTask = task
        await task.value
    }

    private func readOnce() async {
        let startedAt = writeSerial
        do {
            let answer = try await backend.invitations()
            // A write finished or is under way since this read left: its answer may predate it.
            guard startedAt == writeSerial, writesInFlight == 0 else {
                readAskedAgain = true
                return
            }
            let readAt = clockSource()
            answeredHere = []
            serverItems = answer.items
            savedAt = readAt
            lastFailure = nil
            isUnsupported = false
            hasList = true
            applyItems()
            // A notification's invitation answered or withdrawn before the list read it: the list
            // owes no scroll to it, and a later open must not jump to it.
            if target != nil, targetRow == nil { target = nil }
            await storage.save(MVInvitationsCopy(items: answer.items, savedAt: readAt))
        } catch {
            guard !error.mvIsCancellation else { return }
            if (error as? MVError)?.statusCode == 404 {
                isUnsupported = true
                serverItems = []
                hasList = true
                applyItems()
                return
            }
            lastFailure = MVCalendarStore.Failure(error)
        }
    }

    private func applyItems() {
        let shown = serverItems.filter { !answeredHere.contains($0.item) }.map { item -> InvitationItem in
            guard let aside = pendingAside[item.item], aside != item.setAside else { return item }
            return item.withSetAside(aside)
        }
        if shown != items { items = shown }
        guard hasList, !isUnsupported else { return }
        // Every time, not only when this list's own number moved: the calendar store also takes
        // the server's count and live events, and compares for itself.
        countChanged?(count)
    }

    // MARK: - Answered here

    /// The reply confirmation of `item` closed with an answer the server took: the row leaves at
    /// once, and the next read says whether anything of it still waits (an answer for one
    /// occurrence of a series leaves the series waiting).
    public func answered(_ item: InvitationItem) async {
        answeredHere.insert(item.item)
        writeSerial += 1
        applyItems()
        await refresh()
    }

    // MARK: - Not now

    /// "Not now" on one item, or "Bring back" with `setAside` false. The row moves at once;
    /// the message is the server's answer, and offers Undo. A refusal puts the row back and says so.
    public func setAside(_ item: InvitationItem, _ setAside: Bool = true) async -> MVInvitationsChange {
        await write([item], setAside: setAside)
    }

    /// "Set all aside": every counted item at once, undone together.
    public func setAllAside() async -> MVInvitationsChange? {
        let all = counted
        guard !all.isEmpty else { return nil }
        return await write(all, setAside: true)
    }

    /// "Bring all back": every item set aside, back among the counted ones at once, undone together.
    public func bringAllBack() async -> MVInvitationsChange? {
        let all = setAsideItems
        guard !all.isEmpty else { return nil }
        return await write(all, setAside: false)
    }

    /// The Undo of a change: the same items with the opposite flag.
    public func undo(_ change: MVInvitationsChange) async -> MVInvitationsChange? {
        guard let undo = change.undo else { return nil }
        let undone = serverItems.filter { undo.items.contains($0.item) }
        guard !undone.isEmpty else { return nil }
        return await write(undone, setAside: undo.setAside, isUndo: true)
    }

    private func write(_ chosen: [InvitationItem], setAside: Bool, isUndo: Bool = false) async -> MVInvitationsChange {
        let keys = chosen.map(\.item)
        guard !isOffline else {
            return MVInvitationsChange(
                message: "Not now needs a connection. Nothing was changed.", failed: true, undo: nil)
        }
        for key in keys { pendingAside[key] = setAside }
        writesInFlight += 1
        applyItems()
        var remaining: Int?
        var failure: Error?
        // The server takes at most 500 items in one request.
        var start = 0
        while start < keys.count {
            let batch = Array(keys[start..<min(start + 500, keys.count)])
            do {
                remaining = try await backend.setInvitationsAside(batch, setAside: setAside)
            } catch {
                failure = error
                break
            }
            start += batch.count
        }
        writesInFlight -= 1
        writeSerial += 1
        if let failure {
            for key in keys { pendingAside[key] = nil }
            applyItems()
            if failure.mvIsServerUnreachable { lastFailure = .unreachable }
            return MVInvitationsChange(
                message: Self.refusal(chosen, setAside: setAside, reason: failure.mvUserMessage), failed: true,
                undo: nil)
        }
        // The server holds it now; until the next read the rows keep the new flag.
        serverItems = serverItems.map { keys.contains($0.item) ? $0.withSetAside(setAside) : $0 }
        for key in keys { pendingAside[key] = nil }
        applyItems()
        Task { await self.refresh() }
        return MVInvitationsChange(
            message: Self.done(chosen, setAside: setAside, remaining: remaining ?? count, isUndo: isUndo),
            failed: false, undo: isUndo ? nil : (keys, !setAside))
    }

    /// "“Quarterly planning Q1” set aside · 3 still wait", short enough for the toast's two lines
    /// with the count it exists to carry. The number is the server's answer to the write.
    static func done(_ items: [InvitationItem], setAside: Bool, remaining: Int, isUndo: Bool) -> String {
        let one = items.count == 1
        let name = one ? "“\(MVCalendarListBuilder.title(items[0].summary))”" : "\(items.count) invitations"
        if setAside {
            let waits: String
            switch remaining {
            case 0: waits = "nothing else waits"
            case 1: waits = "1 still waits"
            default: waits = "\(remaining) still wait"
            }
            return "\(name) set aside · \(waits)"
        }
        return "\(name) back in the list · \(remaining) \(remaining == 1 ? "waits" : "wait")"
    }

    /// "Not set aside: <the server's reason>. “Quarterly planning Q1” is still in the list."
    static func refusal(_ items: [InvitationItem], setAside: Bool, reason: String) -> String {
        let one = items.count == 1
        let name = one ? "“\(MVCalendarListBuilder.title(items[0].summary))”" : "\(items.count) invitations"
        let verb = one ? "is" : "are"
        return setAside
            ? "Not set aside: \(reason). \(name) \(verb) still in the list."
            : "Not moved back: \(reason). \(name) \(verb) still set aside."
    }

    // MARK: - Changes and invitations in no calendar

    /// "Accept change" or "Confirm cancellation": the organizer's mail is applied to the calendar.
    /// `nil` while the same item is already being filed.
    public func confirm(_ item: InvitationItem) async -> MVInvitationsChange? {
        let title = MVCalendarListBuilder.title(item.summary)
        let done =
            item.method == "CANCEL"
            ? "“\(title)” is marked as cancelled in your calendar."
            : "“\(title)” has the organizer's new time in your calendar."
        return await file(item, ImportInvitationRequest(), done: done)
    }

    /// "Add to calendar…" with the calendar picked.
    public func add(_ item: InvitationItem, to calendar: MVCalendar) async -> MVInvitationsChange? {
        let done = "“\(MVCalendarListBuilder.title(item.summary))” added to \(calendar.displayName)."
        return await file(item, ImportInvitationRequest(calendarId: calendar.id), done: done)
    }

    private func file(_ item: InvitationItem, _ request: ImportInvitationRequest, done: String) async
        -> MVInvitationsChange?
    {
        guard !working.contains(item.item) else { return nil }
        guard let messageId = item.messageId else {
            return MVInvitationsChange(
                message: "The mail of this invitation is gone. Nothing was changed.", failed: true, undo: nil)
        }
        guard !isOffline else {
            return MVInvitationsChange(
                message: "This needs a connection. Nothing was changed.", failed: true, undo: nil)
        }
        working.insert(item.item)
        writesInFlight += 1
        let outcome: MVInvitationsChange
        do {
            let result = try await backend.importInvitation(messageId: messageId, request)
            switch result.status {
            // The server answers with the outcome, which can itself be a refusal.
            case .failed, .unauthorized:
                let reason = result.error.map { ": \($0)." } ?? "."
                outcome = MVInvitationsChange(
                    message: "Not filed\(reason) The invitation is still in the list.", failed: true, undo: nil)
            default:
                outcome = MVInvitationsChange(message: done, failed: false, undo: nil)
            }
        } catch {
            if error.mvIsServerUnreachable { lastFailure = .unreachable }
            outcome = MVInvitationsChange(
                message: "Nothing was changed: \(error.mvUserMessage). The invitation is still in the list.",
                failed: true, undo: nil)
        }
        writesInFlight -= 1
        writeSerial += 1
        working.remove(item.item)
        Task { await self.refresh() }
        return outcome
    }

    // MARK: - Live

    /// Signing out: the copy goes with the calendar's directory; nothing here outlives it.
    public func signedOut() {
        loadTask = nil
        serverItems = []
        items = []
        hasList = false
        savedAt = nil
        lastFailure = nil
        pendingAside = [:]
        answeredHere = []
        target = nil
    }
}

extension MVInvitationsStore: LiveEventSubscriber {
    public func apply(_ invalidations: [MVLiveInvalidation]) {
        guard hasList else { return }
        for invalidation in invalidations {
            switch invalidation {
            // The count route's event, and an event changed anywhere: an answer given in another
            // app changes what waits without an event of its own.
            case .calendarInvitationsChanged, .calendarObjectChanged, .resync, .calendarCollectionChanged,
                .calendarLinksChanged, .calendarAccountChanged:
                Task { await refresh() }
                return
            default:
                continue
            }
        }
    }

    public func setConnected(_ connected: Bool) {
        defer { wasConnected = connected }
        guard connected, wasConnected == false, hasList else { return }
        Task { await refresh() }
    }

    public func networkPathRestored() {
        guard hasList, lastFailure != nil else { return }
        Task { await refresh() }
    }

    public func subscribeToLive(_ hub: LiveEventHub) {
        guard liveToken == nil else { return }
        liveToken = hub.subscribe(self)
    }
}

extension InvitationItem {
    func withSetAside(_ setAside: Bool) -> InvitationItem {
        InvitationItem(
            item: item, kind: kind, status: status, messageId: messageId, method: method, uid: uid, summary: summary,
            start: start, end: end, allDay: allDay, oldStart: oldStart, oldEnd: oldEnd, organizer: organizer,
            fromAddr: fromAddr, objectId: objectId, recurrenceId: recurrenceId, calendarId: calendarId, rrule: rrule,
            error: error, overlaps: overlaps, setAside: setAside, fromSpam: fromSpam)
    }

    /// The event's page an answer owed or a change opens: the occurrence the item names.
    public var eventKey: MVEventKey? {
        objectId.map { MVEventKey(objectId: $0.uuidString.lowercased(), recurrenceId: recurrenceId) }
    }
}
