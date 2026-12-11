import MailVerdictKit
import SwiftUI

/// Every mail account, its state chip and sync recency — a direct port of the web's accounts
/// list, minus the per-account sub-screens, which live behind Account Detail here.
struct AccountsScreen: View {
    let environment: AppEnvironment
    let connection: AppEnvironment.Connection

    @State private var store: MVAccountsListStore
    @State private var showingAddSheet = false

    init(environment: AppEnvironment, connection: AppEnvironment.Connection) {
        self.environment = environment
        self.connection = connection
        _store = State(initialValue: MVAccountsListStore(apiClient: connection.apiClient))
    }

    var body: some View {
        // `content` is never empty — `store` exists from the first render, so there is no nil
        // phase for a lifecycle modifier attached here to silently attach to nothing.
        content
            .navigationTitle("Accounts")
            .accessibilityIdentifier("accounts-screen")
            #if DEBUG
                .screenshotReady(route: .accounts, environment: environment, connection: connection)
            #endif
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button(action: addAccount) {
                        Label("Add Account", systemImage: "plus")
                    }
                }
            }
            .sheet(isPresented: $showingAddSheet) {
                AccountFormView(mode: .create, notice: connection.assistant.setupUnavailableText) { input in
                    try await store.createAccount(input)
                }
            }
            .task { await store.load() }
    }

    /// Through the assistant, which finds the servers and tests the sign-in, wherever it can set
    /// accounts up; the form otherwise, with the server's reason where it gave one. The
    /// assistant's screen offers the form too.
    private func addAccount() {
        if connection.assistant.canSetUpAccounts {
            environment.navigationPath.append(.assistantSetup)
        } else {
            showingAddSheet = true
        }
    }

    @ViewBuilder
    private var content: some View {
        switch store.state {
        case .loading:
            ProgressView()
        case .failed(let error):
            ErrorStateView(error: error) { Task { await store.load() } }
        case .loaded:
            if store.accounts.isEmpty {
                EmptyStateView(
                    systemImage: "server.rack",
                    message: "No accounts configured",
                    actionTitle: "Add an email account to get started",
                    action: addAccount
                )
            } else {
                List {
                    ForEach(store.accounts) { account in
                        NavigationLink(value: Route.account(account.id)) {
                            AccountRow(account: account, connectionState: store.connectionState(for: account))
                        }
                    }
                }
            }
        }
    }
}

private struct AccountRow: View {
    let account: AccountResponse
    let connectionState: MVAccountConnectionState

    var body: some View {
        HStack(spacing: 12) {
            Text(account.emoji ?? "📧").font(.title3)
            VStack(alignment: .leading, spacing: 2) {
                Text(account.name).font(.body)
                Text(account.imapUser).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            StateChip(account: account, connectionState: connectionState)
        }
    }
}

private struct StateChip: View {
    let account: AccountResponse
    let connectionState: MVAccountConnectionState

    var body: some View {
        Chip(text: label, tint: tint)
    }

    private var label: String {
        if connectionState == .retrying { return "Retrying" }
        switch account.state {
        case "created": return "Created"
        case "syncing": return "Syncing"
        case "disabled": return "Disabled"
        case "active": return "Active"
        case "error": return "Error"
        default: return account.state.capitalized
        }
    }

    private var tint: Color {
        if connectionState == .retrying { return .secondary }
        switch account.state {
        case "error": return .red
        case "active": return .blue
        default: return .secondary
        }
    }
}
