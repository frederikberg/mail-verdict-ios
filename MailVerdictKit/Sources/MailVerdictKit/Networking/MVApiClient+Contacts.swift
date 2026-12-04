import Foundation

extension MVApiClient {

    /// Composer autocomplete — one row per email address, never the full contact management
    /// shape (out of scope; see Models/Contact.swift's header). `includeRecent` appends people
    /// mailed with who are not contacts; the server leaves them out unless asked.
    public func searchContacts(query: String, includeRecent: Bool = false) async throws -> [ContactSearchHitOut] {
        var items = [URLQueryItem(name: "q", value: query)]
        if includeRecent { items.append(URLQueryItem(name: "recent", value: "true")) }
        return try await send(path: "/api/contacts/search", query: items)
    }

    public func getContactPhotoIndex(accountId: UUID? = nil) async throws -> ContactPhotoIndexResponse {
        var query: [URLQueryItem] = []
        if let accountId { query.append(URLQueryItem(name: "account_id", value: accountId.uuidString)) }
        return try await send(path: "/api/contacts/photo-index", query: query)
    }

    public func getContactPhoto(contactId: UUID) async throws -> (data: Data, contentType: String?) {
        let result = try await sendRaw(path: "/api/contacts/\(contactId)/photo")
        return (result.data, result.contentType)
    }
}
