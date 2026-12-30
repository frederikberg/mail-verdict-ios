import Foundation

/// A folder reference of a rule that no longer resolves in one account.
public struct MVRuleWarning: Equatable, Sendable {
    public let account: String
    public let reference: String
    public let detail: String?

    public var text: String {
        "\(account): “\(reference)” not found" + (detail.map { " — \($0)" } ?? "")
    }
}

/// One rule as the list shows it.
public struct MVRuleRow: Equatable, Sendable, Identifiable {
    public let stage: StageOut
    public let summary: MVRuleSummary
    /// Where the rule applies: "All accounts", account names, or a count.
    public let scope: String
    public let warnings: [MVRuleWarning]
    public let canMoveUp: Bool
    public let canMoveDown: Bool
    /// Every rule can be deleted except the built-in spam step.
    public let canDelete: Bool
    /// The ids of the rules this one can be moved among, in order.
    public let groupMembers: [String]

    public var id: String { stage.stageId }
}

public struct MVRuleGroupView: Equatable, Sendable, Identifiable {
    public let group: MVRuleGroup
    public let rows: [MVRuleRow]
    /// How many rules the group holds before any filter.
    public let total: Int

    public var id: String { group.rawValue }
}

/// The rules screen's list: every group that holds a rule, each rule as a sentence.
public struct MVRulesView: Equatable, Sendable {
    public let paused: Bool
    public let revision: Int
    public let groups: [MVRuleGroupView]
    public let ruleCount: Int

    public var hasMatches: Bool { groups.contains { !$0.rows.isEmpty } }

    /// Arranges the server's document for display: in the shown order, grouped by what a rule
    /// does, each with its sentence, scope and warnings, narrowed to `filter` (matched against the
    /// name and the sentence). A filtered list cannot be reordered, as the row's neighbours are
    /// hidden.
    public static func build(
        document: PipelineDocumentOut, health: [PipelineHealthEntryOut]?, folderNames: [String: String],
        order: [String], accounts: [AccountResponse], filter: String = ""
    ) -> MVRulesView {
        let byId = Dictionary(document.stages.map { ($0.stageId, $0) }, uniquingKeysWith: { first, _ in first })
        let accountById = Dictionary(accounts.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let needle = filter.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        var warnings: [String: [MVRuleWarning]] = [:]
        for entry in (health ?? document.warnings) where !entry.ok {
            let account = accountById[entry.accountId]?.name ?? "An account"
            warnings[entry.stageId, default: []].append(
                MVRuleWarning(account: account, reference: entry.reference, detail: entry.detail))
        }

        let byGroup = Dictionary(grouping: order.compactMap { byId[$0] }, by: MVRuleSummaries.group)
        let groups = MVRuleGroup.allCases.compactMap { group -> MVRuleGroupView? in
            let stages = byGroup[group] ?? []
            if stages.isEmpty { return nil }
            let members = stages.filter { !MVRuleSummaries.isFixed($0) }.map(\.stageId)
            let rows = stages.map { stage -> MVRuleRow in
                let index = members.firstIndex(of: stage.stageId)
                return MVRuleRow(
                    stage: stage,
                    summary: MVRuleSummaries.describe(stage, folderName: { folderNames[$0.lowercased()] }),
                    scope: scopeLabel(stage, accounts: accountById),
                    warnings: warnings[stage.stageId] ?? [],
                    canMoveUp: needle.isEmpty && (index ?? 0) > 0,
                    canMoveDown: needle.isEmpty && index != nil && index! < members.count - 1,
                    canDelete: stage.type != "classify",
                    groupMembers: members)
            }.filter {
                needle.isEmpty || MVSpellings.contains(needle, in: "\($0.stage.name) \($0.summary.plain)")
            }
            return MVRuleGroupView(group: group, rows: rows, total: stages.count)
        }
        return MVRulesView(
            paused: !document.enabled, revision: document.revision, groups: groups,
            ruleCount: document.stages.count)
    }

    private static func scopeLabel(_ stage: StageOut, accounts: [UUID: AccountResponse]) -> String {
        guard let ids = stage.accounts else { return "All accounts" }
        if ids.isEmpty { return "No accounts" }
        let names = ids.map { id -> String in
            guard let account = accounts[id] else { return "Unknown account" }
            return (account.emoji.map { "\($0) " } ?? "") + account.name
        }
        return names.count <= 2 ? names.joined(separator: ", ") : "\(names.count) accounts"
    }
}
