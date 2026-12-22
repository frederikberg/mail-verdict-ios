import Foundation
import MailVerdictKit

#if DEBUG

    /// The contacts screens' screenshot entries, named by the design's screen ids: the list (k1-1),
    /// a search (k1-3), selecting several (k1-4), the empty address book (k4-4), the first read under
    /// way, the list offline and after a failed refresh; a person's page at its top (k2-1) and its
    /// end (k2-2), someone who is not a contact (k2-4) and a contact of a read-only address book
    /// (k4-3); the contact form editing (k3-1), asking for a custom label (k3-2), at its addresses
    /// (k3-5) and its end with the birthday wheels open (k3-3), new from the mail (k3-4), with a
    /// restored draft (k3-draft) and after the server refused a save (k3-refused); a group's contacts
    /// opened from a person's page (k1-group); the contact with a photo (in k1-1's first rows and
    /// row of faces, its page k2-photo), the one with a very long name (its row k1-long, its page
    /// k2-long) and the one with no name (the list's end k1-nameless, its page k2-nameless).
    ///
    /// Which server each state meets is chosen when the address book store is made
    /// (`ContactsFixtures.backendAndStorage`), before the screen's first read, so no request of
    /// theirs reaches the fixture table unanswered.
    enum ContactsScreenshots {
        static let entries: [MVScreenshotEntry] =
            [
                MVScreenshotEntry(
                    id: "k1-1", destination: .route(.contacts), prepare: { env, conn in await settleList(env, conn) }),
                MVScreenshotEntry(
                    id: "k1-3", destination: .route(.contacts),
                    prepare: { env, conn in
                        let store = await settleList(env, conn)
                        store.setQuery("web")
                        _ = await poll { store.recentHits.isEmpty ? nil : true }
                    }),
                MVScreenshotEntry(
                    id: "k4-4", destination: .route(.contacts), prepare: { env, conn in await settleList(env, conn) }),
                MVScreenshotEntry(
                    id: "k1-loading", destination: .route(.contacts),
                    prepare: { env, conn in
                        let store = ContactsStoreHolder.shared.store(for: conn, serverURL: env.backendURL)
                        await store.load()
                        _ = await poll { store.contacts.isEmpty ? nil : true }
                    }),
                MVScreenshotEntry(
                    id: "k1-offline", destination: .route(.contacts),
                    prepare: { env, conn in await settleList(env, conn) }),
                MVScreenshotEntry(
                    id: "k1-failed", destination: .route(.contacts),
                    prepare: { env, conn in await settleList(env, conn) }),
                MVScreenshotEntry(
                    id: "k2-1", destination: .route(.person(.contact(ContactsFixtures.lenaId))),
                    prepare: { _, _ in await settlePerson() }),
                MVScreenshotEntry(
                    id: "k2-2", destination: .route(.person(.contact(ContactsFixtures.lenaId))),
                    prepare: { _, _ in
                        await settlePerson()
                        ContactsDebugState.shared.requestPersonScrollToEnd()
                        try? await Task.sleep(for: .milliseconds(600))
                    }),
                MVScreenshotEntry(
                    id: "k2-4",
                    destination: .route(.person(.address(email: ContactsFixtures.tomEmail, name: "Tom Webster"))),
                    prepare: { _, _ in await settlePerson() }),
                MVScreenshotEntry(
                    id: "k4-3", destination: .route(.person(.contact(ContactsFixtures.readOnlyId))),
                    prepare: { _, _ in await settlePerson() }),
                MVScreenshotEntry(
                    id: "k1-4", destination: .route(.contacts),
                    prepare: { env, conn in
                        let store = await settleList(env, conn)
                        guard let selection = await poll({ ContactsFixtures.activeSelection }) else { return }
                        let chosen = ["Ben Fischer", "Clara Neumann", "Felix Brandt"].compactMap { name in
                            store.contacts.first { $0.summary == name }?.id
                        }
                        selection.begin(with: chosen.first)
                        for id in chosen.dropFirst() { selection.toggle(id) }
                        try? await Task.sleep(for: .milliseconds(400))
                    }),
                MVScreenshotEntry(
                    id: "k1-group", destination: .route(.contactGroup("Family")),
                    prepare: { env, conn in await settleList(env, conn) }),
                MVScreenshotEntry(
                    id: "k1-long", destination: .route(.contacts),
                    prepare: { env, conn in
                        await settleList(env, conn)
                        ContactsDebugState.shared.requestListScroll(to: CalendarContactsFixtureCorpus.longNameContactId)
                        try? await Task.sleep(for: .milliseconds(300))
                    }),
                MVScreenshotEntry(
                    id: "k1-nameless", destination: .route(.contacts),
                    prepare: { env, conn in
                        await settleList(env, conn)
                        ContactsDebugState.shared.requestListScroll(to: nil)
                        try? await Task.sleep(for: .milliseconds(300))
                    }),
                person("k2-photo", CalendarContactsFixtureCorpus.photoContactId),
                person("k2-long", CalendarContactsFixtureCorpus.longNameContactId),
                person("k2-nameless", CalendarContactsFixtureCorpus.namelessContactId),
                editForm("k3-1"),
                editForm("k3-2") { ContactsDebugState.shared.requestFormCustomLabel() },
                editForm("k3-5") { ContactsDebugState.shared.requestFormScroll(to: "addresses") },
                editForm("k3-3") {
                    ContactsDebugState.shared.requestFormBirthday()
                    try? await Task.sleep(for: .milliseconds(300))
                    ContactsDebugState.shared.requestFormScroll(to: "birthday")
                },
                MVScreenshotEntry(
                    id: "k3-4",
                    destination: .route(.person(.address(email: ContactsFixtures.tomEmail, name: "Tom Webster"))),
                    prepare: { _, _ in await openNewContactForTom() }),
                MVScreenshotEntry(
                    id: "k3-refused",
                    destination: .route(.person(.address(email: ContactsFixtures.tomEmail, name: "Tom Webster"))),
                    prepare: { _, _ in
                        ContactsFixtures.refuseNewContacts()
                        await openNewContactForTom()
                        _ = await ContactsFixtures.activeFormStore?.save()
                        try? await Task.sleep(for: .milliseconds(300))
                    }),
                MVScreenshotEntry(
                    id: "k3-draft", destination: .route(.person(.contact(ContactsFixtures.lenaId))),
                    prepare: { _, _ in
                        await settlePerson()
                        // A draft from yesterday: a new number and a changed note, begun on a version of
                        // the contact that has changed since.
                        var changes = MVContactForm.Changes()
                        changes.notes =
                            "Vegetarian. Has the key to the climbing hall locker (no. 214). Moving in March."
                        changes.phones = [
                            MVContactForm.Entry(type: "mobile", value: "+49 171 555 0142"),
                            MVContactForm.Entry(type: "work", value: "+49 241 555 0100"),
                            MVContactForm.Entry(type: "home", value: "+49 241 555 0199"),
                        ]
                        await ContactsStoreHolder.shared.drafts.save(
                            MVContactDraft(
                                kind: .edit(contactId: ContactsFixtures.lenaId, changes: changes, fingerprint: "older"),
                                savedAt: Date().addingTimeInterval(-26 * 60 * 60)))
                        await openForm(.edit(ContactsFixtures.lenaId))
                    }),
            ] + ConnectionsScreenshots.entries

        /// A contact's page at its top, its photo given time to arrive.
        private static func person(_ id: String, _ contactId: UUID) -> MVScreenshotEntry {
            MVScreenshotEntry(
                id: id, destination: .route(.person(.contact(contactId))),
                prepare: { _, _ in
                    await settlePerson()
                    try? await Task.sleep(for: .milliseconds(400))
                })
        }

        /// The edit form over Lena's page, then whatever the screen id still needs.
        private static func editForm(_ id: String, then: (@MainActor @Sendable () async -> Void)? = nil)
            -> MVScreenshotEntry
        {
            MVScreenshotEntry(
                id: id, destination: .route(.person(.contact(ContactsFixtures.lenaId))),
                prepare: { _, _ in
                    await settlePerson()
                    await openForm(.edit(ContactsFixtures.lenaId))
                    if let then {
                        await then()
                        try? await Task.sleep(for: .milliseconds(500))
                    }
                })
        }

        @MainActor
        private static func openNewContactForTom() async {
            await settlePerson()
            await openForm(
                .new(prefill: .newContact(name: "Tom Webster", email: ContactsFixtures.tomEmail, addressbookId: nil)))
        }

        /// Opens the form over the screen on display and waits until it has filled itself.
        @MainActor
        private static func openForm(_ mode: MVContactFormStore.Mode) async {
            ContactsFixtures.activeFormStore = nil
            ContactsDebugState.shared.requestForm(mode)
            _ = await poll { ContactsFixtures.activeFormStore?.isOpen == true ? true : nil }
            // The sheet finishes sliding up.
            try? await Task.sleep(for: .milliseconds(700))
        }

        @MainActor
        @discardableResult
        private static func settleList(_ environment: AppEnvironment, _ connection: AppEnvironment.Connection) async
            -> MVContactsStore
        {
            let store = ContactsStoreHolder.shared.store(for: connection, serverURL: environment.backendURL)
            await store.load()
            await store.settle()
            // The list lays its rows out on the next turn of the main loop.
            try? await Task.sleep(for: .milliseconds(300))
            return store
        }

        @MainActor
        private static func settlePerson() async {
            guard let store = await poll({ ContactsFixtures.activePersonStore }) else { return }
            _ = await poll { store.isLoading || store.mail == .loading || store.events == .loading ? nil : true }
        }

        /// Up to five seconds, checked every 50 ms.
        @MainActor
        private static func poll<Value>(_ probe: @MainActor () -> Value?) async -> Value? {
            for _ in 0..<100 {
                if let value = probe() { return value }
                try? await Task.sleep(for: .milliseconds(50))
            }
            return nil
        }
    }

#endif
