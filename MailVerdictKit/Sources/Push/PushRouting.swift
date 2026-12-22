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
    /// A chat the assistant waits in: the chat, opened on the card that waits for an answer.
    case assistantChat(UUID)
    /// An assistant alert whose address names no chat — the chat list.
    case assistant

    /// From the string pairs the extension wrote into the notification's `userInfo`.
    public init(userInfo: [String: String]) {
        let kind = userInfo[PushNotificationKeys.kind] ?? PushNotificationKeys.mailKind
        if kind == PushNotificationKeys.assistantWaitingKind {
            self = Self.chatId(inURL: userInfo[PushNotificationKeys.url]).map { .assistantChat($0) } ?? .assistant
            return
        }
        guard kind == PushNotificationKeys.mailKind else {
            self = .notifications
            return
        }
        if let messageId = userInfo[PushNotificationKeys.messageId].flatMap(UUID.init(uuidString:)) {
            self = .message(messageId)
        } else {
            self = .mailboxes
        }
    }
}

extension PushTapTarget {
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
        case .assistant: return [.assistant]
        case .assistantChat(let chatId): return [.assistant, .assistantChat(chatId)]
        }
    }

    /// The chat an alert's address (`/assistant?chat=<id>`) names; the only place the server puts
    /// it.
    static func chatId(inURL url: String?) -> UUID? {
        guard let url, let components = URLComponents(string: url), components.path == "/assistant" else { return nil }
        return components.queryItems?.first { $0.name == "chat" }?.value.flatMap(UUID.init(uuidString:))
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
