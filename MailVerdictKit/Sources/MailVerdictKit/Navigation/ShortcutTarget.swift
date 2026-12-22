import Foundation

/// Where an action from the Shortcuts app lands.
public enum MVShortcutTarget: Sendable, Equatable {
    case newMessage
    case orders(OrderViewState)
    case list(ListScope)
    case search
    /// A new, empty assistant chat with the keyboard up, over the chat list.
    case newAssistantChat
    /// The calendar, the quick sheet open over it.
    case newEvent
    case openCalendar
    /// The contacts list, the new-contact form open over it.
    case newContact

    /// The area a shortcut into the calendar or contacts opens; `nil` for every mail shortcut.
    public var area: MVRootArea? {
        switch self {
        case .newEvent, .openCalendar: return .calendar
        case .newContact: return .contacts
        case .newMessage, .orders, .list, .search, .newAssistantChat: return nil
        }
    }

    /// Whether the area opens with its create sheet up.
    public var createsInArea: Bool { self == .newEvent || self == .newContact }

    /// The stack this target lands on, replacing the one on screen; `nil` when it opens over
    /// whatever is there.
    public var path: [Route]? {
        switch self {
        case .newMessage: return nil
        case .orders: return [.orders]
        case .list(let scope): return [.list(scope, aroundMessageId: nil)]
        case .search: return [.search(initialQuery: nil)]
        case .newAssistantChat: return [.assistant]
        case .newEvent, .openCalendar: return [.calendar]
        case .newContact: return [.contacts]
        }
    }
}
