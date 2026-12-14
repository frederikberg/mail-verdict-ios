import MailVerdictKit
import SwiftUI

/// Entering the person's own Anthropic key: one key field, Save. The server checks the key with
/// Anthropic before it stores it, so Save can take a moment; on a refusal the sheet stays with
/// the value and says why, and nothing was stored. With a value entered, only Cancel closes it.
struct AssistantOwnKeySheet: View {
    let status: AssistantStatusStore

    @State private var value = ""
    @Environment(\.dismiss) private var dismiss

    private var trimmed: String { value.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var isTooLong: Bool { trimmed.count > AssistantKeyUpdate.maxLength }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    AssistantSecretField(label: "Anthropic API key", value: $value)
                        .onSubmit(save)
                        .accessibilityIdentifier("assistant-own-key-field")
                    if isTooLong {
                        Text("At most \(AssistantKeyUpdate.maxLength) characters.")
                            .font(.footnote).foregroundStyle(.red)
                    }
                    if let error = status.ownKeyError {
                        Text(error).font(.footnote).foregroundStyle(.red)
                    }
                } footer: {
                    Text("Checked with Anthropic, then stored encrypted on your server.")
                }
            }
            .navigationTitle("Your Own Key")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if status.isChangingOwnKey {
                        ProgressView()
                    } else {
                        Button("Save", action: save)
                            .disabled(trimmed.isEmpty || isTooLong)
                            .accessibilityIdentifier("assistant-own-key-save")
                    }
                }
            }
        }
        .interactiveDismissDisabled(!value.isEmpty)
    }

    private func save() {
        let entered = trimmed
        guard !entered.isEmpty, !isTooLong, !status.isChangingOwnKey else { return }
        Task {
            if await status.saveOwnKey(entered) {
                value = ""
                dismiss()
            }
        }
    }
}
