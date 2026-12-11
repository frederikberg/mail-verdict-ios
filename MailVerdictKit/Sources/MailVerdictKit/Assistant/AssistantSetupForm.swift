import Foundation

/// Step one of adding an account through the assistant: a mail address, or for calendars and
/// contacts the person's own words about what to add. What it builds is the one request that opens
/// the setup chat, where the assistant says what the provider needs and asks for the password in a
/// key field of its own.
public struct AssistantSetupForm: Sendable {
    public enum Kind: String, Sendable, CaseIterable, Identifiable {
        case mail
        case calendarAndContacts
        public var id: String { rawValue }
        public var title: String { self == .mail ? "Mail" : "Calendar & Contacts" }
    }

    /// The server's rule for a secret's name.
    public static let maxSecretNameLength = 64
    public static let maxSecretValueLength = 4096
    public static let maxTextLength = 20000

    public var kind: Kind = .mail
    public var email = ""
    /// What to add, in the person's words ("my Nextcloud calendar"); may stay empty.
    public var davText = ""

    public init() {}

    private var trimmedEmail: String { email.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var trimmedText: String { davText.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// What stops Continue, as one line; `nil` when the form can be sent.
    public var problem: String? {
        switch kind {
        case .mail:
            let parts = trimmedEmail.split(separator: "@", omittingEmptySubsequences: false)
            guard parts.count == 2, !parts[0].isEmpty, parts[1].contains("."), trimmedEmail.count <= 320 else {
                return "Enter the email address."
            }
        case .calendarAndContacts:
            guard trimmedText.count <= Self.maxTextLength else { return "That is too long." }
        }
        return nil
    }

    public static func isValidSecretName(_ name: String) -> Bool {
        guard let first = name.unicodeScalars.first, name.count <= maxSecretNameLength else { return false }
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789_-")
        let leading = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789")
        return leading.contains(first) && name.unicodeScalars.allSatisfy(allowed.contains)
    }

    public var starter: ChatStarter {
        switch kind {
        case .mail: return ChatStarter(kind: .setupMail, email: trimmedEmail)
        case .calendarAndContacts: return ChatStarter(kind: .setupDav)
        }
    }

    /// The request that opens the setup chat, or `nil` while the form has a problem. A mail
    /// address goes alone and the assistant speaks first; for calendars and contacts the person's
    /// words, where there are any, are their first message.
    public func request(timezone: String?, clientId: String) -> ChatCreateRequest? {
        guard problem == nil else { return nil }
        let text = kind == .calendarAndContacts && !trimmedText.isEmpty ? trimmedText : nil
        return ChatCreateRequest(starter: starter, text: text, timezone: timezone, clientId: clientId)
    }
}
