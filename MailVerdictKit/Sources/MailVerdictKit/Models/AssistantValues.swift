import Foundation

// The closed-but-growing string sets of the assistant's wire shapes
// (mail_verdict/api/assistant_schemas.py). Each names the values this app draws; anything else
// decodes and is drawn as `neutral`.

public struct AssistantChipKind: MVOpenString {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    /// A chip of a kind this app does not know: drawn as its label, opens nothing.
    public static let neutral = Self(rawValue: "")
    public static let mail = Self(rawValue: "mail")
    public static let thread = Self(rawValue: "thread")
    public static let event = Self(rawValue: "event")
    public static let contact = Self(rawValue: "contact")
    public static let order = Self(rawValue: "order")
    public static let rule = Self(rawValue: "rule")
    public static let folder = Self(rawValue: "folder")
    public static let account = Self(rawValue: "account")
    public static let calendar = Self(rawValue: "calendar")
    public static let addressbook = Self(rawValue: "addressbook")
    public static let secret = Self(rawValue: "secret")
    public static let link = Self(rawValue: "link")
}

public struct AssistantActionStyle: MVOpenString {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public static let neutral = secondary
    public static let primary = Self(rawValue: "primary")
    public static let secondary = Self(rawValue: "secondary")
    public static let destructive = Self(rawValue: "destructive")
}

public struct AssistantWarningLevel: MVOpenString {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public static let neutral = caution
    public static let caution = Self(rawValue: "caution")
    public static let danger = Self(rawValue: "danger")
}

public struct AssistantWarningCode: MVOpenString {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public static let neutral = other
    public static let permanentDelete = Self(rawValue: "permanent_delete")
    public static let webhook = Self(rawValue: "webhook")
    public static let notify = Self(rawValue: "notify")
    public static let pipelineEffect = Self(rawValue: "pipeline_effect")
    public static let tooBroad = Self(rawValue: "too_broad")
    public static let shadowed = Self(rawValue: "shadowed")
    public static let missesOrigin = Self(rawValue: "misses_origin")
    public static let unknownRecipient = Self(rawValue: "unknown_recipient")
    public static let guestsNotified = Self(rawValue: "guests_notified")
    public static let other = Self(rawValue: "other")
}

/// `ActivityItem.state` and `ActivityStep.state`.
public struct AssistantActivityState: MVOpenString {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public static let neutral = done
    public static let running = Self(rawValue: "running")
    public static let done = Self(rawValue: "done")
    public static let stopped = Self(rawValue: "stopped")
    public static let failed = Self(rawValue: "failed")
}

public struct AssistantReceiptIcon: MVOpenString {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public static let neutral = other
    public static let move = Self(rawValue: "move")
    public static let flag = Self(rawValue: "flag")
    public static let tag = Self(rawValue: "tag")
    public static let read = Self(rawValue: "read")
    public static let draft = Self(rawValue: "draft")
    public static let send = Self(rawValue: "send")
    public static let folder = Self(rawValue: "folder")
    public static let event = Self(rawValue: "event")
    public static let contact = Self(rawValue: "contact")
    public static let order = Self(rawValue: "order")
    public static let rule = Self(rawValue: "rule")
    public static let note = Self(rawValue: "note")
    public static let account = Self(rawValue: "account")
    public static let setting = Self(rawValue: "setting")
    public static let spam = Self(rawValue: "spam")
    public static let delete = Self(rawValue: "delete")
    public static let other = Self(rawValue: "other")
}

public struct AssistantReceiptStatus: MVOpenString {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public static let neutral = ok
    public static let ok = Self(rawValue: "ok")
    public static let failed = Self(rawValue: "failed")
    public static let undone = Self(rawValue: "undone")
}

public struct AssistantConfirmationOutcome: MVOpenString {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public static let neutral = Self(rawValue: "")
    public static let done = Self(rawValue: "done")
    public static let declined = Self(rawValue: "declined")
    public static let skipped = Self(rawValue: "skipped")
    public static let failed = Self(rawValue: "failed")
}

/// The state of an item that waits for the person: a confirmation, a send preview, a rule
/// proposal, a secret request. One type for all four: each uses its own subset, and `open` is the
/// only one with buttons.
public struct AssistantWaitingState: MVOpenString {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    /// Not open: no buttons, nothing to do.
    public static let neutral = Self(rawValue: "")
    public static let open = Self(rawValue: "open")
    public static let approved = Self(rawValue: "approved")
    public static let partlyApproved = Self(rawValue: "partly_approved")
    public static let declined = Self(rawValue: "declined")
    public static let expired = Self(rawValue: "expired")
    public static let sent = Self(rawValue: "sent")
    public static let keptAsDraft = Self(rawValue: "kept_as_draft")
    public static let editing = Self(rawValue: "editing")
    public static let accepted = Self(rawValue: "accepted")
    public static let replaced = Self(rawValue: "replaced")
    public static let stale = Self(rawValue: "stale")
    public static let filled = Self(rawValue: "filled")
    public static let cancelled = Self(rawValue: "cancelled")
}

public struct AssistantRuleChangeKind: MVOpenString {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public static let neutral = changed
    public static let added = Self(rawValue: "added")
    public static let changed = Self(rawValue: "changed")
    public static let moved = Self(rawValue: "moved")
    public static let removed = Self(rawValue: "removed")
}

/// `ConnectionTestRow.id`.
public struct AssistantConnectionRowId: MVOpenString {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public static let neutral = Self(rawValue: "")
    public static let incoming = Self(rawValue: "incoming")
    public static let outgoing = Self(rawValue: "outgoing")
    public static let server = Self(rawValue: "server")
    public static let folders = Self(rawValue: "folders")
}

public struct AssistantConnectionRowStatus: MVOpenString {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public static let neutral = unchecked
    public static let pending = Self(rawValue: "pending")
    public static let ok = Self(rawValue: "ok")
    public static let failed = Self(rawValue: "failed")
    public static let unchecked = Self(rawValue: "unchecked")
}

/// `ConnectionTestItem.state`.
public struct AssistantConnectionTestState: MVOpenString {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public static let neutral = running
    public static let running = Self(rawValue: "running")
    public static let passed = Self(rawValue: "passed")
    public static let failed = Self(rawValue: "failed")
}

public struct AssistantNoticeLevel: MVOpenString {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public static let neutral = info
    public static let info = Self(rawValue: "info")
    public static let warning = Self(rawValue: "warning")
    public static let error = Self(rawValue: "error")
}

public struct AssistantNoticeCode: MVOpenString {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public static let neutral = other
    public static let stopped = Self(rawValue: "stopped")
    public static let stepLimit = Self(rawValue: "step_limit")
    public static let allowanceLow = Self(rawValue: "allowance_low")
    public static let allowanceExhausted = Self(rawValue: "allowance_exhausted")
    public static let unavailable = Self(rawValue: "unavailable")
    public static let failed = Self(rawValue: "failed")
    public static let expired = Self(rawValue: "expired")
    public static let secretInMessage = Self(rawValue: "secret_in_message")
    public static let providerNotice = Self(rawValue: "provider_notice")
    public static let other = Self(rawValue: "other")
}

/// How a chat was opened, which also picks its icon in the chat list.
public struct AssistantStarterKind: MVOpenString {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public static let neutral = blank
    public static let blank = Self(rawValue: "blank")
    public static let mail = Self(rawValue: "mail")
    public static let rule = Self(rawValue: "rule")
    public static let setupMail = Self(rawValue: "setup_mail")
    public static let setupDav = Self(rawValue: "setup_dav")
    public static let fixAccount = Self(rawValue: "fix_account")
}

public struct AssistantMailIntent: MVOpenString {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public static let neutral = ask
    public static let ask = Self(rawValue: "ask")
    public static let summarise = Self(rawValue: "summarise")
    public static let draftReply = Self(rawValue: "draft_reply")
    public static let addToCalendar = Self(rawValue: "add_to_calendar")
    public static let addToContacts = Self(rawValue: "add_to_contacts")
}

public struct AssistantChatStatus: MVOpenString {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public static let neutral = idle
    public static let idle = Self(rawValue: "idle")
    public static let running = Self(rawValue: "running")
    public static let waiting = Self(rawValue: "waiting")
    public static let failed = Self(rawValue: "failed")
}

public struct AssistantSecretState: MVOpenString {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public static let neutral = Self(rawValue: "")
    public static let set = Self(rawValue: "set")
    public static let used = Self(rawValue: "used")
    public static let expired = Self(rawValue: "expired")
    public static let removed = Self(rawValue: "removed")
    /// A server turned the value down at sign-in; it is gone, and saving under the same name
    /// replaces it.
    public static let refused = Self(rawValue: "refused")
}

public struct AssistantUnavailableReason: MVOpenString {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public static let neutral = Self(rawValue: "")
    public static let noProviderKey = Self(rawValue: "no_provider_key")
    public static let providerUnsupported = Self(rawValue: "provider_unsupported")
    public static let disabledForUser = Self(rawValue: "disabled_for_user")
    /// The person's own key is stored but can no longer be read on the server.
    public static let ownKeyUnreadable = Self(rawValue: "own_key_unreadable")
}
