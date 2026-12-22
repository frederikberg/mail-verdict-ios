import Foundation
import MailVerdictKit

/// The one address book store of the signed-in connection. Made on first use, by the first contacts
/// screen opened, so an app that never shows contacts never reads the book; kept while the
/// connection lasts, so the list, the person page and later screens share one book and one read.
@MainActor
final class ContactsStoreHolder {
    static let shared = ContactsStoreHolder()

    private var store: MVContactsStore?
    private(set) var backend: (any MVContactsBackend)?
    /// What the person typed into contact forms and has not saved, kept per server.
    private(set) var drafts: any MVContactDraftStorage = MVMemoryContactDrafts()
    private weak var hub: LiveEventHub?
    /// Where the contacts list was left, per list (a chip, a search), while the connection lasts.
    var listAnchors: [String: MVContactsAnchor] = [:]

    func store(for connection: AppEnvironment.Connection, serverURL: String) -> MVContactsStore {
        if let store, hub === connection.liveEventHub { return store }
        var backend: any MVContactsBackend = connection.apiClient
        var storage: any MVContactsCopyStorage = MVContactsDiskCopy(
            directory: MVContactsDiskCopy.directory(base: Self.copyBase, serverURL: serverURL))
        #if DEBUG
            if MVFixtureLaunch.isEnabled() {
                (backend, storage) = ContactsFixtures.backendAndStorage(apiClient: connection.apiClient)
            }
        #endif
        var drafts: any MVContactDraftStorage = MVContactDiskDrafts(
            directory: MVContactDiskDrafts.directory(base: Self.draftBase, serverURL: serverURL))
        #if DEBUG
            if MVFixtureLaunch.isEnabled() { drafts = MVMemoryContactDrafts() }
        #endif
        let made = MVContactsStore(backend: backend, storage: storage)
        // A contact removed elsewhere while an edit of it waited as a draft: the text is offered
        // once as a new contact.
        made.onRemoved = { [drafts] contact in
            Task { await drafts.contactRemoved(contact, now: Date()) }
        }
        made.subscribeToLive(connection.liveEventHub)
        self.drafts = drafts
        store = made
        self.backend = backend
        hub = connection.liveEventHub
        return made
    }

    /// Application Support, which the system never clears the way it clears Caches: the book is
    /// promised to be readable offline. One directory per server.
    static var copyBase: URL {
        let support =
            FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return support.appendingPathComponent("contacts", isDirectory: true)
    }

    /// Drafts are the person's own unsaved text, kept apart from the copy of the book: under
    /// Application Support, in backups, one directory per server.
    static var draftBase: URL {
        let support =
            FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return support.appendingPathComponent("contact-drafts", isDirectory: true)
    }

    /// Signing out leaves no contact on the phone, and no draft of one.
    func signedOut() {
        if let store { Task { await store.discardCopy() } }
        store = nil
        backend = nil
        hub = nil
        drafts = MVMemoryContactDrafts()
        listAnchors = [:]
        MVContactsDiskCopy.removeAll(under: Self.copyBase)
        MVContactDiskDrafts.removeAll(under: Self.draftBase)
    }
}
