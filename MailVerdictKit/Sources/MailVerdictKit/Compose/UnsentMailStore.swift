import Foundation
import Observation

/// The unsent mails of the person signed in, as Mailboxes lists them. The one rule: a mail that was
/// begun leaves only by being sent or by a question answered with yes.
@Observable
@MainActor
public final class UnsentMailStore {
    public private(set) var mails: [UnsentMail] = []
    /// Messages on the server that are dealt with here, kept or already sent again: their notices rest.
    public private(set) var takenOutboxIds: Set<UUID> = []
    /// Where the composer keeps what it holds.
    @ObservationIgnored public let recovery: ComposeRecoveryStore

    public init(recovery: ComposeRecoveryStore) {
        self.recovery = recovery
        refresh()
    }

    public func refresh() {
        let current = recovery.all()
        if current != mails { mails = current }
        let taken = recovery.sentAgainOutboxIds().union(current.compactMap(\.unsentSource?.outboxId))
        if taken != takenOutboxIds { takenOutboxIds = taken }
    }

    /// The composer that opens it again.
    public func intent(for mail: UnsentMail) -> ComposeIntent { ComposeIntent(id: mail.id, kind: .unsent) }

    /// After the person said yes.
    public func remove(_ mail: UnsentMail) {
        recovery.clear(id: mail.id)
        refresh()
    }

    /// What a start of the app has to say about mails that were cut off, once per mail: a sentence, and
    /// the mail it is about where there is only one.
    public func takeNews() -> (message: String, mail: UnsentMail?)? {
        refresh()
        let news = mails.filter { !$0.isKnown }
        guard let newest = news.first else { return nil }
        for mail in news { recovery.markKnown(id: mail.id) }
        refresh()
        // One that may have gone out is never announced as unsent: sending it again would send it twice.
        func mayHaveArrived(_ mail: UnsentMail) -> Bool { mail.unsentSource?.mayHaveArrived == true }
        if news.count > 1 {
            let how = news.contains(where: mayHaveArrived) ? "are kept on this iPhone" : "were not sent"
            return ("\(news.count) messages \(how)", nil)
        }
        return ("\(mayHaveArrived(newest) ? "May have been sent" : "Not sent"): \(newest.title)", newest)
    }
}

/// Which folder holds the unsent mail of one person on one server. Signing out leaves the folder where it
/// is, for that person's next sign-in and nobody else's.
///
/// A person is known by the server's id for them. Starting over gives them a new one, so the folder
/// also remembers the address they sign in with, and a new id with the same address takes the mails along.
public struct UnsentMailFolders: Sendable {
    private static let addressName = "address"
    private static let latestName = "latest"
    private let base: URL

    public init(base: URL, serverURL: String) {
        self.base = base.appendingPathComponent(MVServerKey.fileKey(serverURL), isDirectory: true)
    }

    /// `userId` is `nil` where the phone cannot say who it is, which happens before it was unlocked for
    /// the first time since it started. Nobody signed in meanwhile, so it is whoever it was last.
    public func store(for userId: UUID?) -> ComposeRecoveryStore {
        let latest = base.appendingPathComponent(Self.latestName)
        let name: String
        if let userId {
            name = userId.uuidString.lowercased()
            try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
            try? Data(name.utf8).write(to: latest, options: .atomic)
        } else {
            name = (try? String(contentsOf: latest, encoding: .utf8)) ?? "unnamed"
        }
        return ComposeRecoveryStore(directory: folder(name))
    }

    /// The server said who is signed in: takes along what the same person began under an earlier id.
    public func recognise(userId: UUID, email: String?) {
        guard let email = email?.lowercased(), !email.isEmpty else { return }
        let own = userId.uuidString.lowercased()
        let store = ComposeRecoveryStore(directory: folder(own))
        for name in (try? FileManager.default.contentsOfDirectory(atPath: base.path)) ?? []
        where name != own && address(of: name) == email {
            store.adoptAll(of: ComposeRecoveryStore(directory: folder(name)))
        }
        try? FileManager.default.createDirectory(at: folder(own), withIntermediateDirectories: true)
        try? Data(email.utf8).write(to: folder(own).appendingPathComponent(Self.addressName), options: .atomic)
    }

    private func folder(_ name: String) -> URL { base.appendingPathComponent(name, isDirectory: true) }

    private func address(of name: String) -> String? {
        try? String(contentsOf: folder(name).appendingPathComponent(Self.addressName), encoding: .utf8)
    }
}
