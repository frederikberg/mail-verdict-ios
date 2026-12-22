import MailVerdictKit
import SwiftUI

/// Adding an account through the assistant, step one: just the mail address, or for calendars and
/// contacts a line about what to add. Continue opens the setup chat, where the assistant says what the
/// provider needs, asks for the password in a key field and tests the sign-in; "Set Up by Hand
/// Instead" is the form.
struct AssistantSetupScreen: View {
    let environment: AppEnvironment
    let connection: AppEnvironment.Connection

    @State private var form = AssistantSetupForm()
    @State private var starting = false
    @State private var failure: String?
    @State private var showingManualForm = false
    @State private var clientId = UUID().uuidString
    @FocusState private var fieldFocused: Bool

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
                Section {
                    TextField("name@example.com", text: $form.email)
                        .keyboardType(.emailAddress)
                        .textContentType(.emailAddress)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.go)
                        .focused($fieldFocused)
                        .onSubmit(start)
                        .accessibilityIdentifier("assistant-setup-email")
                } header: {
                    Text("Email Address")
                } footer: {
                    Text(
                        "The assistant finds the servers and tells you what your provider needs, then asks for the password."
                    )
                }
            case .calendarAndContacts:
                Section {
                    TextField("My Nextcloud calendar and contacts", text: $form.davText, axis: .vertical)
                        .lineLimit(2...6)
                        .focused($fieldFocused)
                        .accessibilityIdentifier("assistant-setup-dav-text")
                } header: {
                    Text("What Should Be Added?")
                } footer: {
                    Text(
                        "In your own words. The assistant asks for the server and the sign-in; do not write the password here."
                    )
                }
            }
            Section {
                Button(action: start) {
                    HStack {
                        Spacer()
                        if starting { ProgressView() } else { Text("Continue").bold() }
                        Spacer()
                    }
                }
                .disabled(
                    form.problem != nil || starting || !connection.assistant.isAvailable
                        || connection.assistant.setupUnavailableText != nil)
                if let problem = form.problem, form.kind == .calendarAndContacts || !form.email.isEmpty {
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
        .onAppear {
            if let kind = environment.requestedSetupKind {
                form.kind = kind
                environment.requestedSetupKind = nil
            }
            fieldFocused = true
        }
        #if DEBUG
            .screenshotReady(route: .assistantSetup, environment: environment, connection: connection)
        #endif
    }

    private func start() {
        guard !starting, connection.assistant.isAvailable, connection.assistant.setupUnavailableText == nil,
            let request = form.request(timezone: TimeZone.current.identifier, clientId: clientId)
        else { return }
        starting = true
        failure = nil
        Task {
            do {
                let chat = try await connection.apiClient.createChat(request)
                clientId = UUID().uuidString
                starting = false
                if let index = environment.navigationPath.lastIndex(of: .assistantSetup) {
                    environment.navigationPath[index] = .assistantChat(chat.id)
                } else {
                    environment.navigationPath.append(.assistantChat(chat.id))
                }
            } catch {
                starting = false
                failure = AssistantErrorText.message(for: error)
            }
        }
    }
}
