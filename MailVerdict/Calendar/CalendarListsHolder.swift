import Foundation
import MailVerdictKit

/// The invitations list's store of the signed-in connection, and where search and the settings
/// screen read from: the server, or in a fixture run the fixture servers of those screens. Made by
/// the first screen that needs it; a new connection makes a new one.
@MainActor
final class CalendarListsHolder {
    static let shared = CalendarListsHolder()

    private var invitations: MVInvitationsStore?
    private weak var hub: LiveEventHub?

    /// The list, its count handed to the calendar store so the line and the badge say what it shows.
    func invitations(for connection: AppEnvironment.Connection, serverURL: String) -> MVInvitationsStore {
        if let invitations, hub === connection.liveEventHub { return invitations }
        let calendar = CalendarStoreHolder.shared.store(for: connection, serverURL: serverURL)
        var backend: any MVInvitationsBackend = connection.apiClient
        var storage: any MVInvitationsStorage = MVInvitationsDiskStorage(
            calendarDirectory: MVCalendarDiskStorage.directory(base: CalendarStoreHolder.base, serverURL: serverURL))
        var clock: @Sendable () -> Date = { Date() }
        #if DEBUG
            if MVFixtureLaunch.isEnabled() {
                (backend, storage) = CalendarListsFixtures.invitations()
                clock = CalendarFixtures.clock
            }
        #endif
        let made = MVInvitationsStore(backend: backend, storage: storage, now: clock)
        made.countChanged = { [weak calendar] count in calendar?.takeInvitationCount(count) }
        made.subscribeToLive(connection.liveEventHub)
        invitations = made
        hub = connection.liveEventHub
        return made
    }

    func searchBackend(_ connection: AppEnvironment.Connection) -> any MVEventSearchBackend {
        #if DEBUG
            if MVFixtureLaunch.isEnabled() { return CalendarListsFixtures.search() }
        #endif
        return connection.apiClient
    }

    func settingsBackend(_ connection: AppEnvironment.Connection) -> any MVCalendarSettingsBackend {
        #if DEBUG
            if MVFixtureLaunch.isEnabled() { return CalendarListsFixtures.settings }
        #endif
        return connection.apiClient
    }
}

#if DEBUG

    /// Which fixture server each screen of the invitations list, search and settings meets, by the
    /// screenshot id the run was asked for.
    @MainActor
    enum CalendarListsFixtures {
        static func invitations() -> (any MVInvitationsBackend, any MVInvitationsStorage) {
            let now = CalendarFixtures.now
            let items = MVCalendarListsFixtures.invitations(now: now)
            switch MVFixtureLaunch.targetScreenId() {
            case "c8-3-empty":
                return (MVCalendarListsFixtures.InvitationsBackend(items: []), MVMemoryInvitationsStorage())
            case "c8-3-offline":
                return (
                    MVCalendarListsFixtures.InvitationsBackend(items: items, unreachable: true),
                    MVMemoryInvitationsStorage(
                        copy: MVInvitationsCopy(items: items, savedAt: now.addingTimeInterval(-14 * 60)))
                )
            case "c8-3-failed":
                return (
                    MVCalendarListsFixtures.InvitationsBackend(items: items, failing: true),
                    MVMemoryInvitationsStorage(
                        copy: MVInvitationsCopy(items: items, savedAt: now.addingTimeInterval(-14 * 60)))
                )
            case "c8-3-no-copy":
                return (
                    MVCalendarListsFixtures.InvitationsBackend(items: items, unreachable: true),
                    MVMemoryInvitationsStorage()
                )
            default:
                return (MVCalendarListsFixtures.InvitationsBackend(items: items), MVMemoryInvitationsStorage())
            }
        }

        static func search() -> any MVEventSearchBackend {
            let id = MVFixtureLaunch.targetScreenId() ?? ""
            return MVCalendarListsFixtures.SearchBackend(
                now: CalendarFixtures.now, truncated: id.hasPrefix("c9-6-truncated"),
                unreachable: id.hasPrefix("c9-6-offline"), pageFails: id == "c9-6-page-failed")
        }

        static let settings = MVCalendarListsFixtures.SettingsBackend(
            settings: MVCalendarSettings(
                defaultEventDurationMinutes: 60,
                defaultCalendarId: CalendarContactsFixtureCorpus.personalCalendarId, defaultReminderMinutes: 15))
    }

#endif
