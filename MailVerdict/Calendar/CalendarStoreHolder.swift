import Foundation
import MailVerdictKit

/// The one calendar store of the signed-in connection. Made on first use, by the first calendar
/// screen opened, so an app that never shows the calendar never reads it; kept while the
/// connection lasts, so the List and the screens after it share one copy and one queue.
@MainActor
final class CalendarStoreHolder {
    static let shared = CalendarStoreHolder()

    private var store: MVCalendarStore?
    /// The server the store reads from, which an event's page asks for the event alone.
    private(set) var backend: (any MVCalendarBackend)?
    /// The clock the store and an event's page read: the phone's, or a fixture run's.
    private(set) var clock: @Sendable () -> Date = { Date() }
    /// The event form's and the quick sheet's drafts, beside the calendar's copy.
    private(set) var drafts: any MVEventDraftStorage = MVMemoryEventDrafts()
    private weak var hub: LiveEventHub?

    func store(for connection: AppEnvironment.Connection, serverURL: String) -> MVCalendarStore {
        if let store, hub === connection.liveEventHub { return store }
        var backend: any MVCalendarBackend = connection.apiClient
        let directory = MVCalendarDiskStorage.directory(base: Self.base, serverURL: serverURL)
        var storage: any MVCalendarStorage = MVCalendarDiskStorage(directory: directory)
        var drafts: any MVEventDraftStorage = MVEventDiskDrafts(
            directory: MVEventDiskDrafts.directory(calendarDirectory: directory))
        var clock: @Sendable () -> Date = { Date() }
        #if DEBUG
            if MVFixtureLaunch.isEnabled() {
                (backend, storage) = CalendarFixtures.backendAndStorage(apiClient: connection.apiClient)
                clock = CalendarFixtures.clock
                drafts = CalendarFixtures.drafts()
            }
        #endif
        let made = MVCalendarStore(backend: backend, storage: storage, clock: .current(), now: clock)
        if !Self.isFixtureRun { made.phonePreferences = MVCalendarPhonePreferences(defaults: .standard) }
        self.clock = clock
        made.subscribeToLive(connection.liveEventHub)
        #if DEBUG
            if MVFixtureLaunch.isEnabled() {
                // The calendar used last on the phone is Personal, as drawn.
                made.calendarPicked(CalendarContactsFixtureCorpus.personalCalendarId)
                Task { @MainActor in
                    await made.load()
                    await made.settle()
                    CalendarGridFixtures.recordClock(made)
                }
            }
        #endif
        store = made
        self.backend = backend
        self.drafts = drafts
        hub = connection.liveEventHub
        return made
    }

    /// Whether a delete waits for its Undo's time, or for its answer.
    var holdsDeletes: Bool { store?.heldDeletes.isEmpty == false }

    /// Leaving the screen: every held delete is sent now (`MVCalendarStore.sendHeldDeletes`).
    func sendHeldDeletes() async -> [String] {
        guard let store else { return [] }
        return await store.sendHeldDeletes()
    }

    /// The deletes held when the app last ended, sent on its start and on each return to the
    /// screen. Nothing is read, and no store made, unless the phone holds some.
    func sendLeftoverDeletes(for connection: AppEnvironment.Connection, serverURL: String) async -> [String] {
        guard !Self.isFixtureRun,
            MVCalendarDiskStorage(directory: MVCalendarDiskStorage.directory(base: Self.base, serverURL: serverURL))
                .holdsDeletes
        else { return [] }
        return await store(for: connection, serverURL: serverURL).sendLeftoverDeletes()
    }

    /// A fixture run draws every screen from the same choices, never from what an earlier run left.
    private static var isFixtureRun: Bool {
        #if DEBUG
            return MVFixtureLaunch.isEnabled()
        #else
            return false
        #endif
    }

    /// Application Support, which the system never clears the way it clears Caches: the calendar
    /// is promised to be readable offline, and the queue holds events nothing else has. One
    /// directory per server.
    static var base: URL {
        let support =
            FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return support.appendingPathComponent("calendar", isDirectory: true)
    }

    /// Signing out leaves no event, no waiting event and no draft on the phone.
    func signedOut() {
        if let store { Task { await store.discardCopy() } }
        store = nil
        backend = nil
        drafts = MVMemoryEventDrafts()
        hub = nil
        MVCalendarDiskStorage.removeAll(under: Self.base)
        MVEventSearchRecentsDefaults.forget()
    }
}
