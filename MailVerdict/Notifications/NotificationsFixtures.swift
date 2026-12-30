import Foundation
import MailVerdictKit

#if DEBUG

    /// Fixture data for the Notifications screen's own screenshot sweep — one mail alert, one
    /// write-failure notification.
    enum NotificationsFixtures {
        /// The screen's own store, set from its `.task` — `MVScreenshotEntry.prepare` has no
        /// reach into a screen's `@State`, so this is how it finds the instance to reload once
        /// fixture routes exist. Weak: a screen that goes away must not keep its store alive.
        @MainActor static weak var activeStore: NotificationsStore?

        static func registerIfNeeded() {
            guard MVFixtureLaunch.isEnabled() else { return }
            MailboxesFixtures.registerIfNeeded()
            register(.get, "/api/alerts", alerts)
            register(.get, "/api/notifications", notifications)
        }

        /// The one of those entries whose message the fixture server still hands out.
        static let unsureOutboxId = UUID(uuidString: "00000000-0000-0000-0000-0000000071b2")!

        /// The message behind the grey notice, with one file, sent from the composer fixtures' account.
        static func registerUnsentMessage() {
            let fileId = UUID(uuidString: "00000000-0000-0000-0000-0000000071b3")!
            register(
                .get, "/api/outbox/\(unsureOutboxId)",
                UnsentMessageResponse(
                    id: unsureOutboxId, accountId: ComposeFixtures.accountId, mayHaveBeenSent: true,
                    fromAddr: "me@example.com", to: ["jonas@example.com"], subject: "Offer",
                    bodyText: "Hi Jonas,\n\nhere is the offer we talked about.", bodyHtml: nil,
                    attachments: [
                        PendingSendAttachmentSummary(
                            id: fileId, filename: "offer.pdf", contentType: "application/pdf", sizeBytes: 9,
                            contentId: nil)
                    ]))
            MVFixtureURLProtocol.register(method: "GET", path: "/api/outbox/\(unsureOutboxId)/attachments/\(fileId)") {
                Data("%PDF-1.4\n".utf8)
            }
        }

        /// The bell's entries behind the notices above the mail.
        static func registerUnsent() {
            func entry(_ id: Int, _ subject: String, _ to: String, error: String?, headline: String? = nil)
                -> NotificationResponse
            {
                NotificationResponse(
                    id: id, accountId: MailboxesFixtures.accountId, action: "send", messageId: nil, folderId: nil,
                    outboxId: id == 12 ? unsureOutboxId : UUID(), error: error,
                    detail: ["subject": .string(subject), "to": .array([.string(to)])],
                    acknowledgedAt: nil, revertedAt: nil, createdAt: Date(timeIntervalSinceNow: -600),
                    errorClass: "auth", headline: headline)
            }
            register(
                .get, "/api/notifications",
                [
                    entry(11, "Lunch on Friday", "anna@example.org", error: "The mail server refused the sign-in."),
                    entry(12, "Offer", "jonas@example.com", error: nil, headline: "May have been sent"),
                ])
        }

        private static var alerts: [AlertResponse] {
            [
                AlertResponse(
                    id: UUID(uuidString: "00000000-0000-0000-0000-0000000071a1")!, kind: "mail",
                    title: "New message from Alex", body: "Let's catch up tomorrow", url: nil,
                    accountId: MailboxesFixtures.accountId, messageId: UUID(), folderId: MailboxesFixtures.inboxId,
                    deliveredAt: Date(timeIntervalSinceNow: -300), dismissedAt: nil,
                    createdAt: Date(timeIntervalSinceNow: -300)
                ),
                AlertResponse(
                    id: UUID(uuidString: "00000000-0000-0000-0000-0000000071a2")!, kind: "restore_lost",
                    title: "Not put back from the archive",
                    body: "“Offer” did not arrive on the mail server. The copy in the archive is safe.",
                    url: "/?message=00000000-0000-0000-0000-0000000071c1", accountId: MailboxesFixtures.accountId,
                    messageId: nil, folderId: nil, deliveredAt: Date(timeIntervalSinceNow: -200), dismissedAt: nil,
                    createdAt: Date(timeIntervalSinceNow: -200)
                ),
            ]
        }

        private static var notifications: [NotificationResponse] {
            [
                NotificationResponse(
                    id: 1, accountId: MailboxesFixtures.accountId, action: "move", messageId: UUID(), folderId: nil,
                    outboxId: nil, error: "IMAP server timed out", detail: nil, acknowledgedAt: nil,
                    revertedAt: nil, createdAt: Date(timeIntervalSinceNow: -600)
                ),
                NotificationResponse(
                    id: 2, accountId: MailboxesFixtures.accountId, action: "send", messageId: nil, folderId: nil,
                    outboxId: UUID(), error: "The connection was lost while the mail server took the message.",
                    detail: nil, acknowledgedAt: nil, revertedAt: nil, createdAt: Date(timeIntervalSinceNow: -900),
                    errorClass: "unconfirmed", headline: "May have been sent"
                ),
            ]
        }

        private enum Method: String { case get = "GET" }

        /// Encodes eagerly and captures the resulting `Data`, not `value` itself — `T: Encodable`
        /// says nothing about `Sendable`, and the fixture body closure is `@Sendable`. Caught only
        /// on a Mac compile; `Tooling/swift6-lint.py` has no rule for it yet.
        private static func register<T: Encodable>(_ method: Method, _ path: String, _ value: T) {
            let data = (try? JSONEncoder.mvDefault.encode(value)) ?? Data("[]".utf8)
            MVFixtureURLProtocol.register(method: method.rawValue, path: path) { data }
        }
    }

#endif
