import MailVerdictKit
import SwiftUI

/// The person's chats, grouped Today, This week, Earlier, with New Chat at the bottom edge where
/// the thumb is. A row's icon says how the chat started; "Waiting for you" marks one with an open
/// question, a spinner one the assistant still works on.
struct AssistantChatListScreen: View {
    let environment: AppEnvironment
    let connection: AppEnvironment.Connection

    @State private var store: AssistantChatListStore
    @State private var renaming: ChatSummary?
    @State private var renameText = ""
    @State private var creating = false

    init(environment: AppEnvironment, connection: AppEnvironment.Connection) {
        self.environment = environment
        self.connection = connection
        _store = State(initialValue: AssistantChatListStore(apiClient: connection.apiClient))
    }

    private var status: AssistantStatusStore { connection.assistant }

    var body: some View {
        content
            .navigationTitle("Assistant")
            .searchable(text: $store.query, prompt: "Filter")
            .onSubmit(of: .search) { Task { await store.load() } }
            .onChange(of: store.query) { _, query in
                if query.isEmpty { Task { await store.load() } }
            }
            .safeAreaInset(edge: .bottom) { newChatBar }
            .alert("Rename Chat", isPresented: isRenaming) {
                TextField("Title", text: $renameText)
                Button("Rename") {
                    guard let chat = renaming else { return }
                    Task { try? await store.rename(chat.id, to: renameText) }
                }
                Button("Cancel", role: .cancel) {}
            }
            .alert("Before your first chat", isPresented: showsProviderNotice) {
                Button("OK") { Task { await status.acknowledgeProviderNotice() } }
            } message: {
                Text(
                    "What you ask, and the mail the assistant reads to answer, is sent to "
                        + "\(status.state?.provider ?? "the AI provider") to produce the answer.")
            }
            .refreshable { await store.load() }
            .task {
                store.subscribeToLive(connection.liveEventHub)
                await store.load()
                await status.load()
            }
            .onDisappear { store.unsubscribeFromLive(connection.liveEventHub) }
            #if DEBUG
                .screenshotReady(route: .assistant, environment: environment, connection: connection)
            #endif
    }

    @ViewBuilder
    private var content: some View {
        switch store.loadState {
        case .loading:
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        case .failed(let message):
            ErrorStateView(message: message) { Task { await store.load() } }
        case .loaded:
            if store.visibleChats.isEmpty {
                EmptyStateView(
                    systemImage: AssistantSymbols.assistant,
                    message: store.query.isEmpty ? "No chats yet" : "No chat matches",
                    actionTitle: store.query.isEmpty ? "Start one" : nil
                ) { newChat() }
            } else {
                List {
                    if let unavailable = status.unavailableText {
                        Text(unavailable).font(.footnote).foregroundStyle(.orange)
                    }
                    ForEach(store.sections()) { section in
                        Section(section.title) {
                            ForEach(section.chats) { chat in
                                NavigationLink(value: Route.assistantChat(chat.id)) {
                                    AssistantChatRow(chat: chat)
                                }
                                .swipeActions {
                                    Button(role: .destructive) {
                                        environment.toasts.show(store.delete(chat.id))
                                    } label: {
                                        Label("Delete", systemImage: MVSymbols.delete)
                                    }
                                }
                                .contextMenu {
                                    Button {
                                        renameText = chat.title
                                        renaming = chat
                                    } label: {
                                        Label("Rename", systemImage: "pencil")
                                    }
                                    Button(role: .destructive) {
                                        environment.toasts.show(store.delete(chat.id))
                                    } label: {
                                        Label("Delete", systemImage: MVSymbols.delete)
                                    }
                                }
                                .onAppear {
                                    if chat.id == store.visibleChats.last?.id { Task { await store.loadMore() } }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private var newChatBar: some View {
        Button(action: newChat) {
            HStack {
                if creating { ProgressView() } else { Image(systemName: AssistantSymbols.newChat) }
                Text("New Chat")
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
        .disabled(creating || !status.isAvailable)
        .padding(.horizontal)
        .padding(.bottom, 8)
        .accessibilityIdentifier("assistant-new-chat")
    }

    private func newChat() {
        guard !creating else { return }
        creating = true
        Task {
            await environment.openAssistantChat(.blank, connection: connection)
            creating = false
        }
    }

    private var isRenaming: Binding<Bool> {
        Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })
    }

    private var showsProviderNotice: Binding<Bool> {
        Binding(
            get: {
                status.hasSettings && status.state?.available == true && !status.settings.providerNoticeAcknowledged
            },
            set: { _ in })
    }
}

private struct AssistantChatRow: View {
    let chat: ChatSummary

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: AssistantSymbols.starter(chat.starterKind))
                .foregroundStyle(.secondary)
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text(chat.title).font(.body.weight(.medium)).lineLimit(1)
                    Spacer()
                    Text(chat.updatedAt, format: .dateTime.hour().minute())
                        .font(.caption).foregroundStyle(.secondary)
                }
                Text(chat.preview).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                if chat.status == .waiting {
                    Text("Waiting for you").font(.caption.weight(.semibold)).foregroundStyle(.orange)
                } else if chat.status == .running {
                    HStack(spacing: 4) {
                        ProgressView().controlSize(.mini)
                        Text("Working").font(.caption)
                    }
                    .foregroundStyle(.secondary)
                } else if chat.status == .failed {
                    Text("Stopped with an error").font(.caption).foregroundStyle(.red)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}
