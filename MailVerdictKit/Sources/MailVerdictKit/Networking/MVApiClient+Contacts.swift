import Foundation

extension MVApiClient {

    /// Composer autocomplete — one row per email address, never the full contact shape.
    /// `includeRecent` appends people mailed with who are not contacts; the server leaves them
    /// out unless asked.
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

    /// `version` names the picture wanted, so a cached answer for an older picture is never reused.
    public func getContactPhoto(contactId: UUID, version: String? = nil) async throws -> (
        data: Data, contentType: String?
    ) {
        let query = version.map { [URLQueryItem(name: "v", value: $0)] } ?? []
        let result = try await sendRaw(path: "/api/contacts/\(contactId)/photo", query: query)
        return (result.data, result.contentType)
    }

    /// One page of the address book by name; `cursor` is the previous page's `nextCursor`. `group`
    /// is a `ContactGroupOut.id`. `q` matches the name and the mail addresses only.
    public func listContacts(
        addressbookId: UUID? = nil, query: String? = nil, group: String? = nil, limit: Int? = nil,
        cursor: String? = nil
    ) async throws -> ContactListResponse {
        var items: [URLQueryItem] = []
        if let addressbookId { items.append(URLQueryItem(name: "addressbook_id", value: addressbookId.uuidString)) }
        if let query { items.append(URLQueryItem(name: "q", value: query)) }
        if let group { items.append(URLQueryItem(name: "group", value: group)) }
        if let limit { items.append(URLQueryItem(name: "limit", value: String(limit))) }
        if let cursor { items.append(URLQueryItem(name: "cursor", value: cursor)) }
        return try await send(path: "/api/contacts", query: items)
    }

    /// What changed since `token` (a first page's or the last answer's `syncToken`); throws a 410
    /// when the book must be read whole again.
    public func contactChanges(since token: String) async throws -> ContactChangesResponse {
        try await send(path: "/api/contacts/changes", query: [URLQueryItem(name: "since", value: token)])
    }

    /// The contacts last mailed with, newest first.
    public func listRecentContacts(limit: Int) async throws -> RecentContactsResponse {
        try await send(path: "/api/contacts/recent", query: [URLQueryItem(name: "limit", value: String(limit))])
    }

    public func listContactGroups(addressbookId: UUID? = nil) async throws -> ContactGroupsResponse {
        var items: [URLQueryItem] = []
        if let addressbookId { items.append(URLQueryItem(name: "addressbook_id", value: addressbookId.uuidString)) }
        return try await send(path: "/api/contacts/groups", query: items)
    }

    /// The first contact carrying this address, or `nil` when none does (the route answers 200
    /// with `null`).
    public func resolveContact(email: String) async throws -> ContactResponse? {
        try await send(path: "/api/contacts/resolve", query: [URLQueryItem(name: "email", value: email)])
    }

    public func getContact(id: UUID) async throws -> ContactResponse {
        try await send(path: "/api/contacts/\(id)")
    }

    public func createContact(_ request: ContactCreateRequest) async throws -> ContactResponse {
        try await send(path: "/api/contacts", method: "POST", body: try Self.encodeBody(request))
    }

    public func updateContact(id: UUID, _ request: ContactUpdateRequest) async throws -> ContactResponse {
        try await send(path: "/api/contacts/\(id)", method: "PATCH", body: try Self.encodeBody(request))
    }

    public func deleteContact(id: UUID) async throws {
        try await sendNoContent(path: "/api/contacts/\(id)", method: "DELETE")
    }

    public func listAddressbooks() async throws -> [AddressbookSummaryResponse] {
        try await send(path: "/api/addressbooks")
    }

    public func createAddressbook(_ request: AddressbookCreateRequest) async throws -> AddressbookSummaryResponse {
        try await send(path: "/api/addressbooks", method: "POST", body: try Self.encodeBody(request))
    }
}
