import Foundation

/// Every server call the contacts list and the person page make. `MVApiClient` is the one real
/// implementation; the protocol lets the address book's paging, live updates and offline rules run
/// against a test double on Linux, and a fixture run script a slow or failing server.
public protocol MVContactsBackend: Sendable {
    /// One page of the whole address book (or of one group card's members), by name.
    func contactsPage(group: String?, cursor: String?, limit: Int) async throws -> ContactListResponse
    /// What changed since a sync token; throws a 410 (or a 400 for a token the server does not
    /// know) when the book must be read whole again.
    func contactChanges(since token: String) async throws -> ContactChangesResponse
    /// The contacts last mailed with, newest first.
    func recentContacts(limit: Int) async throws -> [ContactResponse]
    func contact(id: UUID) async throws -> ContactResponse
    /// The first contact carrying this mail address, or `nil`.
    func resolveContact(email: String) async throws -> ContactResponse?
    func contactGroups() async throws -> ContactGroupsResponse
    func addressbooks() async throws -> [AddressbookSummaryResponse]
    /// People the person exchanged mail with who are not contacts, matching `query`.
    func recentCorrespondents(query: String) async throws -> [ContactSearchHitOut]
    /// The newest mail from or to `address`, with the total the search counts.
    func mail(with address: String, limit: Int) async throws -> SearchResponse
    func createContact(_ request: ContactCreateRequest) async throws -> ContactResponse
    func updateContact(id: UUID, _ request: ContactUpdateRequest) async throws -> ContactResponse
    func deleteContact(id: UUID) async throws
}

extension MVApiClient: MVContactsBackend {
    public func contactsPage(group: String?, cursor: String?, limit: Int) async throws -> ContactListResponse {
        try await listContacts(group: group, limit: limit, cursor: cursor)
    }

    public func contact(id: UUID) async throws -> ContactResponse {
        try await getContact(id: id)
    }

    public func recentContacts(limit: Int) async throws -> [ContactResponse] {
        try await listRecentContacts(limit: limit).contacts.map(\.contact)
    }

    public func contactGroups() async throws -> ContactGroupsResponse {
        try await listContactGroups()
    }

    public func addressbooks() async throws -> [AddressbookSummaryResponse] {
        try await listAddressbooks()
    }

    public func recentCorrespondents(query: String) async throws -> [ContactSearchHitOut] {
        try await searchContacts(query: query, includeRecent: true).filter { $0.contactId == nil }
    }

    public func mail(with address: String, limit: Int) async throws -> SearchResponse {
        try await search(query: address, accountId: nil, folderIds: nil, fields: [.from, .to], limit: limit)
    }
}

extension ContactPhotoOut {
    /// Where `AvatarView` loads this picture from, as `ContactPhotoIndexEntry.avatarSource` does.
    public func avatarSource(contactId: UUID) -> MVAvatarPhotoSource? {
        if kind == "embedded" { return .embedded(contactId: contactId, version: version) }
        guard let url = URL(string: url), let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http"
        else { return nil }
        return .remote(url)
    }
}
