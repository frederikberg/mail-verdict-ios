import Foundation
import MailVerdictKit
import SwiftUI

/// One account's detail — status, the sync toggle, read-only server details, and the
/// destructive/editing actions. A direct port of the web's `AccountCard`, minus its collapsible
/// chrome: each section here is just part of the page.
struct AccountDetailScreen: View {
    let accountId: UUID
    let environment: AppEnvironment
    let connection: AppEnvironment.Connection

    @State private var store: MVAccountDetailStore
    @State private var showingEditSheet = false
    @State private var confirmDelete = false
    @Environment(\.dismiss) private var dismiss

    init(accountId: UUID, environment: AppEnvironment, connection: AppEnvironment.Connection) {
        self.accountId = accountId
        self.environment = environment
        self.connection = connection
        let freshStore = MVAccountDetailStore(accountId: accountId, apiClient: connection.apiClient)
        _store = State(initialValue: freshStore)
        #if DEBUG
            AccountsDebugServices.shared.activeAccountDetailStore = freshStore
        #endif
    }

    var body: some View {
        #if DEBUG
            let _ = DebugLogBuffer.shared.append(.info, "screenshot", "account-detail: body evaluated")
        #endif
        // `content` is never empty — `store` exists from the first render, so there is no nil
        // phase for a lifecycle modifier attached here to silently attach to nothing.
        content
            .navigationTitle(store.account?.name ?? "Account")
            .accessibilityIdentifier("account-detail-screen")
            #if DEBUG
                .screenshotReady(route: .account(accountId), environment: environment, connection: connection)
                .onAppear { DebugLogBuffer.shared.append(.info, "screenshot", "account-detail: onAppear") }
            #endif
            .sheet(isPresented: $showingEditSheet) {
                if let account = store.account {
                    AccountFormView(mode: .edit(account)) { input in
                        try await store.update(input)
                    }
                    #if DEBUG
                        .onAppear { AccountsDebugServices.shared.editSheetVisible = true }
                    #endif
                }
            }
            .confirmationDialog(
                "Delete \"\(store.account?.name ?? "")\"?",
                isPresented: $confirmDelete, titleVisibility: .visible
            ) {
                Button("Delete Account", role: .destructive) { Task { await delete() } }
            } message: {
                Text(
                    "This removes the account and its entire locally mirrored mailbox. It cannot "
                        + "be undone. Nothing is touched on the mail server itself — re-adding the "
                        + "account re-syncs everything from scratch.")
            }
            .task {
                #if DEBUG
                    DebugLogBuffer.shared.append(.info, "screenshot", "account-detail: screen task start")
                #endif
                await store.load()
                #if DEBUG
                    DebugLogBuffer.shared.append(
                        .info, "screenshot", "account-detail: load() returned, state=\(store.state)")
                #endif
            }
            .onAppear { store.subscribeToLive(connection.liveEventHub) }
            .onDisappear { store.unsubscribeFromLive(connection.liveEventHub) }
            .onChange(of: store.wasDeletedElsewhere) { _, deletedElsewhere in
                guard deletedElsewhere else { return }
                environment.toasts.show(.init(variant: .info, message: "This account was removed."))
                dismiss()
            }
            #if DEBUG
                .onChange(of: AccountsDebugServices.shared.showEditSheetRequested) { _, requested in
                    if requested { showingEditSheet = true }
                }
            #endif
    }

    @ViewBuilder
    private var content: some View {
        switch store.state {
        case .loading:
            ProgressView()
        case .failed(let error):
            ErrorStateView(error: error) { Task { await store.load() } }
        case .loaded(let account):
            Form {
                StatusSection(store: store, account: account)
                if !(account.stateError ?? "").isEmpty, connection.assistant.canSetUpAccounts {
                    Section {
                        Button {
                            Task {
                                await environment.openAssistantChat(
                                    ChatStarter(kind: .fixAccount, accountId: account.id), connection: connection)
                            }
                        } label: {
                            Label("Fix with the Assistant", systemImage: AssistantSymbols.assistant)
                        }
                    }
                }
                SyncToggleSection(store: store, environment: environment)
                DetailsSection(account: account)
                IconSection(store: store, environment: environment)

                Section {
                    NavigationLink("Folder Order & Visibility", value: Route.folderOrder(accountId))
                    NavigationLink("Image Exceptions", value: Route.imageExceptions(accountId))
                    NavigationLink("Sending Identities", value: Route.identities(accountId))
                }

                Section {
                    Button("Sync Now") {
                        Task { await environment.toasts.sayingSync { try await store.triggerSync() } }
                    }
                    Button("Edit…") { showingEditSheet = true }
                    Button("Delete Account…", role: .destructive) { confirmDelete = true }
                }
            }
        }
    }

    private func delete() async {
        do {
            try await store.delete()
            dismiss()
        } catch {
            environment.toasts.show(
                .init(variant: .error, message: "Could not delete the account: \(error.mvUserMessage)"))
        }
    }
}

private struct StatusSection: View {
    let store: MVAccountDetailStore
    let account: AccountResponse

    var body: some View {
        Section {
            if let stateError = account.stateError, !stateError.isEmpty {
                if store.connectionState == .retrying {
                    Text("Reconnecting after: \(stateError)").foregroundStyle(.secondary)
                } else {
                    Text(stateError).foregroundStyle(.red)
                }
            }
            if let syncStatus = store.syncStatus {
                LabeledContent("Sync speed", value: MVAccountDetailStore.syncTierLabel(syncStatus.syncTier))
                if syncStatus.errorCount > 0 {
                    Text("\(syncStatus.errorCount) errors — \(syncStatus.lastError ?? "")").foregroundStyle(.red)
                }
            }
        } footer: {
            VStack(alignment: .leading, spacing: 2) {
                if let syncStatus = store.syncStatus {
                    Text(MVAccountDetailStore.syncTierDescription(syncStatus.syncTier))
                }
                Text("New mail arrives at once, and is looked for every minute besides.")
            }
        }
    }
}

private struct SyncToggleSection: View {
    let store: MVAccountDetailStore
    let environment: AppEnvironment

    var body: some View {
        Section {
            Toggle(
                "Sync Enabled",
                isOn: Binding(
                    get: { store.account?.isActive ?? false },
                    set: { newValue in
                        Task {
                            do {
                                try await store.setActive(newValue)
                            } catch {
                                environment.toasts.show(
                                    .init(
                                        variant: .error, message: "Could not change sync: \(error.mvUserMessage)"))
                            }
                        }
                    }
                ))
        }
    }
}

private struct DetailsSection: View {
    let account: AccountResponse

    var body: some View {
        Section("Details") {
            LabeledContent("User", value: account.imapUser)
            LabeledContent("Server", value: "\(account.imapHost):\(account.imapPort)")
            if let smtpHost = account.smtpHost {
                LabeledContent("SMTP user", value: account.smtpUser ?? account.imapUser)
                LabeledContent("SMTP server", value: "\(smtpHost):\(account.smtpPort ?? 0)")
            }
            LabeledContent("Spam detection", value: account.spamEnabled ? "Enabled" : "Disabled")
            LabeledContent("Orders & tickets", value: account.ordersEnabled ? "Enabled" : "Disabled")
            LabeledContent(
                "Trash retention",
                value: account.trashRetentionDays.map { "\($0) days" } ?? "Off")
            LabeledContent(
                "Junk retention",
                value: account.junkRetentionDays.map { "\($0) days" } ?? "Off")
            LabeledContent("Glacier", value: glacierSummary(account))
        }
    }

    private func glacierSummary(_ account: AccountResponse) -> String {
        guard account.glacierEnabled else { return "Off" }
        guard let days = account.glacierAutoDays else { return "On, manual only" }
        return "On, sweeps after \(days) days"
    }
}

private struct IconSection: View {
    let store: MVAccountDetailStore
    let environment: AppEnvironment

    var body: some View {
        Section {
            HStack {
                Text("Icon")
                Spacer()
                EmojiPickerButton(currentEmoji: store.account?.emoji, accessibilityLabel: "Account icon") { emoji in
                    Task {
                        do {
                            try await store.setEmoji(emoji)
                        } catch {
                            environment.toasts.show(
                                .init(variant: .error, message: "Could not set the icon: \(error.mvUserMessage)"))
                        }
                    }
                }
            }
        }
    }
}
