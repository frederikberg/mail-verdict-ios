import Foundation

/// The mail providers whose sign-in trap is named before the first try: both refuse the account
/// password and want an app password, which needs two-factor sign-in on first. The same text and
/// links as the web's add-account presets.
public struct AssistantProviderHint: Sendable, Equatable {
    public let provider: String
    public let note: String
    public let prerequisite: String
    public let linkLabel: String
    public let link: URL

    public static let gmail = AssistantProviderHint(
        provider: "Gmail",
        note: "Gmail needs an app password, not your normal password.",
        prerequisite: "Turn on 2-Step Verification for the Google Account first.",
        linkLabel: "How Google app passwords work",
        link: URL(string: "https://support.google.com/accounts/answer/185833")!)

    public static let icloud = AssistantProviderHint(
        provider: "iCloud",
        note: "iCloud needs an app-specific password, not your Apple Account password.",
        prerequisite: "Two-factor authentication must be on for the Apple Account.",
        linkLabel: "How Apple app-specific passwords work",
        link: URL(string: "https://support.apple.com/en-us/102654")!)

    /// The hint for an address, from its domain.
    public static func forAddress(_ email: String) -> AssistantProviderHint? {
        guard let domain = email.split(separator: "@").last.map({ $0.lowercased() }), email.contains("@") else {
            return nil
        }
        switch domain.trimmingCharacters(in: .whitespaces) {
        case "gmail.com", "googlemail.com": return .gmail
        case "icloud.com", "me.com", "mac.com": return .icloud
        default: return nil
        }
    }
}

/// Step one of adding an account through the assistant: the address (or a calendar and contacts
/// server), the password and any further secrets, and an optional note. What it builds is the one
/// request that opens the setup chat.
///
/// The values typed into key fields live here only until that request is built; nothing writes
/// them anywhere else, and `clearSecrets()` forgets them once the chat exists.
public struct AssistantSetupForm: Sendable {
    public enum Kind: String, Sendable, CaseIterable, Identifiable {
        case mail
        case calendarAndContacts
        public var id: String { rawValue }
        public var title: String { self == .mail ? "Mail" : "Calendar & Contacts" }
    }

    public struct ExtraSecret: Sendable, Identifiable {
        public let id = UUID()
        public var name = ""
        public var value = ""
        public init() {}
    }

    /// The first secret's name, which the assistant refers to it by.
    public static let passwordName = "password"
    /// The server's rule for a secret's name.
    public static let maxSecretNameLength = 64
    public static let maxSecretValueLength = 4096
    public static let maxSecrets = 10
    public static let maxNoteLength = 20000

    public var kind: Kind = .mail
    public var email = ""
    public var serverURL = ""
    public var username = ""
    public var password = ""
    public var extraSecrets: [ExtraSecret] = []
    public var note = ""

    public init() {}

    public var providerHint: AssistantProviderHint? {
        kind == .mail ? AssistantProviderHint.forAddress(email) : nil
    }

    /// "App password" once the address names a provider that requires one.
    public var passwordLabel: String { providerHint == nil ? "Password" : "App password" }

    private var trimmedEmail: String { email.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var trimmedURL: String { serverURL.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var trimmedUsername: String { username.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// What stops Connect, as one line; `nil` when the form can be sent.
    public var problem: String? {
        switch kind {
        case .mail:
            let parts = trimmedEmail.split(separator: "@", omittingEmptySubsequences: false)
            guard parts.count == 2, !parts[0].isEmpty, parts[1].contains("."), trimmedEmail.count <= 320 else {
                return "Enter the email address."
            }
        case .calendarAndContacts:
            guard let url = URL(string: trimmedURL), ["https", "http"].contains(url.scheme?.lowercased() ?? ""),
                !(url.host ?? "").isEmpty, trimmedURL.count <= 2000
            else { return "Enter the server address, starting with https://." }
            guard !trimmedUsername.isEmpty, trimmedUsername.count <= 320 else { return "Enter the user name." }
        }
        guard !password.isEmpty else { return "Enter the \(passwordLabel.lowercased())." }
        guard password.count <= Self.maxSecretValueLength else { return "The password is too long." }
        var names: Set<String> = [Self.passwordName]
        for secret in extraSecrets {
            guard Self.isValidSecretName(secret.name) else {
                return "A secret's name uses lowercase letters, digits, - and _, starting with a letter or digit."
            }
            guard names.insert(secret.name).inserted else { return "Each secret needs its own name." }
            guard !secret.value.isEmpty, secret.value.count <= Self.maxSecretValueLength else {
                return "Enter a value for \(secret.name)."
            }
        }
        guard extraSecrets.count + 1 <= Self.maxSecrets else { return "At most \(Self.maxSecrets) secrets." }
        guard note.count <= Self.maxNoteLength else { return "The note is too long." }
        return nil
    }

    public static func isValidSecretName(_ name: String) -> Bool {
        guard let first = name.unicodeScalars.first, name.count <= maxSecretNameLength else { return false }
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789_-")
        let leading = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789")
        return leading.contains(first) && name.unicodeScalars.allSatisfy(allowed.contains)
    }

    /// The chat's first message, which the person sees as theirs: "Set up …" and their note.
    public var firstMessage: String {
        let subject = kind == .mail ? trimmedEmail : "\(trimmedUsername) on \(trimmedURL)"
        let opening = "Set up \(subject)"
        let extra = note.trimmingCharacters(in: .whitespacesAndNewlines)
        return extra.isEmpty ? opening : "\(opening)\n\n\(extra)"
    }

    public var starter: ChatStarter {
        switch kind {
        case .mail: return ChatStarter(kind: .setupMail, email: trimmedEmail)
        case .calendarAndContacts: return ChatStarter(kind: .setupDav, url: trimmedURL, username: trimmedUsername)
        }
    }

    /// The request that opens the setup chat, or `nil` while the form has a problem.
    public func request(timezone: String?, clientId: String) -> ChatCreateRequest? {
        guard problem == nil else { return nil }
        let secrets =
            [SecretInput(name: Self.passwordName, value: password)]
            + extraSecrets.map { SecretInput(name: $0.name, value: $0.value) }
        return ChatCreateRequest(
            starter: starter, text: firstMessage, secrets: secrets, timezone: timezone, clientId: clientId)
    }

    /// Forgets every value typed into a key field.
    public mutating func clearSecrets() {
        password = ""
        for index in extraSecrets.indices { extraSecrets[index].value = "" }
    }
}
