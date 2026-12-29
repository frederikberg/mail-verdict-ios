import Foundation

/// What is said above the mail about messages that were not sent, or may have been: the bell's own
/// entries where nobody overlooks them, whichever account is open. Put away here, in the bell or on
/// another device, they are gone everywhere. The same words on the web.
public struct MVUnsentNotice: Sendable, Equatable, Identifiable {
    /// One of the bell's entries behind the notice.
    public struct Entry: Sendable, Equatable {
        public let accountId: UUID
        public let id: Int
    }

    public enum Kind: Sendable { case failed, unsure }

    public let kind: Kind
    public let text: String
    public let entries: [Entry]
    /// Whether an account's settings may be what is wrong.
    public let pointsToAccounts: Bool

    public var id: Kind { kind }

    /// A failure the account's settings have nothing to do with: the server looked at this one message
    /// and refused it.
    private static let aboutTheMessage = "server_refused"

    /// A mail that may have been sent all the same is never called unsent: sending it again would send it
    /// twice.
    public static func notices(_ notifications: [NotificationResponse]) -> [MVUnsentNotice] {
        let sends = notifications.filter {
            ($0.action == "send" || $0.action == "draft") && $0.outboxId != nil && $0.acknowledgedAt == nil
        }
        let failed = sends.filter { $0.headline == nil }
        let unsure = sends.filter { $0.headline != nil }
        var notices: [MVUnsentNotice] = []
        if let first = failed.first {
            notices.append(
                MVUnsentNotice(
                    kind: .failed,
                    text: failed.count == 1
                        ? whatHappened(first)
                        : "\(failed.count) messages were not sent or saved. The bell lists them, with the reason.",
                    entries: failed.map(entry), pointsToAccounts: failed.contains { $0.errorClass != aboutTheMessage }))
        }
        if let first = unsure.first {
            notices.append(
                MVUnsentNotice(
                    kind: .unsure,
                    text: unsure.count == 1
                        ? "\(named(first)) may have been sent. Check with the recipient before sending it again."
                        : "\(unsure.count) messages may have been sent. The bell lists them. Check with the recipients "
                            + "before sending them again.",
                    entries: unsure.map(entry), pointsToAccounts: false))
        }
        return notices
    }

    private static func entry(_ notification: NotificationResponse) -> Entry {
        Entry(accountId: notification.accountId, id: notification.id)
    }

    /// `“Lunch” to anna@example.org`, or "A message" where neither is known.
    private static func named(_ notification: NotificationResponse) -> String {
        var titled: String?
        if case .string(let subject)? = notification.detail?["subject"], !subject.isEmpty { titled = "“\(subject)”" }
        if notification.action == "draft" { return titled.map { "The draft \($0)" } ?? "A draft" }
        var to: [String] = []
        if case .array(let addresses)? = notification.detail?["to"] {
            to = addresses.compactMap { if case .string(let address) = $0 { address } else { nil } }
        }
        let what = titled ?? "A message"
        return to.isEmpty ? what : "\(what) to \(to.joined(separator: ", "))"
    }

    private static func whatHappened(_ notification: NotificationResponse) -> String {
        let failed = notification.action == "draft" ? "was not saved" : "was not sent"
        return "\(named(notification)) \(failed)\(notification.error.map { ": \($0)" } ?? ".")"
    }
}
