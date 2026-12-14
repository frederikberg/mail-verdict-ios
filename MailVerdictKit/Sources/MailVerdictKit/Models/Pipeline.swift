import Foundation

// Mirrors mail_verdict/api/schemas.py's rule shapes: the person's rule list (the pipeline
// document, its stages, health and revisions) and the line-diff shapes a rule proposal carries for
// its details view.

/// One rule as stored in a revision. `config` is open JSON whose vocabulary the server owns
/// (`MVRuleSummaries` reads it); a key this app does not know still decodes and is sent back
/// untouched.
public struct StageOut: ContractModel, Codable, Sendable, Equatable {
    public static let schemaName = "StageOut"
    public enum ContractKeys: String, CodingKey, CaseIterable {
        case accounts, config, enabled, halt, name, stageId = "stage_id", type
    }
    public typealias CodingKeys = ContractKeys

    /// `nil` applies the rule to every account.
    public let accounts: [UUID]?
    public let config: [String: MVAnyJSON]
    public let enabled: Bool
    public let halt: Bool
    public let name: String
    public let stageId: String
    public let type: String

    public init(
        stageId: String, type: String, name: String, config: [String: MVAnyJSON] = [:],
        enabled: Bool = true, halt: Bool = false, accounts: [UUID]? = nil
    ) {
        self.stageId = stageId
        self.type = type
        self.name = name
        self.config = config
        self.enabled = enabled
        self.halt = halt
        self.accounts = accounts
    }
}

/// A folder reference of a rule and whether it resolves in one account.
public struct PipelineHealthEntryOut: ContractModel, Codable, Sendable, Hashable {
    public static let schemaName = "PipelineHealthEntryOut"
    public enum ContractKeys: String, CodingKey, CaseIterable {
        case accountId = "account_id", detail, ok, reference, stageId = "stage_id"
    }
    public typealias CodingKeys = ContractKeys

    public let accountId: UUID
    public let detail: String?
    public let ok: Bool
    public let reference: String
    public let stageId: String

    public init(accountId: UUID, detail: String?, ok: Bool, reference: String, stageId: String) {
        self.accountId = accountId
        self.detail = detail
        self.ok = ok
        self.reference = reference
        self.stageId = stageId
    }
}

/// The person's current rule list with its live resolution state.
public struct PipelineDocumentOut: ContractModel, Codable, Sendable, Equatable {
    public static let schemaName = "PipelineDocumentOut"
    public enum ContractKeys: String, CodingKey, CaseIterable { case enabled, revision, stages, warnings }
    public typealias CodingKeys = ContractKeys

    /// `false` while every rule is paused.
    public let enabled: Bool
    public let revision: Int
    public let stages: [StageOut]
    public let warnings: [PipelineHealthEntryOut]

    public init(enabled: Bool, revision: Int, stages: [StageOut], warnings: [PipelineHealthEntryOut] = []) {
        self.enabled = enabled
        self.revision = revision
        self.stages = stages
        self.warnings = warnings
    }
}

/// One saved version of the rule list, as the history shows it.
public struct PipelineRevisionSummary: ContractModel, Codable, Sendable, Hashable {
    public static let schemaName = "PipelineRevisionSummary"
    public enum ContractKeys: String, CodingKey, CaseIterable { case createdAt = "created_at", note, revision }
    public typealias CodingKeys = ContractKeys

    public let createdAt: Date
    public let note: String?
    public let revision: Int

    public init(createdAt: Date, note: String?, revision: Int) {
        self.createdAt = createdAt
        self.note = note
        self.revision = revision
    }
}

/// Replaces the whole list. `stages` is always sent by this app, so a pause can never be read as
/// an emptied list by a server that takes an absent `stages` as `[]`.
public struct PipelineWriteRequest: ContractModel, Codable, Sendable, Equatable {
    public static let schemaName = "PipelineWriteRequest"
    public enum ContractKeys: String, CodingKey, CaseIterable {
        case baseRevision = "base_revision", enabled, stages
    }
    public typealias CodingKeys = ContractKeys

    public let baseRevision: Int?
    @MVDefaulted<MVDefaultTrue> public var enabled: Bool
    public let stages: [StageOut]?

    public init(enabled: Bool, stages: [StageOut]?, baseRevision: Int?) {
        self.enabled = enabled
        self.stages = stages
        self.baseRevision = baseRevision
    }
}

/// Changes one rule; an absent field stays as it is.
public struct StageUpdateRequest: ContractModel, Codable, Sendable, Equatable {
    public static let schemaName = "StageUpdateRequest"
    public enum ContractKeys: String, CodingKey, CaseIterable {
        case accounts, baseRevision = "base_revision", config, enabled, halt, name
    }
    public typealias CodingKeys = ContractKeys

    public let accounts: [UUID]?
    public let baseRevision: Int?
    public let config: [String: MVAnyJSON]?
    public let enabled: Bool?
    public let halt: Bool?
    public let name: String?

    public init(
        accounts: [UUID]? = nil, baseRevision: Int? = nil, config: [String: MVAnyJSON]? = nil,
        enabled: Bool? = nil, halt: Bool? = nil, name: String? = nil
    ) {
        self.accounts = accounts
        self.baseRevision = baseRevision
        self.config = config
        self.enabled = enabled
        self.halt = halt
        self.name = name
    }
}

/// The full new order of the rules: a permutation of every stage id.
public struct StageReorderRequest: ContractModel, Codable, Sendable, Equatable {
    public static let schemaName = "StageReorderRequest"
    public enum ContractKeys: String, CodingKey, CaseIterable { case baseRevision = "base_revision", order }
    public typealias CodingKeys = ContractKeys

    public let baseRevision: Int?
    public let order: [String]

    public init(order: [String], baseRevision: Int?) {
        self.order = order
        self.baseRevision = baseRevision
    }
}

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
