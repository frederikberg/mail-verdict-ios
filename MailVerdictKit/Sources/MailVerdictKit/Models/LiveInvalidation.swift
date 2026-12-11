import Foundation

/// What one SSE record means for the app's stores — never what a store should *do* about it; the
/// effect (a bounded window refresh, a badge recompute, a toast) for each case below is a store's
/// own job, not this type's.
public enum MVLiveInvalidation: Sendable, Equatable {
    /// Every store refetches; a list store does a bounded window refresh rather than starting
    /// over, to never lose scroll position.
    case resync
    case mailNew(accountId: UUID?, folderId: UUID?, messageId: UUID?)
    case mailUpdated(accountId: UUID?, folderId: UUID?, messageId: UUID?, changed: [String])
    case mailDeleted(accountId: UUID?, folderId: UUID?, messageId: UUID?)
    case verdictIssued(accountId: UUID?, messageId: UUID?, isSpam: Bool?)
    case folderSynced(accountId: UUID?, folderId: UUID?)
    case foldersChanged
    case alertsChanged
    case notificationsChanged
    case accountsChanged
    case outboxUpdated(MVOutboxEventPayload)
    case settingsChanged(category: String?)
    case identitiesChanged(accountId: UUID?)
    /// `order.updated` -- `orderId` names which order; `change` is `"created"`, `"updated"` or
    /// `"deleted"` (the register spans accounts, so this is broadcast on every account's ring).
    case orderChanged(orderId: UUID?, change: String?)
    /// `outbox.updated` carrying `itip: "reply"`, or `calendar.object` — the reader's invitation
    /// card and its event-details sheet are what this refreshes, never a mail toast or list
    /// refresh.
    case invitationOrEventChanged
    /// `access_key.changed` -- one of the user's access keys was attached, changed, signed out or
    /// removed.
    case accessKeysChanged
    /// `assistant.chat`: a chat was opened or its row changed (title, status, preview).
    case assistantChat(ChatSummary)
    case assistantChatDeleted(UUID)
    /// `assistant.item`: an item of a chat was added or changed, whole.
    case assistantItem(chatId: UUID, item: AssistantItem)
    /// `assistant.secrets`: the names and states of a chat's secrets.
    case assistantSecrets(chatId: UUID, secrets: [ChatSecret])
    /// `assistant.notes`: the notes the assistant keeps about the person changed.
    case assistantNotes
    /// An assistant event whose payload did not decode: whoever shows that chat (or, without a
    /// chat id, every chat) reads again rather than missing the change.
    case assistantStale(chatId: UUID?)
    /// Every event name this app has no effect for — `pipeline.*`, and every `calendar.*` /
    /// `contact.*` besides `calendar.object`. Carrying the name rather than discarding it keeps
    /// this a decision a test can see, not a silent drop.
    case ignored(SSEEventName)
    /// An event name the vendored snapshot does not know about yet — never thrown away, the same
    /// reasoning as `.ignored`, but distinguished because it means the contract has drifted
    /// rather than that this app chose not to act.
    case unknown(String)
}

extension MVLiveInvalidation {
    /// Columns of a message whose change moves no folder count: flags other than read, labels, and
    /// the server's own bookkeeping.
    private static let messageColumnsWithoutCountEffect: Set<String> = [
        "is_flagged", "is_answered", "keywords", "imap_uid",
    ]

    /// Whether a `mail.updated` carrying these changed columns can have moved a folder's unread or
    /// total count. An empty list names nothing and is assumed to.
    public static func messageUpdateMovesCounts(changed: [String]) -> Bool {
        changed.isEmpty || !changed.allSatisfy(messageColumnsWithoutCountEffect.contains)
    }
}

/// `outbox.updated`'s own payload — mirrored by hand against `server.py::_outbox_event_payload`,
/// since SSE payload shapes are untyped dicts server-side.
public struct MVOutboxEventPayload: Sendable, Equatable {
    public let id: UUID?
    public let changed: [String]
    public let status: String?
    public let kind: String?
    /// `"reply"` when this row is a calendar RSVP rather than a mail send — not sent by every
    /// server yet; see `LiveEventHub`'s own mapping note.
    public let itip: String?

    public init(id: UUID?, changed: [String] = [], status: String? = nil, kind: String? = nil, itip: String? = nil) {
        self.id = id
        self.changed = changed
        self.status = status
        self.kind = kind
        self.itip = itip
    }
}
