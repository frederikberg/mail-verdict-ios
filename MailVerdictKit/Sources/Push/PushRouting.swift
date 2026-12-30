import Foundation
import MailVerdictKit
import PushEnvelope

/// Where tapping a notification leads.
public enum PushTapTarget: Sendable, Equatable {
    /// Opened through `MVMessagePlaceResolver`, like a bell row.
    case message(UUID)
    /// A system alert (a stalled outbox, say): the Notifications screen lists it with context.
    case notifications
    /// A mail alert that names no message — the Mailboxes overview.
    case mailboxes
    /// The contacts, where a contacts server refused or does not answer.
    case contacts
    /// The accounts screen, where a calendar server's sign-in is put right.
    case accounts
    /// A chat the assistant waits in: the chat, opened on the card that waits for an answer.
    case assistantChat(UUID)
    /// An assistant alert whose address names no chat — the chat list.
    case assistant
    /// A reminder, or an invitation that reached a calendar: the event's page over the calendar,
    /// which shows `day` when the person goes back.
    case calendarEvent(MVEventKey, day: MVCalendarDay?)
    /// An invitation that reached no calendar: the invitations list, opened on the row of the mail
    /// it came in.
    case calendarInvitations(message: UUID?)
    /// The queue's notice: the calendar on the day of the event that waits.
    case calendarDay(MVCalendarDay?)

    /// From the string pairs the extension wrote into the notification's `userInfo`.
    public init(userInfo: [String: String], timeZone: TimeZone = .current) {
        let kind = userInfo[PushNotificationKeys.kind] ?? PushNotificationKeys.mailKind
        if let calendar = Self.calendar(kind: kind, userInfo: userInfo, timeZone: timeZone) {
            self = calendar
            return
        }
        if kind == PushNotificationKeys.assistantWaitingKind {
            self = Self.chatId(inURL: userInfo[PushNotificationKeys.url]).map { .assistantChat($0) } ?? .assistant
            return
        }
        // A mail that did not get back from the archive: the tap opens its copy there.
        if kind == "restore_lost", let id = mvMessageId(inAlertURL: userInfo[PushNotificationKeys.url]) {
            self = .message(id)
            return
        }
        if NotificationsSupport.isMailAlertKind(kind) {
            if let messageId = userInfo[PushNotificationKeys.messageId].flatMap(UUID.init(uuidString:)) {
                self = .message(messageId)
            } else {
                self = .mailboxes
            }
            return
        }
        self = Self.page(inURL: userInfo[PushNotificationKeys.url]) ?? .notifications
    }
}

extension PushTapTarget {
    /// Where an alert naming no message leads by its address; `nil` for a path this version does not
    /// know.
    private static func page(inURL url: String?) -> PushTapTarget? {
        guard let url, let components = URLComponents(string: url) else { return nil }
        switch components.path {
        case "/calendar":
            let day = components.queryItems?.first { $0.name == "date" }?.value
            return .calendarDay(day.flatMap { MVCalendarDay(isoString: $0) })
        case "/contacts": return .contacts
        case "/settings/accounts": return .accounts
        default: return nil
        }
    }

    private static func calendar(kind: String, userInfo: [String: String], timeZone: TimeZone) -> PushTapTarget? {
        switch kind {
        case PushNotificationKeys.reminderKind, PushNotificationKeys.invitationKind:
            let day = userInfo[PushNotificationKeys.start].flatMap(PushWireDate.parse).map { start in
                userInfo[PushNotificationKeys.allDay] == "true"
                    ? MVCalendarDay(utcDayOf: start) : MVWallClock(start, in: timeZone).day
            }
            if let objectId = userInfo[PushNotificationKeys.objectId] {
                let key = MVEventKey(
                    objectId: objectId.lowercased(), recurrenceId: userInfo[PushNotificationKeys.recurrenceId])
                return .calendarEvent(key, day: day)
            }
            // The phone's own copy of an event not saved yet: its page follows it from the queue.
            if kind == PushNotificationKeys.reminderKind, let uid = userInfo[PushNotificationKeys.uid] {
                return .calendarEvent(MVEventKey(objectId: "queued:\(uid)", recurrenceId: nil), day: day)
            }
            guard kind == PushNotificationKeys.invitationKind else { return nil }
            return .calendarInvitations(
                message: userInfo[PushNotificationKeys.messageId].flatMap(UUID.init(uuidString:)))
        case PushNotificationKeys.calendarQueueKind:
            return .calendarDay(userInfo[PushNotificationKeys.day].flatMap { MVCalendarDay(isoString: $0) })
        default:
            return nil
        }
    }

    /// Where a calendar notification leads on a phone that does not show the calendar (it was
    /// set to notify while it did): an invitation's mail, and for anything else the screen every
    /// alert of an unknown kind opens.
    public func resolved(calendarShown: Bool, userInfo: [String: String]) -> PushTapTarget {
        switch self {
        case .calendarEvent, .calendarInvitations, .calendarDay, .contacts:
            guard !calendarShown else { return self }
            if userInfo[PushNotificationKeys.kind] == PushNotificationKeys.invitationKind,
                let messageId = userInfo[PushNotificationKeys.messageId].flatMap(UUID.init(uuidString:))
            {
                return .message(messageId)
            }
            return .notifications
        default:
            return self
        }
    }

    /// Where a bell row leads, from the same fields a push carries. Only the kind and the address
    /// decide a non-mail row; a mail row resolves by its message.
    public init(alert: AlertResponse) {
        var info = [PushNotificationKeys.kind: alert.kind]
        info[PushNotificationKeys.url] = alert.url
        info[PushNotificationKeys.messageId] = alert.messageId?.uuidString.lowercased()
        self.init(userInfo: info)
    }

    /// The stack a tap lands on, replacing the one on screen; `nil` for a message, whose place
    /// `MVMessagePlaceResolver` finds.
    public var path: [Route]? {
        switch self {
        case .message: return nil
        case .notifications: return [.notifications]
        case .mailboxes: return []
        case .contacts: return [.contacts]
        case .accounts: return [.accounts]
        case .assistant: return [.assistant]
        case .assistantChat(let chatId): return [.assistant, .assistantChat(chatId)]
        case .calendarEvent(let key, _): return [.calendar, .calendarEvent(key)]
        case .calendarInvitations: return [.calendar, .calendarInvitations]
        case .calendarDay: return [.calendar]
        }
    }

    /// The row the invitations list opens on, handed to `MVInvitationsStore.reveal` before it shows.
    public var invitationsRow: MVInvitationsStore.Target? {
        guard case .calendarInvitations(let message?) = self else { return nil }
        return .message(message)
    }

    /// The day the calendar under the landing shows.
    public var calendarDay: MVCalendarDay? {
        switch self {
        case .calendarEvent(_, let day): return day
        case .calendarDay(let day): return day
        default: return nil
        }
    }

    /// The chat an alert's address (`/assistant?chat=<id>`) names; the only place the server puts
    /// it.
    static func chatId(inURL url: String?) -> UUID? {
        guard let url, let components = URLComponents(string: url), components.path == "/assistant" else { return nil }
        return components.queryItems?.first { $0.name == "chat" }?.value.flatMap(UUID.init(uuidString:))
    }
}

/// What a button on a notification asks for, beyond the tap itself.
public enum PushNotificationAction: Equatable, Sendable {
    case markRead
    /// Remind in 10 min: a local repeat, no round trip to the server.
    case remindLater
    /// Join opens the meeting's link; Directions the maps app on the place.
    case open(URL)
    /// Accept or Decline: the event's page with its reply confirmation, so nothing is sent blind.
    case answer(MVEventKey, accept: Bool)

    public init?(identifier: String, userInfo: [String: String]) {
        switch identifier {
        case PushNotificationKeys.markReadAction: self = .markRead
        case PushNotificationKeys.remindLaterAction: self = .remindLater
        case PushNotificationKeys.joinAction:
            guard let link = userInfo[PushNotificationKeys.link].flatMap(URL.init(string:)) else { return nil }
            self = .open(link)
        case PushNotificationKeys.directionsAction:
            guard let place = userInfo[PushNotificationKeys.place],
                let url = MVEventPage.mapsURL(for: place).flatMap(URL.init(string:))
            else { return nil }
            self = .open(url)
        case PushNotificationKeys.acceptAction, PushNotificationKeys.declineAction:
            guard let objectId = userInfo[PushNotificationKeys.objectId] else { return nil }
            self = .answer(
                MVEventKey(objectId: objectId.lowercased(), recurrenceId: userInfo[PushNotificationKeys.recurrenceId]),
                accept: identifier == PushNotificationKeys.acceptAction)
        default:
            return nil
        }
    }
}

public enum PushPresentation {
    /// Whether a notification arriving while the app is in front shows a banner. Not when the
    /// person is already reading that very message, or is in the chat that waits for them — the
    /// banner would announce what is on screen.
    public static func shouldPresent(messageId: UUID?, chatId: UUID? = nil, navigationPath: [Route]) -> Bool {
        switch navigationPath.last {
        case .reader(let context)?: return messageId == nil || context.messageId != messageId
        case .assistantChat(let open)?: return chatId == nil || open != chatId
        default: return true
        }
    }
}
