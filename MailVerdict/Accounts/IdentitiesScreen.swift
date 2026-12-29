import Foundation
import MailVerdictKit
import SwiftUI

/// Sending identities — list, set default, add, delete. A direct port of the web's
/// `IdentitiesSection`.
struct IdentitiesScreen: View {
    let accountId: UUID
    let environment: AppEnvironment
    let connection: AppEnvironment.Connection

    @State private var store: MVIdentitiesStore
    @State private var newAddress = ""
    @State private var newDisplayName = ""
    @State private var removing: IdentityResponse?

    init(accountId: UUID, environment: AppEnvironment, connection: AppEnvironment.Connection) {
        self.accountId = accountId
        self.environment = environment
        self.connection = connection
        _store = State(initialValue: MVIdentitiesStore(accountId: accountId, apiClient: connection.apiClient))
    }

    var body: some View {
        // `content` is never empty — `store` exists from the first render, so there is no nil
        // phase for a lifecycle modifier attached here to silently attach to nothing.
        content
            .navigationTitle("Identities")
            .accessibilityIdentifier("identities-screen")
            #if DEBUG
                .screenshotReady(route: .identities(accountId), environment: environment, connection: connection)
            #endif
            .task { await store.load() }
            .hideKeyboardButton()
            .confirmationDialog(
                "Remove \(removing?.address ?? "this address")?",
                isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
                titleVisibility: .visible, presenting: removing
            ) { identity in
                Button("Remove", role: .destructive) { Task { await remove(identity) } }
            } message: { _ in
                Text("You can no longer send from it. Mail you sent stays.")
            }
    }

    private func remove(_ identity: IdentityResponse) async {
        do {
            try await store.delete(id: identity.id)
        } catch {
            environment.toasts.show(
                .init(variant: .error, message: "\(identity.address) was not removed: \(error.mvUserMessage)"))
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
            List {
                Section {
                    if store.identities.isEmpty {
                        Text("No additional identities").foregroundStyle(.secondary)
                    } else {
                        ForEach(store.identities) { identity in
                            IdentityRow(store: store, identity: identity)
                        }
                        .onDelete { offsets in removing = offsets.first.map { store.identities[$0] } }
                    }
                }

                Section {
                    TextField("Name", text: $newDisplayName)
                    HStack {
                        TextField("address@example.com", text: $newAddress)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .keyboardType(.emailAddress)
                        Button {
                            Task { await addIdentity(store) }
                        } label: {
                            Image(systemName: "plus.circle.fill")
                        }
                        .disabled(newAddress.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
            }
        }
    }

    private func addIdentity(_ store: MVIdentitiesStore) async {
        let address = newAddress.trimmingCharacters(in: .whitespaces)
        guard !address.isEmpty else { return }
        let displayName = newDisplayName.trimmingCharacters(in: .whitespaces)
        do {
            try await store.createIdentity(address: address, displayName: displayName.isEmpty ? nil : displayName)
            newAddress = ""
            newDisplayName = ""
        } catch {
            environment.toasts.show(
                .init(variant: .error, message: "Could not add the identity: \(error.mvUserMessage)"))
        }
    }
}

private struct IdentityRow: View {
    let store: MVIdentitiesStore
    let identity: IdentityResponse

    var body: some View {
        HStack {
            Button {
                Task { try? await store.setDefault(id: identity.id) }
            } label: {
                Image(systemName: identity.isDefault ? MVSymbols.starFilled : MVSymbols.star)
                    .foregroundStyle(identity.isDefault ? MVPalette.star : .secondary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(identity.isDefault ? "Default identity" : "Set as default"))

            VStack(alignment: .leading) {
                Text(identity.displayName ?? identity.address)
                if identity.displayName != nil {
                    Text(identity.address).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }
}
