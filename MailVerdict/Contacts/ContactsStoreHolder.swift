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
    private weak var hub: LiveEventHub?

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
        let made = MVContactsStore(backend: backend, storage: storage)
        made.subscribeToLive(connection.liveEventHub)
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

    /// Signing out leaves no contact on the phone.
    func signedOut() {
        if let store { Task { await store.discardCopy() } }
        store = nil
        backend = nil
        hub = nil
        MVContactsDiskCopy.removeAll(under: Self.copyBase)
    }
}
