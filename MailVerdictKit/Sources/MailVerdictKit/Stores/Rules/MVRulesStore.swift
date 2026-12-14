import Foundation
import Observation

/// What a write to the rule list came to.
public enum MVRuleWriteOutcome: Equatable, Sendable {
    case done
    /// The list changed elsewhere meanwhile; the store has read it again and says so in `notice`.
    case conflict
    case failed(String)
}

/// The person's rule list. Every change goes to the server first and the screen shows what the
/// server answered with; a reorder is the one exception, shown at once and put back if it fails.
@Observable
@MainActor
public final class MVRulesStore {
    public enum LoadState {
        case loading
        case loaded
        case failed(Error)
    }

    public private(set) var state: LoadState = .loading
    public private(set) var document: PipelineDocumentOut?
    /// Unresolved folder references from the health route, which is fresher than the document's own.
    public private(set) var health: [PipelineHealthEntryOut]?
    /// Folder display names by id, for the sentences.
    public private(set) var folderNames: [String: String] = [:]
    public private(set) var accounts: [AccountResponse] = []
    /// The order the rules are shown in: the server's, or the one a reorder is being saved with.
    public private(set) var order: [String] = []
    /// Something that happened to the person's list that they should be told, such as a reload
    /// after a clash.
    public var notice: String?
    public private(set) var revisions: [PipelineRevisionSummary]?

    private let apiClient: MVApiClient

    public init(apiClient: MVApiClient) {
        self.apiClient = apiClient
    }

    /// The list as the screen arranges it, narrowed to `filter`.
    public func view(filter: String = "") -> MVRulesView? {
        guard let document else { return nil }
        return MVRulesView.build(
            document: document, health: health, folderNames: folderNames, order: order, accounts: accounts,
            filter: filter)
    }

    /// Reads the list, its health, the accounts and their folder names. A failed read keeps what is
    /// on screen and says so through `state`.
    public func load() async {
        if document == nil { state = .loading }
        do {
            async let loadedDocument = apiClient.getPipeline()
            async let loadedHealth = optional { try await self.apiClient.getPipelineHealth() }
            async let loadedAccounts = apiClient.listAccounts()
            let (doc, healthEntries, accountList) = try await (loadedDocument, loadedHealth, loadedAccounts)
            document = doc
            health = healthEntries
            accounts = accountList
            order = doc.stages.map(\.stageId)
            folderNames = await names(of: accountList)
            state = .loaded
        } catch {
            state = .failed(error)
        }
    }

    public func setEnabled(stageId: String, enabled: Bool) async -> MVRuleWriteOutcome {
        await write { apply(try await self.apiClient.updateStage(id: stageId, StageUpdateRequest(enabled: enabled))) }
    }

    /// Moves a rule one place up (-1) or down (1) within its group; the other groups keep their places.
    public func move(stageId: String, direction: Int, members: [String]) async -> MVRuleWriteOutcome {
        guard let document else { return .done }
        let next = MVRuleOrder.moveWithinGroup(order: order, groupIds: members, id: stageId, direction: direction)
        if next == order { return .done }
        order = next
        let outcome = await write {
            apply(
                try await self.apiClient.reorderStages(
                    StageReorderRequest(order: next, baseRevision: document.revision)))
        }
        if outcome != .done { await restoreServerOrder(after: outcome) }
        return outcome
    }

    public func delete(stageId: String) async -> MVRuleWriteOutcome {
        let revision = document?.revision
        let outcome = await write {
            apply(try await self.apiClient.deleteStage(id: stageId, baseRevision: revision))
        }
        if outcome == .conflict { await restoreServerOrder(after: outcome) }
        return outcome
    }

    /// Pauses or resumes every rule. The stages go back exactly as they were read, so no server
    /// reading of an omitted list can empty it.
    public func setPaused(_ paused: Bool) async -> MVRuleWriteOutcome {
        guard let document else { return .done }
        let outcome = await write {
            apply(
                try await self.apiClient.replacePipeline(
                    PipelineWriteRequest(enabled: !paused, stages: document.stages, baseRevision: document.revision)))
        }
        if outcome != .done { await restoreServerOrder(after: outcome) }
        return outcome
    }

    /// The per-account switches for the built-in spam and orders steps; the account the server
    /// answers with replaces the one shown.
    public func setAccountFeature(accountId: UUID, spam: Bool? = nil, orders: Bool? = nil) async -> MVRuleWriteOutcome {
        await write {
            let updated = try await self.apiClient.updateAccount(
                id: accountId, AccountUpdateRequest(spamEnabled: spam, ordersEnabled: orders))
            accounts = accounts.map { $0.id == accountId ? updated : $0 }
        }
    }

    public func loadRevisions() async -> MVRuleWriteOutcome {
        await write { revisions = try await self.apiClient.listPipelineRevisions() }
    }

    public func restore(revision: Int) async -> MVRuleWriteOutcome {
        let outcome = await write { apply(try await self.apiClient.restorePipelineRevision(revision)) }
        if outcome == .done { _ = await loadRevisions() }
        return outcome
    }

    // MARK: - Internals

    private func write(_ call: () async throws -> Void) async -> MVRuleWriteOutcome {
        do {
            try await call()
            return .done
        } catch {
            if (error as? MVError)?.statusCode == 409 { return .conflict }
            return .failed(error.mvUserMessage)
        }
    }

    /// The server's answer to a write is the list as it now is, warnings included; the older
    /// health read is dropped.
    private func apply(_ document: PipelineDocumentOut) {
        self.document = document
        health = nil
        order = document.stages.map(\.stageId)
    }

    /// A refused reorder shows the server's order again; a clash says the list changed and reads
    /// it again.
    private func restoreServerOrder(after outcome: MVRuleWriteOutcome) async {
        order = document?.stages.map(\.stageId) ?? []
        if outcome == .conflict {
            notice = "Your rules changed meanwhile — reloaded."
            await load()
        }
    }

    private func names(of accounts: [AccountResponse]) async -> [String: String] {
        let client = apiClient
        return await withTaskGroup(of: [FolderResponse].self) { group in
            for account in accounts {
                group.addTask { (try? await client.listFolders(accountId: account.id)) ?? [] }
            }
            var result: [String: String] = [:]
            for await folders in group {
                for folder in folders {
                    result[folder.id.uuidString.lowercased()] = folderDisplayName(
                        imapName: folder.imapName, displayName: folder.displayName, specialUse: folder.specialUse)
                }
            }
            return result
        }
    }

    private func optional<T: Sendable>(_ call: @Sendable () async throws -> T) async -> T? {
        try? await call()
    }
}
