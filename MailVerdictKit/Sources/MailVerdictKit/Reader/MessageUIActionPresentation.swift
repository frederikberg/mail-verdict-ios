import Foundation

/// What the reader's Options menu adds to the shared action wording (`MessageUIActionTitle`): the
/// remote-images choices name the sender and domain they apply to, and the verdict group has a
/// heading.
extension MVMessageUIAction {

    /// `title`, except the remote-images choices, which read "Always Load from {sender}" and
    /// "Always Load from @{domain}" once the sender is known.
    public func readerTitle(senderEmail: String, senderDomain: String) -> String {
        switch self {
        case .alwaysLoadFromSender where !senderEmail.isEmpty: return "Always Load from \(senderEmail)"
        case .alwaysLoadFromDomain where !senderDomain.isEmpty: return "Always Load from @\(senderDomain)"
        default: return title
        }
    }

    /// The line under `originalColoursOnly`, saying why this mail stays white in the dark theme.
    public static let originalColoursOnlyExplanation = "This mail can't be drawn in dark"

    /// The remote-images choices, shown together as one submenu.
    public var isRemoteImagesChoice: Bool {
        self == .loadImagesOnce || self == .alwaysLoadFromSender || self == .alwaysLoadFromDomain
    }

    /// What an assistant entry asks for, as the chat's starter intent; nil for every other action.
    /// They are shown together as one Assistant submenu.
    public var assistantIntent: AssistantMailIntent? {
        switch self {
        case .askAboutMail: return .ask
        case .summariseMail: return .summarise
        case .draftReplyWithAssistant: return .draftReply
        case .addToCalendarWithAssistant: return .addToCalendar
        case .addToContactsWithAssistant: return .addToContacts
        default: return nil
        }
    }

    /// The verdict group's heading — "Classified as spam by {model}" or "Classified as not spam".
    public static func verdictGroupTitle(_ verdict: MVMessageVerdictContext) -> String {
        guard verdict.isSpam else { return "Classified as not spam" }
        return verdict.modelUsed.map { "Classified as spam by \($0)" } ?? "Classified as spam"
    }
}
