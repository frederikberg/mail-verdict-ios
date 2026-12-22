import Foundation
import Observation

/// The words of the questions and outcomes of acting on contacts, one or several at once.
public enum MVContactsBulk {
    public struct Question: Equatable, Sendable {
        public let title: String
        public let message: String
        public let confirm: String
    }

    /// How many names a question or an outcome lists before it says "and 4 more".
    static let namedLimit = 5

    /// "Ben Fischer, Clara Neumann and Felix Brandt"; past the limit "…, and 4 more".
    static func list(_ names: [String]) -> String {
        guard names.count > 1 else { return names.first ?? "" }
        if names.count > namedLimit {
            return names.prefix(namedLimit).joined(separator: ", ") + " and \(names.count - namedLimit) more"
        }
        return names.dropLast().joined(separator: ", ") + " and " + names[names.count - 1]
    }

    /// "Delete 3 contacts?" naming them, and what deleting does.
    public static func deleteQuestion(names: [String]) -> Question {
        let consequence = "This removes them from your address book on every device."
        if names.count == 1 {
            return Question(
                title: "Delete \(names[0])?",
                message: "This removes the contact from your address book on every device.", confirm: "Delete")
        }
        return Question(
            title: "Delete \(names.count) contacts?", message: "\(list(names)). \(consequence)",
            confirm: "Delete \(names.count) contacts")
    }

    /// What became of a bulk action that did not fully succeed; `nil` when every one did.
    /// "Deleted 2 of 3; Felix Brandt could not be deleted: <reason>".
    public static func outcome(
        done verb: String, failedVerb: String, total: Int, failures: [(name: String, reason: String)]
    ) -> String? {
        guard !failures.isEmpty else { return nil }
        let succeeded = total - failures.count
        let reasons = Set(failures.map(\.reason))
        let who = list(failures.map(\.name))
        let couldNot = "could not be \(failedVerb)"
        let why: String =
            reasons.count == 1
            ? ": \(failures[0].reason)"
            : ": " + failures.prefix(namedLimit).map { "\($0.name), \($0.reason)" }.joined(separator: "; ")
        if succeeded == 0 {
            return total == 1
                ? "\(who) \(couldNot)\(why)" : "None of the \(total) contacts could be \(failedVerb)\(why)"
        }
        return "\(verb) \(succeeded) of \(total); \(who) \(couldNot)\(why)"
    }
}

/// Selecting several contacts in the list and acting on them: Mail, Add to group, Delete. What is
/// selected is a set of contact ids; a contact that leaves the book leaves the selection.
@Observable
@MainActor
public final class MVContactsSelection {
    public private(set) var isActive = false
    public private(set) var selected: Set<UUID> = []
    public private(set) var isWorking = false
    /// What became of the last action when it did not fully succeed.
    public private(set) var outcome: String?

    private let contacts: MVContactsStore

    public init(contacts: MVContactsStore) {
        self.contacts = contacts
    }

    /// The selected contacts the book still has, in list order.
    public var selectedContacts: [ContactResponse] {
        contacts.contacts.filter { selected.contains($0.id) }
    }

    public var title: String {
        let count = selectedContacts.count
        return count == 0 ? "Select contacts" : "\(count) selected"
    }

    public func begin(with id: UUID? = nil) {
        isActive = true
        outcome = nil
        selected = id.map { [$0] } ?? []
    }

    public func end() {
        isActive = false
        selected = []
        outcome = nil
    }

    public func toggle(_ id: UUID) {
        if selected.contains(id) { selected.remove(id) } else { selected.insert(id) }
    }

    public func set(_ id: UUID, selected isSelected: Bool) {
        if isSelected { selected.insert(id) } else { selected.remove(id) }
    }

    /// Selects every contact the list shows now (the chip or search in force).
    public func selectAll() {
        selected = Set(
            contacts.sections.flatMap(\.items).compactMap { item -> UUID? in
                guard case .contact(let id) = item else { return nil }
                return id
            })
    }

    /// Whether every contact the list shows is selected, which turns Select all into Deselect all.
    public var allShownSelected: Bool {
        let shown = contacts.sections.flatMap(\.items).compactMap { item -> UUID? in
            if case .contact(let id) = item { return id }
            return nil
        }
        return !shown.isEmpty && shown.allSatisfy(selected.contains)
    }

    public func clearOutcome() { outcome = nil }

    // MARK: - Mail

    /// One new mail to all selected, each with their first address.
    public var mailRecipients: [String] {
        selectedContacts.compactMap { contact in
            contact.emails.first { !$0.email.trimmingCharacters(in: .whitespaces).isEmpty }?.email
        }
    }

    // MARK: - Delete

    public var deleteQuestion: MVContactsBulk.Question {
        MVContactsBulk.deleteQuestion(names: selectedContacts.map(MVContactNames.shownName))
    }

    /// Deletes every selected contact. Those deleted leave the list; those that could not be stay
    /// selected, and `outcome` names them with the reason.
    public func deleteSelected() async {
        let targets = selectedContacts
        guard !targets.isEmpty else { return }
        isWorking = true
        defer { isWorking = false }
        var failures: [(id: UUID, name: String, reason: String)] = []
        for contact in targets {
            if contact.readOnly {
                failures.append((contact.id, MVContactNames.shownName(contact), Self.readOnlyReason(contact)))
                continue
            }
            do {
                try await contacts.delete(contact.id)
            } catch {
                failures.append((contact.id, MVContactNames.shownName(contact), Self.reason(error)))
            }
        }
        finish(
            failures, total: targets.count,
            text: MVContactsBulk.outcome(
                done: "Deleted", failedVerb: "deleted", total: targets.count,
                failures: failures.map { ($0.name, $0.reason) }))
    }

    // MARK: - Add to group

    /// Puts every selected contact into `group`; one already in it is left alone.
    public func addSelected(toGroup raw: String) async {
        let group = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let targets = selectedContacts
        guard !group.isEmpty, !targets.isEmpty else { return }
        isWorking = true
        defer { isWorking = false }
        var failures: [(id: UUID, name: String, reason: String)] = []
        for contact in targets where !contact.categories.contains(group) {
            if contact.readOnly {
                failures.append((contact.id, MVContactNames.shownName(contact), Self.readOnlyReason(contact)))
                continue
            }
            do {
                _ = try await contacts.update(
                    contact.id, ContactUpdateRequest(categories: contact.categories + [group]))
            } catch {
                failures.append((contact.id, MVContactNames.shownName(contact), Self.reason(error)))
            }
        }
        finish(
            failures, total: targets.count,
            text: MVContactsBulk.outcome(
                done: "Added", failedVerb: "added to \(group)", total: targets.count,
                failures: failures.map { ($0.name, $0.reason) }))
    }

    private func finish(_ failures: [(id: UUID, name: String, reason: String)], total: Int, text: String?) {
        if failures.isEmpty {
            end()
        } else {
            selected = Set(failures.map(\.id))
            outcome = text
        }
    }

    static func readOnlyReason(_ contact: ContactResponse) -> String {
        "the address book “\(contact.addressbookName)” is read-only"
    }

    static func reason(_ error: Error) -> String {
        error.mvIsServerUnreachable ? "the server cannot be reached" : error.mvUserMessage
    }
}
