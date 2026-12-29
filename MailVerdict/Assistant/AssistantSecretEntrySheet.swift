import MailVerdictKit
import SwiftUI

/// Entering the value a secret request asks for: the request's words, one key field, Save. The
/// value lives in this sheet's state until Save sends it on the secret route; the sheet closes
/// once the server has it and keeps the value on a refusal, so nothing is typed twice. With a
/// value entered, only Cancel closes it.
struct AssistantSecretEntrySheet: View {
    let itemId: UUID
    let store: AssistantChatStore

    @State private var value = ""
    @Environment(\.dismiss) private var dismiss

    /// The request as the chat has it now: another device may answer it while this sheet is open.
    private var request: SecretRequestItem? {
        guard let item = store.items.first(where: { $0.id == itemId }),
            case .secretRequest(let request) = item.content
        else { return nil }
        return request
    }

    private var isBusy: Bool { store.busyItems.contains(itemId) }
    private var isTooLong: Bool { value.count > AssistantSetupForm.maxSecretValueLength }

    var body: some View {
        NavigationStack {
            Form {
                if let request {
                    Section {
                        Text(request.prompt)
                        AssistantSecretField(label: request.fieldLabel, value: $value)
                            .onSubmit { save(request) }
                            .accessibilityIdentifier("assistant-secret-field")
                        if isTooLong {
                            Text("At most \(AssistantSetupForm.maxSecretValueLength) characters.")
                                .font(.footnote).foregroundStyle(.red)
                        }
                        if let error = store.itemErrors[itemId] {
                            Text(error).font(.footnote).foregroundStyle(.red)
                        }
                        AssistantStateLine(state: request.state, answer: nil)
                    } footer: {
                        Text("Stored encrypted on your server. The assistant can sign in with it but never sees it.")
                    }
                    if let help = request.helpUrl.flatMap(AssistantMarkdown.allowedURL) {
                        Section {
                            Link(destination: help) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(request.helpLabel ?? "How to get one")
                                    Text(AssistantPresentation.linkAddress(help))
                                        .font(.footnote).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                } else {
                    Text("This request is no longer in the chat.").foregroundStyle(.secondary)
                }
            }
            .navigationTitle(request?.fieldLabel ?? "Key")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if isBusy {
                        ProgressView()
                    } else {
                        Button("Save") { if let request { save(request) } }
                            .disabled(value.isEmpty || isTooLong || request?.state != .open)
                            .accessibilityIdentifier("assistant-secret-save")
                    }
                }
            }
        }
        .interactiveDismissDisabled(!value.isEmpty)
    }

    private func save(_ request: SecretRequestItem) {
        let entered = value
        guard !entered.isEmpty, !isTooLong, !isBusy, request.state == .open else { return }
        Task {
            if await store.saveSecret(name: request.secretName, value: entered, for: itemId) {
                value = ""
                dismiss()
            }
        }
    }
}

/// The one kind of field a secret is typed into, here, in Keys and for the Mail Key: hidden by default, the eye
/// shows it on this screen, Paste puts in what was copied without the system's paste prompt.
/// Autocorrection is off, so the value is never offered to a dictionary.
struct AssistantSecretField: View {
    let label: String
    @Binding var value: String
    /// For a secret that has no small letters.
    var capitals = false
    var identifier = "secret-field"
    var submit: () -> Void = {}

    @State private var revealed = false
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 10) {
            Group {
                if revealed {
                    TextField(label, text: $value)
                } else {
                    SecureField(label, text: $value)
                }
            }
            .textContentType(.password)
            .textInputAutocapitalization(capitals ? .characters : .never)
            .autocorrectionDisabled()
            .submitLabel(.done)
            .onSubmit(submit)
            .focused($focused)
            .accessibilityIdentifier(identifier)
            Button {
                let wasFocused = focused
                revealed.toggle()
                // The field is swapped for its twin; the caret follows it.
                if wasFocused { Task { focused = true } }
            } label: {
                Image(systemName: revealed ? "eye.slash" : "eye")
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(revealed ? "Hide What Is Typed" : "Show What Is Typed")
            pasteButton
        }
    }

    private var pasteButton: some View {
        let binding = $value
        // The handler is not promised the main thread; the value is set on it.
        return PasteButton(payloadType: String.self) { @Sendable strings in
            // A copied password often brings a line break or a space at an end along with it;
            // those are taken off, anything between them is kept as it is.
            guard let text = strings.first?.trimmingCharacters(in: .whitespacesAndNewlines) else { return }
            Task { @MainActor in binding.wrappedValue = text }
        }
        .labelStyle(.iconOnly)
        .buttonBorderShape(.capsule)
    }
}
