import Foundation
import Observation

/// The contact form: a new contact or an edit, its draft kept while it is typed, the save rule,
/// and what a save or a refusal leaves on screen. Nothing typed is lost: the draft is written
/// shortly after every change and at once when the app leaves the screen, and removed only after
/// the server accepted the save or the person confirmed Discard. A line taken out with the red
/// minus, and a restored draft discarded, can be taken back until the form closes.
@Observable
@MainActor
public final class MVContactFormStore {

    public enum Mode: Equatable, Sendable {
        /// A new contact, opened with what the caller already knows (a name and address from the
        /// mail, or a whole contact to copy).
        case new(prefill: MVContactForm)
        case edit(UUID)
    }

    public let mode: Mode
    /// What the form shows; the views change it through `update`.
    public private(set) var form = MVContactForm()
    /// The form as it opened, before the person typed anything: what "changed" is measured from.
    public private(set) var base = MVContactForm()
    /// "Restored what you had typed at 13:52, …", while a restored draft is on screen.
    public private(set) var restoredLine: String?
    public private(set) var isOpen = false
    public private(set) var isSaving = false
    /// Why the last save did not happen, under the Save button; the form stays as typed.
    public private(set) var saveFailure: String?
    public private(set) var isDeleting = false
    public private(set) var deleteFailure: String?
    /// The contact an edit opened on could not be found.
    public private(set) var openFailure: String?
    /// Group names created in this form that no contact carries yet.
    public private(set) var newGroups: [String] = []
    /// "Discarded what you had typed.", with Undo, after the restored line's Discard; the draft
    /// stays on the phone until the form closes.
    public private(set) var discardedLine: String?
    /// A new contact begun from someone else meets an unfinished one of the empty form: the name
    /// that one carries, for "An unfinished contact is waiting: …".
    public private(set) var waitingDraftName: String?
    /// Lines taken out with the red minus, shown struck through with Undo until save or close.
    public private(set) var removals: [MVContactFormRemoval] = []

    private let contacts: MVContactsStore
    private let drafts: any MVContactDraftStorage
    private let now: @Sendable () -> Date
    private let calendar: Calendar
    private let draftDelay: Duration
    private var contactAtOpen: ContactResponse?
    private var draftTask: Task<Void, Never>?
    private var draftStartedFingerprint: String?
    /// Discarded, deleted or saved: a late write (the screen going away) must not bring the draft back.
    private var isFinished = false
    /// The form gone from the screen: a draft kept only for a pending Undo of Discard goes now.
    private var isClosed = false
    /// What the restored line's Discard took away, for its Undo.
    private var discarded: (form: MVContactForm, line: String?, fingerprint: String?)?
    /// Which draft this form writes; a new contact can switch to the waiting one of the empty form.
    private var draftKey: MVContactDraftKey
    /// The waiting draft of the empty form, while it is offered.
    private var waitingDraft: MVContactDraft?
    /// The birth year "Year unknown" took out, for when it is switched off again.
    private var yearBeforeUnknown: Int?

    public init(
        mode: Mode, contacts: MVContactsStore, drafts: any MVContactDraftStorage,
        now: @escaping @Sendable () -> Date = { Date() }, calendar: Calendar = .current,
        draftDelay: Duration = .milliseconds(400)
    ) {
        self.mode = mode
        self.contacts = contacts
        self.drafts = drafts
        self.now = now
        self.calendar = calendar
        self.draftDelay = draftDelay
        switch mode {
        case .new(let prefill): draftKey = prefill.prefillSlot.map(MVContactDraftKey.prefilled) ?? .new
        case .edit(let id): draftKey = .edit(id)
        }
    }

    public var isNew: Bool {
        if case .new = mode { return true }
        return false
    }

    public var title: String { isNew ? "New Contact" : "Edit Contact" }

    /// The stored picture of the contact being edited, for the form's header.
    public var storedPhoto: MVAvatarPhotoSource? {
        guard let contact = contactAtOpen else { return nil }
        return contact.photo?.avatarSource(contactId: contact.id)
    }

    /// The tint and initials of the form's avatar follow this, so a person keeps the colour the
    /// list and their page give them: the stored contact's for an edit, else the form's.
    public var avatarIdentity: String {
        contactAtOpen.map(MVContactNames.avatarIdentity) ?? form.avatarIdentity
    }

    // MARK: - Opening

    /// Fills the form: from the contact as the book holds it now (or the prefill), then any draft
    /// laid over it.
    public func open() async {
        await contacts.load()
        switch mode {
        case .new(let prefill):
            var start = prefill
            let writable = contacts.writableAddressbooks
            if start.addressbookId == nil || !writable.contains(where: { $0.id == start.addressbookId }) {
                let last = await drafts.lastAddressbookId()
                start.addressbookId = writable.first { $0.id == last }?.id ?? writable.first?.id
            }
            base = start
            form = start
            if let draft = await newDraft(draftKey, writable: writable, fallbackBook: start.addressbookId),
                !draft.form.sameContent(as: start)
            {
                restore(draft.form, savedAt: draft.savedAt)
            } else if draftKey != .new, let waiting = await newDraft(.new, writable: writable, fallbackBook: nil) {
                if waiting.form.isAboutTheSamePerson(as: start) {
                    // The unfinished contact is this person's: it is continued, not begun twice.
                    draftKey = .new
                    restore(waiting.form, savedAt: waiting.savedAt)
                } else {
                    waitingDraft = waiting.draft
                    waitingDraftName = waiting.form.typedName.isEmpty ? "one without a name" : waiting.form.typedName
                }
            }
        case .edit(let id):
            guard let contact = await currentContact(id) else {
                openFailure = "This contact no longer exists."
                isOpen = true
                return
            }
            contactAtOpen = contact
            base = MVContactForm(contact: contact)
            form = base
            if let draft = await drafts.load(.edit(id)), case .edit(_, let changes, let fingerprint) = draft.kind,
                !changes.isEmpty
            {
                form = base.applying(changes)
                draftStartedFingerprint = fingerprint
                restoredLine = Self.restoredText(
                    savedAt: draft.savedAt, changedSince: fingerprint != contact.formFingerprint, now: now(),
                    calendar: calendar)
            }
        }
        isOpen = true
    }

    /// A new contact's waiting draft with an address book this phone can still save to.
    private func newDraft(_ key: MVContactDraftKey, writable: [AddressbookSummaryResponse], fallbackBook: UUID?)
        async -> (draft: MVContactDraft, form: MVContactForm, savedAt: Date)?
    {
        guard let draft = await drafts.load(key), case .new(var saved) = draft.kind else { return nil }
        if !writable.contains(where: { $0.id == saved.addressbookId }) {
            saved.addressbookId = fallbackBook ?? writable.first?.id
        }
        return (draft, saved, draft.savedAt)
    }

    private func restore(_ saved: MVContactForm, savedAt: Date) {
        form = saved
        restoredLine = Self.restoredText(savedAt: savedAt, changedSince: false, now: now(), calendar: calendar)
    }

    /// "Open it" on the waiting line: this form gives way to the unfinished contact of the empty
    /// form. What was typed here stays in its own draft, for the next Add on the same person.
    public func openWaitingDraft() async {
        guard let waiting = waitingDraft, case .new(var saved) = waiting.kind else { return }
        await flushDraft()
        if !contacts.writableAddressbooks.contains(where: { $0.id == saved.addressbookId }) {
            saved.addressbookId = base.addressbookId
        }
        var blank = MVContactForm()
        blank.addressbookId = saved.addressbookId
        draftKey = .new
        base = blank
        removals = []
        waitingDraft = nil
        waitingDraftName = nil
        restore(saved, savedAt: waiting.savedAt)
    }

    private func currentContact(_ id: UUID) async -> ContactResponse? {
        if let known = contacts.contact(id: id) { return known }
        return try? await contacts.fetch(id)
    }

    /// "Restored what you had typed at 13:52." or "… on Tue 15 Dec, 13:52."; with "The contact
    /// changed since; your changes are laid over it." when it did.
    static func restoredText(savedAt: Date, changedSince: Bool, now: Date, calendar: Calendar) -> String {
        let moment = MVContactsClock.moment(savedAt, now: now, calendar: calendar)
        let when = calendar.isDate(savedAt, inSameDayAs: now) ? "at \(moment)" : "on \(moment)"
        let line = "Restored what you had typed \(when)."
        return changedSince ? "\(line) The contact changed since; your changes are laid over it." : line
    }

    // MARK: - Typing

    /// Whether the form holds anything the person would lose by closing it.
    public var isDirty: Bool { !form.sameContent(as: base) }

    /// Changes the form; the draft follows shortly after.
    public func update(_ change: (inout MVContactForm) -> Void) {
        var next = form
        change(&next)
        guard next != form else { return }
        form = next
        saveFailure = nil
        // Typing again after Discard: what is typed now is the draft, and Discard's Undo has gone.
        discarded = nil
        discardedLine = nil
        scheduleDraft()
    }

    private func scheduleDraft() {
        draftTask?.cancel()
        draftTask = Task { @MainActor [weak self, draftDelay] in
            try? await Task.sleep(for: draftDelay)
            guard !Task.isCancelled, let self else { return }
            await self.writeDraft()
        }
    }

    /// Writes the draft now: the app is leaving the screen, or a save is about to be sent.
    public func flushDraft() async {
        draftTask?.cancel()
        draftTask = nil
        await writeDraft()
    }

    /// The form left the screen (closed, swiped away). A draft kept only so Discard could be
    /// undone goes with it; anything still typed is kept as always.
    public func closed() async {
        isClosed = true
        await flushDraft()
    }

    private func writeDraft() async {
        guard isOpen, openFailure == nil, !isFinished else { return }
        guard isDirty else {
            if discarded == nil || isClosed { await drafts.remove(draftKey) }
            return
        }
        switch mode {
        case .new:
            var slot: String?
            if case .prefilled(let key) = draftKey { slot = key }
            await drafts.save(MVContactDraft(kind: .new(form), savedAt: now(), slot: slot))
        case .edit(let id):
            let fingerprint = draftStartedFingerprint ?? contactAtOpen?.formFingerprint ?? ""
            draftStartedFingerprint = fingerprint
            await drafts.save(
                MVContactDraft(
                    kind: .edit(contactId: id, changes: form.changes(from: base), fingerprint: fingerprint),
                    savedAt: now()))
        }
    }

    /// "Discard" on the restored line: the form goes back to the contact (or the empty new form).
    /// The draft stays on the phone, and Undo brings it back, until the form closes.
    public func discardRestored() {
        draftTask?.cancel()
        discarded = (form, restoredLine, draftStartedFingerprint)
        form = base
        removals = []
        restoredLine = nil
        discardedLine = "Discarded what you had typed."
    }

    /// Undo on "Discarded what you had typed.": the restored text is back, as it was.
    public func undoDiscard() {
        guard let discarded else { return }
        form = discarded.form
        restoredLine = discarded.line
        draftStartedFingerprint = discarded.fingerprint
        self.discarded = nil
        discardedLine = nil
    }

    // MARK: - Removing a line, and taking it back

    /// The rows of one list as the form draws them: the lines, and the ones just removed in their
    /// places.
    public func entryRows(_ list: MVContactFormRemoval.List) -> [MVContactFormRow<MVContactForm.Entry>] {
        MVContactFormRows.rows(entries(list), removals: removals, list: list)
    }

    public var addressRows: [MVContactFormRow<MVContactForm.Address>] {
        MVContactFormRows.rows(form.addresses, removals: removals, list: .addresses)
    }

    /// The birthday or the photo taken out, while it can be taken back.
    public var removedBirthday: MVContactFormRemoval? {
        removals.first { if case .birthday = $0.removed { true } else { false } }
    }

    public var removedPhoto: MVContactFormRemoval? {
        removals.first { if case .photo = $0.removed { true } else { false } }
    }

    private func entries(_ list: MVContactFormRemoval.List) -> [MVContactForm.Entry] {
        switch list {
        case .phones: form.phones
        case .emails: form.emails
        case .websites: form.websites
        case .addresses: []
        }
    }

    private func editEntries(_ list: MVContactFormRemoval.List, _ change: (inout [MVContactForm.Entry]) -> Void) {
        update { form in
            if list == .phones {
                change(&form.phones)
            } else if list == .emails {
                change(&form.emails)
            } else if list == .websites {
                change(&form.websites)
            }
        }
    }

    /// The red minus on a phone, mail address or website. A line with nothing typed in it just
    /// goes; one holding something stays struck through, with Undo.
    public func removeEntry(_ id: UUID, from list: MVContactFormRemoval.List) {
        guard let entry = entries(list).first(where: { $0.id == id }) else { return }
        let position = entryRows(list).firstIndex { $0.id == id } ?? 0
        editEntries(list) { $0.removeAll { $0.id == id } }
        guard !entry.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        removals.append(MVContactFormRemoval(id: entry.id, removed: .entry(entry), list: list, position: position))
    }

    public func removeAddress(_ id: UUID) {
        guard let address = form.addresses.first(where: { $0.id == id }) else { return }
        let position = addressRows.firstIndex { $0.id == id } ?? 0
        update { $0.addresses.removeAll { $0.id == id } }
        guard !address.isEmpty else { return }
        removals.append(
            MVContactFormRemoval(id: address.id, removed: .address(address), list: .addresses, position: position))
    }

    /// "Year unknown" on the birthday. Switched on, the year leaves the birthday and is remembered
    /// while the form is open; switched off again, that year comes back. Only a birthday that never
    /// had a year in this form gets one thirty years back, for the wheels to start from.
    public func setBirthdayYearUnknown(_ unknown: Bool) {
        guard let birthday = form.birthday, unknown == (birthday.year != nil) else { return }
        if unknown {
            yearBeforeUnknown = birthday.year
        }
        let year: Int? = unknown ? nil : (yearBeforeUnknown ?? calendar.component(.year, from: now()) - 30)
        update { form in
            form.birthday?.year = year
            form.birthday = form.birthday?.clamped
        }
    }

    public func removeBirthday() {
        let birthday = form.birthday
        let unread = form.unreadBirthday
        guard birthday != nil || unread != nil else { return }
        update {
            $0.birthday = nil
            $0.unreadBirthday = nil
        }
        removals.append(
            MVContactFormRemoval(id: UUID(), removed: .birthday(birthday, unread: unread), list: nil, position: 0))
    }

    public func removePhoto() {
        let photo = form.photo
        update { $0.photo = .removed }
        removals.append(MVContactFormRemoval(id: UUID(), removed: .photo(photo), list: nil, position: 0))
    }

    /// Undo on a removed line: it is back where it was, holding what it held.
    public func undoRemoval(_ id: UUID) {
        guard let removal = removals.first(where: { $0.id == id }) else { return }
        switch removal.removed {
        case .entry(let entry):
            guard let list = removal.list else { return }
            let at = MVContactFormRows.liveIndex(of: removal, in: entryRows(list))
            editEntries(list) { $0.insert(entry, at: min(at, $0.count)) }
        case .address(let address):
            let at = MVContactFormRows.liveIndex(of: removal, in: addressRows)
            update { $0.addresses.insert(address, at: min(at, $0.addresses.count)) }
        case .birthday(let birthday, let unread):
            update {
                $0.birthday = birthday
                $0.unreadBirthday = unread
            }
        case .photo(let photo):
            update { $0.photo = photo }
        }
        removals.removeAll { $0.id == id }
    }

    /// The person confirmed Discard when closing: nothing of this form is kept.
    public func discard() async {
        isFinished = true
        draftTask?.cancel()
        draftTask = nil
        await drafts.remove(draftKey)
    }

    // MARK: - Groups

    /// Every group the form offers as a chip: the book's, those this contact already has, and any
    /// named here.
    public var groupChoices: [String] {
        var seen = Set<String>()
        return (contacts.categoryNames + form.groups + newGroups).filter { seen.insert($0.lowercased()).inserted }
    }

    public func toggleGroup(_ name: String) {
        update { form in
            if let index = form.groups.firstIndex(of: name) {
                form.groups.remove(at: index)
            } else {
                form.groups.append(name)
            }
        }
    }

    /// "New group": names a group and puts the contact in it. A name that exists (in any case)
    /// selects that group instead of making a second one.
    public func addGroup(named raw: String) {
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        let existing = groupChoices.first { $0.lowercased() == name.lowercased() }
        let chosen = existing ?? name
        if existing == nil { newGroups.append(name) }
        if !form.groups.contains(chosen) { update { $0.groups.append(chosen) } }
    }

    // MARK: - Saving

    public var writableAddressbooks: [AddressbookSummaryResponse] { contacts.writableAddressbooks }

    /// Why Save is disabled, said beside it; `nil` when it can be pressed.
    public var saveBlockReason: String? {
        guard isOpen, openFailure == nil else { return nil }
        return form.saveBlockReason(isNew: isNew)
    }

    /// An edit nothing was changed in has nothing to save, and says so by a grey Save; a phone
    /// line without a digit keeps Save off too, its reason said at the line.
    public var canSave: Bool {
        isOpen && openFailure == nil && saveBlockReason == nil && form.phonesWithoutDigit.isEmpty && !isSaving
            && (isNew || isDirty)
    }

    /// Sends the form. Returns the saved contact, or `nil` with `saveFailure` saying why and the
    /// form and its draft left exactly as typed.
    @discardableResult
    public func save() async -> ContactResponse? {
        guard canSave else { return nil }
        isSaving = true
        saveFailure = nil
        defer { isSaving = false }
        await flushDraft()
        do {
            let saved: ContactResponse
            switch mode {
            case .new:
                guard let request = form.createRequest() else { return nil }
                saved = try await contacts.create(request)
                await drafts.setLastAddressbookId(request.addressbookId)
            case .edit(let id):
                // Measured against the contact as the book holds it now, so only what the person
                // changed is sent and every other line of the card stays as stored.
                let current = contacts.contact(id: id) ?? contactAtOpen
                guard let current else { return nil }
                let request = form.updateRequest(against: current)
                    .keeping(form.fieldsToSend(base: base, contact: current))
                saved = request.isEmpty ? current : try await contacts.update(id, request)
            }
            isFinished = true
            draftTask?.cancel()
            await drafts.remove(draftKey)
            base = form
            restoredLine = nil
            removals = []
            return saved
        } catch {
            saveFailure = Self.failureText(error, saving: true, book: savingBookName, isNew: isNew)
            return nil
        }
    }

    /// Deletes the contact being edited. `true` once the server confirmed.
    public func delete() async -> Bool {
        guard case .edit(let id) = mode else { return false }
        isDeleting = true
        deleteFailure = nil
        defer { isDeleting = false }
        do {
            try await contacts.delete(id)
            await discard()
            return true
        } catch {
            deleteFailure = Self.failureText(error, saving: false)
            return false
        }
    }

    /// The address book the form saves into, by its name: a refusal about "the address book" names
    /// it, also where the form never showed a choice of books.
    private var savingBookName: String? {
        guard isNew else { return contactAtOpen?.addressbookName }
        return contacts.addressbooks.first { $0.id == form.addressbookId }?.displayName
    }

    /// What the band under the bar says: what happened to the input, and no guessed cause. A
    /// refused save names the book it was meant for and says the typing is kept; a save the
    /// server answers with "not found" says what is gone (the contact, or for a new one its
    /// address book) instead of the server's bare words.
    static func failureText(_ error: Error, saving: Bool, book: String? = nil, isNew: Bool = false) -> String {
        if error.mvIsServerUnreachable {
            return saving
                ? "Not saved: the server cannot be reached. What you typed is kept on this phone; save again when you are online."
                : "Not deleted: the server cannot be reached."
        }
        guard saving else { return "Not deleted: \(error.mvUserMessage)" }
        let notFound = (error as? MVError)?.statusCode == 404
        let reason =
            notFound
            ? (isNew ? "the address book is no longer on the server" : "the contact is no longer on the server")
            : error.mvUserMessage.trimmingCharacters(in: .whitespacesAndNewlines)
        let sentence = reason.hasSuffix(".") ? reason : "\(reason)."
        return "Not saved\(book.map { " in “\($0)”" } ?? ""): \(sentence) What you typed is kept."
    }

    /// The delete question for this contact.
    public var deleteQuestion: MVContactsBulk.Question {
        let name = contactAtOpen.map(MVContactNames.shownName) ?? "this contact"
        return MVContactsBulk.deleteQuestion(names: [name])
    }
}
