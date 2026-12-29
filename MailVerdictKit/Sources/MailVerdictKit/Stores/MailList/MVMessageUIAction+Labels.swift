import Foundation

extension MVBulkAction {
    /// Lower-case phrasing for "Could not …" and "Applying … to N messages" (port of the web's
    /// `ACTION_LABELS`).
    public var phrase: String {
        switch self {
        case .markRead: return "mark as read"
        case .markUnread: return "mark as unread"
        case .flag: return "star"
        case .unflag: return "unstar"
        case .move: return "move"
        case .archive: return "archive"
        case .trash: return "move to Trash"
        case .expunge: return "delete forever"
        case .spam: return "move to Junk"
        case .notSpam: return "mark as not spam"
        }
    }

    /// Where the action puts a message, in the words the person sees; `targetName` is the folder picked
    /// for a move. `nil` for an action that puts it nowhere.
    func destination(targetName: String? = nil) -> String? {
        switch self {
        case .trash: return "Trash"
        case .archive: return "Archive"
        case .spam: return "Junk"
        case .notSpam: return "Inbox"
        case .move: return targetName
        case .expunge, .markRead, .markUnread, .flag, .unflag: return nil
        }
    }

    /// "Moved to Projects": what every way of moving a mail says, one mail or many
    /// ("3 conversations moved to Junk").
    public func movedSentence(targetName: String? = nil, subject: String? = nil) -> String? {
        guard let destination = destination(targetName: targetName) else { return nil }
        return subject.map { "\($0) moved to \(destination)" } ?? "Moved to \(destination)"
    }

    /// Whether a ruling leaves the message where it is, as the server decides it: spam files it in Junk
    /// unless it is there, not spam only takes it out of Junk.
    public func staysInPlace(folderRole: String?) -> Bool {
        switch self {
        case .spam: return folderRole == "junk"
        case .notSpam: return folderRole != "junk"
        default: return false
        }
    }

    /// The action that puts read or star state back; `nil` for one that moves the message.
    public var inverse: MVBulkAction? {
        switch self {
        case .markRead: return .markUnread
        case .markUnread: return .markRead
        case .flag: return .unflag
        case .unflag: return .flag
        case .move, .archive, .trash, .expunge, .spam, .notSpam: return nil
        }
    }

    /// Actions that take a message out of the folder it was shown in.
    var removesFromList: Bool {
        switch self {
        case .move, .archive, .trash, .expunge, .spam, .notSpam: return true
        case .markRead, .markUnread, .flag, .unflag: return false
        }
    }
}
