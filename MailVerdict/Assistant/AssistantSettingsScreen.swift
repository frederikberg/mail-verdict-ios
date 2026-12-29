import MailVerdictKit
import SwiftUI

/// The person's own assistant settings: how much of this month's allowance is used, how the
/// assistant acts, and the notes it keeps about them, which they read and correct like any text.
struct AssistantSettingsScreen: View {
    let environment: AppEnvironment
    let connection: AppEnvironment.Connection

    @State private var notes: AssistantNotesStore?
    @State private var enteringKey = false
    @State private var confirmingKeyRemoval = false
    @FocusState private var notesFocused: Bool

    private var status: AssistantStatusStore { connection.assistant }

    var body: some View {
        Form {
            if let provider = status.state?.provider {
                Section {
                    Text(
                        "What you ask, and the mail the assistant reads to answer, is sent to \(provider) to produce the answer."
                    )
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                }
            }
            if let unavailable = status.unavailableText {
                Section {
                    Text(unavailable).foregroundStyle(.secondary)
                }
            }
            Section("This Month") {
                allowance
            }
            ownKey
            Section {
                if status.hasSettings {
                    Toggle(
                        "Ask Before Changes",
                        isOn: Binding(
                            get: { status.settings.askBeforeChanges },
                            set: { value in Task { await status.setAskBeforeChanges(value) } }))
                    Toggle(
                        "Show Technical Details",
                        isOn: Binding(
                            get: { status.settings.showTechnicalDetails },
                            set: { value in Task { await status.setShowTechnicalDetails(value) } }))
                } else {
                    ProgressView()
                }
                if let error = status.settingsError {
                    Text(error).font(.footnote).foregroundStyle(.red)
                }
            } header: {
                Text("How It Acts")
            } footer: {
                Text(
                    "Ask Before Changes on: every change waits for your yes. Off: changes that can be taken back happen at once and are listed in the chat. Sending, invitations, deleting, rule changes, changing a contact's email addresses, signing in to a server the address does not point to or on an unusual port, and steps that change many things always wait. Show Technical Details adds the calls behind each step, the model and the tokens used, and how full a chat is."
                )
            }
            if let notes {
                AssistantNotesSection(store: notes, focused: $notesFocused)
            }
        }
        .navigationTitle("Assistant")
        .accessibilityIdentifier("assistant-settings-screen")
        .sheet(isPresented: $enteringKey) {
            AssistantOwnKeySheet(status: status)
        }
        .confirmationDialog("Remove your key?", isPresented: $confirmingKeyRemoval, titleVisibility: .visible) {
            Button("Remove Key", role: .destructive) { Task { _ = await status.removeOwnKey() } }
        } message: {
            Text(
                "Your chats go back to this server's key, and your monthly allowance applies again. The key is deleted from this server."
            )
        }
        .toolbar {
            if notesFocused {
                ToolbarItem(placement: .keyboard) {
                    HStack {
                        Spacer()
                        Button("Done") { notesFocused = false }
                    }
                }
            }
        }
        #if DEBUG
            .screenshotReady(route: .assistantSettings, environment: environment, connection: connection)
        #endif
        .task {
            let store =
                notes
                ?? AssistantNotesStore(
                    apiClient: connection.apiClient, owner: connection.me.me?.userId.uuidString ?? "signed-in")
            notes = store
            store.subscribeToLive(connection.liveEventHub)
            async let state: Void = status.loadState()
            async let loaded: Void = store.load()
            _ = await (state, loaded)
        }
        .onDisappear {
            notes?.unsubscribeFromLive(connection.liveEventHub)
        }
    }

    @ViewBuilder
    private var allowance: some View {
        if let state = status.state {
            if AssistantPresentation.ownKeyPays(state.ownKey) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Your own Anthropic key pays for your chats, so there is no monthly limit.")
                        .foregroundStyle(.secondary)
                    costLine(state.ownKey.usedEur, where: "on your key")
                }
            } else if state.allowance.limited {
                VStack(alignment: .leading, spacing: 8) {
                    ProgressView(value: min(max(state.allowance.usedFraction, 0), 1))
                        .tint(tint(AssistantPresentation.allowanceTone(state.allowance)))
                        .accessibilityLabel("This month's allowance used")
                    Text(
                        "\(AssistantPresentation.allowanceUsedWords(state.allowance)) \(AssistantPresentation.allowanceResetLine(state.allowance))"
                            + (state.allowance.exhausted ? " Your administrator can raise it." : "")
                    )
                    .font(.subheadline)
                    costLine(state.allowance.usedEur, where: "on this server")
                    Text(
                        "A chat that sets up an account is free until its sign-in test passes, for a limited number of replies a day."
                    )
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                }
                .padding(.vertical, 4)
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    Text("There is no monthly limit for you.").foregroundStyle(.secondary)
                    costLine(state.allowance.usedEur, where: "on this server")
                }
            }
        } else {
            ProgressView()
        }
    }

    /// The month's cost in euros, estimated from the tokens; tokens are what limits use.
    private func costLine(_ eur: Double?, where place: String) -> some View {
        Text(AssistantPresentation.costLine(eur, where: place))
            .font(.footnote)
            .foregroundStyle(.secondary)
            .accessibilityIdentifier("assistant-cost-line")
    }

    /// The person's own Anthropic key: what is stored (its last four characters, never the key),
    /// and Add, Replace and Remove.
    @ViewBuilder
    private var ownKey: some View {
        if let state = status.state {
            Section {
                Text(AssistantPresentation.ownKeyStatusLine(state.ownKey))
                    .accessibilityIdentifier("assistant-own-key-status")
                if state.ownKey.applies {
                    Button(state.ownKey.configured ? "Replace Key" : "Add Key") {
                        status.clearOwnKeyError()
                        enteringKey = true
                    }
                    .accessibilityIdentifier("assistant-own-key-enter")
                }
                if state.ownKey.configured {
                    Button("Remove Key", role: .destructive) {
                        status.clearOwnKeyError()
                        confirmingKeyRemoval = true
                    }
                    .disabled(status.isChangingOwnKey)
                }
                if !enteringKey, let error = status.ownKeyError {
                    Text(error).font(.footnote).foregroundStyle(.red)
                }
            } header: {
                Text("Your Own Key")
            } footer: {
                if state.ownKey.applies {
                    Text(
                        "With your own Anthropic key your chats are billed to it and the monthly limit does not apply. It is checked with Anthropic before it is stored, and stored encrypted on your server; the assistant never sees it."
                    )
                } else {
                    Text(
                        AssistantPresentation.ownKeyNotUsedLine(
                            provider: state.provider, stored: state.ownKey.configured)
                    )
                    .accessibilityIdentifier("assistant-own-key-not-used")
                }
            }
        }
    }

    private func tint(_ tone: AssistantPresentation.AllowanceTone) -> Color {
        switch tone {
        case .normal: return .accentColor
        case .low: return .orange
        case .exhausted: return .red
        }
    }
}

/// The notes in two plain texts: what the person wrote for the assistant, and what the assistant
/// wrote down on its own. One Save covers both. Typing stays until it is saved or discarded; if a
/// part changes on the server meanwhile, that is said rather than written over the typing.
private struct AssistantNotesSection: View {
    let store: AssistantNotesStore
    var focused: FocusState<Bool>.Binding

    var body: some View {
        switch store.loadState {
        case .loading:
            Section("Notes") { ProgressView() }
        case .failed(let message):
            Section("Notes") {
                Text("Could not load the notes: \(message)").foregroundStyle(.red)
                Button("Try Again") { Task { await store.load() } }
            }
        case .loaded:
            Section {
                editor(
                    .person,
                    placeholder: "Anything the assistant should always know about you, in your own words.",
                    label: "Your notes for the assistant", identifier: "assistant-notes")
            } header: {
                Text("Your Notes for the Assistant")
            } footer: {
                Text("It reads these at the start of every chat and follows them.")
            }
            Section {
                editor(
                    .assistant,
                    placeholder:
                        "Nothing yet. When you tell the assistant to remember something, or it notices something "
                        + "worth keeping, it is written here, one line each.",
                    label: "What the assistant noted", identifier: "assistant-own-notes")
                saveRow
            } header: {
                Text("What the Assistant Noted")
            } footer: {
                Text(
                    "Written by the assistant itself, each with a line in the chat it came from. It reads these too, "
                        + "so correct or delete what is wrong.")
            }
        }
    }

    @ViewBuilder
    private func editor(
        _ part: AssistantNotesStore.Part, placeholder: String, label: String, identifier: String
    ) -> some View {
        TextEditor(text: Binding(get: { store.text(part) }, set: { store.setText($0, for: part) }))
            .font(.callout.monospaced())
            .frame(minHeight: 140)
            .focused(focused)
            .overlay(alignment: .topLeading) {
                if store.text(part).isEmpty {
                    Text(placeholder)
                        .font(.callout)
                        .foregroundStyle(.tertiary)
                        .padding(.top, 8)
                        .padding(.leading, 5)
                        .allowsHitTesting(false)
                }
            }
            .accessibilityLabel(label)
            .accessibilityIdentifier(identifier)
        if store.changedMeanwhile(part) {
            VStack(alignment: .leading, spacing: 6) {
                Text(
                    part == .person
                        ? "These notes changed on another device while you were editing. Saving keeps your version."
                        : "The assistant noted something new while you were editing. Saving keeps your version."
                )
                .foregroundStyle(MVPalette.calendarWaits)
                Button("Show the New Version") { store.discard() }
            }
            .font(.footnote)
        }
        if store.isTooLong(part) {
            Text("At most \(AssistantNotesUpdate.maxLength) characters.").font(.footnote).foregroundStyle(.red)
        }
    }

    private var saveRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let error = store.saveError {
                Text("Not saved: \(error)").font(.footnote).foregroundStyle(.red)
            }
            HStack {
                Button {
                    focused.wrappedValue = false
                    Task { await store.save() }
                } label: {
                    if store.isSaving { ProgressView() } else { Text("Save Notes") }
                }
                .buttonStyle(.borderedProminent)
                .disabled(!store.canSave)
                if store.isDirty {
                    Button("Discard") { store.discard() }
                        .buttonStyle(.bordered)
                        .disabled(store.isSaving)
                }
                Spacer()
                if !store.isDirty, let updated = store.notes?.updatedAt {
                    Text("Changed \(updated, format: .relative(presentation: .named))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}
