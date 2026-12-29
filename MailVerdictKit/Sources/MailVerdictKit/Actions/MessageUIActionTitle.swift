import Foundation

extension MVMessageUIAction {
    /// The user-facing label — one wording per action across the swipe sheet, the context menu
    /// and the reader's Options menu.
    public var title: String {
        switch self {
        case .reply: return "Reply"
        case .replyAll: return "Reply All"
        case .forward: return "Forward"
        case .notSpam: return "Not Spam"
        case .spam: return "Spam"
        case .markRead: return "Mark as Read"
        case .markUnread: return "Mark as Unread"
        case .star: return "Star"
        case .unstar: return "Unstar"
        case .moveTo: return "Move to…"
        case .moveToJunk: return "Move to Junk"
        case .notJunk: return "Not Junk"
        case .archive: return "Archive"
        case .findInMessage: return "Find in Message"
        case .loadImagesOnce: return "Load for This Message"
        case .alwaysLoadFromSender: return "Always Load from Sender"
        case .alwaysLoadFromDomain: return "Always Load from Domain"
        case .showOriginalColours: return "Show Original Colours"
        case .showInDark: return "Show in Dark"
        case .originalColoursOnly: return "Original Colours Only"
        case .shareMessageFile: return "Share Message File…"
        case .askAboutMail: return "Ask About This Mail"
        case .summariseMail: return "Summarise"
        case .draftReplyWithAssistant: return "Draft a Reply"
        case .addToCalendarWithAssistant: return "Add to Calendar"
        case .addToContactsWithAssistant: return "Add to Contacts"
        case .newEventFromMail: return "New Event from This Mail"
        case .addRule: return "Add Rule…"
        case .showInFolder: return "Show in Folder"
        case .delete: return "Delete"
        case .deleteForever: return "Delete Forever"
        case .archiveConversation: return "Archive Conversation"
        case .deleteConversation: return "Delete Conversation"
        }
    }

    /// The symbol for the action (`Theme/MVSymbols.swift` owns the names; some are custom).
    public var symbol: String {
        switch self {
        case .reply: return MVSymbols.reply
        case .replyAll: return MVSymbols.replyAll
        case .forward: return MVSymbols.forward
        case .notSpam: return MVSymbols.notSpam
        case .spam: return MVSymbols.spam
        case .markRead: return MVSymbols.markRead
        case .markUnread: return MVSymbols.markUnread
        case .star: return MVSymbols.star
        case .unstar: return MVSymbols.unstar
        case .moveTo: return MVSymbols.moveTo
        case .moveToJunk: return MVSymbols.moveToJunk
        case .notJunk: return MVSymbols.notJunk
        case .archive: return MVSymbols.archive
        case .findInMessage: return MVSymbols.findInMessage
        case .loadImagesOnce, .alwaysLoadFromSender, .alwaysLoadFromDomain: return MVSymbols.remoteImages
        case .showOriginalColours, .originalColoursOnly: return MVSymbols.showOriginalColours
        case .showInDark: return MVSymbols.showInDark
        case .shareMessageFile: return MVSymbols.shareMessageFile
        case .askAboutMail: return AssistantSymbols.assistant
        case .summariseMail: return "text.alignleft"
        case .draftReplyWithAssistant: return "arrowshape.turn.up.left"
        case .addToCalendarWithAssistant: return "calendar.badge.plus"
        case .addToContactsWithAssistant: return "person.crop.circle.badge.plus"
        case .newEventFromMail: return "calendar"
        case .addRule: return MVSymbols.addRule
        case .showInFolder: return MVSymbols.showInFolder
        case .delete: return MVSymbols.delete
        case .deleteForever: return MVSymbols.deleteForever
        case .archiveConversation: return MVSymbols.archive
        case .deleteConversation: return MVSymbols.delete
        }
    }

    public var isDestructive: Bool {
        self == .delete || self == .deleteForever || self == .deleteConversation
    }
}
