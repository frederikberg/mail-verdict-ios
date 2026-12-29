import MailVerdictKit
import Observation
import UIKit

/// The reader screen's view state — which sheet or dialog is up — and the glue from a tapped
/// control to the session. Everything with rules in it lives in `ReaderSession`.
@Observable
@MainActor
final class ReaderScreenModel {
    struct AddressChoice: Identifiable {
        let id = UUID()
        let field: MVReaderLink.AddressField
        let address: String
        let line: [String]
        /// "Show Lena Hofmann": her page, while the calendar and contacts areas show.
        let person: MVConnections.PersonLink?
    }

    /// A number from the mail being added to a contact, while its picker is up.
    struct PhoneForContact: Identifiable {
        let id = UUID()
        let number: String
    }

    struct MoveRequest: Identifiable {
        let id = UUID()
        let accountId: UUID
        let currentFolderId: UUID
    }

    /// A chosen move target that is the glacier, waiting on the confirmation `GlacierMoveWarning`
    /// requires before it is actually sent — the reader moves one message at a time, so the count
    /// is always 1.
    struct PendingGlacierMove: Identifiable {
        let id = UUID()
        let target: MVMoveTarget
        let accountId: UUID
    }

    /// Archive or an explicit Move that would restore the open glaciered message to the mail
    /// server, waiting on `GlacierRestoreWarning`'s confirmation. Trash never reaches this: the
    /// bottom bar already turns it into Delete Forever for a glaciered message, which carries its
    /// own confirmation.
    struct PendingGlacierRestore: Identifiable {
        let id = UUID()
        let action: GlacierRestoreWarning.Action
        let moveTarget: MVMoveTarget?
        let moveAccountId: UUID?
    }

    struct EventDetailsRequest: Identifiable {
        let id: UUID
        let calendars: [MVCalendar]
    }

    /// An RSVP waiting on its confirmation sheet.
    struct ReplyRequest: Identifiable {
        let id = UUID()
        let messageId: UUID
        let reply: RespondRequest.Reply
    }

    struct CalendarChoice: Identifiable {
        let id = UUID()
        let messageId: UUID
        let calendars: [MVCalendar]
    }

    let session: ReaderSession
    @ObservationIgnored weak var pager: ReaderViewController?

    var addressChoice: AddressChoice?
    var moveRequest: MoveRequest?
    var pendingGlacierMove: PendingGlacierMove?
    var pendingGlacierRestore: PendingGlacierRestore?
    var eventDetails: EventDetailsRequest?
    var replyRequest: ReplyRequest?
    var calendarChoice: CalendarChoice?
    var noteMessageId: UUID?
    var noteText = ""
    var quickLookURL: URL?
    var confirmingDeleteForever = false
    /// A tapped `tel:`/`sms:` link, or a detected phone number, awaiting the user's confirmation
    /// before it leaves the app.
    var confirmingPhoneHandoff: URL?
    /// A tapped `http`/`https` link, awaiting the choice of opening it inside the app or handing
    /// it to the system.
    var confirmingLinkOpen: URL?
    var phoneForContact: PhoneForContact?
    /// Debug screenshots only: the Options menu's content in a sheet, since a system menu
    /// cannot be opened without a touch.
    var optionsPreview = false
    /// With `optionsPreview`: only the tools, the Assistant submenu laid open, so the lines that
    /// lead to calendar and contacts are on the picture.
    var optionsPreviewShowsTools = false

    @ObservationIgnored private let environment: AppEnvironment
    @ObservationIgnored private let connection: AppEnvironment.Connection
    @ObservationIgnored private let close: @MainActor () -> Void

    init(
        context: ReaderContext, environment: AppEnvironment, connection: AppEnvironment.Connection, theme: MVCanvas,
        close: @escaping @MainActor () -> Void
    ) {
        self.environment = environment
        self.connection = connection
        self.close = close
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
        session = ReaderSession(
            context: context, api: connection.apiClient, ledger: connection.intentLedger,
            placeResolver: connection.placeResolver, theme: theme, darkensMail: environment.darkensMail,
            cacheDirectory: caches ?? FileManager.default.temporaryDirectory, threadCache: connection.threadCache,
            referenceCache: connection.referenceCache, offlineCache: connection.offlineCache)
        // Held weakly by the hub, so the subscription ends with the reader.
        _ = connection.liveEventHub.subscribe(session)
        session.onToast = { [weak environment] toast in
            environment?.toasts.show(toast)
        }
        session.onCurrentRemoved = { [weak self] removal in
            switch removal {
            case .advance(_, let direction): self?.pager?.slideToCurrent(from: direction)
            case .exhausted: self?.close()
            }
        }
    }

    var primary: MessageDetail? { session.currentPrimary }

    var offlineNotice: MVOfflineNotice? {
        session.offlineNotice(reachability: connection.reachability)
    }

    /// Where the people and events of this mail lead; nothing while the calendar and contacts
    /// areas do not show.
    var connections: MVConnections { MVConnections(shell: environment.shell) }

    /// The Options menu's input, with what the app around the reader offers.
    var optionsContext: MVMessageContext? {
        session.optionsContext(
            offersCalendarAndContacts: connections.areasAreReachable, offersNewEvent: NewEventEntry.isAvailable)
    }

    /// A person's or an event's page, pushed over the reader; Back returns to the mail.
    func show(_ route: Route) {
        environment.navigationPath.append(route)
    }

    var senderEmail: String { extractEmail(primary?.fromAddr) }

    var senderDomain: String {
        String(senderEmail.split(separator: "@").dropFirst().first ?? "")
    }

    func didDisappear() {
        session.cleanUp()
    }

    // MARK: Bars

    func page(_ direction: MVAutoAdvanceDirection) {
        pager?.turn(direction)
    }

    func archive() {
        // Archive on a glaciered message restores it to the mail server -- confirmed first,
        // the same way entering the glacier is, rather than performed straight away. Trash
        // needs no equivalent gate: `isCurrentInTrash || isCurrentInGlacier` already turns it
        // into Delete Forever before this is ever reached.
        if session.isCurrentInGlacier {
            pendingGlacierRestore = PendingGlacierRestore(action: .archive, moveTarget: nil, moveAccountId: nil)
            return
        }
        apply(session.remove(with: .archive))
    }
    func delete() { apply(session.remove(with: .trash)) }
    func deleteForever() { apply(session.remove(with: .expunge)) }

    func confirmGlacierRestore() {
        guard let pending = pendingGlacierRestore else { return }
        pendingGlacierRestore = nil
        switch pending.action {
        case .archive:
            apply(session.remove(with: .archive))
        case .move:
            guard let target = pending.moveTarget, let accountId = pending.moveAccountId else { return }
            performMove(target: target, accountId: accountId)
        case .trash:
            break
        }
    }

    private func apply(_ outcome: ReaderActionOutcome) {
        switch outcome {
        case .stay: break
        case .advance(_, let direction): pager?.slideToCurrent(from: direction)
        case .close: close()
        }
    }

    // MARK: Options

    func perform(_ action: MVMessageUIAction) {
        guard let message = primary else { return }
        switch action {
        case .reply, .replyAll, .forward:
            environment.presentedCompose = session.composeIntent(for: action)
        case .notSpam, .spam:
            apply(session.remove(with: action == .spam ? .spam : .notSpam))
        case .markRead, .markUnread:
            Task { await session.setRead(action == .markRead) }
        case .star, .unstar:
            Task { await session.setStarred(action == .star) }
        case .moveTo:
            moveRequest = MoveRequest(accountId: message.accountId, currentFolderId: message.folderId)
        case .moveToJunk:
            apply(session.remove(with: .spam))
        case .notJunk:
            apply(session.remove(with: .notSpam))
        case .archive:
            archive()
        case .findInMessage:
            pager?.presentFind()
        case .loadImagesOnce:
            Task { await session.loadImagesOnce(messageId: message.id) }
        case .alwaysLoadFromSender:
            Task { await session.alwaysLoadImages(messageId: message.id, from: .sender) }
        case .alwaysLoadFromDomain:
            Task { await session.alwaysLoadImages(messageId: message.id, from: .domain) }
        case .showOriginalColours, .showInDark:
            session.toggleScheme(messageId: message.id)
        case .originalColoursOnly:
            break
        case .shareMessageFile:
            Task {
                do {
                    let url = try await session.rawMessageFile()
                    pager?.presentShare(url)
                } catch {
                    showError("Could not download the message file", error)
                }
            }
        case .newEventFromMail:
            NewEventEntry.open(
                .from(subject: message.subject, messageId: message.id), environment: environment, connection: connection
            )
        case .askAboutMail, .summariseMail, .draftReplyWithAssistant, .addToCalendarWithAssistant,
            .addToContactsWithAssistant:
            guard let intent = action.assistantIntent else { return }
            Task {
                await environment.openAssistantChat(
                    .mail(messageId: message.id, intent: intent), connection: connection)
            }
        case .addRule:
            Task { await environment.openAssistantChat(.rule(messageId: message.id), connection: connection) }
        case .showInFolder:
            Task {
                if let route = await session.showInFolderRoute() {
                    environment.navigationPath.append(route)
                }
            }
        case .delete:
            delete()
        case .deleteForever:
            confirmingDeleteForever = true
        case .archiveConversation:
            apply(session.removeConversation(with: .archive))
        case .deleteConversation:
            apply(session.removeConversation(with: .trash))
        }
    }

    func move(to target: MVMoveTarget, accountId: UUID) {
        guard target.folderId(forAccount: accountId) != nil else { return }
        // The glacier is the one Move-picker target that is not on the mail server at all —
        // confirmed before it happens, naming the count, rather than performed straight away like
        // every other target.
        if target.isGlacier {
            pendingGlacierMove = PendingGlacierMove(target: target, accountId: accountId)
            return
        }
        // The reverse direction: moving the open glaciered message to an ordinary folder
        // restores it to the mail server, the same consequence Archive has.
        if session.isCurrentInGlacier {
            pendingGlacierRestore = PendingGlacierRestore(
                action: .move, moveTarget: target, moveAccountId: accountId)
            return
        }
        performMove(target: target, accountId: accountId)
    }

    func confirmGlacierMove() {
        guard let pending = pendingGlacierMove else { return }
        pendingGlacierMove = nil
        performMove(target: pending.target, accountId: pending.accountId)
    }

    private func performMove(target: MVMoveTarget, accountId: UUID) {
        guard let folderId = target.folderId(forAccount: accountId) else { return }
        apply(
            session.remove(
                with: .move, targetFolderId: folderId, targetName: target.name, targetIsGlacier: target.isGlacier))
    }

    // MARK: Page controls

    func handle(_ navigation: MVReaderNavigation) {
        switch navigation {
        case .control(let link):
            handle(link)
        case .web(let url):
            confirmingLinkOpen = url
        case .mailto(let url):
            if let link = parseMailto(url.absoluteString) {
                environment.presentedCompose = ComposeIntent(kind: .mailto(link))
            }
        case .phone(let url):
            confirmingPhoneHandoff = url
            // The question names whose number it is; the book is read from the phone's copy.
            if offersPhoneToContact { Task { await contactsStore.load() } }
        case .allow, .anchor, .ignore:
            break
        }
    }

    var phoneHandoffIsMessage: Bool { confirmingPhoneHandoff?.scheme?.lowercased() == "sms" }

    /// The number a `tel:` or `sms:` link names, as the mail wrote it.
    var phoneHandoffNumber: String {
        guard let url = confirmingPhoneHandoff else { return "" }
        let raw = url.absoluteString.split(separator: ":", maxSplits: 1).last.map(String.init) ?? ""
        let number = raw.split(separator: "?").first.map(String.init) ?? raw
        return number.removingPercentEncoding ?? number
    }

    /// "Add to a Contact…" beside the call: offered while the contacts show.
    var offersPhoneToContact: Bool { connections.areasAreReachable }

    /// The contact the number in the question belongs to, while the contacts show: the question
    /// names them and offers their page instead of adding the number to someone.
    var phoneOwner: MVPhoneOwner? {
        guard offersPhoneToContact, confirmingPhoneHandoff != nil else { return nil }
        return contactsStore.owner(ofPhone: phoneHandoffNumber)
    }

    func showPhoneOwner() {
        guard let owner = phoneOwner, let route = connections.person(contactId: owner.contactId) else { return }
        confirmingPhoneHandoff = nil
        show(route)
    }

    func choosePhoneContact() {
        let number = phoneHandoffNumber
        confirmingPhoneHandoff = nil
        guard !number.isEmpty else { return }
        phoneForContact = PhoneForContact(number: number)
    }

    /// The address book the picker lists; made, and read, only when someone adds a number.
    var contactsStore: MVContactsStore {
        ContactsStoreHolder.shared.store(for: connection, serverURL: environment.backendURL)
    }

    /// Said with Undo, as the person page's "Add to a Contact…" is: a row tapped one too high gives
    /// the number to the wrong person. A number the contact already had is nothing to undo, and is
    /// said as such.
    func addPhone(_ number: String, to contact: ContactResponse) {
        let digits = MVContactSearchIndex.digits(number)
        let alreadyThere = contact.phones.contains { MVContactSearchIndex.digits($0.number) == digits }
        Task {
            do {
                let store = contactsStore
                let saved = try await store.addPhone(number, to: contact.id)
                guard !alreadyThere else {
                    environment.toasts.show(
                        MVToast(
                            variant: .info, message: "\(MVContactNames.shownName(saved)) already has this number",
                            duration: 3))
                    return
                }
                let message = "Added to \(MVContactNames.shownName(saved))"
                let id = contact.id
                let action: @Sendable () -> Void = {
                    Task { @MainActor in try? await store.removePhone(number, from: id) }
                }
                environment.toasts.show(
                    MVToast(variant: .success, message: message, duration: 6, actionTitle: "Undo", action: action))
            } catch {
                showError("\(number) was not added to \(MVContactNames.shownName(contact))", error)
            }
        }
    }

    func confirmPhoneHandoff() {
        guard let url = confirmingPhoneHandoff else { return }
        confirmingPhoneHandoff = nil
        UIApplication.shared.open(url)
    }

    /// A number offered for a call can take a text message instead.
    func messagePhone() {
        let number = phoneHandoffNumber.filter { $0.isNumber || $0 == "+" }
        confirmingPhoneHandoff = nil
        guard !number.isEmpty, let url = URL(string: "sms:\(number)") else { return }
        UIApplication.shared.open(url)
    }

    func openLinkInApp() {
        guard let url = confirmingLinkOpen else { return }
        confirmingLinkOpen = nil
        pager?.presentSafari(url)
    }

    func openLinkInSystemBrowser() {
        guard let url = confirmingLinkOpen else { return }
        confirmingLinkOpen = nil
        UIApplication.shared.open(url)
    }

    private func handle(_ link: MVReaderLink) {
        switch link {
        case .address(let messageId, let field, let index):
            if let found = session.addresses(messageId: messageId, field: field, index: index) {
                addressChoice = AddressChoice(
                    field: field, address: found.address, line: found.line,
                    person: connections.person(written: found.written))
            }
        case .attachment(let messageId, let attachmentId):
            openAttachment(messageId: messageId, attachmentId: attachmentId)
        case .shareAttachment(let messageId, let attachmentId):
            shareAttachment(messageId: messageId, attachmentId: attachmentId)
        case .images(let messageId, let choice):
            Task {
                switch choice {
                case .once: await session.loadImagesOnce(messageId: messageId)
                case .sender, .domain: await session.alwaysLoadImages(messageId: messageId, from: choice)
                }
            }
        case .draft(let messageId):
            environment.presentedCompose = ComposeIntent(kind: .draft(messageId: messageId))
        case .retry:
            session.retry(session.currentRowId)
        case .invitation(let messageId, let action):
            handleInvitation(action, messageId: messageId)
        case .openMessage(let messageId):
            session.openMessage(messageId)
        }
    }

    func openAttachment(messageId: UUID, attachmentId: UUID) {
        Task {
            do {
                quickLookURL = try await session.attachmentFile(messageId: messageId, attachmentId: attachmentId)
            } catch {
                showError("Could not open the attachment", error)
            }
        }
    }

    func shareAttachment(messageId: UUID, attachmentId: UUID) {
        Task {
            do {
                let url = try await session.attachmentFile(messageId: messageId, attachmentId: attachmentId)
                pager?.presentShare(url)
            } catch {
                showError("Could not download the attachment", error)
            }
        }
    }

    func copy(_ text: String) {
        UIPasteboard.general.string = text
        environment.toasts.show(MVToast(variant: .info, message: "Copied \(text)", duration: 2))
    }

    func compose(to address: String) {
        environment.presentedCompose = ComposeIntent(kind: .mailto(MailtoLink(to: [address])))
    }

    // MARK: Invitation card

    private func handleInvitation(_ action: MVInvitationLinkAction, messageId: UUID) {
        guard let store = session.invitationStore(for: messageId), let model = store.model else { return }
        switch action {
        case .addToCalendar:
            calendarChoice = CalendarChoice(messageId: messageId, calendars: model.writableCalendars)
        case .toggleAlwaysUse:
            store.toggleAlwaysUse()
        case .respond(let reply):
            if store.confirmation(for: reply) != nil {
                replyRequest = ReplyRequest(messageId: messageId, reply: reply)
            } else {
                run { await store.respond(reply, sendReply: false) }
            }
        case .sendAgain:
            run { await store.sendAgain() }
        case .confirmChange:
            run { await store.confirmChange() }
        case .retry:
            run { await store.retry() }
        case .note:
            noteText = model.comment
            noteMessageId = messageId
        case .eventDetails:
            guard let objectId = model.invitation.objectId else { return }
            if let page = connections.event(objectId: objectId, recurrenceId: nil) {
                show(page)
            } else {
                eventDetails = EventDetailsRequest(id: objectId, calendars: model.calendars)
            }
        }
    }

    func addInvitation(_ choice: CalendarChoice, to calendarId: UUID) {
        guard let store = session.invitationStore(for: choice.messageId) else { return }
        run { await store.add(to: calendarId) }
    }

    /// The confirmation sheet's answer: the note typed there travels with the reply.
    func answer(_ request: ReplyRequest, note: String, sendReply: Bool) {
        guard let store = session.invitationStore(for: request.messageId) else { return }
        store.setComment(note)
        run { await store.respond(request.reply, sendReply: sendReply) }
    }

    func saveNote() {
        guard let messageId = noteMessageId else { return }
        session.invitationStore(for: messageId)?.setComment(noteText)
        noteMessageId = nil
    }

    private func run(_ request: @escaping @MainActor () async -> String?) {
        Task {
            if let failure = await request() {
                environment.toasts.show(MVToast(variant: .error, message: failure, duration: 0))
            }
        }
    }

    private func showError(_ lead: String, _ error: Error) {
        let detail = error.mvUserMessage
        environment.toasts.show(MVToast(variant: .error, message: "\(lead): \(detail)", duration: 0))
    }
}
