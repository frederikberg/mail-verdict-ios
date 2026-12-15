import Foundation

// Mirrors mail_verdict/api/assistant_schemas.py: the chips items point at things with, the parts
// several item kinds share, the eleven item kinds, chats and their requests, and the assistant's
// state. Every sentence, label and button in these shapes is written by the server; the app draws
// them and composes none of its own (see `AssistantItem`).

/// A pointer at one real thing, labelled by the server from that thing. `missing` means the thing
/// is gone: drawn greyed, opens nothing.
public struct AssistantChip: ContractModel, Codable, Sendable, Hashable {
    public static let schemaName = "Chip"
    public enum ContractKeys: String, CodingKey, CaseIterable {
        case kind, id, label, detail, missing, accountId = "account_id", folderId = "folder_id",
            collectionId = "collection_id", dav, recurrenceId = "recurrence_id", startsAt = "starts_at",
            endsAt = "ends_at", allDay = "all_day", color, address, date, url
    }
    public typealias CodingKeys = ContractKeys

    public let kind: AssistantChipKind
    /// What it names depends on `kind`: a message, calendar object, contact or order id, a rule's
    /// stage id, a secret's name.
    public let id: String
    public let label: String
    /// A rule chip's sentence; otherwise a second line where the server has one.
    public let detail: String?
    @MVDefaulted<MVDefaultFalse> public var missing: Bool
    public let accountId: UUID?
    public let folderId: UUID?
    public let collectionId: UUID?
    @MVDefaulted<MVDefaultFalse> public var dav: Bool
    public let recurrenceId: String?
    public let startsAt: Date?
    public let endsAt: Date?
    public let allDay: Bool?
    public let color: String?
    public let address: String?
    public let date: Date?
    public let url: String?

    public init(
        kind: AssistantChipKind, id: String, label: String, detail: String? = nil, missing: Bool = false,
        accountId: UUID? = nil, folderId: UUID? = nil, collectionId: UUID? = nil, dav: Bool = false,
        recurrenceId: String? = nil, startsAt: Date? = nil, endsAt: Date? = nil, allDay: Bool? = nil,
        color: String? = nil, address: String? = nil, date: Date? = nil, url: String? = nil
    ) {
        self.kind = kind
        self.id = id
        self.label = label
        self.detail = detail
        self.missing = missing
        self.accountId = accountId
        self.folderId = folderId
        self.collectionId = collectionId
        self.dav = dav
        self.recurrenceId = recurrenceId
        self.startsAt = startsAt
        self.endsAt = endsAt
        self.allDay = allDay
        self.color = color
        self.address = address
        self.date = date
        self.url = url
    }
}

/// A button of an item that waits. Pressing it answers the item with `id` as the decision.
public struct AssistantItemAction: ContractModel, Codable, Sendable, Hashable {
    public static let schemaName = "ItemAction"
    public enum ContractKeys: String, CodingKey, CaseIterable { case id, label, style }
    public typealias CodingKeys = ContractKeys

    public let id: String
    public let label: String
    @MVDefaulted<MVDefaultNeutral<AssistantActionStyle>> public var style: AssistantActionStyle

    public init(id: String, label: String, style: AssistantActionStyle = .secondary) {
        self.id = id
        self.label = label
        self.style = style
    }
}

/// Who answered a waiting item, and how. `device` is the answering sign-in's label.
public struct AssistantItemAnswer: ContractModel, Codable, Sendable, Hashable {
    public static let schemaName = "ItemAnswer"
    public enum ContractKeys: String, CodingKey, CaseIterable { case decision, at, device }
    public typealias CodingKeys = ContractKeys

    public let decision: String
    public let at: Date
    public let device: String?

    public init(decision: String, at: Date, device: String? = nil) {
        self.decision = decision
        self.at = at
        self.device = device
    }
}

/// Something the person should see before they say yes. `text` is what to show.
public struct AssistantItemWarning: ContractModel, Codable, Sendable, Hashable {
    public static let schemaName = "ItemWarning"
    public enum ContractKeys: String, CodingKey, CaseIterable { case code, level, text, stageId = "stage_id" }
    public typealias CodingKeys = ContractKeys

    @MVDefaulted<MVDefaultNeutral<AssistantWarningCode>> public var code: AssistantWarningCode
    @MVDefaulted<MVDefaultNeutral<AssistantWarningLevel>> public var level: AssistantWarningLevel
    public let text: String
    public let stageId: String?

    public init(
        code: AssistantWarningCode = .other, level: AssistantWarningLevel = .caution, text: String,
        stageId: String? = nil
    ) {
        self.code = code
        self.level = level
        self.text = text
        self.stageId = stageId
    }
}

/// A file of a chat message, or of a mail about to be sent (`id` null for a mail's).
public struct AssistantAttachmentInfo: ContractModel, Codable, Sendable, Hashable {
    public static let schemaName = "AttachmentInfo"
    public enum ContractKeys: String, CodingKey, CaseIterable {
        case id, filename, contentType = "content_type", sizeBytes = "size_bytes"
    }
    public typealias CodingKeys = ContractKeys

    public let id: UUID?
    public let filename: String
    public let contentType: String
    public let sizeBytes: Int
}

// MARK: - Item kinds

/// What every item carries. `seq` is its place in the transcript and never changes; `version` is
/// the chat's change counter when the item was last written.
public struct AssistantItemBase: ContractModel, Codable, Sendable, Hashable {
    /// Not a schema of its own: the base class every item kind's schema shares. Checked against
    /// the simplest kind, which carries exactly these fields plus its own.
    public static let schemaName = "SummaryDividerItem"
    public enum ContractKeys: String, CodingKey, CaseIterable {
        case id, chatId = "chat_id", seq, version, runId = "run_id", createdAt = "created_at",
            updatedAt = "updated_at", fallbackText = "fallback_text", kind
    }
    public typealias CodingKeys = ContractKeys

    public let id: UUID
    public let chatId: UUID
    public let seq: Int
    public let version: Int
    public let runId: UUID?
    public let createdAt: Date
    public let updatedAt: Date
    /// Every item has one, in plain words: what an app that does not know the kind draws.
    public let fallbackText: String
    /// Absent only from a server that predates the field; such an item draws as its fallback.
    public let kind: String?

    public init(
        id: UUID, chatId: UUID, seq: Int, version: Int, runId: UUID? = nil, createdAt: Date, updatedAt: Date,
        fallbackText: String, kind: String?
    ) {
        self.id = id
        self.chatId = chatId
        self.seq = seq
        self.version = version
        self.runId = runId
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.fallbackText = fallbackText
        self.kind = kind
    }
}

/// What the person wrote. `chips` is what the chat was opened on, on its first message only.
public struct UserMessageItem: ContractModel, Decodable, Sendable, Hashable {
    public static let schemaName = "UserMessageItem"
    public enum ContractKeys: String, CodingKey, CaseIterable { case text, attachments, chips }
    public typealias CodingKeys = ContractKeys

    public let text: String
    @MVDefaulted<MVDefaultEmptyArray<AssistantAttachmentInfo>> public var attachments: [AssistantAttachmentInfo]
    @MVDefaulted<MVDefaultEmptyArray<AssistantChip>> public var chips: [AssistantChip]
}

/// The assistant's own words: the only text in a chat a model wrote. Restricted Markdown
/// (`AssistantMarkdown`); `[[chip:N]]` stands for `chips[N]`.
public struct AssistantTextItem: ContractModel, Decodable, Sendable, Hashable {
    public static let schemaName = "AssistantTextItem"
    public enum ContractKeys: String, CodingKey, CaseIterable { case text, chips, sources, streaming }
    public typealias CodingKeys = ContractKeys

    public let text: String
    @MVDefaulted<MVDefaultEmptyArray<AssistantChip>> public var chips: [AssistantChip]
    /// What the answer drew on, for the quiet "From 3 mails" line.
    @MVDefaulted<MVDefaultEmptyArray<AssistantChip>> public var sources: [AssistantChip]
    @MVDefaulted<MVDefaultFalse> public var streaming: Bool
}

public struct ActivityStep: ContractModel, Codable, Sendable, Hashable {
    public static let schemaName = "ActivityStep"
    public enum ContractKeys: String, CodingKey, CaseIterable { case id, sentence, state, chips, external, error }
    public typealias CodingKeys = ContractKeys

    public let id: String
    public let sentence: String
    public let state: AssistantActivityState
    @MVDefaulted<MVDefaultEmptyArray<AssistantChip>> public var chips: [AssistantChip]
    /// The step sent something outside the server (a web search, its query in the sentence).
    @MVDefaulted<MVDefaultFalse> public var external: Bool
    /// Why a `failed` step failed, in plain words.
    public let error: String?
}

/// What the assistant is looking at, or looked at: one line, unfolding into its steps.
public struct ActivityItem: ContractModel, Decodable, Sendable, Hashable {
    public static let schemaName = "ActivityItem"
    public enum ContractKeys: String, CodingKey, CaseIterable { case state, summary, steps }
    public typealias CodingKeys = ContractKeys

    public let state: AssistantActivityState
    public let summary: String
    @MVDefaulted<MVDefaultEmptyArray<ActivityStep>> public var steps: [ActivityStep]
}

public struct ReceiptRow: ContractModel, Codable, Sendable, Hashable, Identifiable {
    public static let schemaName = "ReceiptRow"
    public enum ContractKeys: String, CodingKey, CaseIterable {
        case id, icon, sentence, chips, status, at, error, canUndo = "can_undo", undoUntil = "undo_until"
        case callId = "call_id"
    }
    public typealias CodingKeys = ContractKeys

    public let id: UUID
    @MVDefaulted<MVDefaultNeutral<AssistantReceiptIcon>> public var icon: AssistantReceiptIcon
    public let sentence: String
    @MVDefaulted<MVDefaultEmptyArray<AssistantChip>> public var chips: [AssistantChip]
    public let status: AssistantReceiptStatus
    public let at: Date
    public let error: String?
    @MVDefaulted<MVDefaultFalse> public var canUndo: Bool
    /// Where taking it back ends at a known time (a send's undo window): when.
    public let undoUntil: Date?
    /// The assistant's call that made the change; rows sharing it came from one call.
    public let callId: String?

    /// Whether Undo is offered at `now`: the server says it can be taken back and its window, if it
    /// has one, has not closed.
    public func offersUndo(at now: Date) -> Bool {
        guard canUndo else { return false }
        return undoUntil.map { now < $0 } ?? true
    }
}

/// Changes that were made, one row each. Never folded.
public struct ReceiptItem: ContractModel, Decodable, Sendable, Hashable {
    public static let schemaName = "ReceiptItem"
    public enum ContractKeys: String, CodingKey, CaseIterable { case rows }
    public typealias CodingKeys = ContractKeys

    public let rows: [ReceiptRow]
}

/// One field an edit changes; `before` null for a field set for the first time, `after` null for
/// one cleared.
public struct FieldChange: ContractModel, Codable, Sendable, Hashable {
    public static let schemaName = "FieldChange"
    public enum ContractKeys: String, CodingKey, CaseIterable { case label, before, after }
    public typealias CodingKeys = ContractKeys

    public let label: String
    public let before: String?
    public let after: String?
}

public struct ConfirmationRow: ContractModel, Codable, Sendable, Hashable, Identifiable {
    public static let schemaName = "ConfirmationRow"
    public enum ContractKeys: String, CodingKey, CaseIterable {
        case id, sentence, chips, totalCount = "total_count", changes, outcome, outcomeText = "outcome_text"
    }
    public typealias CodingKeys = ContractKeys

    public let id: UUID
    public let sentence: String
    /// The first of `totalCount` things.
    @MVDefaulted<MVDefaultEmptyArray<AssistantChip>> public var chips: [AssistantChip]
    @MVDefaulted<MVDefaultOne> public var totalCount: Int
    @MVDefaulted<MVDefaultEmptyArray<FieldChange>> public var changes: [FieldChange]
    public let outcome: AssistantConfirmationOutcome?
    public let outcomeText: String?
}

/// Changes waiting for a yes.
public struct ConfirmationItem: ContractModel, Decodable, Sendable, Hashable {
    public static let schemaName = "ConfirmationItem"
    public enum ContractKeys: String, CodingKey, CaseIterable {
        case state, title, rows, selectable, warnings, actions, answer, expiresAt = "expires_at"
    }
    public typealias CodingKeys = ContractKeys

    public let state: AssistantWaitingState
    public let title: String
    public let rows: [ConfirmationRow]
    @MVDefaulted<MVDefaultFalse> public var selectable: Bool
    @MVDefaulted<MVDefaultEmptyArray<AssistantItemWarning>> public var warnings: [AssistantItemWarning]
    @MVDefaulted<MVDefaultEmptyArray<AssistantItemAction>> public var actions: [AssistantItemAction]
    public let answer: AssistantItemAnswer?
    public let expiresAt: Date?
}

/// An address mail can be sent from. `identityId` is nil for an account's own address where the
/// account has no sender identity of its own; choosing that one sends without `from_identity_id`.
public struct SendIdentity: ContractModel, Codable, Sendable, Hashable {
    public static let schemaName = "SendIdentity"
    public enum ContractKeys: String, CodingKey, CaseIterable {
        case identityId = "identity_id", accountId = "account_id", address, name
    }
    public typealias CodingKeys = ContractKeys

    public let identityId: UUID?
    public let accountId: UUID
    public let address: String
    public let name: String?
}

/// `known` is false for an address in none of the person's address books that they never wrote to.
public struct SendRecipient: ContractModel, Codable, Sendable, Hashable {
    public static let schemaName = "SendRecipient"
    public enum ContractKeys: String, CodingKey, CaseIterable { case address, name, known }
    public typealias CodingKeys = ContractKeys

    public let address: String
    public let name: String?
    @MVDefaulted<MVDefaultTrue> public var known: Bool
}

/// A mail the assistant wants to send, shown whole before anything leaves. It exists as a draft.
public struct SendPreviewItem: ContractModel, Decodable, Sendable, Hashable {
    public static let schemaName = "SendPreviewItem"
    public enum ContractKeys: String, CodingKey, CaseIterable {
        case state, accountId = "account_id", draftMessageId = "draft_message_id", fromIdentity = "from_identity",
            fromOptions = "from_options", to, cc, bcc, subject, bodyText = "body_text", attachments,
            inReplyTo = "in_reply_to", warnings, actions, answer, expiresAt = "expires_at", outboxId = "outbox_id",
            undoSendUntil = "undo_send_until"
    }
    public typealias CodingKeys = ContractKeys

    public let state: AssistantWaitingState
    public let accountId: UUID
    public let draftMessageId: UUID?
    public let fromIdentity: SendIdentity
    @MVDefaulted<MVDefaultEmptyArray<SendIdentity>> public var fromOptions: [SendIdentity]
    public let to: [SendRecipient]
    @MVDefaulted<MVDefaultEmptyArray<SendRecipient>> public var cc: [SendRecipient]
    @MVDefaulted<MVDefaultEmptyArray<SendRecipient>> public var bcc: [SendRecipient]
    public let subject: String
    public let bodyText: String
    @MVDefaulted<MVDefaultEmptyArray<AssistantAttachmentInfo>> public var attachments: [AssistantAttachmentInfo]
    public let inReplyTo: AssistantChip?
    @MVDefaulted<MVDefaultEmptyArray<AssistantItemWarning>> public var warnings: [AssistantItemWarning]
    @MVDefaulted<MVDefaultEmptyArray<AssistantItemAction>> public var actions: [AssistantItemAction]
    public let answer: AssistantItemAnswer?
    public let expiresAt: Date?
    public let outboxId: UUID?
    public let undoSendUntil: Date?
}

public struct RuleProposalRule: ContractModel, Codable, Sendable, Hashable {
    public static let schemaName = "RuleProposalRule"
    public enum ContractKeys: String, CodingKey, CaseIterable {
        case change, stageId = "stage_id", name, sentenceBefore = "sentence_before",
            sentenceAfter = "sentence_after", textBefore = "text_before", textAfter = "text_after", diff
    }
    public typealias CodingKeys = ContractKeys

    public let change: AssistantRuleChangeKind
    public let stageId: String
    public let name: String
    public let sentenceBefore: String?
    public let sentenceAfter: String?
    public let textBefore: String?
    public let textAfter: String?
    @MVDefaulted<MVDefaultEmptyArray<DiffRow>> public var diff: [DiffRow]
}

/// What the touched rules catch among the newest mails, before and after.
public struct RuleProposalTest: ContractModel, Codable, Sendable, Hashable {
    public static let schemaName = "RuleProposalTest"
    public enum ContractKeys: String, CodingKey, CaseIterable {
        case sampleSize = "sample_size", matchedBefore = "matched_before", matchedAfter = "matched_after",
            examples, catchesOrigin = "catches_origin"
    }
    public typealias CodingKeys = ContractKeys

    public let sampleSize: Int
    public let matchedBefore: Int
    public let matchedAfter: Int
    @MVDefaulted<MVDefaultEmptyArray<AssistantChip>> public var examples: [AssistantChip]
    public let catchesOrigin: Bool?
}

/// A change to the rules, which exists only after Accept.
public struct RuleProposalItem: ContractModel, Decodable, Sendable, Hashable {
    public static let schemaName = "RuleProposalItem"
    public enum ContractKeys: String, CodingKey, CaseIterable {
        case state, title, rules, accounts, test, warnings, actions, answer, expiresAt = "expires_at"
    }
    public typealias CodingKeys = ContractKeys

    public let state: AssistantWaitingState
    public let title: String
    public let rules: [RuleProposalRule]
    @MVDefaulted<MVDefaultEmptyArray<AssistantChip>> public var accounts: [AssistantChip]
    public let test: RuleProposalTest?
    @MVDefaulted<MVDefaultEmptyArray<AssistantItemWarning>> public var warnings: [AssistantItemWarning]
    @MVDefaulted<MVDefaultEmptyArray<AssistantItemAction>> public var actions: [AssistantItemAction]
    public let answer: AssistantItemAnswer?
    public let expiresAt: Date?
}

/// The assistant needs a value only the person has: a masked field and Save.
public struct SecretRequestItem: ContractModel, Decodable, Sendable, Hashable {
    public static let schemaName = "SecretRequestItem"
    public enum ContractKeys: String, CodingKey, CaseIterable {
        case state, prompt, secretName = "secret_name", fieldLabel = "field_label", helpUrl = "help_url",
            helpLabel = "help_label", actions
    }
    public typealias CodingKeys = ContractKeys

    public let state: AssistantWaitingState
    public let prompt: String
    public let secretName: String
    public let fieldLabel: String
    public let helpUrl: String?
    public let helpLabel: String?
    @MVDefaulted<MVDefaultEmptyArray<AssistantItemAction>> public var actions: [AssistantItemAction]
}

public struct ConnectionTestRow: ContractModel, Codable, Sendable, Hashable {
    public static let schemaName = "ConnectionTestRow"
    public enum ContractKeys: String, CodingKey, CaseIterable { case id, label, host, status, text, reason }
    public typealias CodingKeys = ContractKeys

    public let id: AssistantConnectionRowId
    public let label: String
    public let host: String?
    public let status: AssistantConnectionRowStatus
    /// Always what to show; `reason` only classifies a failure.
    public let text: String
    public let reason: String?
}

/// A sign-in test of an account being set up, and its result.
public struct ConnectionTestItem: ContractModel, Decodable, Sendable, Hashable {
    public static let schemaName = "ConnectionTestItem"
    public enum ContractKeys: String, CodingKey, CaseIterable {
        case state, title, rows, account, foldersSynced = "folders_synced", foldersTotal = "folders_total"
    }
    public typealias CodingKeys = ContractKeys

    public let state: AssistantConnectionTestState
    public let title: String
    public let rows: [ConnectionTestRow]
    /// On `passed`: the account that now exists.
    public let account: AssistantChip?
    public let foldersSynced: Int?
    public let foldersTotal: Int?
}

/// Everything above was summarised for the assistant; the person's own view stays complete.
public struct SummaryDividerItem: ContractModel, Decodable, Sendable, Hashable {
    public static let schemaName = "SummaryDividerItem"
    public enum ContractKeys: String, CodingKey, CaseIterable { case text, note, summary }
    public typealias CodingKeys = ContractKeys

    public let text: String
    public let note: String?
    public let summary: String
}

/// A line from the app itself.
public struct NoticeItem: ContractModel, Decodable, Sendable, Hashable {
    public static let schemaName = "NoticeItem"
    public enum ContractKeys: String, CodingKey, CaseIterable { case level, code, text, actions, answer }
    public typealias CodingKeys = ContractKeys

    @MVDefaulted<MVDefaultNeutral<AssistantNoticeLevel>> public var level: AssistantNoticeLevel
    @MVDefaulted<MVDefaultNeutral<AssistantNoticeCode>> public var code: AssistantNoticeCode
    public let text: String
    @MVDefaulted<MVDefaultEmptyArray<AssistantItemAction>> public var actions: [AssistantItemAction]
    public let answer: AssistantItemAnswer?
}

/// One item of a chat's transcript: its shared fields and what its kind carries.
///
/// An item whose `kind` this app does not know decodes as `.unknown` and is drawn as its
/// `fallbackText`; so is a known kind whose body does not decode, so that one malformed item never
/// takes the transcript down with it. Both are the server's own words.
public struct AssistantItem: Decodable, Sendable, Hashable, Identifiable {
    public enum Content: Sendable, Hashable {
        case userMessage(UserMessageItem)
        case assistantText(AssistantTextItem)
        case activity(ActivityItem)
        case receipt(ReceiptItem)
        case confirmation(ConfirmationItem)
        case sendPreview(SendPreviewItem)
        case ruleProposal(RuleProposalItem)
        case secretRequest(SecretRequestItem)
        case connectionTest(ConnectionTestItem)
        case summaryDivider(SummaryDividerItem)
        case notice(NoticeItem)
        case unknown
    }

    /// Every kind this app draws as itself.
    public static let knownKinds: Set<String> = [
        "user_message", "assistant_text", "activity", "receipt", "confirmation", "send_preview", "rule_proposal",
        "secret_request", "connection_test", "summary_divider", "notice",
    ]

    public let base: AssistantItemBase
    public let content: Content

    public var id: UUID { base.id }
    public var seq: Int { base.seq }
    public var version: Int { base.version }

    public init(base: AssistantItemBase, content: Content) {
        self.base = base
        self.content = content
    }

    public init(from decoder: Decoder) throws {
        let base = try AssistantItemBase(from: decoder)
        self.base = base
        self.content = (try? Self.content(kind: base.kind, decoder: decoder)) ?? .unknown
    }

    private static func content(kind: String?, decoder: Decoder) throws -> Content {
        switch kind {
        case "user_message": return .userMessage(try UserMessageItem(from: decoder))
        case "assistant_text": return .assistantText(try AssistantTextItem(from: decoder))
        case "activity": return .activity(try ActivityItem(from: decoder))
        case "receipt": return .receipt(try ReceiptItem(from: decoder))
        case "confirmation": return .confirmation(try ConfirmationItem(from: decoder))
        case "send_preview": return .sendPreview(try SendPreviewItem(from: decoder))
        case "rule_proposal": return .ruleProposal(try RuleProposalItem(from: decoder))
        case "secret_request": return .secretRequest(try SecretRequestItem(from: decoder))
        case "connection_test": return .connectionTest(try ConnectionTestItem(from: decoder))
        case "summary_divider": return .summaryDivider(try SummaryDividerItem(from: decoder))
        case "notice": return .notice(try NoticeItem(from: decoder))
        default: return .unknown
        }
    }

    /// The buttons of an item that waits for the person; empty for every other item, and for a
    /// waiting item once answered.
    public var actions: [AssistantItemAction] {
        switch content {
        case .confirmation(let item): return item.actions
        case .sendPreview(let item): return item.actions
        case .ruleProposal(let item): return item.actions
        case .secretRequest(let item): return item.actions
        case .notice(let item): return item.actions
        default: return []
        }
    }
}

// MARK: - Chats

/// Where a chat was opened from, and on what. The server turns it into the assistant's
/// instruction; the app sends no instruction of its own.
public struct ChatStarter: ContractModel, Codable, Sendable, Hashable {
    public static let schemaName = "ChatStarter"
    public enum ContractKeys: String, CodingKey, CaseIterable {
        case kind, intent, messageId = "message_id", accountId = "account_id", davAccountId = "dav_account_id",
            email, url, username
    }
    public typealias CodingKeys = ContractKeys

    @MVDefaulted<MVDefaultNeutral<AssistantStarterKind>> public var kind: AssistantStarterKind
    public let intent: AssistantMailIntent?
    public let messageId: UUID?
    public let accountId: UUID?
    public let davAccountId: UUID?
    public let email: String?
    public let url: String?
    public let username: String?

    public init(
        kind: AssistantStarterKind = .blank, intent: AssistantMailIntent? = nil, messageId: UUID? = nil,
        accountId: UUID? = nil, davAccountId: UUID? = nil, email: String? = nil, url: String? = nil,
        username: String? = nil
    ) {
        self.kind = kind
        self.intent = intent
        self.messageId = messageId
        self.accountId = accountId
        self.davAccountId = davAccountId
        self.email = email
        self.url = url
        self.username = username
    }

    public static let blank = ChatStarter()

    /// "Ask about this mail".
    public static func askAbout(messageId: UUID) -> ChatStarter {
        ChatStarter(kind: .mail, intent: .ask, messageId: messageId)
    }

    /// One of the reader's assistant entries for the open mail.
    public static func mail(messageId: UUID, intent: AssistantMailIntent) -> ChatStarter {
        ChatStarter(kind: .mail, intent: intent, messageId: messageId)
    }

    /// "Add rule" on an open mail.
    public static func rule(messageId: UUID?) -> ChatStarter {
        ChatStarter(kind: .rule, messageId: messageId)
    }
}

/// A chat as its row in the list.
public struct ChatSummary: ContractModel, Codable, Sendable, Hashable, Identifiable {
    public static let schemaName = "ChatSummary"
    public enum ContractKeys: String, CodingKey, CaseIterable {
        case id, title, titleIsAuto = "title_is_auto", starterKind = "starter_kind", status,
            waitingItemId = "waiting_item_id", preview, version, createdAt = "created_at", updatedAt = "updated_at"
    }
    public typealias CodingKeys = ContractKeys

    public let id: UUID
    public let title: String
    public let titleIsAuto: Bool
    public let starterKind: AssistantStarterKind
    public let status: AssistantChatStatus
    public let waitingItemId: UUID?
    public let preview: String
    /// The chat's item change counter.
    public let version: Int
    public let createdAt: Date
    public let updatedAt: Date

    public init(
        id: UUID, title: String, titleIsAuto: Bool, starterKind: AssistantStarterKind, status: AssistantChatStatus,
        waitingItemId: UUID? = nil, preview: String, version: Int, createdAt: Date, updatedAt: Date
    ) {
        self.id = id
        self.title = title
        self.titleIsAuto = titleIsAuto
        self.starterKind = starterKind
        self.status = status
        self.waitingItemId = waitingItemId
        self.preview = preview
        self.version = version
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

/// A secret of a chat: its name and what became of it. There is no field for a value.
public struct ChatSecret: ContractModel, Codable, Sendable, Hashable, Identifiable {
    public static let schemaName = "ChatSecret"
    public enum ContractKeys: String, CodingKey, CaseIterable {
        case name, state, usedFor = "used_for", createdAt = "created_at", expiresAt = "expires_at"
    }
    public typealias CodingKeys = ContractKeys

    public var id: String { name }
    public let name: String
    public let state: AssistantSecretState
    /// The account it went into once that worked.
    public let usedFor: String?
    public let createdAt: Date
    public let expiresAt: Date
}

/// A chat with what its screen needs beyond the items.
public struct ChatDetail: ContractModel, Decodable, Sendable, Hashable {
    public static let schemaName = "ChatDetail"
    public enum ContractKeys: String, CodingKey, CaseIterable {
        case id, title, titleIsAuto = "title_is_auto", starterKind = "starter_kind", status,
            waitingItemId = "waiting_item_id", preview, version, createdAt = "created_at", updatedAt = "updated_at",
            starter, origin, secrets, contextTokens = "context_tokens", compactAtTokens = "compact_at_tokens"
    }
    public typealias CodingKeys = ContractKeys

    public let id: UUID
    public let title: String
    public let titleIsAuto: Bool
    public let starterKind: AssistantStarterKind
    public let status: AssistantChatStatus
    public let waitingItemId: UUID?
    public let preview: String
    public let version: Int
    public let createdAt: Date
    public let updatedAt: Date
    public let starter: ChatStarter
    /// The chip of what the chat was opened on.
    public let origin: AssistantChip?
    @MVDefaulted<MVDefaultEmptyArray<ChatSecret>> public var secrets: [ChatSecret]
    public let contextTokens: Int?
    public let compactAtTokens: Int

    public var summary: ChatSummary {
        ChatSummary(
            id: id, title: title, titleIsAuto: titleIsAuto, starterKind: starterKind, status: status,
            waitingItemId: waitingItemId, preview: preview, version: version, createdAt: createdAt,
            updatedAt: updatedAt)
    }
}

public struct ChatList: ContractModel, Decodable, Sendable, Hashable {
    public static let schemaName = "ChatList"
    public enum ContractKeys: String, CodingKey, CaseIterable { case chats, nextCursor = "next_cursor" }
    public typealias CodingKeys = ContractKeys

    public let chats: [ChatSummary]
    public let nextCursor: String?
}

/// A secret typed into a key field. Encoded into exactly one request body and never decoded,
/// printed or kept: its descriptions name the secret and hide the value.
public struct SecretInput: Encodable, Sendable, CustomStringConvertible, CustomDebugStringConvertible,
    CustomReflectable
{
    private enum CodingKeys: String, CodingKey { case name, value }

    public let name: String
    private let value: String

    public init(name: String, value: String) {
        self.name = name
        self.value = value
    }

    public var description: String { "SecretInput(\(name))" }
    public var debugDescription: String { description }
    public var customMirror: Mirror { Mirror(self, children: ["name": name]) }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(name, forKey: .name)
        try container.encode(value, forKey: .value)
    }
}

/// The body of `PUT .../secrets/{name}`. The same care as `SecretInput`.
public struct SecretSetRequest: Encodable, Sendable, CustomStringConvertible, CustomDebugStringConvertible,
    CustomReflectable
{
    private enum CodingKeys: String, CodingKey { case value }

    private let value: String

    public init(value: String) { self.value = value }

    public var description: String { "SecretSetRequest" }
    public var debugDescription: String { description }
    public var customMirror: Mirror { Mirror(self, children: [:]) }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(value, forKey: .value)
    }
}

/// Open a chat. With `text` the assistant starts at once; `secrets` are stored before it does.
/// Not a `ContractModel`: it carries `SecretInput`, which is never decoded (the same reason
/// `SecretSetRequest` is not one); `AssistantContractTests` checks its keys by hand.
public struct ChatCreateRequest: Encodable, Sendable {
    public enum CodingKeys: String, CodingKey, CaseIterable {
        case starter, text, secrets, timezone, clientId = "client_id"
    }

    public let starter: ChatStarter
    public let text: String?
    public let secrets: [SecretInput]
    public let timezone: String?
    public let clientId: String?

    public init(
        starter: ChatStarter, text: String? = nil, secrets: [SecretInput] = [], timezone: String?, clientId: String?
    ) {
        self.starter = starter
        self.text = text
        self.secrets = secrets
        self.timezone = timezone
        self.clientId = clientId
    }
}

public struct ChatUpdateRequest: ContractModel, Codable, Sendable, Hashable {
    public static let schemaName = "ChatUpdateRequest"
    public enum ContractKeys: String, CodingKey, CaseIterable { case title }
    public typealias CodingKeys = ContractKeys

    public let title: String

    public init(title: String) { self.title = title }
}

public struct MessageCreateRequest: ContractModel, Codable, Sendable, Hashable {
    public static let schemaName = "MessageCreateRequest"
    public enum ContractKeys: String, CodingKey, CaseIterable {
        case text, attachmentIds = "attachment_ids", timezone, clientId = "client_id"
    }
    public typealias CodingKeys = ContractKeys

    public let text: String
    @MVDefaulted<MVDefaultEmptyArray<UUID>> public var attachmentIds: [UUID]
    public let timezone: String?
    public let clientId: String?

    public init(text: String, attachmentIds: [UUID] = [], timezone: String?, clientId: String?) {
        self.text = text
        self.attachmentIds = attachmentIds
        self.timezone = timezone
        self.clientId = clientId
    }
}

/// The message as its item, and the chat now working on it.
public struct MessageAccepted: ContractModel, Decodable, Sendable {
    public static let schemaName = "MessageAccepted"
    public enum ContractKeys: String, CodingKey, CaseIterable { case chat, item }
    public typealias CodingKeys = ContractKeys

    public let chat: ChatSummary
    public let item: AssistantItem
}

/// Items in transcript order; `version` is the chat's change counter at the time of the read.
public struct ItemsPage: ContractModel, Decodable, Sendable {
    public static let schemaName = "ItemsPage"
    public enum ContractKeys: String, CodingKey, CaseIterable { case items, version, hasMore = "has_more" }
    public typealias CodingKeys = ContractKeys

    public let items: [AssistantItem]
    public let version: Int
    /// Older items exist before the first of `items`.
    @MVDefaulted<MVDefaultFalse> public var hasMore: Bool

    public init(items: [AssistantItem], version: Int, hasMore: Bool) {
        self.items = items
        self.version = version
        self.hasMore = hasMore
    }
}

public struct ItemAnswerRequest: ContractModel, Codable, Sendable, Hashable {
    public static let schemaName = "ItemAnswerRequest"
    public enum ContractKeys: String, CodingKey, CaseIterable {
        case decision, rowIds = "row_ids", fromIdentityId = "from_identity_id"
    }
    public typealias CodingKeys = ContractKeys

    public let decision: String
    public let rowIds: [UUID]?
    public let fromIdentityId: UUID?

    public init(decision: String, rowIds: [UUID]? = nil, fromIdentityId: UUID? = nil) {
        self.decision = decision
        self.rowIds = rowIds
        self.fromIdentityId = fromIdentityId
    }
}

public struct ItemUndoRequest: ContractModel, Codable, Sendable, Hashable {
    public static let schemaName = "ItemUndoRequest"
    public enum ContractKeys: String, CodingKey, CaseIterable { case rowIds = "row_ids" }
    public typealias CodingKeys = ContractKeys

    /// Every row that can be taken back, when nil.
    public let rowIds: [UUID]?

    public init(rowIds: [UUID]?) { self.rowIds = rowIds }
}

// MARK: - Technical details

/// One call behind an item. `result` is shortened by the server; `arguments` is whatever the
/// call was given.
public struct ToolCallDetail: ContractModel, Codable, Sendable, Equatable {
    public static let schemaName = "ToolCallDetail"
    public enum ContractKeys: String, CodingKey, CaseIterable {
        case tool, arguments, result, isError = "is_error", startedAt = "started_at", durationMs = "duration_ms"
    }
    public typealias CodingKeys = ContractKeys

    public let tool: String
    public let arguments: [String: MVAnyJSON]
    public let result: String
    @MVDefaulted<MVDefaultFalse> public var isError: Bool
    public let startedAt: Date
    public let durationMs: Int?
}

/// What "Show technical details" adds to one item: the model behind it, the tokens of that step,
/// and the calls.
public struct ItemDetails: ContractModel, Decodable, Sendable, Equatable {
    public static let schemaName = "ItemDetails"
    public enum ContractKeys: String, CodingKey, CaseIterable {
        case itemId = "item_id", model, inputTokens = "input_tokens", outputTokens = "output_tokens", calls
    }
    public typealias CodingKeys = ContractKeys

    public let itemId: UUID
    public let model: String?
    public let inputTokens: Int?
    public let outputTokens: Int?
    @MVDefaulted<MVDefaultEmptyArray<ToolCallDetail>> public var calls: [ToolCallDetail]
}

// MARK: - Notes

/// What the assistant keeps in mind about the person, as plain text they can read and change.
public struct AssistantNotes: ContractModel, Decodable, Sendable, Hashable {
    public static let schemaName = "AssistantNotes"
    public enum ContractKeys: String, CodingKey, CaseIterable {
        case body, assistantBody = "assistant_body", updatedAt = "updated_at"
    }
    public typealias CodingKeys = ContractKeys

    /// What the person wrote themselves.
    public let body: String
    /// What the assistant wrote down on its own, one line each.
    @MVDefaulted<MVDefaultEmptyString> public var assistantBody: String
    /// Nil until anything was ever written.
    public let updatedAt: Date?

    public init(body: String, assistantBody: String = "", updatedAt: Date?) {
        self.body = body
        self.assistantBody = assistantBody
        self.updatedAt = updatedAt
    }
}

public struct AssistantNotesUpdate: ContractModel, Codable, Sendable, Hashable {
    public static let schemaName = "AssistantNotesUpdate"
    public enum ContractKeys: String, CodingKey, CaseIterable { case body, assistantBody = "assistant_body" }
    public typealias CodingKeys = ContractKeys

    public static let maxLength = 20000

    /// The person's part; nil leaves it as it is.
    public let body: String?
    /// The assistant's part; nil leaves it as it is.
    public let assistantBody: String?

    public init(body: String? = nil, assistantBody: String? = nil) {
        self.body = body
        self.assistantBody = assistantBody
    }
}

// MARK: - The assistant as a whole

public struct AssistantAllowance: ContractModel, Codable, Sendable, Hashable {
    public static let schemaName = "AssistantAllowance"
    public enum ContractKeys: String, CodingKey, CaseIterable {
        case limited, usedFraction = "used_fraction", exhausted, resetsAt = "resets_at", usedEur = "used_eur"
    }
    public typealias CodingKeys = ContractKeys

    /// False while there is nothing to run out of: no limit is set, or the person's own key pays.
    public let limited: Bool
    public let usedFraction: Double
    public let exhausted: Bool
    public let resetsAt: Date
    /// This month's cost of the chats counted against the allowance, in euros, estimated from the
    /// tokens for display only; `nil` when a model used has no price on the server.
    public let usedEur: Double?
}

/// The person's own Anthropic key, never the key itself.
public struct AssistantKeyStatus: ContractModel, Codable, Sendable, Hashable {
    public static let schemaName = "AssistantKeyStatus"
    public enum ContractKeys: String, CodingKey, CaseIterable {
        case configured, hint, usedEur = "used_eur", applies
    }
    public typealias CodingKeys = ContractKeys

    public let configured: Bool
    /// The key's last four characters; `nil` when none is stored, or when it is stored but can no
    /// longer be read.
    public let hint: String?
    /// This month's cost of the chats billed to the key, in euros; `nil` when a model used has no
    /// price on the server.
    public let usedEur: Double?
    /// `false` while the server's assistant runs on a provider that takes no personal key: a stored
    /// key is kept but not used, the allowance applies, and none can be added. An older server
    /// that does not say is Anthropic-only.
    @MVDefaulted<MVDefaultTrue> public var applies: Bool

    public init(configured: Bool, hint: String?, usedEur: Double?, applies: Bool = true) {
        self.configured = configured
        self.hint = hint
        self.usedEur = usedEur
        self.applies = applies
    }
}

/// The body of `PUT /api/me/assistant-key`: the key travels in this request and nowhere else. The
/// same care as `SecretSetRequest`, and not a `ContractModel` for the same reason.
public struct AssistantKeyUpdate: Encodable, Sendable, CustomStringConvertible, CustomDebugStringConvertible,
    CustomReflectable
{
    public enum CodingKeys: String, CodingKey, CaseIterable { case key }

    public static let maxLength = 4096

    private let key: String

    public init(key: String) { self.key = key }

    public var description: String { "AssistantKeyUpdate" }
    public var debugDescription: String { description }
    public var customMirror: Mirror { Mirror(self, children: [:]) }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(key, forKey: .key)
    }
}

/// Why accounts cannot be added or fixed through the assistant although it answers. `text` is the
/// notice to show, written by the server for the person reading it.
public struct AssistantSetupUnavailable: ContractModel, Codable, Sendable, Hashable {
    public static let schemaName = "AssistantSetupUnavailable"
    public enum ContractKeys: String, CodingKey, CaseIterable { case reason, text }
    public typealias CodingKeys = ContractKeys

    public let reason: String
    public let text: String

    public init(reason: String, text: String) {
        self.reason = reason
        self.text = text
    }
}

/// What the app needs before it shows the assistant at all.
public struct AssistantState: ContractModel, Codable, Sendable, Hashable {
    public static let schemaName = "AssistantState"
    public enum ContractKeys: String, CodingKey, CaseIterable {
        case available, unavailableReason = "unavailable_reason", provider, providerNoticePending =
            "provider_notice_pending",
            webLookup = "web_lookup", allowance,
            ownKey = "own_key", waitingChats = "waiting_chats", maxAttachmentBytes = "max_attachment_bytes",
            attachmentContentTypes = "attachment_content_types", setupUnavailable = "setup_unavailable"
    }
    public typealias CodingKeys = ContractKeys

    public let available: Bool
    public let unavailableReason: AssistantUnavailableReason?
    /// The company the person's words and mail go to.
    public let provider: String?
    /// The person has not yet acknowledged `provider`, the one now in use. The server decides it,
    /// so a switch of provider shows the notice again; never re-derived here.
    public let providerNoticePending: Bool
    public let webLookup: Bool
    public let allowance: AssistantAllowance
    public let ownKey: AssistantKeyStatus
    public let waitingChats: Int
    public let maxAttachmentBytes: Int
    public let attachmentContentTypes: [String]
    /// Set when it answers but cannot add or fix accounts: adding one opens the form instead.
    public let setupUnavailable: AssistantSetupUnavailable?
}

// MARK: - Contacts, for a contact chip's sheet

public struct ContactEmailIO: ContractModel, Codable, Sendable, Hashable {
    public static let schemaName = "ContactEmailIO"
    public enum ContractKeys: String, CodingKey, CaseIterable { case email, type }
    public typealias CodingKeys = ContractKeys

    public let email: String
    public let type: String?
}

public struct ContactPhoneIO: ContractModel, Codable, Sendable, Hashable {
    public static let schemaName = "ContactPhoneIO"
    public enum ContractKeys: String, CodingKey, CaseIterable { case number, type }
    public typealias CodingKeys = ContractKeys

    public let number: String
    public let type: String?
}

public struct ContactAddressIO: ContractModel, Codable, Sendable, Hashable {
    public static let schemaName = "ContactAddressIO"
    public enum ContractKeys: String, CodingKey, CaseIterable { case label, text }
    public typealias CodingKeys = ContractKeys

    public let label: String?
    public let text: String
}

/// One contact, read-only: what a contact chip's sheet shows. The photo is not drawn there.
public struct ContactResponse: ContractModel, Decodable, Sendable, Hashable {
    public static let schemaName = "ContactResponse"
    public enum ContractKeys: String, CodingKey, CaseIterable {
        case id, addressbookName = "addressbook_name", summary, emails, organization, title, phones, addresses,
            birthday, urls, notes, categories
    }
    public typealias CodingKeys = ContractKeys

    public let id: UUID
    public let addressbookName: String
    public let summary: String
    public let emails: [ContactEmailIO]
    public let organization: String?
    public let title: String?
    public let phones: [ContactPhoneIO]
    public let addresses: [ContactAddressIO]
    public let birthday: String?
    public let urls: [String]
    public let notes: String?
    public let categories: [String]
}

// MARK: - Live events

/// The `data` of the five assistant events, mirrored from `api-contract/sse-payloads.json`
/// (`AssistantEventTests` checks each against it). Each goes to its user's own stream only.
public enum AssistantEventPayload {
    /// `assistant.chat`: a chat was opened or its row changed.
    public struct Chat: Decodable, Sendable {
        public enum CodingKeys: String, CodingKey, CaseIterable { case chat }
        public let chat: ChatSummary
    }

    /// `assistant.chat_deleted`.
    public struct ChatDeleted: Decodable, Sendable {
        public enum CodingKeys: String, CodingKey, CaseIterable { case chatId = "chat_id" }
        public let chatId: UUID
    }

    /// `assistant.item`: the whole item; replaces what is held for its id unless a higher version
    /// is already held.
    public struct Item: Decodable, Sendable {
        public enum CodingKeys: String, CodingKey, CaseIterable { case chatId = "chat_id", item }
        public let chatId: UUID
        public let item: AssistantItem
    }

    /// `assistant.secrets`: names and states, never values.
    public struct Secrets: Decodable, Sendable {
        public enum CodingKeys: String, CodingKey, CaseIterable { case chatId = "chat_id", secrets }
        public let chatId: UUID
        public let secrets: [ChatSecret]
    }

    /// `assistant.notes`.
    public struct Notes: Decodable, Sendable {
        public enum CodingKeys: String, CodingKey, CaseIterable { case updatedAt = "updated_at" }
        public let updatedAt: Date
    }
}
