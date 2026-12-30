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
    /// The one message a notice about it can open again; `nil` for a notice about several.
    public let outboxId: UUID?

    public var id: String { "\(kind)-\(entries.first?.id ?? 0)" }

    /// A failure the account's settings have nothing to do with: the server looked at this one message
    /// and refused it.
    private static let aboutTheMessage = "server_refused"

    /// So many are named one by one.
    private static let named = 3

    /// The bell's entry is about a message to send or a draft to save that the server still holds.
    public static func isUnsentMail(_ notification: NotificationResponse) -> Bool {
        (notification.action == "send" || notification.action == "draft") && notification.outboxId != nil
            && notification.acknowledgedAt == nil
    }

    /// A mail that may have been sent all the same is never called unsent: sending it again would send it
    /// twice. One that is dealt with on this phone (`hiding`) has no notice.
    public static func notices(_ notifications: [NotificationResponse], hiding: Set<UUID> = []) -> [MVUnsentNotice] {
        let sends = notifications.filter { isUnsentMail($0) && !hiding.contains($0.outboxId ?? UUID()) }
        let failed = sends.filter { $0.headline == nil }
        let unsure = sends.filter { $0.headline != nil }
        var notices: [MVUnsentNotice] = []
        if failed.count <= named {
            notices += failed.map {
                MVUnsentNotice(
                    kind: .failed, text: whatHappened($0), entries: [entry($0)],
                    pointsToAccounts: $0.errorClass != aboutTheMessage, outboxId: $0.outboxId)
            }
        } else {
            notices.append(
                MVUnsentNotice(
                    kind: .failed,
                    text: "\(failed.count) messages were not sent or saved. The bell lists them, with the reason.",
                    entries: failed.map(entry), pointsToAccounts: failed.contains { $0.errorClass != aboutTheMessage },
                    outboxId: nil))
        }
        if unsure.count <= named {
            notices += unsure.map {
                MVUnsentNotice(
                    kind: .unsure,
                    text: "\(name(of: $0)) may have been sent. Check with the recipient before sending it again.",
                    entries: [entry($0)], pointsToAccounts: false, outboxId: $0.outboxId)
            }
        } else {
            notices.append(
                MVUnsentNotice(
                    kind: .unsure,
                    text: "\(unsure.count) messages may have been sent. The bell lists them. Check with the "
                        + "recipients before sending them again.",
                    entries: unsure.map(entry), pointsToAccounts: false, outboxId: nil))
        }
        return notices
    }

    private static func entry(_ notification: NotificationResponse) -> Entry {
        Entry(accountId: notification.accountId, id: notification.id)
    }

    /// `“Lunch” to anna@example.org`, or "A message" where neither is known.
    private static func name(of notification: NotificationResponse) -> String {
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
        guard let why = mvMailServerProblem(errorClass: notification.errorClass, text: notification.error) else {
            return "\(name(of: notification)) \(failed)."
        }
        return "\(name(of: notification)) \(failed): \(why)"
    }
}
