import MailVerdictKit
import SwiftUI

/// A chat's secrets by name and what became of them, never a value; Replace and Remove for each,
/// and Add Secret. A value typed here lives in its key field (`AssistantSecretField`) until Save
/// sends it on the secret route, and the field is emptied then.
struct AssistantKeysSheet: View {
    let store: AssistantChatStore

    @State private var newName = ""
    @State private var newValue = ""
    @State private var replacing: String?
    @State private var replaceValue = ""
    @State private var saving = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                if !store.secrets.isEmpty {
                    Section {
                        ForEach(store.secrets) { secret in
                            row(secret)
                        }
                    } footer: {
                        Text("The assistant can sign in with these but never sees them.")
                    }
                }
                Section("Add Secret") {
                    TextField("Name", text: $newName)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    AssistantSecretField(label: "Value", value: $newValue)
                    Button("Save") { save(name: newName, value: newValue, replacing: false) }
                        .disabled(!AssistantSetupForm.isValidSecretName(newName) || newValue.isEmpty || saving)
                    if !newName.isEmpty && !AssistantSetupForm.isValidSecretName(newName) {
                        Text("Lowercase letters, digits, - and _, starting with a letter or digit.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                if let error = store.composerError {
                    Text(error).foregroundStyle(.red)
                }
            }
            .navigationTitle("Keys")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        // A value typed and not yet saved is not lost to a swipe; Done still closes.
        .interactiveDismissDisabled(!newValue.isEmpty || !replaceValue.isEmpty)
        .onDisappear {
            newValue = ""
            replaceValue = ""
        }
    }

    @ViewBuilder
    private func row(_ secret: ChatSecret) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label(secret.name, systemImage: AssistantSymbols.keys)
                Spacer()
                Text(AssistantPresentation.secretStateWords(secret))
                    .font(.footnote)
                    .foregroundStyle(secret.state == .refused ? Color.red : Color.secondary)
            }
            Text("Entered \(secret.createdAt.formatted(date: .abbreviated, time: .shortened))")
                .font(.caption).foregroundStyle(.secondary)
            if replacing == secret.name {
                AssistantSecretField(label: "New value", value: $replaceValue)
                HStack {
                    Button("Save") { save(name: secret.name, value: replaceValue, replacing: true) }
                        .disabled(replaceValue.isEmpty || saving)
                    Button("Cancel") {
                        replacing = nil
                        replaceValue = ""
                    }
                }
                .buttonStyle(.borderless)
            } else if secret.state == .refused {
                Button("Enter Again") {
                    replaceValue = ""
                    replacing = secret.name
                }
                .buttonStyle(.borderless)
                .font(.footnote)
            } else if secret.state == .set {
                HStack {
                    Button("Replace") {
                        replaceValue = ""
                        replacing = secret.name
                    }
                    Button("Remove", role: .destructive) { Task { await store.removeSecret(name: secret.name) } }
                }
                .buttonStyle(.borderless)
                .font(.footnote)
            }
        }
    }

    private func save(name: String, value: String, replacing isReplace: Bool) {
        saving = true
        Task {
            let saved = await store.saveSecret(name: name, value: value)
            saving = false
            guard saved else { return }
            if isReplace {
                replacing = nil
                replaceValue = ""
            } else {
                newName = ""
                newValue = ""
            }
        }
    }
}
