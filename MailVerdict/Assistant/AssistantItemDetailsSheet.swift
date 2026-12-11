import MailVerdictKit
import SwiftUI

/// What "Show technical details" opens from an item: the model behind it with its token counts,
/// and every call it made, each unfolding into its arguments and its (shortened) answer.
struct AssistantItemDetailsSheet: View {
    let item: AssistantItem
    let store: AssistantChatStore

    @State private var details: ItemDetails?
    @State private var failure: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                if let details {
                    content(details)
                } else if let failure {
                    ErrorStateView(message: failure) { Task { await load() } }
                } else {
                    ProgressView()
                }
            }
            .navigationTitle("Technical Details")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .task { await load() }
    }

    private func load() async {
        failure = nil
        do {
            details = try await store.details(of: item)
        } catch {
            failure = error.mvUserMessage
        }
    }

    private func content(_ details: ItemDetails) -> some View {
        List {
            Section {
                Text(AssistantPresentation.detailsHeadline(details))
                    .font(.footnote.monospaced())
                    .textSelection(.enabled)
            }
            if !details.calls.isEmpty {
                Section("Calls") {
                    ForEach(Array(details.calls.enumerated()), id: \.offset) { _, call in
                        DisclosureGroup {
                            VStack(alignment: .leading, spacing: 8) {
                                Text(AssistantPresentation.callArguments(call))
                                Divider()
                                Text(call.result)
                            }
                            .font(.caption.monospaced())
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        } label: {
                            Label {
                                Text(AssistantPresentation.callHeadline(call)).font(.footnote.monospaced())
                            } icon: {
                                Image(systemName: call.isError ? "xmark.octagon" : "terminal")
                            }
                            .foregroundStyle(call.isError ? Color.red : Color.primary)
                        }
                    }
                }
            }
        }
    }
}
