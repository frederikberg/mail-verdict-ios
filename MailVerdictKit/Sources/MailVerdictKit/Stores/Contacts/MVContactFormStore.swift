import Foundation
import Observation

/// The contact form: a new contact or an edit, its draft kept while it is typed, the save rule,
/// and what a save or a refusal leaves on screen. Nothing typed is lost: the draft is written
/// shortly after every change and at once when the app leaves the screen, and removed only after
/// the server accepted the save or the person confirmed Discard.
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
    }

    public var isNew: Bool {
        if case .new = mode { return true }
        return false
    }

    public var title: String { isNew ? "New contact" : "Edit contact" }

    /// The stored picture of the contact being edited, for the form's header.
    public var storedPhoto: MVAvatarPhotoSource? {
        guard let contact = contactAtOpen else { return nil }
        return contact.photo?.avatarSource(contactId: contact.id)
    }

    private var draftKey: MVContactDraftKey {
        switch mode {
        case .new: .new
        case .edit(let id): .edit(id)
        }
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
            if let draft = await drafts.load(.new), case .new(let saved) = draft.kind {
                // The waiting draft wins over the prefill: it is what the person typed last time.
                var restored = saved
                if !writable.contains(where: { $0.id == restored.addressbookId }) {
                    restored.addressbookId = start.addressbookId
                }
                if !restored.sameContent(as: start) {
                    form = restored
                    restoredLine = Self.restoredText(
                        savedAt: draft.savedAt, changedSince: false, now: now(), calendar: calendar)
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

    private func currentContact(_ id: UUID) async -> ContactResponse? {
        if let known = contacts.contact(id: id) { return known }
        return try? await contacts.fetch(id)
    }

    /// "Restored what you had typed at 13:52." or "… on Tue 15 Dec, 13:52."; with "The contact
    /// changed since; your changes are laid over it." when it did.
    static func restoredText(savedAt: Date, changedSince: Bool, now: Date, calendar: Calendar) -> String {
        let locale = calendar.locale ?? .current
        let time = DateFormatter()
        time.calendar = calendar
        time.timeZone = calendar.timeZone
        time.locale = locale
        time.setLocalizedDateFormatFromTemplate("jmm")
        var when = "at \(time.string(from: savedAt))"
        if !calendar.isDate(savedAt, inSameDayAs: now) {
            let day = DateFormatter()
            day.calendar = calendar
            day.timeZone = calendar.timeZone
            day.locale = Locale(identifier: "en_GB")
            day.dateFormat = "EEE d MMM"
            when = "on \(day.string(from: savedAt)), \(time.string(from: savedAt))"
        }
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

    private func writeDraft() async {
        guard isOpen, openFailure == nil, !isFinished else { return }
        guard isDirty else {
            await drafts.remove(draftKey)
            return
        }
        switch mode {
        case .new:
            await drafts.save(MVContactDraft(kind: .new(form), savedAt: now()))
        case .edit(let id):
            let fingerprint = draftStartedFingerprint ?? contactAtOpen?.formFingerprint ?? ""
            draftStartedFingerprint = fingerprint
            await drafts.save(
                MVContactDraft(
                    kind: .edit(contactId: id, changes: form.changes(from: base), fingerprint: fingerprint),
                    savedAt: now()))
        }
    }

    /// "Discard" on the restored line: the form goes back to the contact (or the empty new form)
    /// and the draft is gone.
    public func discardRestored() async {
        draftTask?.cancel()
        form = base
        restoredLine = nil
        draftStartedFingerprint = nil
        await drafts.remove(draftKey)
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

    public var canSave: Bool { isOpen && openFailure == nil && saveBlockReason == nil && !isSaving }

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
            return saved
        } catch {
            saveFailure = Self.failureText(error, saving: true)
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

    /// What the line under Save says: what happened to the input, and no guessed cause.
    static func failureText(_ error: Error, saving: Bool) -> String {
        if error.mvIsServerUnreachable {
            return saving
                ? "Not saved: the server cannot be reached. What you typed is kept on this phone; save again when you are online."
                : "Not deleted: the server cannot be reached."
        }
        return "\(saving ? "Not saved" : "Not deleted"): \(error.mvUserMessage)"
    }

    /// The delete question for this contact.
    public var deleteQuestion: MVContactsBulk.Question {
        let name = contactAtOpen.map(MVContactNames.shownName) ?? "this contact"
        return MVContactsBulk.deleteQuestion(names: [name])
    }
}
