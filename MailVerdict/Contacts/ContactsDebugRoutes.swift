#if DEBUG

    import Foundation
    import MailVerdictKit

    /// `/contacts/state`: what the contacts list holds and where it is scrolled to: how many contacts
    /// the book has, whether a read is under way and what it says, the search's query (what its
    /// field shows, since the field reads and writes it), the list's identity, its row and header
    /// heights, and the row at the top of the viewport with how far past it the list sits.
    /// The measurement behind "the list keeps its place by contact" without a screenshot.
    enum ContactsDebugRoutes {
        static func register(_ router: inout DebugRouter) {
            router.register("GET", "/contacts/state") { _ in
                .encoding(ContactsDebugState.shared.snapshot())
            }
        }
    }

    struct ContactsDebugSnapshot: Encodable, Sendable {
        let contactCount: Int?
        let isReading: Bool?
        let progressLine: String?
        let failure: String?
        let query: String?
        let identity: String?
        let sectionCount: Int?
        let rowCount: Int?
        let rowHeight: Double?
        let headerHeight: Double?
        let offsetY: Double?
        let anchorItem: String?
        let anchorDelta: Double?
    }

    /// Written on the main thread, read by the debug bridge on its own queue.
    final class ContactsDebugState: @unchecked Sendable {
        static let shared = ContactsDebugState()

        /// Asks the person page on screen to scroll to its end, for the screenshot of its lower half.
        static let scrollPersonToEnd = Notification.Name("ContactsDebugScrollPersonToEnd")

        func requestPersonScrollToEnd() {
            NotificationCenter.default.post(name: Self.scrollPersonToEnd, object: nil)
        }

        /// Asks the composer on screen for a recipient's page (`object` is the address), what its
        /// chip's "Show <name>" opens; a context menu cannot be opened without a touch.
        static let showPersonOverComposer = Notification.Name("ContactsDebugShowPersonOverComposer")

        func requestPersonOverComposer(_ address: String) {
            NotificationCenter.default.post(name: Self.showPersonOverComposer, object: address)
        }

        /// Asks the contacts list on screen to put a contact's row at its top (`object` is its id),
        /// or to scroll to its end (`object` is `nil`).
        static let scrollList = Notification.Name("ContactsDebugScrollList")

        func requestListScroll(to id: UUID?) {
            NotificationCenter.default.post(name: Self.scrollList, object: id)
        }

        /// Asks the contacts list or the person page on screen to open a contact form.
        static let openForm = Notification.Name("ContactsDebugOpenForm")
        /// Asks the contact form on screen to scroll to a section (`object` is its id: `addresses`,
        /// `birthday`, `delete`).
        static let scrollForm = Notification.Name("ContactsDebugScrollForm")
        /// Asks the contact form to open its birthday wheels.
        static let expandFormBirthday = Notification.Name("ContactsDebugExpandFormBirthday")
        /// Asks the contact form to ask for a custom label for its first phone.
        static let askFormCustomLabel = Notification.Name("ContactsDebugAskFormCustomLabel")

        @MainActor
        func requestForm(_ mode: MVContactFormStore.Mode) {
            NotificationCenter.default.post(name: Self.openForm, object: ContactFormRequest(mode: mode))
        }

        func requestFormScroll(to section: String) {
            NotificationCenter.default.post(name: Self.scrollForm, object: section)
        }

        func requestFormBirthday() {
            NotificationCenter.default.post(name: Self.expandFormBirthday, object: nil)
        }

        func requestFormCustomLabel() {
            NotificationCenter.default.post(name: Self.askFormCustomLabel, object: nil)
        }

        private let lock = NSLock()
        private var book: (count: Int, isReading: Bool, progress: String?, failure: String?)?
        private var query: String?
        private var list:
            (
                identity: String?, sections: Int, rows: Int, rowHeight: Double, headerHeight: Double, offsetY: Double,
                anchorItem: String?, anchorDelta: Double?
            )?

        func recordBook(count: Int, isReading: Bool, progress: String?, failure: String?) {
            lock.lock()
            defer { lock.unlock() }
            book = (count, isReading, progress, failure)
        }

        func recordQuery(_ query: String) {
            lock.lock()
            defer { lock.unlock() }
            self.query = query
        }

        func recordList(
            identity: String?, sectionCount: Int, rowCount: Int, rowHeight: Double, headerHeight: Double,
            offsetY: Double, anchorItem: String?, anchorDelta: Double?
        ) {
            lock.lock()
            defer { lock.unlock() }
            list = (identity, sectionCount, rowCount, rowHeight, headerHeight, offsetY, anchorItem, anchorDelta)
        }

        func snapshot() -> ContactsDebugSnapshot {
            lock.lock()
            defer { lock.unlock() }
            return ContactsDebugSnapshot(
                contactCount: book?.count, isReading: book?.isReading, progressLine: book?.progress,
                failure: book?.failure, query: query, identity: list?.identity, sectionCount: list?.sections,
                rowCount: list?.rows, rowHeight: list?.rowHeight, headerHeight: list?.headerHeight,
                offsetY: list?.offsetY, anchorItem: list?.anchorItem, anchorDelta: list?.anchorDelta)
        }
    }

#endif
