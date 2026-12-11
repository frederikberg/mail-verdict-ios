import MailVerdictKit
import SwiftUI

/// The person's own assistant settings: how much of this month's allowance is used, how the
/// assistant acts, and the notes it keeps about them, which they read and correct like any text.
struct AssistantSettingsScreen: View {
    let environment: AppEnvironment
    let connection: AppEnvironment.Connection

    @State private var notes: AssistantNotesStore?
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
                    "Ask Before Changes on: every change waits for your yes. Off: changes that can be taken back happen at once and are listed in the chat. Sending, invitations, deleting, rule changes, remembering a note, changing a contact's email addresses, signing in to a server the address does not point to or on an unusual port, and steps that change many things always wait. Show Technical Details adds the calls behind each step, the model and the tokens used, and how full a chat is."
                )
            }
            if let notes {
                AssistantNotesSection(store: notes, focused: $notesFocused)
            }
        }
        .navigationTitle("Assistant")
        .accessibilityIdentifier("assistant-settings-screen")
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
            if state.allowance.limited {
                VStack(alignment: .leading, spacing: 8) {
                    ProgressView(value: min(max(state.allowance.usedFraction, 0), 1))
                        .tint(tint(AssistantPresentation.allowanceTone(state.allowance)))
                        .accessibilityLabel("This month's allowance used")
                    Text(
                        "\(AssistantPresentation.allowanceUsedWords(state.allowance)) \(AssistantPresentation.allowanceResetLine(state.allowance))"
                            + (state.allowance.exhausted ? " Your administrator can raise it." : "")
                    )
                    .font(.subheadline)
                    Text(
                        "A chat that sets up an account is free until its sign-in test passes, for a limited number of replies a day."
                    )
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                }
                .padding(.vertical, 4)
            } else {
                Text("There is no monthly limit for you.").foregroundStyle(.secondary)
            }
        } else {
            ProgressView()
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

/// The notes as plain text. Typing stays until it is saved or discarded; if the assistant adds to
/// the notes meanwhile, that is said rather than written over the typing.
private struct AssistantNotesSection: View {
    let store: AssistantNotesStore
    var focused: FocusState<Bool>.Binding

    var body: some View {
        Section {
            switch store.loadState {
            case .loading:
                ProgressView()
            case .failed(let message):
                Text("Could not load the notes: \(message)").foregroundStyle(.red)
                Button("Try Again") { Task { await store.load() } }
            case .loaded:
                editor
            }
        } header: {
            Text("Notes the Assistant Keeps About You")
        } footer: {
            Text("It reads these at the start of every chat. Anything here it believes, so correct what is wrong.")
        }
    }

    @ViewBuilder
    private var editor: some View {
        TextEditor(text: Binding(get: { store.text }, set: { store.setText($0) }))
            .font(.callout.monospaced())
            .frame(minHeight: 200)
            .focused(focused)
            .overlay(alignment: .topLeading) {
                if store.text.isEmpty {
                    Text("Nothing yet. When you tell the assistant to remember something, it is written here.")
                        .font(.callout)
                        .foregroundStyle(.tertiary)
                        .padding(.top, 8)
                        .padding(.leading, 5)
                        .allowsHitTesting(false)
                }
            }
            .accessibilityLabel("Notes the assistant keeps about you")
            .accessibilityIdentifier("assistant-notes")
        if store.changedMeanwhile {
            VStack(alignment: .leading, spacing: 6) {
                Text("The assistant changed these notes while you were editing. Saving keeps your version.")
                    .foregroundStyle(.orange)
                Button("Show the New Version") { store.discard() }
            }
            .font(.footnote)
        }
        if store.isTooLong {
            Text("At most \(AssistantNotesUpdate.maxLength) characters.").font(.footnote).foregroundStyle(.red)
        }
        if let error = store.saveError {
            Text("Not saved: \(error)").font(.footnote).foregroundStyle(.red)
        }
        HStack {
            Button {
                focused.wrappedValue = false
                Task { await store.save() }
            } label: {
                if store.isSaving { ProgressView() } else { Text("Save") }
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
