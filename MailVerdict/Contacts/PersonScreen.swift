import Combine
import MailVerdictKit
import SwiftUI
import UIKit

/// A person's page: a contact, or any mail address that is not one. The header, four buttons that
/// hand off to the composer and the phone's own apps, the contact's lines (tap acts, long press
/// copies), the newest mail with the person, and where events with them will be; Edit, and in
/// "…" Add to group, Copy to another address book and Delete. Someone who is not a contact can be
/// added, or added to a contact; a read-only contact can be copied into the person's own book.
struct PersonScreen: View {
    let ref: MVPersonRef
    let environment: AppEnvironment
    let connection: AppEnvironment.Connection

    @State private var store: MVPersonStore
    @State private var contacts: MVContactsStore
    @State private var formRequest: ContactFormRequest?
    @State private var pickGroup = false
    @State private var pickContact = false
    @State private var askDelete = false
    @State private var actionFailure: String?
    @Environment(\.openURL) private var openURL
    @Environment(\.dismiss) private var dismiss

    init(ref: MVPersonRef, environment: AppEnvironment, connection: AppEnvironment.Connection) {
        self.ref = ref
        self.environment = environment
        self.connection = connection
        let holder = ContactsStoreHolder.shared
        let contacts = holder.store(for: connection, serverURL: environment.backendURL)
        _contacts = State(initialValue: contacts)
        _store = State(
            initialValue: MVPersonStore(
                ref: ref, contacts: contacts, backend: holder.backend ?? connection.apiClient))
    }

    var body: some View {
        content
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbar }
            .sheet(item: $formRequest) { request in
                ContactFormScreen(request: request, connection: connection, serverURL: environment.backendURL) {
                    outcome in
                    switch outcome {
                    case .deleted:
                        dismiss()
                    case .saved(let contact):
                        // A new contact made from this page (added, or copied) gets its own page.
                        if case .new = request.mode, store.contact?.id != contact.id {
                            environment.navigationPath.append(.person(.contact(contact.id)))
                        }
                    case .cancelled:
                        break
                    }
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
            PersonPageView(
                page: page, mail: store.mail, allMail: store.allMail, compose: compose, open: { openURL($0) },
                showGroup: showGroup,
                addToContacts: canAdd ? addToContacts : nil,
                addToAContact: canAdd && !contacts.writableContacts(matching: "").isEmpty
                    ? { pickContact = true } : nil,
                copyToMyBook: canAdd ? copyToMyBook : nil)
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
        if let page = store.page, !store.wasDeleted {
            if page.canEdit, let contact = store.contact {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Edit") { formRequest = ContactFormRequest(mode: .edit(contact.id)) }
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    ShareLink(item: page.shareText) {
                        Label("Share as Text", systemImage: "square.and.arrow.up")
                    }
                    if page.canEdit {
                        Button {
                            pickGroup = true
                        } label: {
                            Label("Add to group", systemImage: "tag")
                        }
                    }
                    if let contact = store.contact, !otherBooks(for: contact).isEmpty {
                        Menu {
                            ForEach(otherBooks(for: contact)) { book in
                                Button(book.displayName) {
                                    formRequest = ContactFormRequest(
                                        mode: .new(prefill: .copy(of: contact, into: book.id)))
                                }
                            }
                        } label: {
                            Label("Copy to another address book", systemImage: "doc.on.doc")
                        }
                    }
                    if page.canEdit {
                        Button(role: .destructive) {
                            askDelete = true
                        } label: {
                            Label("Delete contact", systemImage: "trash")
                        }
                    }
                } label: {
                    Image(systemName: MVSymbols.options)
                }
                .accessibilityLabel("More")
            }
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

    private func addToGroup(_ group: String) {
        guard let contact = store.contact, !contact.categories.contains(group) else { return }
        Task {
            do {
                _ = try await contacts.update(
                    contact.id, ContactUpdateRequest(categories: contact.categories + [group]))
            } catch {
                actionFailure = "Not added to \(group): \(error.mvUserMessage)"
            }
        }
    }

    private func addAddress(to contact: ContactResponse) {
        guard case .address(let email, _) = ref else { return }
        Task {
            do {
                _ = try await contacts.addEmail(email, to: contact.id)
            } catch {
                actionFailure = "\(email) was not added to \(MVContactNames.shownName(contact)): \(error.mvUserMessage)"
            }
        }
    }

    private func deleteContact() {
        guard let contact = store.contact else { return }
        Task {
            do {
                try await contacts.delete(contact.id)
                dismiss()
            } catch {
                actionFailure = "Not deleted: \(error.mvUserMessage)"
            }
        }
    }

    private func compose(_ address: String) {
        guard environment.presentedCompose == nil else { return }
        environment.presentedCompose = ComposeIntent(kind: .mailto(MailtoLink(to: [address])))
    }

    /// A group chip goes to the list narrowed to that group: back to the list this page was opened
    /// from, or onto a list pushed here.
    private func showGroup(_ name: String) {
        let contacts = ContactsStoreHolder.shared.store(for: connection, serverURL: environment.backendURL)
        Task { await contacts.setFilter(.group("category:\(name)")) }
        contacts.setQuery("")
        if let index = environment.navigationPath.lastIndex(of: .contacts) {
            environment.navigationPath.removeSubrange((index + 1)...)
        } else {
            environment.navigationPath.append(.contacts)
        }
    }
}

/// The page itself, drawn from `MVPersonPage` alone.
struct PersonPageView: View {
    let page: MVPersonPage
    let mail: MVPersonStore.MailState
    let allMail: (title: String, count: Int)?
    let compose: (String) -> Void
    let open: (URL) -> Void
    let showGroup: (String) -> Void
    /// `nil` greys the button: there is no writable address book to add to.
    var addToContacts: (() -> Void)?
    var addToAContact: (() -> Void)?
    var copyToMyBook: (() -> Void)?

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
                if let notes = page.notes { notesCard(notes) }
                if !page.groups.isEmpty { groupsCard }
                mailSection
                eventsSection
                if page.readOnlyBook != nil {
                    Button {
                        copyToMyBook?()
                    } label: {
                        Label("Copy to my address book", systemImage: "doc.on.doc")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .disabled(copyToMyBook == nil)
                }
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
        .background(Color(uiColor: .systemGroupedBackground))
    }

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

    private var actionButtons: some View {
        HStack(spacing: 8) {
            ForEach(page.actions) { action in
                PersonActionButton(action: action) { target in
                    if let url = target.url { open(url) } else { compose(target.value) }
                }
            }
        }
    }

    /// A new contact for this address, or the address added to someone already in the book.
    private var addButtons: some View {
        HStack(spacing: 8) {
            Button {
                addToContacts?()
            } label: {
                Label("Add to contacts", systemImage: "person.badge.plus").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .disabled(addToContacts == nil)
            Button {
                addToAContact?()
            } label: {
                Text("Add to a contact…").frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .disabled(addToAContact == nil)
        }
        .controlSize(.large)
    }

    // MARK: Lines

    @ViewBuilder
    private var lines: some View {
        if !page.phones.isEmpty {
            PersonCard(symbol: "phone", lines: page.phones, trailingSymbol: "message", open: open, compose: compose)
        }
        if !page.emails.isEmpty {
            PersonCard(symbol: "envelope", lines: page.emails, trailingSymbol: nil, open: open, compose: compose)
        }
        if !page.addresses.isEmpty {
            PersonCard(
                symbol: "mappin.and.ellipse", lines: page.addresses, trailingSymbol: "location", open: open,
                compose: compose)
        }
        if let birthday = page.birthday { birthdayCard(birthday) }
        if !page.websites.isEmpty {
            PersonCard(symbol: "link", lines: page.websites, trailingSymbol: nil, open: open, compose: compose)
        }
    }

    private func birthdayCard(_ birthday: MVPersonPage.Birthday) -> some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: "birthday.cake").foregroundStyle(.secondary).frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text("Birthday").font(.caption).foregroundStyle(.secondary)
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

    private func notesCard(_ notes: String) -> some View {
        PersonSection(title: "Notes") {
            Text(linked(notes))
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
        for run in MVLinkRuns.runs(text) {
            var part = AttributedString(run.text)
            if let url = run.url { part.link = url }
            result += part
        }
        return result
    }

    private var groupsCard: some View {
        PersonSection(title: "Groups") {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(page.groups, id: \.self) { group in
                        Button {
                            showGroup(group)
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
                        ForEach(rows) { row in
                            // A row shows the conversation; it does not open it.
                            HStack(alignment: .firstTextBaseline) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(row.subject).font(.subheadline.weight(.semibold)).lineLimit(1)
                                    Text(row.snippet).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                                }
                                Spacer()
                                Text(row.date).font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                        if let allMail {
                            HStack {
                                Text(allMail.title)
                                Spacer()
                                Text("\(allMail.count)").foregroundStyle(.secondary)
                            }
                            .font(.subheadline)
                        }
                    }
                    .padding(14)
                    .personCardBackground()
                }
            }
        }
    }

    /// Events with the person need a server search that is not there yet; the section holds only
    /// the way to make one, greyed until the quick sheet exists, and never says "None".
    private var eventsSection: some View {
        PersonSection(title: "Events with \(page.shortName)") {
            Button {
            } label: {
                Label("New event with \(page.shortName)", systemImage: "plus")
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .disabled(true)
            .padding(14)
            .personCardBackground()
        }
    }
}

/// One of the four buttons under the name: greyed without data; a long press lists every number or
/// address it could use.
struct PersonActionButton: View {
    let action: MVPersonPage.Action
    let perform: (MVPersonPage.Target) -> Void

    var body: some View {
        Button {
            if let primary = action.primary { perform(primary) }
        } label: {
            VStack(spacing: 4) {
                Image(systemName: action.kind.symbol).font(.title3)
                Text(action.kind.title).font(.caption.weight(.medium)).lineLimit(1).minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity, minHeight: 56)
        }
        .buttonStyle(.bordered)
        .disabled(!action.isEnabled)
        .contextMenu {
            if action.targets.count > 1 {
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
    let open: (URL) -> Void
    let compose: (String) -> Void

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(lines.enumerated()), id: \.element.id) { index, line in
                if index > 0 { Divider().padding(.leading, 50) }
                HStack(alignment: .center, spacing: 12) {
                    Image(systemName: symbol)
                        .foregroundStyle(.secondary)
                        .frame(width: 24)
                        .opacity(index == 0 ? 1 : 0)
                    Button {
                        if let to = line.composeTo { compose(to) } else if let url = line.tap { open(url) }
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(line.label).font(.caption).foregroundStyle(.secondary)
                            Text(line.value).foregroundStyle(.primary).multilineTextAlignment(.leading)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    if let trailingSymbol, let url = line.trailing {
                        Button {
                            open(url)
                        } label: {
                            Image(systemName: trailingSymbol).foregroundStyle(MVPalette.tint)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(trailingSymbol == "message" ? "Message \(line.value)" : "Directions")
                    }
                }
                .padding(.vertical, 10)
                .padding(.horizontal, 14)
                .contextMenu {
                    Button("Copy", systemImage: "doc.on.doc") { UIPasteboard.general.string = line.value }
                }
            }
        }
        .personCardBackground()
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
                ContactPicker(store: contacts, title: "Add to a contact", pick: addToContact)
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
