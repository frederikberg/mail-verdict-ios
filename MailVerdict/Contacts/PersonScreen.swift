import Combine
import MailVerdictKit
import SwiftUI
import UIKit

/// A person's page: a contact, or any mail address that is not one. The header, four buttons that
/// hand off to the composer and the phone's own apps, the contact's lines (tap acts, long press
/// copies), the newest mail with the person; Edit, and in "…" Add to Group, Copy to Another Address
/// Book and Delete Contact. Its groups open the group's contacts. Someone who is not a contact can
/// be added, or added to a contact; a read-only contact can be copied into the person's own book.
/// Its mail and events open in the reader and on the event's page. Over the composer, where the
/// page is a sheet on a message being written, it only shows and hands off: Done closes it, and
/// what would start a second message or leave the sheet is not drawn as something to press.
struct PersonScreen: View {
    let ref: MVPersonRef
    let environment: AppEnvironment
    let connection: AppEnvironment.Connection
    /// Shown in a sheet over the composer: nothing is pushed under it and no second message starts.
    var overComposer = false

    @State private var store: MVPersonStore
    @State private var contacts: MVContactsStore
    @State private var formRequest: ContactFormRequest?
    @State private var pickGroup = false
    @State private var pickContact = false
    @State private var askDelete = false
    @State private var actionFailure: String?
    /// The header has scrolled off: the bar names whose page this is.
    @State private var headerIsHidden = false
    @Environment(\.openURL) private var openURL
    @Environment(\.dismiss) private var dismiss

    init(
        ref: MVPersonRef, environment: AppEnvironment, connection: AppEnvironment.Connection, overComposer: Bool = false
    ) {
        self.ref = ref
        self.environment = environment
        self.connection = connection
        self.overComposer = overComposer
        let holder = ContactsStoreHolder.shared
        let contacts = holder.store(for: connection, serverURL: environment.backendURL)
        _contacts = State(initialValue: contacts)
        _store = State(
            initialValue: MVPersonStore(
                ref: ref, contacts: contacts, backend: holder.backend ?? connection.apiClient,
                eventsBackend: connection.apiClient))
    }

    var body: some View {
        content
            .navigationTitle(headerIsHidden ? (store.page?.name ?? "") : "")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbar }
            // Over the composer the root's toasts lie under both sheets; an Undo is shown here.
            .overlay { if overComposer { ToastOverlay(store: environment.toasts) } }
            .sheet(item: $formRequest) { request in
                ContactFormScreen(request: request, connection: connection, serverURL: environment.backendURL) {
                    outcome in formFinished(request, outcome)
                }
            }
            .modifier(
                PersonActions(
                    page: store.page, contacts: contacts, pickGroup: $pickGroup, pickContact: $pickContact,
                    askDelete: $askDelete, failure: $actionFailure, addToGroup: addToGroup,
                    addToContact: addAddress, delete: deleteContact)
            )
            #if DEBUG
                .onReceive(NotificationCenter.default.publisher(for: ContactsDebugState.openForm)) { note in
                    formRequest = note.object as? ContactFormRequest
                }
                .screenshotReady(route: .person(ref), environment: environment, connection: connection)
            #endif
            .task {
                #if DEBUG
                    ContactsFixtures.activePersonStore = store
                #endif
                await store.load()
            }
    }

    @ViewBuilder
    private var content: some View {
        if store.wasDeleted {
            ContentUnavailableView {
                Label("This contact was deleted", systemImage: "person.crop.circle.badge.xmark")
            } actions: {
                Button("Back") { dismiss() }
            }
        } else if let page = store.page {
            pageView(page)
        } else if store.notFound {
            ContentUnavailableView("This contact no longer exists", systemImage: "person.crop.circle.badge.xmark")
        } else if let failure = store.loadFailure {
            ErrorStateView(message: failure) { Task { await store.load() } }
        } else {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        if overComposer {
            ToolbarItem(placement: .topBarLeading) {
                Button("Done") { dismiss() }.fontWeight(.semibold)
            }
        }
        if let page = store.page, !store.wasDeleted {
            if page.canEdit, let contact = store.contact {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Edit") { formRequest = ContactFormRequest(mode: .edit(contact.id)) }
                }
                ToolbarSpacer(.fixed, placement: .topBarTrailing)
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    optionsMenu(page)
                } label: {
                    Image(systemName: MVSymbols.options)
                }
                .accessibilityLabel("More")
            }
        }
    }

    @ViewBuilder
    private func optionsMenu(_ page: MVPersonPage) -> some View {
        ShareLink(item: page.shareText) {
            Label("Share as Text", systemImage: "square.and.arrow.up")
        }
        if case .address(let email, _) = ref, page.isNotAContact {
            Button {
                UIPasteboard.general.string = email
            } label: {
                Label("Copy Address", systemImage: "doc.on.doc")
            }
        }
        if page.canEdit {
            Button {
                pickGroup = true
            } label: {
                Label("Add to Group", systemImage: "tag")
            }
        }
        if let contact = store.contact, !otherBooks(for: contact).isEmpty {
            copyMenu(contact)
        }
        if page.canEdit {
            Button(role: .destructive) {
                askDelete = true
            } label: {
                Label("Delete Contact", systemImage: "trash")
            }
        }
    }

    private func copyMenu(_ contact: ContactResponse) -> some View {
        Menu {
            ForEach(otherBooks(for: contact)) { book in
                Button(book.displayName) {
                    formRequest = ContactFormRequest(mode: .new(prefill: .copy(of: contact, into: book.id)))
                }
            }
        } label: {
            Label("Copy to Another Address Book", systemImage: "doc.on.doc")
        }
    }

    private func formFinished(_ request: ContactFormRequest, _ outcome: ContactFormOutcome) {
        switch outcome {
        case .deleted:
            announceDeleted()
            dismiss()
        case .saved(let contact):
            // A new contact made from this page (added, or copied) gets its own page.
            if case .new = request.mode, store.contact?.id != contact.id, !overComposer {
                environment.navigationPath.append(.person(.contact(contact.id)))
            }
        case .cancelled:
            break
        }
    }

    private func pageView(_ page: MVPersonPage) -> PersonPageView {
        var view = PersonPageView(
            page: page, mail: store.mail, allMail: store.allMail, events: store.events, compose: compose,
            open: { openURL($0) })
        view.headerHidden = { hidden in headerIsHidden = hidden }
        if !overComposer { wireNavigation(&view, page: page) }
        if canAdd {
            view.addToContacts = { addToContacts() }
            view.copyToMyBook = { copyToMyBook() }
            if !contacts.writableContacts(matching: "").isEmpty { view.addToAContact = { pickContact = true } }
        }
        return view
    }

    /// The page's ways onward: a group's contacts, a mail in the reader, the person's mail search,
    /// an event's page, a new event with them.
    private func wireNavigation(_ view: inout PersonPageView, page: MVPersonPage) {
        view.showGroup = { name in environment.navigationPath.append(.contactGroup(name)) }
        view.openMail = { row in environment.navigationPath.append(.reader(row.reader)) }
        view.openAllMail = { search in environment.navigationPath.append(.mailSearch(search)) }
        view.openEvent = { key in environment.navigationPath.append(.calendarEvent(key)) }
        if NewEventEntry.isAvailable {
            let request = MVNewEventRequest(personName: page.name, personEmail: page.mailAddresses.first)
            view.newEvent = { NewEventEntry.open(request, environment: environment, connection: connection) }
        }
    }

    /// Someone not in the book can be added once it has an address book to go to.
    private var canAdd: Bool { !contacts.writableAddressbooks.isEmpty }

    private func otherBooks(for contact: ContactResponse) -> [AddressbookSummaryResponse] {
        contacts.writableAddressbooks.filter { $0.id != contact.addressbookId }
    }

    private func addToContacts() {
        guard case .address(let email, let name) = ref else { return }
        formRequest = ContactFormRequest(
            mode: .new(prefill: .newContact(name: name, email: email, addressbookId: nil)))
    }

    private func copyToMyBook() {
        guard let contact = store.contact else { return }
        formRequest = ContactFormRequest(mode: .new(prefill: .copy(of: contact, into: nil)))
    }

    /// Puts the contact into a group and says so, with Undo, in the slot.
    private func addToGroup(_ group: String) {
        guard let contact = store.contact, !contact.categories.contains(group) else { return }
        Task {
            do {
                _ = try await contacts.update(
                    contact.id, ContactUpdateRequest(categories: contact.categories + [group]))
                let contacts = contacts
                let id = contact.id
                announce(
                    MVContactsSelection.addedMessage(1, to: group, name: MVContactNames.shownName(contact))
                ) {
                    _ = await contacts.removeFromGroup(group, ids: [id])
                }
            } catch {
                actionFailure = "Not added to \(group): \(error.mvUserMessage)"
            }
        }
    }

    /// "Add to a Contact…": the address goes to the contact picked, said with Undo, since a row
    /// tapped one too high gives the address to the wrong person. A contact who had it already is
    /// told as such, with nothing to undo.
    private func addAddress(to contact: ContactResponse) {
        guard case .address(let email, _) = ref else { return }
        let alreadyThere = contact.emails.contains { $0.email.lowercased() == email.lowercased() }
        Task {
            do {
                _ = try await contacts.addEmail(email, to: contact.id)
                guard !alreadyThere else {
                    environment.toasts.show(
                        MVToast(
                            variant: .info, message: "\(MVContactNames.shownName(contact)) already has \(email)",
                            duration: 3))
                    return
                }
                let contacts = contacts
                let id = contact.id
                announce("Added \(email) to \(MVContactNames.shownName(contact))") {
                    try? await contacts.removeEmail(email, from: id)
                }
            } catch {
                actionFailure = "\(email) was not added to \(MVContactNames.shownName(contact)): \(error.mvUserMessage)"
            }
        }
    }

    private func announce(_ message: String, undo: @escaping @MainActor @Sendable () async -> Void) {
        let action: @Sendable () -> Void = { Task { @MainActor in await undo() } }
        environment.toasts.show(
            MVToast(
                variant: .success, message: message, duration: MVToast.undoSeconds, actionTitle: "Undo", action: action)
        )
    }

    /// Said over the screen the page returns to, as an event's delete is.
    private func announceDeleted() {
        environment.toasts.show(MVToast(variant: .success, message: "Contact deleted"))
    }

    private func deleteContact() {
        guard let contact = store.contact else { return }
        Task {
            do {
                try await contacts.delete(contact.id)
                announceDeleted()
                dismiss()
            } catch {
                actionFailure = "Not deleted: \(error.mvUserMessage)"
            }
        }
    }

    /// Over the composer the message being written is the one to this person; no second starts.
    /// A new mail goes out from the account of the newest mail with the person, else the default.
    private var compose: ((String) -> Void)? {
        guard !overComposer else { return nil }
        let account = store.lastAccountId
        return { address in
            guard environment.presentedCompose == nil else { return }
            environment.presentedCompose = ComposeIntent(
                kind: .mailto(MailtoLink(to: [address], fromAccountId: account)))
        }
    }
}

/// The page itself, drawn from `MVPersonPage` alone.
struct PersonPageView: View {
    let page: MVPersonPage
    let mail: MVPersonStore.MailState
    let allMail: [MVPersonAllMail]
    let events: MVPersonStore.EventsState?
    /// `nil` where no message can start (over the composer): the Mail button is left out, mail lines
    /// only copy.
    let compose: ((String) -> Void)?
    let open: (URL) -> Void
    /// Each of these `nil` draws its line as plain text: the page leads nowhere from here.
    var showGroup: ((String) -> Void)?
    var openMail: ((MVPersonMailRow) -> Void)?
    var openAllMail: ((SearchContext) -> Void)?
    var openEvent: ((MVEventKey) -> Void)?
    var newEvent: (() -> Void)?
    /// `nil` leaves the button out: there is no writable address book to add to.
    var addToContacts: (() -> Void)?
    var addToAContact: (() -> Void)?
    var copyToMyBook: (() -> Void)?
    /// Told whether the header has scrolled off the top.
    var headerHidden: ((Bool) -> Void)?

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        ScrollViewReader { proxy in
            scroll
                #if DEBUG
                    .onReceive(NotificationCenter.default.publisher(for: ContactsDebugState.scrollPersonToEnd)) { _ in
                        proxy.scrollTo(Self.endId, anchor: .bottom)
                    }
                #endif
        }
    }

    private static let endId = "person-page-end"

    private var scroll: some View {
        ScrollView {
            VStack(spacing: 16) {
                if let book = page.readOnlyBook { readOnlyNotice(book) }
                header
                actionButtons
                if page.isNotAContact { addButtons }
                lines
                if page.readOnlyBook != nil, let copyToMyBook {
                    Button(action: copyToMyBook) {
                        Label("Copy to My Address Book", systemImage: "doc.on.doc").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(PersonSecondaryButtonStyle())
                }
                if let notes = page.notes { notesCard(notes) }
                if !page.groups.isEmpty { groupsCard }
                mailSection
                if let events { PersonEventsSection(page: page, state: events, open: openEvent, newEvent: newEvent) }
                if let bookLine = page.bookLine {
                    Text(bookLine)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                }
                Color.clear.frame(height: 1).id(Self.endId)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 24)
        }
        .onScrollGeometryChange(for: Bool.self) { geometry in
            geometry.contentOffset.y + geometry.contentInsets.top > Self.headerHeight
        } action: { _, hidden in
            headerHidden?(hidden)
        }
        // What scrolls under the bar is covered there, so the photo never sits under its buttons.
        .scrollEdgeEffectStyle(.hard, for: .top)
        .background(Color(uiColor: .systemGroupedBackground))
    }

    /// About where the name has left the screen under the bar.
    private static let headerHeight: CGFloat = 150

    // MARK: Header

    private func readOnlyNotice(_ book: String) -> some View {
        Label {
            Text("From the address book **\(book)**, which is read-only. You can use this contact, not change it.")
        } icon: {
            Image(systemName: "lock")
        }
        .font(.subheadline)
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color(uiColor: .secondarySystemGroupedBackground)))
    }

    private var header: some View {
        VStack(spacing: 6) {
            AvatarView(identity: page.avatarIdentity, displayName: page.name, photo: page.photo, diameter: 96)
            Text(page.name)
                .font(.title2.weight(.bold))
                .multilineTextAlignment(.center)
                .textSelection(.enabled)
            if let subtitle = page.subtitle {
                Text(subtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            if page.isNotAContact {
                Text("Not in your contacts")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(Color(uiColor: .tertiarySystemFill)))
            }
        }
        .padding(.top, 8)
    }

    /// Four in a row; two by two at the accessibility sizes, where four words no longer fit. Where
    /// no message can start, Mail is left out rather than greyed, which would read as "no address".
    private var actionButtons: some View {
        let shown = page.actions.filter { $0.kind != .mail || compose != nil }
        let columns = dynamicTypeSize.isAccessibilitySize ? 2 : max(shown.count, 1)
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: columns), spacing: 8) {
            ForEach(shown) { action in
                PersonActionButton(action: action) { target in
                    if let url = target.url { open(url) } else { compose?(target.value) }
                }
            }
        }
    }

    /// A new contact for this address, or the address added to someone already in the book: full
    /// width, one above the other, so neither wraps; only those that can act are drawn.
    @ViewBuilder
    private var addButtons: some View {
        VStack(spacing: 8) {
            if let addToContacts {
                Button(action: addToContacts) {
                    Label("Add to Contacts", systemImage: "person.badge.plus").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
            }
            if let addToAContact {
                Button(action: addToAContact) {
                    Text("Add to a Contact…").frame(maxWidth: .infinity)
                }
                .buttonStyle(PersonSecondaryButtonStyle())
            }
        }
        .controlSize(.large)
    }

    // MARK: Lines

    @ViewBuilder
    private var lines: some View {
        if !page.phones.isEmpty {
            PersonCard(
                symbol: "phone", lines: page.phones, trailingSymbol: "message", valuesStayWhole: true, open: open,
                compose: compose)
        }
        if !page.emails.isEmpty {
            PersonCard(
                symbol: "envelope", lines: page.emails, trailingSymbol: nil, valuesStayWhole: true, open: open,
                compose: compose)
        }
        if !page.addresses.isEmpty {
            PersonCard(
                symbol: "mappin.and.ellipse", lines: page.addresses, trailingSymbol: "location", valuesStayWhole: false,
                open: open, compose: compose)
        }
        if let birthday = page.birthday { birthdayCard(birthday) }
        if !page.websites.isEmpty {
            PersonCard(
                symbol: "link", lines: page.websites, trailingSymbol: nil, valuesStayWhole: true, open: open,
                compose: compose)
        }
    }

    private func birthdayCard(_ birthday: MVPersonPage.Birthday) -> some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: "birthday.cake").foregroundStyle(.secondary).frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text("birthday").font(.caption).foregroundStyle(.secondary)
                Text(birthday.dateText)
            }
            Spacer()
            let tint: Color =
                switch birthday.nearness {
                case .today: MVPalette.birthdayToday
                case .thisWeek: MVPalette.birthdaySoon
                case .later: .secondary
                }
            Text(birthday.pill)
                .font(.caption.weight(.semibold))
                .foregroundStyle(tint)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(Capsule().fill(tint.opacity(0.15)))
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 14).fill(Color(uiColor: .secondarySystemGroupedBackground)))
        .contextMenu {
            Button("Copy", systemImage: "doc.on.doc") { UIPasteboard.general.string = birthday.dateText }
        }
    }

    /// Read by the event page's rule (`MVEventNotes`): a web link opens the browser, a mail
    /// address a new mail here (plain text where no mail can start), a number the phone's call.
    /// A long press copies the whole note.
    private func notesCard(_ notes: String) -> some View {
        PersonSection(title: "Notes") {
            Text(linked(notes))
                .environment(\.openURL, OpenURLAction(handler: openNoteLink))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
                .background(RoundedRectangle(cornerRadius: 14).fill(Color(uiColor: .secondarySystemGroupedBackground)))
                .textSelection(.enabled)
                .contextMenu {
                    Button("Copy", systemImage: "doc.on.doc") { UIPasteboard.general.string = notes }
                }
        }
    }

    private func linked(_ text: String) -> AttributedString {
        var result = AttributedString()
        for part in MVEventNotes.parts(text) {
            switch part {
            case .text(let plain):
                result += AttributedString(plain)
            case .link(let shown, let url):
                var link = AttributedString(shown)
                if compose != nil || !url.hasPrefix("mailto:") { link.link = URL(string: url) }
                result += link
            }
        }
        return result
    }

    private func openNoteLink(_ url: URL) -> OpenURLAction.Result {
        guard url.scheme == "mailto", let compose else { return .systemAction }
        compose(String(url.absoluteString.dropFirst("mailto:".count)))
        return .handled
    }

    /// Chips that open the group; where nothing can be opened (over the composer), the names as
    /// plain text, so nothing looks pressable that is not.
    @ViewBuilder
    private var groupsCard: some View {
        if showGroup == nil {
            PersonSection(title: "Groups") {
                Text(page.groups.joined(separator: ", "))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14)
                    .personCardBackground()
            }
        } else {
            groupChips
        }
    }

    private var groupChips: some View {
        PersonSection(title: "Groups") {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(page.groups, id: \.self) { group in
                        Button {
                            showGroup?(group)
                        } label: {
                            Label(group, systemImage: "tag")
                                .font(.subheadline.weight(.medium))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(Capsule().fill(Color(uiColor: .secondarySystemFill)))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    // MARK: Mail and events

    @ViewBuilder
    private var mailSection: some View {
        switch mail {
        case .loading:
            PersonSection(title: "Mail with \(page.shortName)") {
                ProgressView().frame(maxWidth: .infinity).padding(14).personCardBackground()
            }
        case .failed:
            PersonSection(title: "Mail with \(page.shortName)") {
                Text("Mail with \(page.shortName) could not be loaded.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14)
                    .personCardBackground()
            }
        case .loaded(let rows, _):
            if !rows.isEmpty {
                PersonSection(title: "Mail with \(page.shortName)") {
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(rows) { row in mailRow(row) }
                        ForEach(allMail) { line in allMailRow(line) }
                    }
                    .padding(14)
                    .personCardBackground()
                }
            }
        }
    }

    private func mailRow(_ row: MVPersonMailRow) -> some View {
        PersonTapRow(action: openMail.map { open in { open(row) } }) {
            HStack(alignment: .firstTextBaseline) {
                // Regular weight: in this app bold means unread, which these rows do not say.
                VStack(alignment: .leading, spacing: 2) {
                    Text(row.subject).font(.subheadline).foregroundStyle(.primary).lineLimit(1)
                    Text(row.snippet).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                Text(row.date).font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    /// "All mail with Lena · 47 mails", or with several addresses one line per address, naming it.
    /// "Message" is kept for text messages.
    private func allMailRow(_ line: MVPersonAllMail) -> some View {
        PersonTapRow(action: openAllMail.map { open in { open(line.search) } }) {
            HStack(alignment: .firstTextBaseline) {
                Text(MVAddressBreaks.wrappable(line.title))
                    .foregroundStyle(openAllMail == nil ? Color.primary : MVPalette.tint)
                    .lineLimit(2)
                Spacer(minLength: 8)
                Text(line.count == 1 ? "1 mail" : "\(line.count) mails").foregroundStyle(.secondary)
                if openAllMail != nil {
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                }
            }
            .font(.subheadline)
        }
    }
}

/// A row of the mail or events section: a whole-width button where it leads somewhere, the same
/// content as plain text where it does not.
struct PersonTapRow<Content: View>: View {
    let action: (() -> Void)?
    @ViewBuilder let content: Content

    var body: some View {
        if let action {
            Button(action: action) {
                content.contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        } else {
            content
        }
    }
}

/// "Events with Lena": the person's next events, each opening its page, and "New event with Lena"
/// where the quick sheet can open. Without shared events it holds only that line, never "None";
/// with neither it is left out.
struct PersonEventsSection: View {
    let page: MVPersonPage
    let state: MVPersonStore.EventsState
    let open: ((MVEventKey) -> Void)?
    let newEvent: (() -> Void)?

    var body: some View {
        if hasContent {
            PersonSection(title: "Events with \(page.shortName)") {
                VStack(alignment: .leading, spacing: 12) {
                    content
                    if let newEvent { newEventRow(newEvent) }
                }
                .padding(14)
                .background(
                    RoundedRectangle(cornerRadius: 14).fill(Color(uiColor: .secondarySystemGroupedBackground)))
            }
        }
    }

    private var hasContent: Bool {
        if case .loaded(let rows) = state, rows.isEmpty { return newEvent != nil }
        return true
    }

    @ViewBuilder
    private var content: some View {
        switch state {
        case .loading:
            ProgressView().frame(maxWidth: .infinity)
        case .failed:
            Text("Events with \(page.shortName) could not be loaded.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        case .loaded(let rows):
            ForEach(rows) { row in eventRow(row) }
        }
    }

    private func eventRow(_ row: MVPersonEventRow) -> some View {
        PersonTapRow(action: open.map { open in { open(row.key) } }) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Circle()
                    .fill(MVPalette.calendarColor(hex: row.colorHex))
                    .frame(width: 10, height: 10)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(row.title).font(.subheadline).foregroundStyle(.primary).lineLimit(1)
                    Text(row.detail).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
        }
    }

    private func newEventRow(_ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label("New Event with \(page.shortName)", systemImage: "plus")
                .font(.subheadline)
                .foregroundStyle(MVPalette.tint)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// One of the four buttons under the name: greyed without data; a long press lists every number or
/// address it could use.
struct PersonActionButton: View {
    let action: MVPersonPage.Action
    let perform: (MVPersonPage.Target) -> Void

    @ScaledMetric(relativeTo: .title3) private var symbolHeight: CGFloat = 24

    private var isEnabled: Bool { action.isEnabled }

    /// A card of the page's surface with the symbol in the tint; greyed without data.
    var body: some View {
        Button {
            if let primary = action.primary { perform(primary) }
        } label: {
            VStack(spacing: 4) {
                // One height for every symbol, so the four words sit on one line.
                Image(systemName: action.kind.symbol)
                    .font(.title3)
                    .frame(height: symbolHeight)
                    .foregroundStyle(isEnabled ? MVPalette.tint : Color.secondary.opacity(0.5))
                Text(action.kind.title)
                    .font(.caption.weight(.medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .foregroundStyle(isEnabled ? MVPalette.tint : Color.secondary)
            }
            .frame(maxWidth: .infinity, minHeight: 56)
            .padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 12).fill(Color(uiColor: .secondarySystemGroupedBackground)))
            .contentShape(RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .contextMenu {
            if isEnabled, action.targets.count > 1 {
                ForEach(action.targets) { target in
                    Button("\(target.label): \(target.value)") { perform(target) }
                }
            }
        }
    }
}

/// A card of lines of one kind, each with its small label above the value; tap acts, long press
/// copies.
struct PersonCard: View {
    let symbol: String
    let lines: [MVPersonPage.Line]
    let trailingSymbol: String?
    /// A mail address, a number or a web address wraps only after "@", ".", "/" or "-", onto a
    /// second line before anything is cut: wrapped anywhere, the system would hyphenate it into a
    /// value it does not hold.
    let valuesStayWhole: Bool
    let open: (URL) -> Void
    /// `nil` makes a mail line copy-only.
    let compose: ((String) -> Void)?

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(lines.enumerated()), id: \.element.id) { index, line in
                if index > 0 { Divider().padding(.leading, 50) }
                HStack(alignment: .center, spacing: 12) {
                    Image(systemName: symbol)
                        .foregroundStyle(.secondary)
                        .frame(width: 24)
                        .opacity(index == 0 ? 1 : 0)
                    lineContent(line)
                    if let trailingSymbol, let url = line.trailing {
                        // A full 44-point target of its own, apart from the line, which does
                        // something else (a call).
                        Button {
                            open(url)
                        } label: {
                            Image(systemName: trailingSymbol)
                                .foregroundStyle(MVPalette.tint)
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(trailingSymbol == "message" ? "Message \(line.value)" : "Directions")
                    }
                }
                .padding(.vertical, 10)
                .padding(.leading, 14)
                .padding(.trailing, line.trailing != nil && trailingSymbol != nil ? 4 : 14)
                .contextMenu {
                    Button("Copy", systemImage: "doc.on.doc") { UIPasteboard.general.string = line.value }
                }
            }
        }
        .personCardBackground()
    }
}

extension PersonCard {
    /// The label above the value; tap acts. A mail line where no message can start is plain text,
    /// copied by a long press like every line, never a greyed button.
    @ViewBuilder
    fileprivate func lineContent(_ line: MVPersonPage.Line) -> some View {
        if line.composeTo != nil && compose == nil {
            lineText(line)
        } else {
            Button {
                if let to = line.composeTo { compose?(to) } else if let url = line.tap { open(url) }
            } label: {
                lineText(line).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    fileprivate func lineText(_ line: MVPersonPage.Line) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(line.label).font(.caption).foregroundStyle(.secondary)
            value(line.value)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    fileprivate func value(_ text: String) -> some View {
        if valuesStayWhole {
            Text(MVAddressBreaks.wrappable(text))
                .foregroundStyle(.primary)
                .lineLimit(2)
                .minimumScaleFactor(0.85)
                .truncationMode(.middle)
        } else {
            Text(text).foregroundStyle(.primary).multilineTextAlignment(.leading)
        }
    }
}

/// A button that acts but is not the page's main one: the tint on the page's white card with a
/// tinted edge, so it never reads as greyed beside the greyed action buttons above it.
struct PersonSecondaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.semibold))
            .foregroundStyle(MVPalette.tint)
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity, minHeight: 50)
            .background(
                RoundedRectangle(cornerRadius: 14).fill(Color(uiColor: .secondarySystemGroupedBackground))
            )
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(MVPalette.tint.opacity(0.35), lineWidth: 1))
            .opacity(configuration.isPressed ? 0.6 : 1)
    }
}

/// A titled section of the page.
struct PersonSection<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.subheadline).foregroundStyle(.secondary).padding(.leading, 4)
            content
        }
    }
}

extension View {
    fileprivate func personCardBackground() -> some View {
        background(RoundedRectangle(cornerRadius: 14).fill(Color(uiColor: .secondarySystemGroupedBackground)))
    }
}

/// The person page's pickers and questions: Add to group, Add to a contact…, Delete, and the
/// sentence a failed action leaves. Kept apart from the screen's body so its presentation
/// modifiers stay few.
private struct PersonActions: ViewModifier {
    let page: MVPersonPage?
    let contacts: MVContactsStore
    @Binding var pickGroup: Bool
    @Binding var pickContact: Bool
    @Binding var askDelete: Bool
    @Binding var failure: String?
    let addToGroup: (String) -> Void
    let addToContact: (ContactResponse) -> Void
    let delete: () -> Void

    func body(content: Content) -> some View {
        let question = MVContactsBulk.deleteQuestion(names: [page?.name ?? "this contact"])
        return
            content
            .sheet(isPresented: $pickGroup) {
                ContactGroupPicker(groups: contacts.categoryNames, pick: addToGroup)
            }
            .sheet(isPresented: $pickContact) {
                ContactPicker(store: contacts, title: "Add to a Contact", pick: addToContact)
            }
            .confirmationDialog(question.title, isPresented: $askDelete, titleVisibility: .visible) {
                Button(question.confirm, role: .destructive, action: delete)
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(question.message)
            }
            .alert(
                failure ?? "", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })
            ) {
                Button("OK", role: .cancel) {}
            }
    }
}
