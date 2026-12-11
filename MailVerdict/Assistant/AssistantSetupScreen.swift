import MailVerdictKit
import SwiftUI

/// Adding an account through the assistant, step one: the address, the password in a key field
/// (named `password`), further secrets by name, and a note. Connect opens the setup chat, where
/// the assistant finds the servers and tests the sign-in; "Set up by hand instead" is the form.
///
/// The values typed into key fields live in this screen's form until Connect sends them in the
/// one request that opens the chat, and are forgotten then.
struct AssistantSetupScreen: View {
    let environment: AppEnvironment
    let connection: AppEnvironment.Connection

    @State private var form = AssistantSetupForm()
    @State private var connecting = false
    @State private var failure: String?
    @State private var showingManualForm = false
    @State private var clientId = UUID().uuidString

    var body: some View {
        Form {
            Section {
                Picker("Kind", selection: $form.kind) {
                    ForEach(AssistantSetupForm.Kind.allCases) { kind in Text(kind.title).tag(kind) }
                }
                .pickerStyle(.segmented)
            }
            switch form.kind {
            case .mail:
                Section("Email Address") {
                    TextField("name@example.com", text: $form.email)
                        .keyboardType(.emailAddress)
                        .textContentType(.emailAddress)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                if let hint = form.providerHint {
                    Section {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(hint.note).font(.subheadline.weight(.semibold))
                            Text(hint.prerequisite).font(.footnote)
                            Link(hint.linkLabel, destination: hint.link).font(.footnote)
                        }
                    }
                    .listRowBackground(Color.orange.opacity(0.12))
                }
            case .calendarAndContacts:
                Section("Server") {
                    TextField("https://cloud.example.com/remote.php/dav", text: $form.serverURL)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    TextField("User name", text: $form.username)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
            }
            Section {
                SecureField(form.passwordLabel, text: $form.password)
                    .textContentType(.password)
                ForEach($form.extraSecrets) { $secret in
                    VStack(alignment: .leading) {
                        TextField("Name", text: $secret.name)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        SecureField("Value", text: $secret.value).textContentType(.password)
                    }
                }
                .onDelete { form.extraSecrets.remove(atOffsets: $0) }
                Button("Add Another Secret") { form.extraSecrets.append(AssistantSetupForm.ExtraSecret()) }
            } header: {
                Text(form.passwordLabel)
            } footer: {
                Text(
                    "Stored encrypted. The assistant can sign in with it but never sees it. Add another secret "
                        + "only if your provider needs more than one, for example a separate password for sending.")
            }
            Section {
                TextField("My provider is mailbox.org", text: $form.note, axis: .vertical)
                    .lineLimit(2...6)
            } header: {
                Text("Anything the assistant should know? (optional)")
            }
            Section {
                Button(action: connect) {
                    HStack {
                        Spacer()
                        if connecting { ProgressView() } else { Text("Connect").bold() }
                        Spacer()
                    }
                }
                .disabled(
                    form.problem != nil || connecting || !connection.assistant.isAvailable
                        || connection.assistant.setupUnavailableText != nil)
                if let problem = form.problem {
                    Text(problem).font(.footnote).foregroundStyle(.secondary)
                }
                if let failure {
                    Text(failure).font(.footnote).foregroundStyle(.red)
                }
                if let unavailable = connection.assistant.unavailableText ?? connection.assistant.setupUnavailableText {
                    Text(unavailable).font(.footnote).foregroundStyle(.orange)
                }
                if form.kind == .mail {
                    Button("Set Up by Hand Instead") { showingManualForm = true }.font(.footnote)
                }
            }
        }
        .navigationTitle(form.kind == .mail ? "Add a Mail Account" : "Add Calendar & Contacts")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showingManualForm) {
            AccountFormView(mode: .create) { input in
                try await MVAccountsListStore(apiClient: connection.apiClient).createAccount(input)
            }
        }
        .onDisappear { form.clearSecrets() }
        #if DEBUG
            .screenshotReady(route: .assistantSetup, environment: environment, connection: connection)
        #endif
    }

    private func connect() {
        guard let request = form.request(timezone: TimeZone.current.identifier, clientId: clientId) else { return }
        connecting = true
        failure = nil
        Task {
            do {
                let chat = try await connection.apiClient.createChat(request)
                form.clearSecrets()
                clientId = UUID().uuidString
                connecting = false
                if let index = environment.navigationPath.lastIndex(of: .assistantSetup) {
                    environment.navigationPath[index] = .assistantChat(chat.id)
                } else {
                    environment.navigationPath.append(.assistantChat(chat.id))
                }
            } catch {
                connecting = false
                failure = AssistantErrorText.message(for: error)
            }
        }
    }
}
