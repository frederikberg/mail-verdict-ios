import Foundation

/// An answer to Send or Save Draft that is no success. A request whose answer was lost is made again
/// under the same key, and the server then answers with the message the first one made; in each of
/// these cases the text in hand is in no other place.
public enum MVOutboxRefusal: Equatable, Sendable {
    /// The server had given that message up.
    case givenUp(OutboxResponse)
    /// Taken back on another device before it went out.
    case takenBack
    /// The first one holds an earlier version; `wentOut` once it is sent, `false` while it is on its way.
    case changed(wentOut: Bool)
}

extension MVOutboxCreateResult {
    /// `nil` where the server has what the request carries. The order of the questions is the
    /// contract's.
    public var refusal: MVOutboxRefusal? {
        switch self {
        case .sent(let row):
            if row.status == "dead" { return .givenUp(row) }
            return row.repeated == "different" ? .changed(wentOut: row.status == "sent") : nil
        case .pending(let row):
            if row.cancelledAt != nil { return .takenBack }
            return row.repeated == "different" ? .changed(wentOut: false) : nil
        }
    }
}

extension Error {
    /// The refusal a key gets once the server has emptied the message it had taken back.
    var mvIsTakenBack: Bool {
        guard case .detail(let detail, 409)? = self as? MVError else { return false }
        return detail.hasPrefix("This message was taken back")
    }
}
