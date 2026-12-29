import Foundation

/// Which folder or unified view a list screen is showing.
public enum ListScope: Hashable, Codable, Sendable {
    case folder(accountId: UUID, folderId: UUID)
    /// `name` is what `MVApiClient.listUnifiedMessages(viewName:)` actually takes — the backend
    /// addresses a unified view by name, not id, the same way the web's own mail URL does (see
    /// `unified.py`'s own docstring: "a view is addressed by its name"). Carried here too so a
    /// persisted route surviving a rename still shows the right title until the next refetch.
    case unified(viewId: UUID, name: String)
}

/// Where a reader page's conversation came from — which list it pages through, and what the
/// Options menu's "Show in Folder" resolves against.
public struct ReaderContext: Hashable, Codable, Sendable {
    public enum Source: Hashable, Codable, Sendable {
        case list(ListScope)
        case search(SearchContext)
        case spamReview
        case order(UUID)
    }

    public let source: Source
    public let messageId: UUID

    public init(source: Source, messageId: UUID) {
        self.source = source
        self.messageId = messageId
    }
}

/// The minimal identity needed to re-issue the same search and page through its results in the
/// same order — not the search screen's own UI state (which chip is expanded, and so on), which
/// stays that screen's own store's concern. A `Codable` value type rather than a dependency on
/// that store's type, so this package's navigation layer does not wait on the search block to
/// exist.
public struct SearchContext: Hashable, Codable, Sendable {
    public enum Mode: String, Hashable, Codable, Sendable { case text, semantic }

    public var mode: Mode
    public var query: String
    public var accountId: UUID?
    /// `nil` means every folder; `[]` means search nothing — the same distinction the Folders
    /// sheet makes.
    public var folderIds: [UUID]?
    public var fields: [MVSearchField]?
    public var timeWindow: MVTimeWindow?

    public init(
        mode: Mode, query: String, accountId: UUID? = nil, folderIds: [UUID]? = nil,
        fields: [MVSearchField]? = nil, timeWindow: MVTimeWindow? = nil
    ) {
        self.mode = mode
        self.query = query
        self.accountId = accountId
        self.folderIds = folderIds
        self.fields = fields
        self.timeWindow = timeWindow
    }

    /// The full-text query that shows ahead of a semantic one: every field, same scope and window.
    public var fullTextCounterpart: SearchContext {
        SearchContext(
            mode: .text, query: query, accountId: accountId, folderIds: folderIds, fields: nil,
            timeWindow: timeWindow)
    }
}

/// Whose page the person page shows: a stored contact, or any mail address that is not one.
public enum MVPersonRef: Hashable, Codable, Sendable {
    case contact(UUID)
    case address(email: String, name: String?)
}

/// A pushed destination on the app's one `NavigationStack`. Persisted across relaunch (see
/// `MVPersistedPath`) — every case is `Codable` for exactly that reason.
public enum Route: Hashable, Codable, Sendable {
    case list(ListScope, aroundMessageId: UUID?)
    case reader(ReaderContext)
    case search(initialQuery: String?)
    case spamReview
    case orders
    case order(UUID)
    case notifications
    case settings
    case settingsCategory(String)
    case unifiedViews
    case accountOrder
    case notificationSettings
    case accounts
    case account(UUID)
    case folderOrder(UUID)
    case imageExceptions(UUID)
    case identities(UUID)
    case accessKeys
    /// The ways back in, the devices and the Mail Key.
    case security
    /// What whoever runs the server can see.
    case operatorView
    /// The person's rules: what happens to mail as it arrives.
    case rules
    /// The assistant's chat list.
    case assistant
    case assistantChat(UUID)
    /// Adding an account through the assistant: the short form that opens a setup chat.
    case assistantSetup
    /// The person's own assistant settings: the allowance, how it acts, its notes about them.
    case assistantSettings
    /// The calendar's root screen. Everything from here to `calendarServers` is gated by
    /// `MVCalendarContactsGate`; `isCalendarOrContacts` names them.
    case calendar
    case calendarEvent(MVEventKey)
    case calendarInvitations
    case calendarSearch
    case calendarSettings
    /// One calendar's own page: its name, colour and reminder.
    case calendarPage(UUID)
    /// What a person sees before any calendar server is connected.
    case calendarSetup
    case contacts
    /// The contacts list with its search field open: what the bar's search opens on Contacts, so
    /// the bar never shares the screen's bottom with a standing field.
    case contactsSearch
    case person(MVPersonRef)
    /// The contacts of one group, opened from a group on a person's page.
    case contactGroup(String)
    case addressBooks
    /// The calendar servers and their state, with Sync now and Change password.
    case calendarServers
    /// One exact mail search, opened from outside the search screen: a person's mail.
    case mailSearch(SearchContext)
}

extension Route {
    /// Whether this destination belongs to the calendar and contacts areas.
    public var isCalendarOrContacts: Bool {
        switch self {
        case .calendar, .calendarEvent, .calendarInvitations, .calendarSearch, .calendarSettings,
            .calendarPage, .calendarSetup, .contacts, .contactsSearch, .person, .contactGroup, .addressBooks,
            .calendarServers:
            return true
        case .list, .reader, .search, .spamReview, .orders, .order, .notifications, .settings,
            .settingsCategory, .unifiedViews, .accountOrder, .notificationSettings, .accounts, .account,
            .folderOrder, .imageExceptions, .identities, .accessKeys, .security, .operatorView, .rules, .assistant,
            .assistantChat,
            .assistantSetup, .assistantSettings, .mailSearch:
            return false
        }
    }
}
