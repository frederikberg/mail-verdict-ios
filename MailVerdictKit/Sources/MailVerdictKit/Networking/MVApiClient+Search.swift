import Foundation

private struct SearchQuestion: Encodable {
    let q: String
    var accountId: UUID?
    var folderIds: [UUID]?
    var fields: [MVSearchField]?
    var receivedAfter: Date?
    var receivedBefore: Date?
    var isSeen: Bool?
    var before: UUID?
    var limit: Int?

    enum CodingKeys: String, CodingKey {
        case q, accountId = "account_id", folderIds = "folder_ids", fields, receivedAfter = "received_after",
            receivedBefore = "received_before", isSeen = "is_seen", before, limit
    }
}

extension MVApiClient {

    /// `before` is the previous page's `nextCursor` and nothing else.
    public func search(
        query q: String, accountId: UUID?, folderIds: [UUID]?, fields: [MVSearchField]?,
        receivedAfter: Date? = nil, receivedBefore: Date? = nil,
        isSeen: Bool? = nil, before: UUID? = nil, limit: Int = 50
    ) async throws -> SearchResponse {
        try await ask(
            "/api/search",
            SearchQuestion(
                q: q, accountId: accountId, folderIds: folderIds, fields: fields, receivedAfter: receivedAfter,
                receivedBefore: receivedBefore, isSeen: isSeen, before: before, limit: limit))
    }

    public func semanticSearch(
        query q: String, accountId: UUID?, folderIds: [UUID]?,
        receivedAfter: Date? = nil, receivedBefore: Date? = nil
    ) async throws -> SemanticSearchResponse {
        try await ask(
            "/api/embeddings/search",
            SearchQuestion(
                q: q, accountId: accountId, folderIds: folderIds, receivedAfter: receivedAfter,
                receivedBefore: receivedBefore))
    }
}
