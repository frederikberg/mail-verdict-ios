import MailVerdictKit
import SwiftUI

/// What Mailboxes shows a person with no mail account: one field for the address. Continue opens
/// the assistant's setup chat, which asks for the password. Where the assistant cannot set accounts
/// up, the account form takes its place, with the server's reason above it.
struct FirstOpenView: View {
    let environment: AppEnvironment
    let connection: AppEnvironment.Connection

    @State private var form = AssistantSetupForm()
    @State private var starting = false
    @State private var failure: String?
    @State private var showingManualForm = false
    @State private var clientId = UUID().uuidString
    @FocusState private var fieldFocused: Bool

    private var assistant: AssistantStatusStore { connection.assistant }

    /// Known to be unable to set accounts up; while the assistant's state is still loading the
    /// field is offered, as the Accounts screen's Add does.
    private var needsForm: Bool { assistant.state != nil && !assistant.canSetUpAccounts }

    var body: some View {
        Form {
            if !connection.aiProviders.open.isEmpty {
                Section { AiProviderQuestion(store: connection.aiProviders) }
            }
            if needsForm {
                Section {
                    Button("Add Your Mail Account") { showingManualForm = true }
                } footer: {
                    Text(assistant.formOnlyText ?? "")
                }
            } else {
                Section {
                    TextField("name@example.com", text: $form.email)
                        .keyboardType(.emailAddress)
                        .textContentType(.emailAddress)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.go)
                        .focused($fieldFocused)
                        .onSubmit(start)
                        .accessibilityIdentifier("first-open-email")
                    Button(action: start) {
                        HStack {
                            Spacer()
                            if starting { ProgressView() } else { Text("Continue").bold() }
                            Spacer()
                        }
                    }
                    .disabled(form.problem != nil || starting)
                } header: {
                    Text("Your Email Address")
                } footer: {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("The assistant finds the servers and asks you for the password next.")
                        if let failure { Text(failure).foregroundStyle(.red) }
                    }
                }
                Section {
                    Button("Set Up by Hand Instead") { showingManualForm = true }.font(.footnote)
                }
            }
            Section {
                NavigationLink(value: Route.settings) {
                    Label("Settings", systemImage: MVSymbols.settings)
                }
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .sheet(isPresented: $showingManualForm) {
            AccountFormView(mode: .create, notice: assistant.formOnlyText) { input in
                try await MVAccountsListStore(apiClient: connection.apiClient).createAccount(input)
            }
        }
        .onAppear { fieldFocused = true }
    }

    private func start() {
        guard !starting, form.problem == nil,
            let request = form.request(timezone: TimeZone.current.identifier, clientId: clientId)
        else { return }
        starting = true
        failure = nil
        Task {
            do {
                let chat = try await connection.apiClient.createChat(request)
                clientId = UUID().uuidString
                starting = false
                environment.navigationPath.append(.assistantChat(chat.id))
            } catch {
                starting = false
                failure = AssistantErrorText.message(for: error)
            }
        }
    }
}
