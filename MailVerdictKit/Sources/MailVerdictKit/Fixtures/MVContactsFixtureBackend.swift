import Foundation

#if DEBUG

    /// A server for the contacts screens' fixture states that the method-and-path fixture table
    /// cannot express: a first read with one page in and the next on its way, a server that cannot
    /// be reached, a server that refuses. Everything else answers from the corpus.
    public struct MVContactsFixtureBackend: MVContactsBackend {
        public enum Behaviour: Sendable {
            /// The first page of `pageSize` contacts arrives; the next never does.
            case firstPageThenWaiting(pageSize: Int)
            /// Every read fails the way a gateway reports a server that is down.
            case unreachable
            /// Every read of the book fails with the server's own error.
            case failing
            /// One writable address book with nothing in it.
            case empty
        }

        let corpus: CalendarContactsFixtureCorpus.Corpus
        let behaviour: Behaviour

        public init(corpus: CalendarContactsFixtureCorpus.Corpus, behaviour: Behaviour) {
            self.corpus = corpus
            self.behaviour = behaviour
        }

        private func refuseIfNeeded() throws {
            switch behaviour {
            case .unreachable: throw MVError.http(statusCode: 503, reason: "Service Unavailable")
            case .failing: throw MVError.detail("The address book could not be read.", statusCode: 500)
            case .firstPageThenWaiting, .empty: return
            }
        }

        public func contactsPage(group: String?, cursor: String?, limit: Int) async throws -> ContactListResponse {
            try refuseIfNeeded()
            if case .empty = behaviour { return ContactListResponse(contacts: [], hasMore: false, nextCursor: nil) }
            guard case .firstPageThenWaiting(let pageSize) = behaviour else {
                return ContactListResponse(contacts: corpus.contacts, hasMore: false, nextCursor: nil)
            }
            guard cursor == nil else {
                try await Task.sleep(for: .seconds(3600))
                return ContactListResponse(contacts: [], hasMore: false, nextCursor: nil)
            }
            return ContactListResponse(
                contacts: Array(corpus.contacts.prefix(pageSize)), hasMore: true, nextCursor: String(pageSize))
        }

        public func contact(id: UUID) async throws -> ContactResponse {
            try refuseIfNeeded()
            guard let contact = corpus.contacts.first(where: { $0.id == id }) else {
                throw MVError.detail("Contact not found", statusCode: 404)
            }
            return contact
        }

        public func resolveContact(email: String) async throws -> ContactResponse? {
            try refuseIfNeeded()
            return corpus.contacts.first { $0.emails.contains { $0.email.lowercased() == email.lowercased() } }
        }

        public func contactGroups() async throws -> ContactGroupsResponse {
            try refuseIfNeeded()
            if case .empty = behaviour { return ContactGroupsResponse(groups: []) }
            return ContactGroupsResponse(groups: corpus.groups)
        }

        public func addressbooks() async throws -> [AddressbookSummaryResponse] {
            try refuseIfNeeded()
            if case .empty = behaviour {
                return corpus.addressbooks.filter { !$0.readOnly }.prefix(1).map {
                    AddressbookSummaryResponse(
                        id: $0.id, davAccountId: $0.davAccountId, davAccountName: $0.davAccountName,
                        displayName: $0.displayName, readOnly: false, totalCount: 0)
                }
            }
            return corpus.addressbooks
        }

        public func recentCorrespondents(query: String) async throws -> [ContactSearchHitOut] {
            try refuseIfNeeded()
            return []
        }

        public func mail(with address: String, limit: Int) async throws -> SearchResponse {
            try refuseIfNeeded()
            return SearchResponse(results: [], hasMore: false, nextCursor: nil, query: address, total: 0)
        }

        public func contactChanges(since token: String) async throws -> ContactChangesResponse {
            try refuseIfNeeded()
            return ContactChangesResponse(changed: [], removed: [], syncToken: token)
        }

        public func recentContacts(limit: Int) async throws -> [ContactResponse] {
            try refuseIfNeeded()
            return []
        }

        /// No fixture state of this backend saves; a write is refused the way the server refuses.
        public func createContact(_ request: ContactCreateRequest) async throws -> ContactResponse {
            try refuseIfNeeded()
            throw MVError.detail("This address book cannot be changed here.", statusCode: 403)
        }

        public func updateContact(id: UUID, _ request: ContactUpdateRequest) async throws -> ContactResponse {
            try refuseIfNeeded()
            throw MVError.detail("This address book cannot be changed here.", statusCode: 403)
        }

        public func deleteContact(id: UUID) async throws {
            try refuseIfNeeded()
            throw MVError.detail("This address book cannot be changed here.", statusCode: 403)
        }
    }

#endif
