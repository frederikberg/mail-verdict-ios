import MailVerdictKit
import SwiftUI

/// The one question about AI providers, wherever it is asked. The mail works meanwhile, and the words say so.
struct AiProviderQuestion: View {
    let store: MVAiProvidersStore

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(MVAiProviderWords.questionText(store.open))
                .fixedSize(horizontal: false, vertical: true)
            Text(MVAiProviderWords.untilThen).foregroundStyle(.secondary)
            HStack(spacing: 24) {
                Button("Yes") { Task { await store.answer(store.open, agreed: true) } }
                    .bold()
                    .accessibilityIdentifier("ai-provider-yes")
                Button("No") { Task { await store.answer(store.open, agreed: false) } }
                    .accessibilityIdentifier("ai-provider-no")
                if store.isAnswering { ProgressView() }
            }
            // Two buttons in one list row each need their own target.
            .buttonStyle(.borderless)
            .disabled(store.isAnswering)
            .padding(.top, 4)
            ProblemLine(text: store.problem)
        }
        .font(.subheadline)
        .padding(.vertical, 4)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("ai-provider-question")
    }
}

/// What keeps the assistant from answering, where its answer would be: the question whether mail may go to
/// its AI provider, or a no to it with the way back.
struct AssistantProviderNotice: View {
    let status: AssistantStatusStore
    let providers: MVAiProvidersStore

    var body: some View {
        if status.waitsForAgreement {
            VStack(alignment: .leading, spacing: 0) {
                let refused = providers.refused(for: "assistant")
                if providers.open.contains(where: { $0.purposes.contains("assistant") }) {
                    AiProviderQuestion(store: providers)
                } else if let first = refused.first {
                    Text("The assistant is off, since your mail may not go to \(first.label).")
                        .foregroundStyle(.secondary)
                    Button("Allow It") { Task { await providers.answer(refused, agreed: true) } }
                        .disabled(providers.isAnswering)
                        .padding(.vertical, 8)
                        .accessibilityIdentifier("ai-provider-allow")
                    ProblemLine(text: providers.problem)
                } else {
                    Text("The assistant is off until your mail may go to its AI provider.")
                        .foregroundStyle(.secondary)
                }
            }
            .font(.subheadline)
            .frame(maxWidth: .infinity, alignment: .leading)
            .task { await providers.load() }
        }
    }
}

/// Settings > Security: where the person's mail goes for AI features, and the switch for each.
struct AiProviderSwitches: View {
    let store: MVAiProvidersStore

    var body: some View {
        // Nothing goes anywhere on a server without AI features.
        if let providers = store.providers, !providers.isEmpty {
            Section {
                ForEach(providers) { provider in
                    Toggle(isOn: agreed(provider)) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(provider.label)
                            Text(line(provider)).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .disabled(store.isAnswering)
                    .accessibilityIdentifier("ai-provider-\(provider.address)")
                }
                ProblemLine(text: store.problem)
            } header: {
                Text("AI Providers")
            } footer: {
                Text(
                    "Who may receive your mail for the features named here. Switched off, your mail works without them."
                )
            }
        }
    }

    private func line(_ provider: AiProvider) -> String {
        let purposes = "For \(MVAiProviderWords.purposesText(provider.purposes))"
        let address = provider.name == nil ? "" : " (\(provider.address))"
        return purposes + address + (provider.agreed == nil ? ". You have not answered yet." : "")
    }

    private func agreed(_ provider: AiProvider) -> Binding<Bool> {
        Binding(
            get: { provider.agreed == true },
            set: { agreed in Task { await store.answer([provider], agreed: agreed) } })
    }
}
