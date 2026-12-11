import Foundation

// Mirrors mail_verdict/api/schemas.py's line-diff shapes, which a rule proposal carries for its
// details view.

/// Part of a diff line; `changed` marks the characters that differ from the paired line.
public struct DiffSegment: ContractModel, Codable, Sendable, Hashable {
    public static let schemaName = "DiffSegment"
    public enum ContractKeys: String, CodingKey, CaseIterable { case text, changed }
    public typealias CodingKeys = ContractKeys

    public let text: String
    public let changed: Bool

    public init(text: String, changed: Bool) {
        self.text = text
        self.changed = changed
    }
}

/// One row of a line diff: `context`, `added`, `removed`, or `gap` standing for `skipped` unchanged
/// lines.
public struct DiffRow: ContractModel, Codable, Sendable, Hashable {
    public static let schemaName = "DiffRow"
    public enum ContractKeys: String, CodingKey, CaseIterable { case op, segments, skipped }
    public typealias CodingKeys = ContractKeys

    public let op: String
    public let segments: [DiffSegment]
    @MVDefaulted<MVDefaultZero> public var skipped: Int

    public init(op: String, segments: [DiffSegment], skipped: Int = 0) {
        self.op = op
        self.segments = segments
        self.skipped = skipped
    }

    /// "⋯ 3 unchanged lines" for a gap row.
    public var gapLabel: String {
        "⋯ \(skipped) unchanged line\(skipped == 1 ? "" : "s")"
    }
}
