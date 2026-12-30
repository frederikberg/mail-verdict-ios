import Foundation

public enum NotificationsSupport {

    /// The alert kind that is new mail. Every other kind is a system notification, listed under
    /// System — port of the web's `lib/bell-badge.ts`.
    public static let mailAlertKind = "mail"

    /// One line per account for the mail that came in while the server was catching up.
    public static let mailSummaryAlertKind = "mail_summary"
    public static let mailAlertKinds = [mailAlertKind, mailSummaryAlertKind]

    public static func isMailAlertKind(_ kind: String) -> Bool {
        mailAlertKinds.contains(kind)
    }

    /// What a write that did not go as asked is called: the server's own words where "failed" would be
    /// wrong, since a mail that may have gone out is not one to send again.
    public static func title(of notification: NotificationResponse) -> String {
        notification.headline ?? "\(actionLabel(for: notification.action)) failed"
    }

    /// The subject of the mail an entry is about, where the server names it.
    public static func subject(of notification: NotificationResponse) -> String? {
        guard case .string(let subject)? = notification.detail?["subject"], !subject.isEmpty else { return nil }
        return subject
    }

    /// Whether the row says that the screen shows something the server never got. A mail that was not sent or
    /// saved is no such change.
    public static func showsUnappliedNote(for notification: NotificationResponse) -> Bool {
        notification.revertedAt == nil && notification.headline == nil
            && !["send", "draft"].contains(notification.action)
    }

    /// Port of `notification-bell.tsx`'s `ACTION_LABELS` — what a PostIMAP write-failure action
    /// reads as in the System tab ("{label} failed").
    public static func actionLabel(for action: String) -> String {
        switch action {
        case "flag_add": return "Setting a flag"
        case "flag_remove": return "Clearing a flag"
        case "move": return "Moving a message"
        case "delete": return "Deleting a message"
        case "send": return "Sending a message"
        case "draft": return "Saving a draft"
        default: return action
        }
    }
}
