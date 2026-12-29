import Foundation
import Observation

/// The three areas the bottom bar switches between. Each has one root screen; everything else is
/// pushed on the app's one navigation stack above whichever root is showing.
public enum MVRootArea: String, Codable, Sendable, CaseIterable, Identifiable {
    case mail, calendar, contacts

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .mail: return "Mail"
        case .calendar: return "Calendar"
        case .contacts: return "Contacts"
        }
    }

    /// The destination whose screen is this area's root; Mail's root, Mailboxes, is no `Route`.
    public var rootRoute: Route? {
        switch self {
        case .mail: return nil
        case .calendar: return .calendar
        case .contacts: return .contacts
        }
    }

    /// Whether the bar's search button searches here: mail, events, contacts.
    public var offersSearch: Bool { true }

    /// Whether the bar's create button makes this area's thing: a mail, a contact, a new event
    /// from the quick sheet.
    public var offersCreate: Bool { true }
}

extension Route {
    /// The area a path starting with this destination opens in.
    public var area: MVRootArea {
        switch self {
        case .calendar, .calendarEvent, .calendarInvitations, .calendarSearch, .calendarSettings,
            .calendarPage, .calendarServers:
            return .calendar
        case .contacts, .contactsSearch, .person, .contactGroup, .addressBooks:
            return .contacts
        case .list, .reader, .search, .spamReview, .orders, .order, .notifications, .settings,
            .settingsCategory, .unifiedViews, .accountOrder, .notificationSettings, .accounts, .account,
            .folderOrder, .imageExceptions, .identities, .accessKeys, .security, .operatorView, .rules, .assistant,
            .assistantChat,
            .assistantSetup, .assistantSettings, .calendarSetup, .mailSearch:
            return .mail
        }
    }
}

/// Something the bar asks of the root screen on show: search, make a new thing, or go back to the
/// top (in Calendar: to today). Each request is new, so the same button pressed twice asks twice.
public struct MVShellRequest: Equatable, Sendable {
    public enum Kind: Sendable, Equatable { case search, create, returnToTop }

    public let kind: Kind
    public let area: MVRootArea
    public let id: UUID

    public init(kind: Kind, area: MVRootArea, id: UUID = UUID()) {
        self.kind = kind
        self.area = area
        self.id = id
    }
}

/// What the one slot above the bar shows. A toast is alone in it for as long as it shows;
/// otherwise the offline capsule and the Today pill sit side by side, the capsule shortened while
/// Today is beside it, so being offline never takes Today away.
public struct MVShellSlot: Equatable, Sendable {
    public let showsCapsule: Bool
    public let showsToday: Bool
    /// The capsule's short form (its symbol and the saved time).
    public let capsuleBesideToday: Bool

    public static func layout(toastShowing: Bool, todayWanted: Bool) -> MVShellSlot {
        guard !toastShowing else {
            return MVShellSlot(showsCapsule: false, showsToday: false, capsuleBesideToday: false)
        }
        return MVShellSlot(showsCapsule: true, showsToday: todayWanted, capsuleBesideToday: todayWanted)
    }
}

/// What a person without a calendar server is offered: the assistant's set-up chat where the
/// assistant can set accounts up, otherwise the server's own web page, so the page always has
/// something to press.
public enum MVAreasSetupOffer: Equatable, Sendable {
    case assistant
    case web(URL)
    /// Neither: the assistant cannot set accounts up and the server's address is not a web page.
    case unavailable

    public static func make(assistantCanSetUpAccounts: Bool, backendURL: String) -> MVAreasSetupOffer {
        if assistantCanSetUpAccounts { return .assistant }
        guard let url = URL(string: backendURL.trimmingCharacters(in: .whitespacesAndNewlines)),
            let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http", url.host != nil
        else { return .unavailable }
        return .web(url)
    }
}

/// The shell's own state: which area shows, whether the bar shows, the set-up row, the first-time
/// announcement, and where a tap from outside (a push, a shortcut, a restored path) lands. The
/// navigation path itself stays `AppEnvironment.navigationPath`; every method here takes the path
/// and answers the path to set, so the one stack and its saved path are unchanged.
@Observable
@MainActor
public final class MVShell {
    /// What the first time the bar shows says, once, in the slot.
    public nonisolated static let barAnnouncement = "Calendar and Contacts are now at the bottom of this screen."
    /// What a calendar or contacts shortcut says against a server that does not offer the areas.
    public nonisolated static let areasNotOffered = "This MailVerdict server does not offer calendar and contacts."

    /// A fixture run's switch, which offers the areas or not whatever the server says; `nil` in
    /// every real run, where the server's own answer decides.
    public var switchIsOn: Bool?
    /// Whether the server last said it offers the two areas (`GET /api/me`). Kept on the phone,
    /// so a launch without a connection keeps the areas a person had yesterday.
    public private(set) var serverOffersAreas: Bool
    /// Whether the person has a calendar server, `nil` until known. Starts from the last answer
    /// this phone saw, so a cold start restores the area at once.
    public private(set) var hasCalendarServer: Bool?
    /// The area chosen last; shown only while the areas are reachable.
    public private(set) var area: MVRootArea
    /// The root screen on show is selecting several things, which takes the bar away.
    public var rootSelectionActive = false
    public private(set) var request: MVShellRequest?
    public private(set) var setupRowDismissed: Bool
    public private(set) var barAnnounced: Bool
    /// The bar row's height on screen, for what floats above it; `0` while the bar is a rail.
    public var barHeight: Double = 0
    /// The window is short (`MVShortWindow`): the bar stands as a rail at the leading edge and the
    /// calendar gives its chrome's height to its content. Set by the app from the window's size.
    public var isShortWindow = false

    private let defaults: UserDefaults

    private enum Key {
        static let area = "shell.area"
        static let serverOffersAreas = "shell.serverOffersAreas"
        static let hasCalendarServer = "shell.hasCalendarServer"
        static let setupRowDismissed = "shell.setupRowDismissed"
        static let barAnnounced = "shell.barAnnounced"
    }

    public init(defaults: UserDefaults, switchIsOn: Bool? = nil) {
        self.defaults = defaults
        self.switchIsOn = switchIsOn
        serverOffersAreas = defaults.bool(forKey: Key.serverOffersAreas)
        hasCalendarServer = defaults.object(forKey: Key.hasCalendarServer) as? Bool
        area = defaults.string(forKey: Key.area).flatMap(MVRootArea.init(rawValue:)) ?? .mail
        setupRowDismissed = defaults.bool(forKey: Key.setupRowDismissed)
        barAnnounced = defaults.bool(forKey: Key.barAnnounced)
    }

    /// What a cold start finds: the area left in, whether a calendar server was known, whether the
    /// bar was announced. For a launch that starts somewhere on purpose (a screenshot run).
    public nonisolated static func remember(
        area: MVRootArea, hasCalendarServer: Bool, barAnnounced: Bool, in defaults: UserDefaults
    ) {
        defaults.set(area.rawValue, forKey: Key.area)
        defaults.set(hasCalendarServer, forKey: Key.hasCalendarServer)
        defaults.set(barAnnounced, forKey: Key.barAnnounced)
    }

    // MARK: What shows

    public var areasAreOffered: Bool { switchIsOn ?? serverOffersAreas }

    public var areasAreReachable: Bool {
        MVCalendarContactsGate.areasAreReachable(offered: areasAreOffered, hasCalendarServer: hasCalendarServer == true)
    }

    /// The root on show: always Mailboxes while the areas are not reachable.
    public var shownArea: MVRootArea { areasAreReachable ? area : .mail }

    /// The bar shows on a root screen only, never while selecting there.
    public func barShows(path: [Route]) -> Bool {
        areasAreReachable && path.isEmpty && !rootSelectionActive
    }

    /// Mailboxes keeps its own bottom bar (Search and Compose) unless the shell's bar replaces it.
    public var mailboxesKeepsItsBar: Bool { !areasAreReachable }

    /// "Calendar and contacts: Set up" on Mailboxes: offered, known to have no calendar server,
    /// and not put away on this phone.
    public var showsSetupRow: Bool { areasAreOffered && hasCalendarServer == false && !setupRowDismissed }

    /// "Calendar and contacts" in Settings: wherever the areas are offered, so the set-up page
    /// (or, with a server, the calendar's settings with the servers' state) stays reachable after
    /// the row was put away.
    public var showsSettingsRow: Bool { areasAreOffered }

    /// Where the Settings row leads.
    public var settingsRowRoute: Route { hasCalendarServer == true ? .calendarSettings : .calendarSetup }

    public func allows(_ route: Route, fixtureMode: Bool) -> Bool {
        MVCalendarContactsGate.allowsDestination(
            route, areasAreReachable: areasAreReachable, areasAreOffered: areasAreOffered, fixtureMode: fixtureMode)
    }

    // MARK: Bar

    /// A tab pressed. Another area: show it where it was left. The area already showing: back to
    /// its top, which the area's root does on the request.
    public func select(_ tapped: MVRootArea) {
        guard areasAreReachable else { return }
        if tapped == area {
            request = MVShellRequest(kind: .returnToTop, area: tapped)
        } else {
            setArea(tapped)
        }
    }

    /// The bar's search or create button, for the area on show.
    public func ask(_ kind: MVShellRequest.Kind) {
        request = MVShellRequest(kind: kind, area: shownArea)
    }

    /// The root screen took the request; a stale id leaves a newer request alone.
    public func finish(_ handled: MVShellRequest) {
        if request?.id == handled.id { request = nil }
    }

    /// True once, the first time Mailboxes shows with the bar.
    public func takeAnnouncement(path: [Route]) -> Bool {
        guard !barAnnounced, barShows(path: path), shownArea == .mail else { return false }
        barAnnounced = true
        defaults.set(true, forKey: Key.barAnnounced)
        return true
    }

    // MARK: Set-up row

    /// "Not Interested": the row leaves Mailboxes on this phone for good.
    public func dismissSetupRow() {
        setupRowDismissed = true
        defaults.set(true, forKey: Key.setupRowDismissed)
    }

    // MARK: Landing

    /// A whole path from outside the stack (a push tap, a shortcut): the area it belongs to, and
    /// the path to set. While the areas are not reachable the path is taken exactly as given.
    public func land(on path: [Route]) -> [Route] {
        guard areasAreReachable else { return path }
        setArea(path.first?.area ?? .mail)
        return Self.droppingRoot(path)
    }

    /// A shortcut into the calendar or contacts: shows that area's root with nothing pushed, and
    /// asks it for its create sheet where the shortcut makes something. `nil` while the areas are
    /// not reachable, or for a mail shortcut: the app then opens on the screen it was on, so a
    /// shortcut never lands on a page this app does not show.
    public func landInArea(_ target: MVShortcutTarget) -> [Route]? {
        guard let area = target.area, areasAreReachable else { return nil }
        setArea(area)
        request = target.createsInArea ? MVShellRequest(kind: .create, area: area) : nil
        return []
    }

    /// What a calendar or contacts shortcut does where `landInArea` has nowhere to land: the
    /// set-up page for a person known to have no calendar server, so the shortcut says how to get
    /// one; the reason in words where this server does not offer the areas; nothing while the
    /// person's calendar servers are not known yet.
    public var areaShortcutFallback: MVAreaShortcutFallback? {
        guard areasAreOffered else { return .notice(Self.areasNotOffered) }
        return hasCalendarServer == false ? .path([.calendarSetup]) : nil
    }

    /// "Show in calendar" on an event's page. In the Calendar area: its List with nothing above
    /// it. Anywhere else (a mail, a person, an assistant chat): the List goes on top of the page,
    /// so Back returns to the event and then to where it was opened; a List the stack already
    /// holds is gone back to instead of pushed twice.
    public func showCalendar(from path: [Route]) -> [Route] {
        if shownArea == .calendar { return land(on: [.calendar]) }
        if let list = path.lastIndex(of: .calendar) { return Array(path.prefix(through: list)) }
        return path + [.calendar]
    }

    /// A path someone set that starts with an area's root (`.calendar`, `.contacts`) shows that
    /// area instead of pushing its root a second time. `nil` when the path stays as it is.
    public func normalized(_ path: [Route]) -> [Route]? {
        guard areasAreReachable, let first = path.first, first.area.rootRoute == first else { return nil }
        setArea(first.area)
        return Array(path.dropFirst())
    }

    /// The server's answer to who is signed in, each time it arrives. A server that stops
    /// offering the areas takes them away as the last calendar server going does. `nil` when the
    /// path stays as it is.
    public func serverAnswered(features: [String], path: [Route]) -> [Route]? {
        let offers = MVCalendarContactsGate.areasAreOffered(serverFeatures: features)
        guard offers != serverOffersAreas else { return nil }
        serverOffersAreas = offers
        defaults.set(offers, forKey: Key.serverOffersAreas)
        return leavingUnreachableAreas(path: path)
    }

    /// The calendar servers as last read. Without one the areas leave. `nil` when the path stays
    /// as it is.
    public func serversChanged(hasCalendarServer: Bool, path: [Route]) -> [Route]? {
        self.hasCalendarServer = hasCalendarServer
        defaults.set(hasCalendarServer, forKey: Key.hasCalendarServer)
        return leavingUnreachableAreas(path: path)
    }

    /// While the areas are not reachable a person in Calendar or Contacts is put on Mailboxes,
    /// and nothing of theirs stays pushed.
    private func leavingUnreachableAreas(path: [Route]) -> [Route]? {
        guard !areasAreReachable else { return nil }
        if area != .mail {
            setArea(.mail)
            return path.isEmpty ? nil : []
        }
        let cut = path.firstIndex { !allows($0, fixtureMode: false) }
        return cut.map { Array(path[..<$0]) }
    }

    /// Signed out: the next sign-in's server and calendar servers are not known yet, so their app
    /// opens on Mailboxes. What this phone was told ("Not Interested", the announcement) stays.
    public func signedOut() {
        hasCalendarServer = nil
        defaults.removeObject(forKey: Key.hasCalendarServer)
        serverOffersAreas = false
        defaults.removeObject(forKey: Key.serverOffersAreas)
        setArea(.mail)
        rootSelectionActive = false
        request = nil
    }

    private func setArea(_ new: MVRootArea) {
        guard area != new else { return }
        area = new
        defaults.set(new.rawValue, forKey: Key.area)
    }

    private static func droppingRoot(_ path: [Route]) -> [Route] {
        guard let first = path.first, first.area.rootRoute == first else { return path }
        return Array(path.dropFirst())
    }
}

/// A calendar or contacts shortcut's way out while the areas do not show.
public enum MVAreaShortcutFallback: Equatable, Sendable {
    case path([Route])
    case notice(String)
}

/// The bar's marks: the Calendar tab's number of waiting invitation items, none at zero, and the
/// Mail tab's dot.
public enum MVShellBadge {
    public static func text(_ count: Int?) -> String? {
        guard let count, count > 0 else { return nil }
        return count > 99 ? "99+" : "\(count)"
    }

    /// The Mail tab's dot: the number behind Mailboxes' bell (`MVDeviceBadgeStore`) is above zero.
    /// Unknown shows none.
    public static func mailDot(_ count: Int?) -> Bool {
        guard let count else { return false }
        return count > 0
    }
}
