import Foundation
import Observation

/// Accept, Tentative or Decline pressed on a row of the invitations list: the same answering an
/// event's page does (`MVEventOwnSideStore`, its reply confirmation and its rules), started for the
/// event the row names without opening its page. A series answers as a whole by default, as the
/// row stands for the series; the confirmation's own switch can narrow it to the occurrence.
@Observable
@MainActor
public final class MVInvitationAnswering {
    public let item: InvitationItem
    public let ownSide: MVEventOwnSideStore
    /// The answer button pressed, while the event is read before its confirmation opens: that
    /// button shows it is working, and every other row's answers wait.
    public private(set) var preparing: MVInvitationRow.Button?

    public init(
        item: InvitationItem, key: MVEventKey, calendarStore: MVCalendarStore, readBackend: any MVCalendarBackend,
        writeBackend: any MVCalendarWriteBackend, mail: MVInvitationMail?, now: @escaping @Sendable () -> Date
    ) {
        self.item = item
        let page = MVEventPageStore(key: key, calendarStore: calendarStore, backend: readBackend, now: now)
        ownSide = MVEventOwnSideStore(page: page, backend: writeBackend, mail: mail)
    }

    /// Reads the event and its calendar's address, then opens the reply confirmation (or answers
    /// at once when nobody organizes the event). Returns why nothing could be answered, if so.
    public func start(_ reply: RespondRequest.Reply) async -> String? {
        preparing = Self.button(reply)
        defer { preparing = nil }
        let calendarStore = ownSide.page.calendarStore
        await calendarStore.load()
        await ownSide.page.refresh()
        if case .deleted = ownSide.page.phase {
            return "“\(MVCalendarListBuilder.title(item.summary))” is no longer in your calendars."
        }
        if ownSide.event == nil, let reason = ownSide.whyNotAnswerable { return reason }
        await ownSide.readMailState()
        if let reason = ownSide.whyNotAnswerable { return reason }
        return await ownSide.answer(reply, wholeSeries: item.rrule != nil)
    }

    static func button(_ reply: RespondRequest.Reply) -> MVInvitationRow.Button {
        switch reply {
        case .accepted: return .accept
        case .tentative: return .tentative
        case .declined: return .decline
        }
    }

    /// The answer was taken: the confirmation is closed and the event carries an answer.
    public var isAnswered: Bool {
        guard ownSide.asking == nil, !ownSide.isAnswering, let partstat = ownSide.event?.partstat else { return false }
        return partstat != .needsAction
    }
}
