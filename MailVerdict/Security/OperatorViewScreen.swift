import MailVerdictKit
import SwiftUI

/// "What the operator can see": the server's own text, which follows from what its database holds. No
/// sentence about the database is written here.
struct OperatorViewScreen: View {
    let environment: AppEnvironment
    let connection: AppEnvironment.Connection

    @State private var view: OperatorView?
    @State private var failure: Error?

    var body: some View {
        content
            .navigationTitle("What the Operator Can See")
            .navigationBarTitleDisplayMode(.inline)
            .task { await load() }
            #if DEBUG
                .screenshotReady(route: .operatorView, environment: environment, connection: connection)
            #endif
    }

    @ViewBuilder
    private var content: some View {
        if let view {
            List {
                Section {
                    Text(view.summary)
                    if let now = view.now {
                        Label(now, systemImage: "exclamationmark.triangle.fill")
                            .fontWeight(.medium)
                            .foregroundStyle(.orange)
                    }
                    if !agreed.isEmpty {
                        Text("Your mail also goes to \(MVAiProviderWords.usesText(agreed)), as you agreed.")
                    }
                } footer: {
                    Text("The operator is whoever runs this server.")
                }
                ForEach(view.parts) { part in section(part, of: view) }
                if !view.beyond.isEmpty {
                    Section("What Remains Possible in Spite of It") {
                        ForEach(view.beyond, id: \.self) { Text($0) }
                    }
                }
            }
        } else if let failure {
            ErrorStateView(error: failure) { Task { await load() } }
        } else {
            ProgressView()
        }
    }

    private var agreed: [AiProvider] { connection.aiProviders.providers?.filter { $0.agreed == true } ?? [] }

    private func section(_ part: OperatorView.Part, of view: OperatorView) -> some View {
        Section {
            if let locked = part.locked {
                labelled("Encrypted", locked, symbol: "lock.fill", tint: .green)
            }
            labelled("Can be seen", part.seen, symbol: "eye", tint: .orange)
            if !part.canOpen.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text(view.canOpenMeans)
                    ForEach(part.canOpen, id: \.self) { Text($0).foregroundStyle(.secondary) }
                }
            }
            if !part.details.isEmpty {
                DisclosureGroup("Every Single Thing") {
                    ForEach(part.details, id: \.about) { detail in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(detail.about).font(.subheadline.weight(.medium))
                            ForEach(detail.visible, id: \.self) { line in
                                Text(line).font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                    }
                    if part.compares { Text(view.comparesMeans).font(.footnote).foregroundStyle(.secondary) }
                }
            }
        } header: {
            Label(part.title, systemImage: part.symbol)
        }
    }

    private func labelled(_ name: String, _ text: String, symbol: String, tint: Color) -> some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(.subheadline.weight(.medium))
                Text(text)
            }
        } icon: {
            Image(systemName: symbol).foregroundStyle(tint)
        }
    }

    private func load() async {
        failure = nil
        do { view = try await connection.apiClient.getOperatorView() } catch {
            if !error.mvIsCancellation { failure = error }
        }
    }
}
