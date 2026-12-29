import Foundation

/// Where the Options set is being shown — the row short-swipe sheet, the row long-press context
/// menu, or the reader's own Options button menu.
public enum MVMessageActionSurface: Sendable, Equatable {
    case swipeSheet
    case contextMenu
    case readerOptionsMenu
}

public enum MVMessageActionSource: Sendable, Equatable {
    case list
    case reader
    case search
    case spamReview
    case order
}

/// The verdict fields the Verdict action group needs — `nil` on `MVMessageContext.verdict` means
/// the message carries no verdict at all, which is what makes the whole group absent.
public struct MVMessageVerdictContext: Sendable, Equatable {
    public let isSpam: Bool
    public let modelUsed: String?

    public init(isSpam: Bool, modelUsed: String?) {
        self.isSpam = isSpam
        self.modelUsed = modelUsed
    }
}

/// The scheme state of the open message's body, for the reader's per-message switch.
public enum MVMessageSchemeContext: Sendable, Equatable {
    /// Plain text, or no body the reader draws: nothing to switch.
    case none
    /// An adaptive body showing in this scheme: the switch offers the other one.
    case adaptive(MVCanvas)
    /// An HTML body the server sent as written although the reader asked for an adaptive one, in
    /// a theme that would otherwise darken it: why this one mail is white.
    case originalOnly
}

/// Everything `MessageActionSet.actions(for:)` needs to decide which actions apply — deliberately
/// just state, no identifiers: the caller already knows which message this is about, and building
/// the request (and resolving "the thread's latest message" in threaded mode) is `MailActionService`'s
/// job, not this type's.
public struct MVMessageContext: Sendable, Equatable {
    public let surface: MVMessageActionSurface
    public let source: MVMessageActionSource
    public let isRead: Bool
    public let isStarred: Bool
    public let isInTrash: Bool
    public let isInJunk: Bool
    /// In the account's glacier -- no longer on the mail server. Spam rulings are not yet
    /// supported against a glaciered message (see MessageActionSet.actions(for:)); everything
    /// else (read/star, move, delete forever) works the same as on a live message.
    public let isInGlacier: Bool
    public let verdict: MVMessageVerdictContext?
    public let hasBlockedImages: Bool
    /// What the per-message switch acts on.
    public let scheme: MVMessageSchemeContext
    /// The calendar and contacts areas are reachable, so the reader offers what leads into them.
    public let offersCalendarAndContacts: Bool
    /// "New event from this mail" has a quick sheet to open.
    public let offersNewEvent: Bool
    public let isInArchive: Bool
    /// How many mails of the open conversation lie in the open mail's folder, itself included. Every
    /// other action in the reader is for the open mail alone.
    public let mailsInConversation: Int

    public init(
        surface: MVMessageActionSurface, source: MVMessageActionSource, isRead: Bool,
        isStarred: Bool, isInTrash: Bool, isInJunk: Bool, isInGlacier: Bool = false,
        verdict: MVMessageVerdictContext? = nil, hasBlockedImages: Bool = false,
        scheme: MVMessageSchemeContext = .none, offersCalendarAndContacts: Bool = false, offersNewEvent: Bool = false,
        isInArchive: Bool = false, mailsInConversation: Int = 1
    ) {
        self.surface = surface
        self.source = source
        self.isRead = isRead
        self.isStarred = isStarred
        self.isInTrash = isInTrash
        self.isInJunk = isInJunk
        self.isInGlacier = isInGlacier
        self.verdict = verdict
        self.hasBlockedImages = hasBlockedImages
        self.scheme = scheme
        self.offersCalendarAndContacts = offersCalendarAndContacts
        self.offersNewEvent = offersNewEvent
        self.isInArchive = isInArchive
        self.mailsInConversation = mailsInConversation
    }
}

/// One Options action — the UI layer owns its label and SF Symbol (`Theme/MVSymbols.swift`);
/// this is only ever the decision of which apply.
public enum MVMessageUIAction: Sendable, Equatable {
    case reply
    case replyAll
    case forward
    case notSpam
    case spam
    case markRead
    case markUnread
    case star
    case unstar
    case moveTo
    case moveToJunk
    case notJunk
    case archive
    case findInMessage
    case loadImagesOnce
    case alwaysLoadFromSender
    case alwaysLoadFromDomain
    /// The per-message switch, named for what it does: an adaptive body in its dark drawing goes
    /// back to the sender's own colours, any other goes dark.
    case showOriginalColours
    case showInDark
    /// Not a control: stands where the switch would be for a mail that can only be shown as
    /// written (`MVMessageSchemeContext.originalOnly`).
    case originalColoursOnly
    case shareMessageFile
    /// Opens an assistant chat about the open mail.
    case askAboutMail
    /// Open an assistant chat that starts at once on the open mail: its summary, a reply drafted,
    /// what it describes added to the calendar.
    case summariseMail
    case draftReplyWithAssistant
    case addToCalendarWithAssistant
    /// A chat that reads the open mail's signature and proposes its sender as a contact.
    case addToContactsWithAssistant
    /// The quick sheet with the subject as the title, the mail remembered as the event's source.
    case newEventFromMail
    /// Opens an assistant chat about a rule for mail like the open one.
    case addRule
    case showInFolder
    case delete
    case deleteForever
    /// Take every mail of the open conversation out of the open mail's folder.
    case archiveConversation
    case deleteConversation
}

public struct MVMessageActionGroup: Sendable, Equatable {
    public enum Kind: Sendable, Equatable {
        case respond, verdict, state, conversation, tools, destructive
    }

    public let kind: Kind
    public let actions: [MVMessageUIAction]

    public init(kind: Kind, actions: [MVMessageUIAction]) {
        self.kind = kind
        self.actions = actions
    }
}

/// The one list every Options surface renders from — a sheet, a `UIMenu` and a SwiftUI `Menu`
/// alike build off `actions(for:)`, so the three can never drift into showing different sets for
/// the same message.
public enum MessageActionSet {
    public static func actions(for context: MVMessageContext) -> [MVMessageActionGroup] {
        var groups: [MVMessageActionGroup] = [
            MVMessageActionGroup(kind: .respond, actions: [.reply, .replyAll, .forward])
        ]

        if context.verdict != nil {
            groups.append(MVMessageActionGroup(kind: .verdict, actions: [.notSpam, .spam]))
        }

        var state: [MVMessageUIAction] = [
            context.isRead ? .markUnread : .markRead,
            context.isStarred ? .unstar : .star,
            .moveTo,
        ]
        // Spam/not-spam rulings against an already-glaciered message are not
        // yet supported server-side -- offering the control would just answer
        // success=false. Everything else here (read/star/move/delete forever)
        // works the same whether the message is live or in the glacier.
        // A message with a verdict has Not Spam / Spam above, which rule it the same way.
        if !context.isInGlacier && context.verdict == nil {
            state.append(context.isInJunk ? .notJunk : .moveToJunk)
        }
        // Archive exists in the swipe and context menu only — the reader has it in its own
        // bottom bar, so the Options menu there never repeats it.
        if context.surface != .readerOptionsMenu {
            state.append(.archive)
        }
        groups.append(MVMessageActionGroup(kind: .state, actions: state))

        // The whole conversation is an entry of its own in the reader, whose bar buttons are for the
        // open mail. The server takes no conversation out of Trash, nor out of the glacier.
        if context.surface == .readerOptionsMenu, context.mailsInConversation > 1, !context.isInTrash,
            !context.isInGlacier
        {
            groups.append(
                MVMessageActionGroup(
                    kind: .conversation,
                    actions: context.isInArchive ? [.deleteConversation] : [.archiveConversation, .deleteConversation]))
        }

        // Tools is reader-only.
        if context.surface == .readerOptionsMenu {
            var tools: [MVMessageUIAction] = [.findInMessage]
            if context.hasBlockedImages {
                tools.append(contentsOf: [.loadImagesOnce, .alwaysLoadFromSender, .alwaysLoadFromDomain])
            }
            switch context.scheme {
            case .none: break
            case .adaptive(let scheme): tools.append(scheme == .dark ? .showOriginalColours : .showInDark)
            case .originalOnly: tools.append(.originalColoursOnly)
            }
            tools.append(.shareMessageFile)
            if context.offersCalendarAndContacts && context.offersNewEvent { tools.append(.newEventFromMail) }
            // The assistant reads the message from the mailbox, which a glaciered one is not in.
            if !context.isInGlacier {
                tools.append(contentsOf: [
                    .askAboutMail, .summariseMail, .draftReplyWithAssistant, .addToCalendarWithAssistant,
                ])
                if context.offersCalendarAndContacts { tools.append(.addToContactsWithAssistant) }
                if context.verdict == nil { tools.append(.addRule) }
            }
            if context.source == .search || context.source == .spamReview || context.source == .order {
                tools.append(.showInFolder)
            }
            groups.append(MVMessageActionGroup(kind: .tools, actions: tools))
        }

        // Destructive appears in the swipe sheet and context menu as its own group; the reader's
        // Options menu only ever gains the single Delete Forever item, and only in Trash or the
        // glacier — its ordinary Delete already lives in the bottom bar. A glaciered message is
        // the only copy that exists, the same reason Trash turns Delete into Delete Forever.
        let isTheOnlyCopy = context.isInTrash || context.isInGlacier
        if context.surface != .readerOptionsMenu {
            groups.append(
                MVMessageActionGroup(kind: .destructive, actions: [isTheOnlyCopy ? .deleteForever : .delete])
            )
        } else if isTheOnlyCopy {
            groups.append(MVMessageActionGroup(kind: .destructive, actions: [.deleteForever]))
        }

        return groups
    }
}
