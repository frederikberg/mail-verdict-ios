import Foundation

/// Names shared by the notification extension, which writes them, and the app, which reads them
/// back off a delivered or tapped notification.
public enum PushNotificationKeys {
    public static let envelope = "mv"
    public static let blob = "b"

    public static let alertId = "alert_id"
    public static let kind = "kind"
    public static let messageId = "message_id"
    public static let accountId = "account_id"
    public static let url = "url"

    public static let mailKind = "mail"
    /// A chat of the assistant waits for the person's answer; the alert's `url` names the chat.
    public static let assistantWaitingKind = "assistant_waiting"
    /// Carries the Mark as Read action; only a mail alert that names its message gets it.
    public static let mailCategory = "mv.mail"
    public static let markReadAction = "mv.markRead"

    /// An event's reminder, from the server's push or the phone's own copy.
    public static let reminderKind = "reminder"
    /// An invitation mail, notified as an invitation in place of the plain mail alert.
    public static let invitationKind = "invitation"
    /// The phone's own notice that events made here have not reached the server yet.
    public static let calendarQueueKind = "calendar_queue"

    /// The categories registered together with the mail category; their action titles are fixed
    /// by registration, the same on every notification of the category.
    public static let reminderJoinCategory = "mv.reminder.join"
    public static let reminderDirectionsCategory = "mv.reminder.directions"
    public static let reminderCategory = "mv.reminder"
    public static let invitationCategory = "mv.invitation"
    public static let joinAction = "mv.join"
    public static let directionsAction = "mv.directions"
    public static let remindLaterAction = "mv.remindLater"
    public static let acceptAction = "mv.accept"
    public static let declineAction = "mv.decline"

    public static let reminderId = "reminder_id"
    public static let firesAt = "fires_at"
    public static let objectId = "object_id"
    public static let recurrenceId = "recurrence_id"
    public static let uid = "uid"
    public static let summary = "summary"
    public static let start = "start"
    public static let end = "end"
    public static let allDay = "all_day"
    public static let place = "place"
    public static let link = "link"
    /// `change` while the organizer's change by mail waits to be applied; absent otherwise.
    public static let heldChange = "held_change"
    public static let invitation = "invitation"
    /// The day the queue's notice opens the calendar on, `YYYY-MM-DD`.
    public static let day = "day"
}

/// What an alert's envelope carries once opened — the server's `alert_payload`.
public struct PushPayload: Decodable, Sendable, Equatable {
    public let v: Int
    public let alertId: UUID
    public let kind: String
    /// Always present, empty when the alert has none. For a mail alert this is the subject; for a
    /// reminder, the event's title.
    public let title: String
    /// For a mail alert, the sender.
    public let body: String?
    public let accountId: UUID?
    public let messageId: UUID?
    public let folderId: UUID?
    public let url: String?
    /// The icon badge for this device, computed by the server against this device's own scope.
    public let badge: Int
    /// Alerts dismissed elsewhere recently, whose banners should be withdrawn if still showing.
    public let resolved: [UUID]
    /// Reminder firings dismissed elsewhere, which the server lists after the alert ids: the
    /// phone's own copy of exactly that firing is withdrawn, pending or shown.
    public let resolvedReminderIds: [String]

    // A reminder's and an invitation's keys, absent from every other kind.
    public let objectId: String?
    public let recurrenceId: String?
    public let uid: String?
    public let reminderId: String?
    public let firesAt: Date?
    public let start: Date?
    public let end: Date?
    public let allDay: Bool?
    public let place: String?
    public let link: String?
    /// `change` on a reminder whose event the organizer changed by mail, not applied yet.
    public let heldChange: String?
    /// `new`, `change` or `cancellation`.
    public let invitation: String?
    public let organizer: String?
    public let summary: String?
    public let overlap: String?

    enum CodingKeys: String, CodingKey {
        case v, alertId = "alert_id", kind, title, body, accountId = "account_id",
            messageId = "message_id", folderId = "folder_id", url, badge, resolved,
            objectId = "object_id", recurrenceId = "recurrence_id", uid, reminderId = "reminder_id",
            firesAt = "fires_at", start, end, allDay = "all_day", place, link, heldChange = "held_change", invitation,
            organizer, summary,
            overlap
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        v = try container.decode(Int.self, forKey: .v)
        alertId = try container.decode(UUID.self, forKey: .alertId)
        kind = try container.decode(String.self, forKey: .kind)
        title = try container.decode(String.self, forKey: .title)
        body = try container.decodeIfPresent(String.self, forKey: .body)
        accountId = try container.decodeIfPresent(UUID.self, forKey: .accountId)
        messageId = try container.decodeIfPresent(UUID.self, forKey: .messageId)
        folderId = try container.decodeIfPresent(UUID.self, forKey: .folderId)
        url = try container.decodeIfPresent(String.self, forKey: .url)
        badge = try container.decode(Int.self, forKey: .badge)
        // Alert ids and reminder ids share one list; a reminder id never parses as a UUID.
        let names = try container.decodeIfPresent([String].self, forKey: .resolved) ?? []
        resolved = names.compactMap(UUID.init(uuidString:))
        resolvedReminderIds = names.filter { UUID(uuidString: $0) == nil }

        objectId = try container.decodeIfPresent(String.self, forKey: .objectId)?.lowercased()
        recurrenceId = try container.decodeIfPresent(String.self, forKey: .recurrenceId)
        uid = try container.decodeIfPresent(String.self, forKey: .uid)
        reminderId = try container.decodeIfPresent(String.self, forKey: .reminderId)
        firesAt = try container.decodeIfPresent(String.self, forKey: .firesAt).flatMap(PushWireDate.parse)
        start = try container.decodeIfPresent(String.self, forKey: .start).flatMap(PushWireDate.parse)
        end = try container.decodeIfPresent(String.self, forKey: .end).flatMap(PushWireDate.parse)
        allDay = try container.decodeIfPresent(Bool.self, forKey: .allDay)
        place = try container.decodeIfPresent(String.self, forKey: .place)
        link = try container.decodeIfPresent(String.self, forKey: .link)
        heldChange = try container.decodeIfPresent(String.self, forKey: .heldChange)
        invitation = try container.decodeIfPresent(String.self, forKey: .invitation)
        organizer = try container.decodeIfPresent(String.self, forKey: .organizer)
        summary = try container.decodeIfPresent(String.self, forKey: .summary)
        overlap = try container.decodeIfPresent(String.self, forKey: .overlap)
    }

    /// A reminder's push, when it carries everything its banner is written from.
    public var reminder: ReminderFacts? {
        guard kind == PushNotificationKeys.reminderKind, let reminderId, let firesAt, let start, let end else {
            return nil
        }
        return ReminderFacts(
            reminderId: reminderId, firesAt: firesAt, objectId: objectId, recurrenceId: recurrenceId, uid: uid,
            summary: title, start: start, end: end, allDay: allDay ?? false, place: place, link: link,
            heldChange: heldChange == "change")
    }

    /// An invitation's push, when its kind is one this build knows.
    public var invitationFacts: InvitationFacts? {
        guard kind == PushNotificationKeys.invitationKind, let kindValue = invitation.flatMap(InvitationFacts.Kind.init)
        else { return nil }
        return InvitationFacts(
            kind: kindValue, organizer: organizer, summary: summary ?? "", start: start, end: end,
            allDay: allDay ?? false, overlap: overlap, objectId: objectId, recurrenceId: recurrenceId)
    }
}

/// The notification the extension shows for an opened payload.
public struct PushBanner: Sendable, Equatable {
    public let title: String
    public let body: String
    public let threadIdentifier: String?
    public let categoryIdentifier: String?
    public let badge: Int
    public let userInfo: [String: String]
    /// How a calendar banner may interrupt; `nil` leaves the push's own level, as every other kind
    /// does.
    public let interruption: PushInterruption?

    /// - Parameters:
    ///   - clock: The phone's zone and clock style, for the times a calendar banner names.
    ///   - now: When the banner is shown; a reminder shown after its event started says so.
    public init(payload: PushPayload, clock: PushBannerClock = .current(), now: Date = Date()) {
        var info = [
            PushNotificationKeys.alertId: payload.alertId.uuidString.lowercased(),
            PushNotificationKeys.kind: payload.kind,
        ]
        info[PushNotificationKeys.messageId] = payload.messageId?.uuidString.lowercased()
        info[PushNotificationKeys.accountId] = payload.accountId?.uuidString.lowercased()
        info[PushNotificationKeys.url] = payload.url
        threadIdentifier = payload.accountId?.uuidString.lowercased()
        badge = payload.badge

        if payload.kind == PushNotificationKeys.mailKind {
            // Reads like Mail's own banner: who it is from, then what it is about.
            title = payload.body.map(Self.senderName).flatMap { $0.isEmpty ? nil : $0 } ?? "New Mail"
            body = payload.title.isEmpty ? "(no subject)" : payload.title
            categoryIdentifier = payload.messageId == nil ? nil : PushNotificationKeys.mailCategory
            interruption = nil
        } else if let reminder = payload.reminder {
            // The same words the phone's own copy was scheduled with.
            title = reminder.title
            body = reminder.body(shownAt: now, clock: clock)
            categoryIdentifier = reminder.categoryIdentifier
            interruption = reminder.interruption(shownAt: now)
            info.merge(reminder.userInfo) { _, own in own }
        } else if let invitation = payload.invitationFacts {
            title = invitation.title
            body = invitation.body(now: now, clock: clock)
            categoryIdentifier = invitation.categoryIdentifier
            interruption = .active
            info[PushNotificationKeys.invitation] = invitation.kind.rawValue
            info[PushNotificationKeys.objectId] = invitation.objectId
            info[PushNotificationKeys.recurrenceId] = invitation.recurrenceId
            info[PushNotificationKeys.start] = invitation.start.map(PushWireDate.string)
            info[PushNotificationKeys.allDay] = invitation.allDay ? "true" : "false"
        } else {
            title = payload.title.isEmpty ? "MailVerdict" : payload.title
            body = payload.body ?? ""
            categoryIdentifier = nil
            interruption = nil
        }
        userInfo = info
    }

    /// `Anna Schmidt <anna@example.com>` → `Anna Schmidt`; a bare address stays as it is. A banner
    /// has one line for the sender, and the address is what pushes the name off it.
    static func senderName(_ from: String) -> String {
        let trimmed = from.trimmingCharacters(in: .whitespaces)
        guard trimmed.hasSuffix(">"), let open = trimmed.lastIndex(of: "<") else { return trimmed }
        let name = trimmed[..<open].trimmingCharacters(in: .whitespaces)
            .trimmingCharacters(in: CharacterSet(charactersIn: "\""))
        if name.isEmpty {
            return String(trimmed[trimmed.index(after: open)..<trimmed.index(before: trimmed.endIndex)])
        }
        return name
    }
}

/// A notification currently in Notification Center, reduced to what clearing needs.
public struct DeliveredNotification: Sendable, Equatable {
    public let identifier: String
    public let alertId: UUID?

    public init(identifier: String, alertId: UUID?) {
        self.identifier = identifier
        self.alertId = alertId
    }

    /// Falls back to the request identifier when the extension never added an alert id — a push
    /// whose blob did not open still shows, and the server sends the alert id as its APNs collapse
    /// id, which becomes that identifier.
    public init(identifier: String, userInfo: [AnyHashable: Any]) {
        self.identifier = identifier
        let stored = (userInfo[PushNotificationKeys.alertId] as? String).flatMap(UUID.init(uuidString:))
        self.alertId = stored ?? UUID(uuidString: identifier)
    }
}

public enum PushClearing {
    /// Identifiers of delivered notifications whose alert `isStale` reports as gone. One with no
    /// recognisable alert id is left alone: nothing says which alert it was.
    public static func identifiersToRemove(
        from delivered: [DeliveredNotification], isStale: (UUID) -> Bool
    ) -> [String] {
        delivered.compactMap { notification in
            guard let alertId = notification.alertId, isStale(alertId) else { return nil }
            return notification.identifier
        }
    }
}
