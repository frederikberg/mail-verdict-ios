#if DEBUG

    import Foundation

    /// The reader's fixture corpus — a small list whose conversations cover every page shape the
    /// reader draws: a reply with a collapsed quote and attachments, a fixed-width newsletter
    /// with blocked images, an invitation already in a calendar (RSVP row) and one awaiting
    /// review, and a plain-text message. A list of its own holds every `AppearanceFixtures` body,
    /// one message each, as the server sends it adapted. `install()` answers every endpoint the
    /// reader calls, so a fixture-mode run and the screenshot sweep need no backend.
    public enum ReaderFixtures {

        public static let accountId = UUID(uuidString: "5B1D7E0A-3C2F-4B8E-9F10-2A6C4D8E0001")!
        public static let inboxId = UUID(uuidString: "5B1D7E0A-3C2F-4B8E-9F10-2A6C4D8E0002")!
        public static let trashId = UUID(uuidString: "5B1D7E0A-3C2F-4B8E-9F10-2A6C4D8E0003")!

        public static let conversationRowId = UUID(uuidString: "5B1D7E0A-3C2F-4B8E-9F10-2A6C4D8E0101")!
        static let conversationEarlierId = UUID(uuidString: "5B1D7E0A-3C2F-4B8E-9F10-2A6C4D8E0102")!
        public static let newsletterRowId = UUID(uuidString: "5B1D7E0A-3C2F-4B8E-9F10-2A6C4D8E0103")!
        public static let invitationRowId = UUID(uuidString: "5B1D7E0A-3C2F-4B8E-9F10-2A6C4D8E0104")!
        public static let reviewRowId = UUID(uuidString: "5B1D7E0A-3C2F-4B8E-9F10-2A6C4D8E0105")!
        public static let plainRowId = UUID(uuidString: "5B1D7E0A-3C2F-4B8E-9F10-2A6C4D8E0106")!
        public static let glacierRowId = UUID(uuidString: "5B1D7E0A-3C2F-4B8E-9F10-2A6C4D8E0107")!
        public static let glacierFolderId = UUID(uuidString: "5B1D7E0A-3C2F-4B8E-9F10-2A6C4D8E0004")!

        static let pdfAttachmentId = UUID(uuidString: "5B1D7E0A-3C2F-4B8E-9F10-2A6C4D8E0201")!
        static let imageAttachmentId = UUID(uuidString: "5B1D7E0A-3C2F-4B8E-9F10-2A6C4D8E0202")!
        static let inviteAttachmentId = UUID(uuidString: "5B1D7E0A-3C2F-4B8E-9F10-2A6C4D8E0203")!
        static let reviewAttachmentId = UUID(uuidString: "5B1D7E0A-3C2F-4B8E-9F10-2A6C4D8E0204")!
        static let glacierAttachmentId = UUID(uuidString: "5B1D7E0A-3C2F-4B8E-9F10-2A6C4D8E0205")!
        static let calendarId = UUID(uuidString: "5B1D7E0A-3C2F-4B8E-9F10-2A6C4D8E0301")!
        static let identityId = UUID(uuidString: "5B1D7E0A-3C2F-4B8E-9F10-2A6C4D8E0302")!
        static let eventObjectId = UUID(uuidString: "5B1D7E0A-3C2F-4B8E-9F10-2A6C4D8E0303")!
        static let reviewObjectId = UUID(uuidString: "5B1D7E0A-3C2F-4B8E-9F10-2A6C4D8E0304")!

        /// List order, newest first. The glacier message is deliberately not here -- it lives in
        /// its own folder, not the inbox, so it pages separately (`glacierRowIds` below) rather
        /// than appearing alongside ordinary inbox mail.
        public static let rowIds = [conversationRowId, invitationRowId, newsletterRowId, reviewRowId, plainRowId]
        /// The glacier's own list, paged separately from the ordinary inbox above -- a
        /// screenshot entry scoped to this folder shows only the one glaciered message.
        public static let glacierRowIds = [glacierRowId]
        public static let glacierListSource = ReaderContext.Source.list(
            .folder(accountId: accountId, folderId: glacierFolderId))

        public static let listSource = ReaderContext.Source.list(.folder(accountId: accountId, folderId: inboxId))

        /// One row per adaptive fixture body, in the order of `AppearanceFixtures.all`.
        public static let appearanceRowIds: [UUID] = AppearanceFixtures.all.indices.map { index in
            UUID(uuidString: String(format: "5B1D7E0A-3C2F-4B8E-9F10-2A6C4D8E1%03X", index))!
        }
        static let appearanceFolderId = UUID(uuidString: "5B1D7E0A-3C2F-4B8E-9F10-2A6C4D8E0005")!
        public static let appearanceListSource = ReaderContext.Source.list(
            .folder(accountId: accountId, folderId: appearanceFolderId))

        public static func appearanceContext() -> ReaderContext {
            ReaderContext(source: appearanceListSource, messageId: appearanceRowIds.first ?? conversationRowId)
        }

        public static func context(opening rowId: UUID) -> ReaderContext {
            ReaderContext(source: listSource, messageId: rowId)
        }

        /// A row of a list grouped by conversation: three mails, two of them unread, a reply between them.
        public static let groupedRowId = UUID(uuidString: "5B1D7E0A-3C2F-4B8E-9F10-2A6C4D8E0108")!
        static let groupedReplyId = UUID(uuidString: "5B1D7E0A-3C2F-4B8E-9F10-2A6C4D8E0109")!
        static let groupedFirstId = UUID(uuidString: "5B1D7E0A-3C2F-4B8E-9F10-2A6C4D8E010A")!
        static let groupedFolderId = UUID(uuidString: "5B1D7E0A-3C2F-4B8E-9F10-2A6C4D8E0006")!
        public static let groupedListSource = ReaderContext.Source.list(
            .folder(accountId: accountId, folderId: groupedFolderId))

        public static func groupedContext() -> ReaderContext {
            ReaderContext(source: groupedListSource, messageId: groupedRowId)
        }

        public static func glacierContext() -> ReaderContext {
            ReaderContext(source: glacierListSource, messageId: glacierRowId)
        }

        /// The list the fixture reader pages through.
        @MainActor
        public final class Source: ReaderListSource {
            public let rowIds = ReaderFixtures.rowIds
            public let hasOlder = false
            public let hasNewer = false
            public var readerTitle: String? { "Inbox · \(rowIds.count)" }

            public func loadOlder() async {}
            public func loadNewer() async {}
        }

        @MainActor public static let source = Source()

        /// The glacier's own list, one message, paged separately from `Source` above.
        @MainActor
        public final class GlacierSource: ReaderListSource {
            public let rowIds = ReaderFixtures.glacierRowIds
            public let hasOlder = false
            public let hasNewer = false
            public var readerTitle: String? { "Glacier · \(rowIds.count)" }

            public func loadOlder() async {}
            public func loadNewer() async {}
        }

        @MainActor public static let glacierSource = GlacierSource()

        /// The adaptive fixture bodies' own list, paged separately from `Source` above.
        @MainActor
        public final class AppearanceSource: ReaderListSource {
            public let rowIds = ReaderFixtures.appearanceRowIds
            public let hasOlder = false
            public let hasNewer = false
            public var readerTitle: String? { "Appearance · \(rowIds.count)" }

            public func loadOlder() async {}
            public func loadNewer() async {}
        }

        @MainActor public static let appearanceSource = AppearanceSource()

        /// The list grouped by conversation, one row.
        @MainActor
        public final class GroupedSource: ReaderConversationScopedSource {
            public let rowIds = [ReaderFixtures.groupedRowId]
            public let hasOlder = false
            public let hasNewer = false
            public var readerTitle: String? { "Projects · \(rowIds.count)" }

            public func loadOlder() async {}
            public func loadNewer() async {}
            public func conversationFolderIds(for messageId: UUID) -> [UUID]? { [ReaderFixtures.groupedFolderId] }
        }

        @MainActor public static let groupedSource = GroupedSource()

        /// Registers every fixture route and the fixture list with the reader. Safe to call again.
        @MainActor
        public static func install() {
            ReaderSourceRegistry.shared.register(source, for: listSource)
            ReaderSourceRegistry.shared.register(glacierSource, for: glacierListSource)
            ReaderSourceRegistry.shared.register(appearanceSource, for: appearanceListSource)
            ReaderSourceRegistry.shared.register(groupedSource, for: groupedListSource)
            for (rowId, thread) in threads() {
                MVFixtureURLProtocol.register(method: "GET", path: "/api/messages/\(rowId)/thread") { json(thread) }
                for message in thread.messages {
                    MVFixtureURLProtocol.register(method: "GET", path: "/api/messages/\(message.id)") { json(message) }
                    MVFixtureURLProtocol.register(method: "POST", path: "/api/messages/\(message.id)/action") {
                        json(MessageActionResponse(success: true, action: "ok", messageId: message.id, message: nil))
                    }
                }
            }
            MVFixtureURLProtocol.register(
                method: "POST", path: "/api/accounts/\(accountId)/messages/bulk-action"
            ) { json(BulkActionResponse(success: true, action: "ok", affectedCount: 1)) }
            MVFixtureURLProtocol.register(method: "GET", path: "/api/accounts/\(accountId)/folders") { json(folders) }
            MVFixtureURLProtocol.register(method: "GET", path: "/api/contacts/photo-index") {
                json(ContactPhotoIndexResponse(byEmail: [:]))
            }
            MVFixtureURLProtocol.register(method: "GET", path: "/api/alerts") { json([AlertResponse]()) }
            MVFixtureURLProtocol.register(method: "GET", path: "/api/calendars") { json([calendar]) }
            MVFixtureURLProtocol.register(method: "GET", path: "/api/identities") { json([identity]) }
            MVFixtureURLProtocol.register(method: "GET", path: "/api/calendar/invitations/\(invitationRowId)") {
                json(importedInvitation)
            }
            MVFixtureURLProtocol.register(method: "GET", path: "/api/calendar/invitations/\(reviewRowId)") {
                json(reviewInvitation)
            }
            MVFixtureURLProtocol.register(method: "GET", path: "/api/calendar/events/\(eventObjectId)") { json(event) }
            MVFixtureURLProtocol.register(
                method: "GET", path: "/api/messages/\(conversationRowId)/attachments/\(pdfAttachmentId)"
            ) { Data(minimalPDF.utf8) }
            MVFixtureURLProtocol.register(
                method: "GET", path: "/api/messages/\(glacierRowId)/attachments/\(glacierAttachmentId)"
            ) { Data(minimalPDF.utf8) }
        }

        // MARK: Data

        static let reference = Date(timeIntervalSince1970: 1_789_000_000)

        public static func threads() -> [UUID: ThreadResponse] {
            [
                conversationRowId: ThreadResponse(messages: [earlierMessage, replyMessage]),
                newsletterRowId: ThreadResponse(messages: [newsletterMessage]),
                invitationRowId: ThreadResponse(messages: [invitationMessage]),
                reviewRowId: ThreadResponse(messages: [reviewMessage]),
                plainRowId: ThreadResponse(messages: [plainMessage]),
                glacierRowId: ThreadResponse(messages: [glacierMessage]),
                groupedRowId: ThreadResponse(messages: groupedMessages),
            ].merging(appearanceThreads()) { first, _ in first }
        }

        static func appearanceThreads() -> [UUID: ThreadResponse] {
            var threads: [UUID: ThreadResponse] = [:]
            for (index, fixture) in AppearanceFixtures.all.enumerated() {
                let id = appearanceRowIds[index]
                threads[id] = ThreadResponse(messages: [
                    message(
                        id: id, from: "Appearance Fixtures <fixtures@example.org>", to: ["me@example.org"],
                        subject: fixture.name, html: fixture.bodyHtml, appearance: .adaptive, text: fixture.about,
                        minutesAgo: Double(60 + index), folderId: appearanceFolderId)
                ])
            }
            return threads
        }

        static func message(
            id: UUID, from: String, to: [String], subject: String, html: String?,
            appearance: MVBodyAppearance? = nil, text: String?,
            minutesAgo: Double, isSeen: Bool = true, verdict: VerdictResponse? = nil,
            attachments: [AttachmentSummary] = [], hasBlockedImages: Bool = false, isGlacier: Bool = false,
            originFolderName: String? = nil, folderId: UUID = inboxId, envelopeSender: String? = nil
        ) -> MessageDetail {
            MessageDetail(
                id: id, accountId: accountId, folderId: folderId, threadId: id, subject: subject, fromAddr: from,
                toAddrs: .array(to), receivedAt: reference.addingTimeInterval(-minutesAgo * 60), isSeen: isSeen,
                snippet: text.map { String($0.prefix(120)) } ?? "", messageId: "<\(id)@fixture.invalid>",
                ccAddrs: nil, bccAddrs: nil, replyTo: nil, envelopeSender: envelopeSender, inReplyTo: nil,
                references: nil, bodyText: text,
                bodyHtml: html, bodyAppearance: appearance, sizeBytes: 4096, hasBlockedImages: hasBlockedImages,
                imagesAllowed: false,
                createdAt: reference, isGlacier: isGlacier, originFolderName: originFolderName, tags: [],
                attachments: attachments, verdict: verdict)
        }

        /// The server's own stylesheet at the head of every adapted body: the part all the vendored
        /// `AppearanceFixtures` bodies share, up to its last rule.
        static let serverStylesheetHead: String = {
            let bodies = AppearanceFixtures.all.map(\.bodyHtml)
            guard var shared = bodies.first else { return "" }
            for body in bodies.dropFirst() { shared = String(shared.commonPrefix(with: body)) }
            guard let end = shared.range(of: "}", options: .backwards) else { return "" }
            return String(shared[..<end.upperBound])
        }()

        /// `html` as the server adapts a body that declares no colours of its own: its stylesheet
        /// and wrappers around the content, which stays as written. The reader asks for adaptive
        /// bodies, so these fixtures look the way a current server's mail does in both themes;
        /// the newsletter stays a body as written, the server's answer for a mail it cannot adapt.
        static func adapted(_ html: String) -> String {
            serverStylesheetHead + #"</style><div class="mv-body">"# + html + "</div></div>"
        }

        static let earlierMessage = message(
            id: conversationEarlierId, from: "Alice Martin <alice@example.org>", to: ["me@example.org"],
            subject: "Trip to Lisbon",
            html: adapted("<p>Hi! Shall we book the flights for the second week of October?</p>"),
            appearance: .adaptive, text: "Hi! Shall we book the flights for the second week of October?",
            minutesAgo: 180)

        static let replyMessage = message(
            id: conversationRowId, from: "Bob Keller <bob@example.org>", to: ["alice@example.org", "me@example.org"],
            subject: "Re: Trip to Lisbon",
            html: adapted(
                """
                <p>Yes — the Tuesday flight is cheapest. Itinerary and a photo of the hotel attached.</p>\
                <p>Tickets: <a href="https://example.org/booking">example.org/booking</a></p>\
                <blockquote type="cite"><p>Hi! Shall we book the flights for the second week of October?</p></blockquote>
                """),
            appearance: .adaptive, text: "Yes — the Tuesday flight is cheapest.", minutesAgo: 25, isSeen: false,
            verdict: VerdictResponse(
                id: UUID(uuidString: "5B1D7E0A-3C2F-4B8E-9F10-2A6C4D8E0401")!, messageId: conversationRowId,
                isSpam: false, modelUsed: "fixture-model", reasoning: "A reply within an existing conversation.",
                source: "ai", createdAt: reference),
            attachments: [
                AttachmentSummary(
                    id: pdfAttachmentId, filename: "Itinerary.pdf", contentType: "application/pdf", sizeBytes: 182_000),
                AttachmentSummary(
                    id: imageAttachmentId, filename: "hotel.jpg", contentType: "image/jpeg", sizeBytes: 1_240_000),
            ])

        static let newsletterMessage = message(
            id: newsletterRowId, from: "Weekly Digest <news@digest.example>", to: ["me@example.org"],
            subject: "This week: ten things worth reading",
            html: """
                <style>@media (prefers-color-scheme: dark) { .card { background: #1f2937; color: #f9fafb; } }</style>\
                <table width="600" style="width: 600px; background: #f3f4f6"><tr><td class="card" style="padding: 24px">\
                <h1>Ten things worth reading</h1><p>A fixed-width newsletter, fitted to the page at rest zoom.</p>\
                <p><img src="https://digest.example/banner.png" width="552" height="120" alt="Banner"></p>\
                </td></tr></table>
                """,
            text: "Ten things worth reading", minutesAgo: 300, hasBlockedImages: true)

        static let invitationMessage = message(
            id: invitationRowId, from: "Carla Diaz <carla@example.org>", to: ["me@example.org"],
            subject: "Invitation: Project kickoff",
            html: adapted("<p>Looking forward to kicking this off together.</p>"), appearance: .adaptive,
            text: "Looking forward to kicking this off together.", minutesAgo: 90,
            attachments: [
                AttachmentSummary(
                    id: inviteAttachmentId, filename: "invite.ics", contentType: "text/calendar", sizeBytes: 2_100)
            ])

        static let reviewMessage = message(
            id: reviewRowId, from: "Organizer <organizer@lookalike.example>", to: ["me@example.org"],
            subject: "Cancelled: Project kickoff", html: adapted("<p>This meeting has been cancelled.</p>"),
            appearance: .adaptive, text: "This meeting has been cancelled.", minutesAgo: 400,
            attachments: [
                AttachmentSummary(
                    id: reviewAttachmentId, filename: "cancel.ics", contentType: "text/calendar", sizeBytes: 1_800)
            ])

        static let plainMessage = message(
            id: plainRowId, from: "Dana <dana@example.org>", to: ["me@example.org"], subject: "Notes from today",
            html: nil, text: "Here are the notes:\n\n- ship the reader\n- details at https://example.org/notes\n",
            minutesAgo: 1_500)

        static let glacierMessage = message(
            id: glacierRowId, from: "Finance <billing@example.org>", to: ["me@example.org"],
            subject: "Receipt: annual subscription", html: adapted("<p>Thanks for renewing. Receipt attached.</p>"),
            appearance: .adaptive, text: "Thanks for renewing. Receipt attached.", minutesAgo: 300_000,
            attachments: [
                AttachmentSummary(
                    id: glacierAttachmentId, filename: "receipt.pdf", contentType: "application/pdf",
                    sizeBytes: 96_000)
            ], isGlacier: true, originFolderName: "Archive", folderId: glacierFolderId)

        static let groupedMessages = [
            message(
                id: groupedFirstId, from: "Bob Keller <bob@example.org>", to: ["me@example.org"],
                subject: "Kitchen plans", html: adapted("<p>Here are the measurements of the wall: 3.42 m.</p>"),
                appearance: .adaptive, text: "Here are the measurements of the wall: 3.42 m.", minutesAgo: 400,
                isSeen: false, folderId: groupedFolderId),
            message(
                id: groupedReplyId, from: "Me <me@example.org>", to: ["bob@example.org"], subject: "Re: Kitchen plans",
                html: adapted("<p>Thank you, I will look tonight.</p>"), appearance: .adaptive,
                text: "Thank you, I will look tonight.", minutesAgo: 200, folderId: groupedFolderId),
            message(
                id: groupedRowId, from: "Bob Keller <bob@example.org>", to: ["me@example.org"],
                subject: "Re: Kitchen plans", html: adapted("<p>One more thing: the window opens inwards.</p>"),
                appearance: .adaptive, text: "One more thing: the window opens inwards.", minutesAgo: 20, isSeen: false,
                folderId: groupedFolderId),
        ]

        static let folders = [
            FolderResponse(
                id: inboxId, accountId: accountId, imapName: "INBOX", displayName: "Inbox", specialUse: "inbox",
                mailboxId: nil, backfillTotal: nil, idleStatus: nil, lastSyncedAt: reference, syncError: nil,
                createdAt: reference, unreadCount: 1, totalCount: rowIds.count),
            FolderResponse(
                id: trashId, accountId: accountId, imapName: "Trash", displayName: "Trash", specialUse: "trash",
                mailboxId: nil, backfillTotal: nil, idleStatus: nil, lastSyncedAt: reference, syncError: nil,
                createdAt: reference),
            FolderResponse(
                id: glacierFolderId, accountId: accountId, imapName: "Glacier", displayName: nil, specialUse: nil,
                mailboxId: nil, initialSyncDone: true, backfillTotal: nil, idleStatus: nil, lastSyncedAt: nil,
                syncError: nil, createdAt: nil, totalCount: glacierRowIds.count, kind: "glacier"),
        ]

        static let calendar = MVCalendar(
            id: calendarId, davAccountId: accountId, davAccountName: "Personal", displayName: "Personal",
            color: "#22c55e", colorOverride: nil, isVisible: true, isEnabled: true, readOnly: false,
            identityId: identityId, intake: .importOnly, holdsEvents: true, syncError: nil, initialSyncDone: true,
            totalCount: 12, defaultReminderMinutes: nil, remindersEnabled: nil, resolvedDefaultReminderMinutes: nil)

        static let identity = IdentityResponse(
            id: identityId, accountId: accountId, address: "me@example.org", displayName: "Me", isDefault: true,
            createdAt: reference)

        static let kickoffStart = reference.addingTimeInterval(3 * 86_400)

        static let attendees = [
            EventAttendee(email: "carla@example.org", cn: "Carla Diaz", partstat: .accepted, role: .chair),
            EventAttendee(email: "me@example.org", cn: "Me", partstat: .needsAction, role: .reqParticipant),
            EventAttendee(email: "bob@example.org", cn: "Bob Keller", partstat: .tentative, role: .reqParticipant),
        ]

        static let importedInvitation = Invitation(
            messageId: invitationRowId, method: .request, status: .imported, uid: "kickoff@fixture",
            summary: "Project kickoff",
            dtstart: kickoffStart, dtend: kickoffStart.addingTimeInterval(3_600), allDay: false,
            location: "Room 4.12", organizer: EventOrganizer(email: "carla@example.org", cn: "Carla Diaz"),
            attendees: attendees, ownAddress: "me@example.org", sequence: 0, calendarId: calendarId,
            calendarName: "Personal", objectId: eventObjectId, error: nil, ownReply: nil,
            fromAddr: "carla@example.org")

        static let reviewInvitation = Invitation(
            messageId: reviewRowId, method: .cancel, status: .pendingReview, uid: "kickoff@fixture",
            summary: "Project kickoff", dtstart: kickoffStart, dtend: kickoffStart.addingTimeInterval(3_600),
            allDay: false, location: "Room 4.12",
            organizer: EventOrganizer(email: "carla@example.org", cn: "Carla Diaz"),
            attendees: attendees, ownAddress: "me@example.org", sequence: 1, calendarId: calendarId,
            calendarName: "Personal", objectId: reviewObjectId, error: nil, ownReply: nil,
            fromAddr: "organizer@lookalike.example")

        static let event = EventInstance(
            objectId: eventObjectId, recurrenceId: nil, calendarId: calendarId, uid: "kickoff@fixture",
            summary: "Project kickoff", dtstart: kickoffStart, dtend: kickoffStart.addingTimeInterval(3_600),
            tz: "Europe/Berlin", allDay: false, location: "Room 4.12", description: "Agenda to follow.",
            status: .confirmed, sequence: 0, rrule: nil,
            organizer: EventOrganizer(email: "carla@example.org", cn: "Carla Diaz"), attendees: attendees,
            partstat: .needsAction, isRecurring: false, isException: false, pending: false, syncError: nil,
            ownReply: nil, sourceMessageId: invitationRowId, readOnly: false, transparency: .opaque)

        static let minimalPDF = """
            %PDF-1.4
            1 0 obj << /Type /Catalog /Pages 2 0 R >> endobj
            2 0 obj << /Type /Pages /Kids [3 0 R] /Count 1 >> endobj
            3 0 obj << /Type /Page /Parent 2 0 R /MediaBox [0 0 300 200] >> endobj
            trailer << /Root 1 0 R >>
            %%EOF
            """

        static func json<T: Encodable>(_ value: T) -> Data {
            (try? JSONEncoder.mvDefault.encode(value)) ?? Data("{}".utf8)
        }
    }

#endif
