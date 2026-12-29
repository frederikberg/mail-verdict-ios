import MailVerdictKit
import SwiftUI

/// One chat: the "Ask before changes" line under the navigation bar, the transcript, and the
/// composer. Chips open a sheet over the chat (event, contact, rule, link, key) or the app's own
/// screen for a mail, an order, an account or a folder, with Back returning here.
struct AssistantChatScreen: View {
    let chatId: UUID
    let environment: AppEnvironment
    let connection: AppEnvironment.Connection

    @State private var store: AssistantChatStore
    @State private var follow = AssistantFollowState()
    @State private var sheet: AssistantChatSheet?
    @State private var pendingLink: URL?
    @State private var renaming = false
    @State private var renameText = ""
    @State private var confirmingDelete = false
    @State private var quickLookURL: URL?
    @FocusState private var composerFocused: Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    init(chatId: UUID, environment: AppEnvironment, connection: AppEnvironment.Connection) {
        self.chatId = chatId
        self.environment = environment
        self.connection = connection
        _store = State(
            initialValue: AssistantChatStore(
                chatId: chatId, apiClient: connection.apiClient, drafts: AssistantDraftStore()))
    }

    private var status: AssistantStatusStore { connection.assistant }

    /// The composer was asked for (a new chat from a shortcut) and the chat has loaded, in either
    /// order.
    private var focusRequested: Bool {
        store.loadState == .loaded && environment.focusesComposerOf == chatId
    }

    var body: some View {
        presentations
            .onChange(of: store.isDeleted) { _, deleted in
                if deleted { dismiss() }
            }
            .onChange(of: status.settings.showTechnicalDetails, initial: true) { _, shows in
                store.showsTechnicalDetails = shows
            }
            .onChange(of: focusRequested, initial: true) { _, requested in
                guard requested else { return }
                environment.focusesComposerOf = nil
                // Focus asked for while the push still animates is dropped; it is asked once the
                // screen has settled.
                Task {
                    try? await Task.sleep(for: .milliseconds(450))
                    composerFocused = true
                }
            }
            .task {
                store.subscribeToLive(connection.liveEventHub)
                if store.loadState == .loaded { store.catchUp() } else { await store.load() }
            }
            .onDisappear {
                store.unsubscribeFromLive(connection.liveEventHub)
                discardIfLeftEmpty()
            }
            #if DEBUG
                .screenshotReady(route: .assistantChat(chatId), environment: environment, connection: connection)
            #endif
    }

    /// The sheets, dialogs and alerts, apart from `body` so the type checker takes each chain in
    /// reasonable time.
    private var presentations: some View {
        content
            .navigationTitle(store.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { menu }
            .safeAreaInset(edge: .top, spacing: 0) { askLine }
            .sheet(item: $sheet) { sheet in sheetView(sheet) }
            .quickLookPreview($quickLookURL)
            .confirmationDialog(
                pendingLink?.absoluteString ?? "", isPresented: isPresented($pendingLink), titleVisibility: .visible
            ) {
                Button("Open Link") {
                    if let url = pendingLink { openURL(url) }
                    pendingLink = nil
                }
                Button("Copy Address") {
                    UIPasteboard.general.string = pendingLink?.absoluteString
                    pendingLink = nil
                }
            }
            .alert("Rename Chat", isPresented: $renaming) {
                TextField("Title", text: $renameText)
                Button("Rename") { Task { await store.rename(to: renameText) } }
                Button("Cancel", role: .cancel) {}
            }
            .alert("Delete this chat?", isPresented: $confirmingDelete) {
                Button("Delete", role: .destructive) {
                    Task { if await store.delete() { dismiss() } }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("What the assistant changed stays changed.")
            }
    }

    @ViewBuilder
    private var content: some View {
        switch store.loadState {
        case .loading:
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        case .failed(let message):
            ErrorStateView(message: message) { Task { await store.load() } }
        case .loaded:
            VStack(spacing: 0) {
                ZStack(alignment: .bottomTrailing) {
                    AssistantTranscriptView(store: store, actions: itemActions, follow: follow)
                    if store.showsStarterLines {
                        starterLines
                    }
                    if !follow.isFollowing {
                        Button {
                            follow.jumpToEnd()
                        } label: {
                            // On a ground of its own, so no line of text reads through it.
                            Image(systemName: "arrow.down.circle.fill").font(.title)
                                .background(Circle().fill(Color(uiColor: .systemBackground)))
                        }
                        .padding(12)
                        .accessibilityLabel("Jump to the newest")
                    }
                }
                #if DEBUG
                    .onGeometryChange(for: CGRect.self) {
                        $0.frame(in: .global)
                    } action: { frame in
                        AssistantDebugState.shared.transcriptFrame = frame
                    }
                #endif
                AssistantComposer(
                    store: store, status: status, providers: connection.aiProviders, focused: $composerFocused,
                    openKeys: { sheet = .keys },
                    openOrigin: { chip in itemActions.openChip(chip) }
                )
                #if DEBUG
                    .onGeometryChange(for: CGRect.self) {
                        $0.frame(in: .global)
                    } action: { frame in
                        AssistantDebugState.shared.composerFrame = frame
                    }
                #endif
            }
        }
    }

    /// Five lines to tap in a new, empty chat; one tap sends it.
    private var starterLines: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(AssistantChatStore.starterLines, id: \.self) { line in
                Button(line) { Task { await store.send(starterLine: line) } }
                    .buttonStyle(.bordered)
            }
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
    }

    private var askBinding: Binding<Bool> {
        Binding(
            get: { status.settings.askBeforeChanges },
            set: { value in Task { await status.setAskBeforeChanges(value) } })
    }

    /// One slim line under the navigation bar: the phone's top bar has no room for a switch. One
    /// value per person, the same in every chat and on every device; the menu says what each means.
    @ViewBuilder
    private var askLine: some View {
        if status.hasSettings {
            Menu {
                Section("In all your chats, on every device") {
                    Picker("Ask before changes", selection: askBinding) {
                        Text("On: asks before every change").tag(true)
                        Text("Off: asks only before sending, deleting and rules").tag(false)
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: status.settings.askBeforeChanges ? "hand.raised.fill" : "hand.raised")
                    Text("Ask before changes: \(status.settings.askBeforeChanges ? "On" : "Off")")
                    Image(systemName: "chevron.up.chevron.down").imageScale(.small)
                    Spacer()
                    if let error = status.settingsError {
                        Text(error).foregroundStyle(.red).lineLimit(1)
                    }
                }
                .font(.footnote)
                .padding(.horizontal, 16)
                .padding(.vertical, 6)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .background(.bar)
            .accessibilityHint("Chooses when the assistant asks, on all your devices")
            .accessibilityIdentifier("assistant-ask-line")
            #if DEBUG
                .onGeometryChange(for: CGRect.self) {
                    $0.frame(in: .global)
                } action: { frame in
                    AssistantDebugState.shared.askLineFrame = frame
                }
            #endif
        }
    }

    @ToolbarContentBuilder
    private var menu: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Menu {
                Button {
                    renameText = store.title
                    renaming = true
                } label: {
                    Label("Rename", systemImage: "pencil")
                }
                Button {
                    Task { await store.compact() }
                } label: {
                    Label("Summarise Earlier Messages", systemImage: "text.append")
                }
                .disabled(store.isRunning || store.items.isEmpty)
                if store.isSetupChat || !store.secrets.isEmpty {
                    Button {
                        sheet = .keys
                    } label: {
                        Label("Keys", systemImage: AssistantSymbols.keys)
                    }
                }
                if status.hasSettings {
                    Toggle(
                        isOn: Binding(
                            get: { status.settings.showTechnicalDetails },
                            set: { value in Task { await status.setShowTechnicalDetails(value) } })
                    ) {
                        Label("Show Technical Details", systemImage: "chevron.left.forwardslash.chevron.right")
                    }
                }
                if status.settings.showTechnicalDetails, let line = store.contextLine {
                    Text(line)
                }
                Button(role: .destructive) {
                    confirmingDelete = true
                } label: {
                    Label("Delete Chat", systemImage: MVSymbols.delete)
                }
            } label: {
                Label("More", systemImage: MVSymbols.options)
            }
        }
    }

    // MARK: - Chips

    private var itemActions: AssistantItemActions {
        AssistantItemActions(
            openChip: { chip in open(chip) },
            openLink: { url in pendingLink = url },
            editDraft: { draftId in environment.presentedCompose = ComposeIntent(kind: .draft(messageId: draftId)) },
            openAttachment: { attachment in open(attachment) },
            openDetails: { item in sheet = .details(item) },
            enterSecret: { item in sheet = .secret(itemId: item.id) })
    }

    /// A file of a message, downloaded and shown in Quick Look.
    private func open(_ attachment: AssistantAttachmentInfo) {
        Task {
            do {
                let data = try await store.attachmentData(attachment)
                quickLookURL = try Self.writeTemp(data, filename: attachment.filename)
            } catch {
                environment.toasts.show(
                    .init(variant: .error, message: "Could not open \(attachment.filename): \(error.mvUserMessage)"))
            }
        }
    }

    private static func writeTemp(_ data: Data, filename: String) throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            "assistant-attachments", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        // The server's file name, never a path: only its last component is used.
        let name = URL(fileURLWithPath: filename).lastPathComponent
        let url = directory.appendingPathComponent(name.isEmpty || name == "/" ? "file" : name)
        try data.write(to: url, options: .atomic)
        return url
    }

    private func open(_ chip: AssistantChip) {
        // An event's, a person's or the calendar servers' page while the calendar and contacts
        // show; the read-only sheets otherwise.
        if let page = MVConnections(shell: environment.shell).route(for: chip) {
            environment.navigationPath.append(page)
            return
        }
        switch AssistantChipTarget(chip) {
        case .message(let messageId):
            Task {
                switch await connection.placeResolver.resolve(messageId: messageId) {
                case .route(let path):
                    if let reader = path.last { environment.navigationPath.append(reader) }
                case .notFound(let message):
                    environment.toasts.show(.init(variant: .warning, message: message))
                }
            }
        case .order(let orderId):
            environment.navigationPath.append(.order(orderId))
        case .account(let accountId):
            environment.navigationPath.append(.account(accountId))
        case .folder(let accountId, let folderId):
            environment.navigationPath.append(
                .list(.folder(accountId: accountId, folderId: folderId), aroundMessageId: nil))
        case .event(let objectId, let recurrenceId):
            sheet = .event(objectId: objectId, recurrenceId: recurrenceId)
        case .contact(let contactId):
            sheet = .contact(contactId)
        case .rule(let name, let sentence):
            sheet = .rule(name: name, sentence: sentence)
        case .link(let url):
            pendingLink = url
        case .secret:
            sheet = .keys
        case .inert:
            break
        }
    }

    @ViewBuilder
    private func sheetView(_ sheet: AssistantChatSheet) -> some View {
        switch sheet {
        case .event(let objectId, let recurrenceId):
            EventDetailsSheet(objectId: objectId, recurrenceId: recurrenceId, calendars: [], api: connection.apiClient)
        case .contact(let contactId):
            ContactSheet(contactId: contactId, api: connection.apiClient) { address in
                self.sheet = nil
                environment.presentedCompose = ComposeIntent(kind: .mailto(MailtoLink(to: [address])))
            }
        case .rule(let name, let sentence):
            NavigationStack {
                Text(sentence)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .padding()
                    .navigationTitle(name)
                    .navigationBarTitleDisplayMode(.inline)
            }
            .presentationDetents([.medium])
        case .keys:
            AssistantKeysSheet(store: store)
        case .details(let item):
            AssistantItemDetailsSheet(item: item, store: store)
        case .secret(let itemId):
            AssistantSecretEntrySheet(itemId: itemId, store: store)
        }
    }

    /// A chat opened and left without a word is removed, so trying the assistant leaves no empty
    /// rows behind. Pushing a mail over the chat is not leaving it, and a setup chat is never
    /// empty for long: the assistant speaks first there.
    private func discardIfLeftEmpty() {
        guard !environment.navigationPath.contains(.assistantChat(chatId)), store.loadState == .loaded,
            !store.isSetupChat,
            store.items.isEmpty, !store.transcript.hasOlder, store.secrets.isEmpty, store.attachments.isEmpty,
            store.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !store.isDeleted
        else { return }
        let store = store
        Task { _ = await store.delete() }
    }

    private func isPresented<T>(_ binding: Binding<T?>) -> Binding<Bool> {
        Binding(get: { binding.wrappedValue != nil }, set: { if !$0 { binding.wrappedValue = nil } })
    }
}

enum AssistantChatSheet: Identifiable {
    case event(objectId: UUID, recurrenceId: String?)
    case contact(UUID)
    case rule(name: String, sentence: String)
    case keys
    case details(AssistantItem)
    case secret(itemId: UUID)

    var id: String {
        switch self {
        case .event(let objectId, let recurrenceId): return "event-\(objectId)-\(recurrenceId ?? "")"
        case .contact(let id): return "contact-\(id)"
        case .rule(let name, _): return "rule-\(name)"
        case .keys: return "keys"
        case .details(let item): return "details-\(item.id)"
        case .secret(let itemId): return "secret-\(itemId)"
        }
    }
}

/// The message field, the attach button, Send or Stop, the key button in a setup chat, and
/// hide-keyboard. Picked files sit above the field until the message goes. A line above it says
/// when sending declines a waiting change or why the last message or file was refused.
struct AssistantComposer: View {
    @Bindable var store: AssistantChatStore
    let status: AssistantStatusStore
    let providers: MVAiProvidersStore
    var focused: FocusState<Bool>.Binding
    let openKeys: @MainActor () -> Void
    let openOrigin: @MainActor (AssistantChip) -> Void

    @State private var isImporting = false
    @State private var isPickingPhoto = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let unavailable = status.unavailableText {
                Text(unavailable).font(.footnote).foregroundStyle(MVPalette.calendarWaits)
            }
            AssistantProviderNotice(status: status, providers: providers)
            if let origin = store.originChip {
                HStack(spacing: 6) {
                    Text("About").font(.footnote).foregroundStyle(.secondary)
                    AssistantChipView(
                        chip: origin,
                        actions: AssistantItemActions(openChip: openOrigin, openLink: { _ in }, editDraft: { _ in }))
                }
            }
            if let notice = store.composerNotice {
                Text(notice).font(.footnote).foregroundStyle(MVPalette.calendarWaits)
            }
            if let error = store.composerError {
                Text(error).font(.footnote).foregroundStyle(.red)
            }
            if !store.attachments.isEmpty {
                pickedFiles
            }
            HStack(alignment: .bottom, spacing: 8) {
                attachButton
                if store.isSetupChat {
                    Button {
                        openKeys()
                    } label: {
                        Image(systemName: AssistantSymbols.keys).font(.title3)
                    }
                    .accessibilityLabel("Keys")
                }
                TextField(placeholder, text: $store.draft, axis: .vertical)
                    .lineLimit(1...6)
                    .focused(focused)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityIdentifier("assistant-composer")
                if focused.wrappedValue {
                    Button {
                        focused.wrappedValue = false
                    } label: {
                        Image(systemName: AssistantSymbols.hideKeyboard).font(.title3)
                    }
                    .accessibilityLabel("Hide Keyboard")
                }
                if store.isRunning {
                    Button {
                        Task { await store.stop() }
                    } label: {
                        Image(systemName: AssistantSymbols.stop).font(.title2)
                    }
                    .tint(.red)
                    .accessibilityLabel("Stop")
                } else {
                    Button {
                        Task { await store.send() }
                    } label: {
                        if store.isSending {
                            ProgressView()
                        } else {
                            Image(systemName: AssistantSymbols.send).font(.title2)
                        }
                    }
                    .disabled(!store.canSend || !status.isAvailable || status.waitsForAgreement)
                    .accessibilityLabel("Send")
                }
            }
            if store.isSetupChat {
                Text("Passwords go in the key field, never in the message.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.bar)
        .orderFileImport(
            isImporting: $isImporting, isPickingPhoto: $isPickingPhoto,
            onPicked: { file in
                Task {
                    await store.attach(
                        filename: file.filename, contentType: file.contentType, data: file.data, limits: status.state)
                }
            },
            onFailure: { error in store.pickFailed(error) })
    }

    /// An image or a PDF for the assistant to read, from Photos or Files.
    private var attachButton: some View {
        Menu {
            Button {
                isPickingPhoto = true
            } label: {
                Label("Photo Library", systemImage: "photo.on.rectangle")
            }
            Button {
                isImporting = true
            } label: {
                Label("Files", systemImage: "folder")
            }
        } label: {
            Image(systemName: "paperclip").font(.title3)
        }
        .disabled(
            !status.isAvailable || store.isDeleted || store.attachments.count >= AssistantChatStore.maxAttachments
        )
        .accessibilityLabel("Attach")
        .accessibilityIdentifier("assistant-attach")
    }

    /// The files going with the next message; one still uploading shows a spinner, and each can be
    /// taken off again.
    private var pickedFiles: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(store.attachments) { attachment in
                    HStack(spacing: 4) {
                        if attachment.attachmentId == nil {
                            ProgressView().controlSize(.mini)
                        } else {
                            Image(systemName: "doc").imageScale(.small)
                        }
                        Text(attachment.filename).lineLimit(1)
                        Button {
                            store.removeAttachment(attachment.id)
                        } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Remove \(attachment.filename)")
                    }
                    .font(.footnote)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(Color.secondary.opacity(0.12)))
                }
            }
        }
    }

    private var placeholder: String {
        switch store.detail?.starterKind {
        case .rule?: return "These should go to Newsletter too"
        default: return "Message"
        }
    }
}
