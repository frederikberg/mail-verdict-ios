import MailVerdictKit
import QuickLook
import SwiftUI

/// The reader: the list's conversations one page each, paged sideways like Photos, zoomed like
/// Photos, with exactly three items in the bottom bar — Archive, Delete, Options.
struct ReaderScreen: View {
    let context: ReaderContext
    let environment: AppEnvironment
    let connection: AppEnvironment.Connection

    @State private var model: ReaderScreenModel?
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Group {
            if let model {
                ReaderContent(model: model, api: connection.apiClient)
            } else {
                MVPalette.readerCanvas
            }
        }
        .onAppear {
            guard model == nil else { return }
            #if DEBUG
                if MVFixtureLaunch.isEnabled() { ReaderFixtures.install() }
            #endif
            let dismiss = dismiss
            model = ReaderScreenModel(
                context: context, environment: environment, connection: connection, theme: canvas(colorScheme),
                close: { dismiss() })
        }
        // iOS flips the colour scheme while the app is in the background to snapshot it for the
        // app switcher; a rebuild then would run against a suspended page and lose the reading
        // position. The theme follows only while active, and catches up on return.
        .onChange(of: colorScheme) { _, scheme in
            guard scenePhase == .active else { return }
            model?.session.setTheme(canvas(scheme))
        }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active else { return }
            model?.session.setTheme(canvas(colorScheme))
        }
        .onChange(of: environment.darkensMail) { _, darkens in
            model?.session.setDarkensMail(darkens)
        }
        .onDisappear {
            model?.didDisappear()
        }
        #if DEBUG
            .screenshotReady(route: .reader(context), environment: environment, connection: connection)
        #endif
    }

    private func canvas(_ scheme: ColorScheme) -> MVCanvas {
        scheme == .dark ? .dark : .light
    }
}

private struct ReaderContent: View {
    @Bindable var model: ReaderScreenModel
    let api: MVApiClient

    // The body is built in stages, each its own property, so no single modifier chain grows past
    // what the type checker resolves in reasonable time (the same shape `MailListScreen` already
    // uses for the same reason).
    var body: some View {
        withGlacierMoveAlert
            .sheet(item: $model.eventDetails) { request in
                EventDetailsSheet(objectId: request.id, calendars: request.calendars, api: api)
            }
            .sheet(item: $model.replyRequest) { request in
                if let store = model.session.invitationStore(for: request.messageId) {
                    ReplyConfirmationSheet(store: store, reply: request.reply) { note, sendReply in
                        model.answer(request, note: note, sendReply: sendReply)
                    }
                }
            }
            .sheet(isPresented: $model.optionsPreview) {
                NavigationStack {
                    List { ReaderOptionsMenuContent(model: model, toolsLaidOpen: model.optionsPreviewShowsTools) }
                        .navigationTitle("Options")
                        .navigationBarTitleDisplayMode(.inline)
                }
            }
            .quickLookPreview($model.quickLookURL)
    }

    private var base: some View {
        ReaderPager(model: model)
            .ignoresSafeArea()
            .overlay(alignment: .top) {
                if let notice = model.offlineNotice {
                    OfflineCapsule(notice: notice)
                        .accessibilityIdentifier("reader-offline")
                }
            }
            .navigationTitle(model.session.title ?? "")
            .navigationSubtitle(model.session.currentActionStatusText ?? model.session.openMailLine ?? "")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbar }
            .toolbar(.visible, for: .bottomBar)
    }

    private var withDialogs: some View {
        base
            .confirmationDialog(
                model.addressChoice?.address ?? "", isPresented: isPresented($model.addressChoice),
                titleVisibility: .visible, presenting: model.addressChoice
            ) { choice in
                if let person = choice.person {
                    Button(person.title) { model.show(person.route) }
                }
                Button("Copy Address") { model.copy(choice.address) }
                Button("New Mail to \(choice.address)") { model.compose(to: choice.address) }
                if choice.field != .from, choice.line.count > 1 {
                    Button(choice.field == .cc ? "Copy All Cc" : "Copy All To") {
                        model.copy(choice.line.joined(separator: ", "))
                    }
                }
            }
            .confirmationDialog(
                "Add to Calendar", isPresented: isPresented($model.calendarChoice), titleVisibility: .visible,
                presenting: model.calendarChoice
            ) { choice in
                ForEach(choice.calendars) { calendar in
                    Button(calendar.displayName) { model.addInvitation(choice, to: calendar.id) }
                }
            }
    }

    private var withDeleteForeverAndPhoneAlerts: some View {
        withDialogs
            .alert("Delete this message forever?", isPresented: $model.confirmingDeleteForever) {
                Button("Delete Forever", role: .destructive) { model.deleteForever() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(deleteForeverMessage)
            }
            .alert(
                model.phoneHandoffIsMessage ? "Send a Message?" : "Make a Call?",
                isPresented: isPresented($model.confirmingPhoneHandoff)
            ) {
                Button(model.phoneHandoffIsMessage ? "Send Message" : "Call") { model.confirmPhoneHandoff() }
                if !model.phoneHandoffIsMessage {
                    Button("Send a Message") { model.messagePhone() }
                }
                phoneContactButton
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(phoneQuestionMessage)
            }
            .confirmationDialog(
                model.confirmingLinkOpen?.host ?? "Open Link",
                isPresented: isPresented($model.confirmingLinkOpen), titleVisibility: .visible
            ) {
                Button("Open in App") { model.openLinkInApp() }
                Button("Open in Browser") { model.openLinkInSystemBrowser() }
            }
    }

    /// The number, and whose it is when it is a contact's ("Lena Hofmann · mobile").
    private var phoneQuestionMessage: String {
        let number = model.confirmingPhoneHandoff?.absoluteString.split(separator: ":").last.map(String.init) ?? ""
        guard let owner = model.phoneOwner else { return number }
        return "\(number)\n\(owner.line)"
    }

    /// A contact's number offers their page; any other number, adding it to someone.
    @ViewBuilder
    private var phoneContactButton: some View {
        if let owner = model.phoneOwner {
            Button("Show \(owner.name)") { model.showPhoneOwner() }
        } else if model.offersPhoneToContact {
            Button("Add to a Contact…") { model.choosePhoneContact() }
        }
    }

    private var deleteForeverMessage: String {
        model.session.isCurrentInGlacier
            ? GlacierDeleteWarning.message(count: 1) : "This removes it from the mail server. It cannot be undone."
    }

    private var withNoteAndMoveSheet: some View {
        withDeleteForeverAndPhoneAlerts
            .alert("Note to the Organizer", isPresented: isPresented($model.noteMessageId)) {
                TextField("Note", text: $model.noteText, axis: .vertical)
                Button("Save") { model.saveNote() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Sent with your next reply.")
            }
            .sheet(item: $model.phoneForContact) { request in
                ContactPicker(store: model.contactsStore, title: "Add to a Contact") { contact in
                    model.addPhone(request.number, to: contact)
                }
                .task { await model.contactsStore.load() }
            }
            .sheet(item: $model.moveRequest) { request in
                MovePickerSheet(
                    source: .folders(accountId: request.accountId, excludingFolderId: request.currentFolderId),
                    backend: api
                ) { target in
                    model.move(to: target, accountId: request.accountId)
                }
            }
    }

    private var withGlacierMoveAlert: some View {
        withGlacierRestoreAlert
            .alert(
                GlacierMoveWarning.title(count: 1), isPresented: isPresented($model.pendingGlacierMove)
            ) {
                Button("Move to Glacier", role: .destructive) { model.confirmGlacierMove() }
                Button("Cancel", role: .cancel) { model.pendingGlacierMove = nil }
            } message: {
                Text(GlacierMoveWarning.message(count: 1))
            }
    }

    private var withGlacierRestoreAlert: some View {
        withNoteAndMoveSheet
            .alert(
                model.pendingGlacierRestore.map { GlacierRestoreWarning.title(action: $0.action, count: 1) } ?? "",
                isPresented: isPresented($model.pendingGlacierRestore)
            ) {
                if let action = model.pendingGlacierRestore?.action {
                    Button(GlacierRestoreWarning.confirmLabel(action), role: .destructive) {
                        model.confirmGlacierRestore()
                    }
                }
                Button("Cancel", role: .cancel) { model.pendingGlacierRestore = nil }
            } message: {
                Text(GlacierRestoreWarning.message(count: 1))
            }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .topBarTrailing) {
            Button {
                model.page(.newer)
            } label: {
                Label("Previous Message", systemImage: MVSymbols.previousMessage)
            }
            .disabled(model.session.paging.newerId == nil)
            Button {
                model.page(.older)
            } label: {
                Label("Next Message", systemImage: MVSymbols.nextMessage)
            }
            .disabled(model.session.paging.olderId == nil)
        }
        ToolbarItem(placement: .bottomBar) {
            Button {
                model.archive()
            } label: {
                Label("Archive", systemImage: MVSymbols.archive)
            }
            .disabled(model.primary == nil || model.session.isCurrentInArchive)
            .accessibilityLabel(actsOnOneOfSeveral ? "Archive This Mail" : "Archive")
            .accessibilityIdentifier("reader-archive")
        }
        ToolbarItem(placement: .bottomBar) {
            Group {
                if model.session.isCurrentInTrash || model.session.isCurrentInGlacier {
                    Button(role: .destructive) {
                        model.confirmingDeleteForever = true
                    } label: {
                        Label("Delete Forever", systemImage: MVSymbols.deleteForever)
                    }
                } else {
                    Button {
                        model.delete()
                    } label: {
                        Label("Delete", systemImage: MVSymbols.delete)
                    }
                }
            }
            .disabled(model.primary == nil)
            .accessibilityHint(actsOnOneOfSeveral ? "This mail alone" : "")
            .accessibilityIdentifier("reader-delete")
        }
        ToolbarSpacer(.flexible, placement: .bottomBar)
        ToolbarItem(placement: .bottomBar) {
            Menu {
                ReaderOptionsMenuContent(model: model)
            } label: {
                Label("Options", systemImage: MVSymbols.options)
            }
            .disabled(model.primary == nil)
            .accessibilityIdentifier("reader-options")
        }
    }

    private var actsOnOneOfSeveral: Bool { model.session.openMailLine != nil }

    private func isPresented<T>(_ binding: Binding<T?>) -> Binding<Bool> {
        Binding(get: { binding.wrappedValue != nil }, set: { if !$0 { binding.wrappedValue = nil } })
    }
}

/// The Options menu: `MessageActionSet`'s groups for the current message, in its order.
struct ReaderOptionsMenuContent: View {
    let model: ReaderScreenModel
    /// Debug screenshots only: the tools group alone, its Assistant submenu as a section of its own.
    var toolsLaidOpen = false

    var body: some View {
        if let context = model.optionsContext {
            let groups = MessageActionSet.actions(for: context).filter { !toolsLaidOpen || $0.kind == .tools }
            ForEach(groups.indices, id: \.self) { index in
                group(groups[index], context: context)
            }
        }
    }

    @ViewBuilder
    private func group(_ group: MVMessageActionGroup, context: MVMessageContext) -> some View {
        switch group.kind {
        case .respond:
            ControlGroup { buttons(group.actions) }
        case .verdict:
            if let verdict = context.verdict {
                Section(MVMessageUIAction.verdictGroupTitle(verdict)) {
                    ControlGroup { buttons(group.actions) }
                }
            }
        case .tools:
            Section {
                let shown = tools(group.actions)
                ForEach(shown.indices, id: \.self) { index in
                    let action = shown[index]
                    if action == .loadImagesOnce {
                        Menu {
                            buttons(group.actions.filter(\.isRemoteImagesChoice))
                        } label: {
                            Label("Remote Images", systemImage: MVSymbols.remoteImages)
                        }
                    } else if action == .askAboutMail {
                        if !toolsLaidOpen { assistantMenu(group.actions) }
                    } else if action == .originalColoursOnly {
                        // Says why this mail stays white in the dark theme, where the switch would be.
                        Button {
                        } label: {
                            Label(action.title, menuSymbol: action.symbol)
                            Text(MVMessageUIAction.originalColoursOnlyExplanation)
                        }
                        .disabled(true)
                    } else {
                        button(action)
                    }
                }
            }
            if toolsLaidOpen {
                Section("Assistant") { buttons(group.actions.filter { $0.assistantIntent != nil }) }
            }
        case .conversation:
            Section("All \(context.mailsInConversation) Mails of This Conversation") { buttons(group.actions) }
        case .state, .destructive:
            Section { buttons(group.actions) }
        }
    }

    private func assistantMenu(_ actions: [MVMessageUIAction]) -> some View {
        Menu {
            buttons(actions.filter { $0.assistantIntent != nil })
        } label: {
            Label("Assistant", systemImage: AssistantSymbols.assistant)
        }
    }

    /// The remote-images choices collapse into one submenu.
    private func tools(_ actions: [MVMessageUIAction]) -> [MVMessageUIAction] {
        actions.filter { action in
            if action == .alwaysLoadFromSender || action == .alwaysLoadFromDomain { return false }
            if action.assistantIntent != nil && action != .askAboutMail { return false }
            return true
        }
    }

    /// Identified by position: the actions are unique within a group, and the enum is only
    /// `Equatable`.
    private func buttons(_ actions: [MVMessageUIAction]) -> some View {
        ForEach(actions.indices, id: \.self) { index in
            button(actions[index])
        }
    }

    private func button(_ action: MVMessageUIAction) -> some View {
        Button(role: action.isDestructive ? .destructive : nil) {
            model.perform(action)
        } label: {
            Label(
                action.readerTitle(senderEmail: model.senderEmail, senderDomain: model.senderDomain),
                menuSymbol: action.symbol)
        }
    }
}

private struct ReaderPager: UIViewControllerRepresentable {
    let model: ReaderScreenModel

    func makeUIViewController(context: Context) -> ReaderViewController {
        let controller = ReaderViewController(model: model)
        model.pager = controller
        return controller
    }

    func updateUIViewController(_ controller: ReaderViewController, context: Context) {}
}
