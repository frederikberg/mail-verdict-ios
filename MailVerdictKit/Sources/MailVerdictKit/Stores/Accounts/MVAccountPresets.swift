import Foundation

/// How a provider derives the name IMAP signs in with from the person's address.
public enum MVImapUserRule: Sendable, Equatable {
    /// The whole address.
    case fullAddress
    /// The part before the `@`.
    case beforeAt

    public func user(for address: String) -> String {
        switch self {
        case .fullAddress: return address
        case .beforeAt: return String(address.split(separator: "@", omittingEmptySubsequences: false).first ?? "")
        }
    }
}

/// A provider the add-account form fills in: its servers, how the sign-in name follows from the
/// address, and where the provider's own pages explain the app password it requires. The same
/// app password signs in to IMAP and SMTP. The web form's `account-presets.ts` carries the same
/// values.
public struct MVAccountPreset: Sendable, Equatable, Identifiable {
    public let id: String
    public let label: String
    public let imapHost: String
    public let imapPort: Int
    public let smtpHost: String
    public let smtpPort: Int
    public let imapUserRule: MVImapUserRule
    /// What has to be switched on before the provider offers app passwords.
    public let prerequisite: String
    public let appPasswordLinkLabel: String
    public let appPasswordLink: URL
    /// One line each, shown under the preset.
    public let notes: [String]

    /// The connection part of an add-account request for this provider.
    public func connection(address: String, appPassword: String) -> MVAccountPresetConnection {
        MVAccountPresetConnection(
            imapHost: imapHost, imapPort: imapPort, imapUser: imapUserRule.user(for: address),
            smtpHost: smtpHost, smtpPort: smtpPort, smtpUser: address, password: appPassword)
    }
}

/// The server fields a preset sets, from the address and app password typed.
public struct MVAccountPresetConnection: Sendable, Equatable {
    public let imapHost: String
    public let imapPort: Int
    public let imapUser: String
    public let smtpHost: String
    public let smtpPort: Int
    public let smtpUser: String
    public let password: String
}

public enum MVAccountPresets {
    public static let gmail = MVAccountPreset(
        id: "gmail", label: "Gmail", imapHost: "imap.gmail.com", imapPort: 993,
        smtpHost: "smtp.gmail.com", smtpPort: 465, imapUserRule: .fullAddress,
        prerequisite: "Turn on 2-Step Verification for the Google Account first.",
        appPasswordLinkLabel: "How Google app passwords work",
        appPasswordLink: URL(string: "https://support.google.com/accounts/answer/185833")!,
        notes: [
            "Sign in with a 16-digit app password, not the account password.",
            "Google Workspace (work or school) accounts cannot be connected: Google allows only OAuth for "
                + "them, which MailVerdict does not support.",
            "Gmail's label folders hold copies of mail that is also in the inbox, so the AI skips them; "
                + "All Mail is treated as the archive. Each folder's switch is under Folder Order & Visibility.",
            "Google caps how much IMAP can download per day, so a large mailbox can take a few days to "
                + "sync completely.",
        ])

    public static let icloud = MVAccountPreset(
        id: "icloud", label: "iCloud", imapHost: "imap.mail.me.com", imapPort: 993,
        smtpHost: "smtp.mail.me.com", smtpPort: 587, imapUserRule: .beforeAt,
        prerequisite: "Two-factor authentication must be on for the Apple Account.",
        appPasswordLinkLabel: "How Apple app-specific passwords work",
        appPasswordLink: URL(string: "https://support.apple.com/en-us/102654")!,
        notes: [
            "Sign in with an app-specific password, not the Apple Account password.",
            "Signs in to IMAP with the part before the @ and to SMTP with the full address, as Apple "
                + "documents. If the account stays in error, add it again under Other server with the full "
                + "address as the IMAP user.",
            "Changing the Apple Account password revokes every app-specific password; the account then "
                + "needs a new one.",
        ])

    public static let all = [gmail, icloud]

    public static func preset(id: String?) -> MVAccountPreset? {
        all.first { $0.id == id }
    }
}
