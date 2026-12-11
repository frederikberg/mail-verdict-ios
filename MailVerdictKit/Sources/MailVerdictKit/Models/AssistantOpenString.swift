import Foundation

/// A string from a set the server may grow: a kind, a state, a status, an icon, a warning code.
/// Any value decodes, so a value this app does not know never fails the item around it; each type
/// names the values the app draws, and `neutral` is how a value it does not know is drawn.
public protocol MVOpenString: Codable, Hashable, Sendable {
    var rawValue: String { get }
    init(rawValue: String)
    /// What an unknown value is drawn as, and the value the server fills in when it omits one.
    static var neutral: Self { get }
}

extension MVOpenString {
    public init(from decoder: Decoder) throws {
        self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}

/// `@MVDefaulted` source for an open string the server may omit.
public enum MVDefaultNeutral<Value: MVOpenString>: MVDefaultValueSource {
    public static var defaultValue: Value { Value.neutral }
}

/// `ConfirmationRow.total_count`'s own default: a row stands for one thing unless it says more.
public enum MVDefaultOne: MVDefaultValueSource {
    public static let defaultValue = 1
}
