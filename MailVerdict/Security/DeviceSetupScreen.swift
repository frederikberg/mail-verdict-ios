import MailVerdictKit
import SwiftUI

/// Between the sign-in and the mailbox. A phone that has its way in sees nothing of this but a moment's
/// pause; the rest is `MVDeviceSetupStore`'s steps, one plain screen each.
struct DeviceSetupScreen: View {
    let environment: AppEnvironment
    let store: MVDeviceSetupStore

    @State private var typed = ""
    @State private var pdf: MailKeyPDFFile?
    /// Whether this visit set the person up, which is when the ways-in card stays away for a day.
    @State private var showedMailKey = false

    private var account: String { store.account ?? "" }

    var body: some View {
        NavigationStack {
            content
                .navigationBarTitleDisplayMode(.large)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        if canLeave { Button("Sign Out") { environment.signOut() } }
                    }
                }
        }
        .task {
            #if DEBUG
                if MVFixtureLaunch.isEnabled() { return }
            #endif
            // Opened on a step of its own choosing, from the Security page.
            if store.step == .checking { await store.start() }
        }
        .onChange(of: store.step) { _, step in
            if case .mailKey = step { showedMailKey = true }
            if step == .done { environment.deviceSetupFinished(newlySetUp: showedMailKey) }
            typed = ""
        }
        #if DEBUG
            .screenshotReadyDeviceSetup(environment: environment)
        #endif
    }

    /// With the Mail Key on show there is one way on, and it is not out.
    private var canLeave: Bool {
        if case .mailKey = store.step { return false }
        return store.step != .checking && store.step != .done
    }

    @ViewBuilder
    private var content: some View {
        switch store.step {
        case .checking, .done:
            CheckingView()
        case .failed(let sentence):
            ContentUnavailableView {
                Label("Not Connected", systemImage: "wifi.exclamationmark")
            } description: {
                Text(sentence)
            } actions: {
                Button("Try Again") { Task { await store.start() } }.buttonStyle(.borderedProminent)
            }
        case .mailKey(let mailKey):
            mailKeyForm(mailKey)
        case .choosing:
            choice
        case .waiting(let request):
            waiting(request)
        case .notLetIn(let expired):
            ContentUnavailableView {
                Label(expired ? "Nobody Answered" : "Not Let In", systemImage: "iphone.slash")
            } description: {
                Text(
                    expired
                        ? "The request ended after ten minutes. Ask again when your other device is at hand."
                        : "The other device said no, or the digits did not match. You can ask again; the digits change."
                )
            } actions: {
                Button("Ask Again") { Task { await store.askAnotherDevice() } }.buttonStyle(.borderedProminent)
                Button("Other Ways") { store.chooseAgain() }
            }
        case .enteringMailKey(let earlier):
            entry(earlier)
        case .nothingLeft(let summary):
            StartOverView(store: store, summary: summary)
        case .reopening(let parked):
            reopening(parked)
        }
    }

    // MARK: The Mail Key

    private func mailKeyForm(_ mailKey: MVMailKey) -> some View {
        Form {
            Section {
                Text(
                    "Your mail on this server is locked with a key only you hold. You need it only to set up a new device when no other device is at hand."
                )
            }
            MailKeyKeeping(
                mailKey: mailKey, account: account, serverURL: environment.backendURL,
                onOffered: { store.offeredToPasswords() }, pdf: $pdf)
            if store.kept == .offeredToPasswords {
                Section {
                    MailKeyField(account: account, text: $typed) { Task { await store.check(typed) } }
                    if !typed.isEmpty { Button("Check") { Task { await store.check(typed) } } }
                } footer: {
                    Text(
                        "Want to be sure it was saved? Fill it in here once. MailVerdict asks again another day otherwise."
                    )
                }
            }
            if store.kept == .proven {
                Section { Label("Saved and checked", systemImage: "checkmark.circle.fill").foregroundStyle(.green) }
            }
            ProblemLine(text: store.problem)
            Section {
                Button {
                    store.finishWithMailKey()
                } label: {
                    Text("Continue").bold().frame(maxWidth: .infinity)
                }
                .disabled(!store.canContinue || store.isBusy)
                .accessibilityIdentifier("mail-key-continue")
            } footer: {
                if !store.canContinue {
                    Text("Save it in Passwords or as a PDF to go on. A copy alone is easily lost.")
                }
            }
        }
        .mailKeyPDFSheet($pdf) { store.savedAsPDF() }
        .navigationTitle("Your Mail Key")
        .accessibilityIdentifier("device-setup-mail-key")
    }

    // MARK: A new phone

    private var choice: some View {
        Form {
            Section {
                Button {
                    Task { await store.askAnotherDevice() }
                } label: {
                    HStack {
                        Label("Approve on Another Device", systemImage: "iphone.and.arrow.forward")
                        if store.isBusy {
                            Spacer()
                            ProgressView()
                        }
                    }
                }
                .accessibilityIdentifier("device-setup-approve")
                Button {
                    store.chooseMailKey()
                } label: {
                    Label("Use Your Mail Key", systemImage: "key")
                }
                .accessibilityIdentifier("device-setup-use-key")
            } footer: {
                Text(
                    "Your mailbox is set up on another device already. Let this iPhone in from there, or with your Mail Key."
                )
            }
            .disabled(store.isBusy)
            ProblemLine(text: store.problem)
            Section {
                Button("I Have Neither") { Task { await store.showWhatStartingOverMeans() } }
                    .disabled(store.isBusy)
            }
        }
        .navigationTitle("New on This iPhone")
        .accessibilityIdentifier("device-setup-choice")
    }

    private func waiting(_ request: DeviceApprovalRequest) -> some View {
        VStack(spacing: 24) {
            Spacer()
            Text(request.digits)
                .font(.system(size: 88, weight: .bold, design: .rounded))
                .monospacedDigit()
                .accessibilityLabel(request.digits.map(String.init).joined(separator: " "))
                .accessibilityIdentifier("device-setup-digits")
            Text("Open MailVerdict on your other device and type these two digits there.")
                .multilineTextAlignment(.center)
            HStack(spacing: 8) {
                ProgressView()
                Text("Waiting until \(request.expiresAt, format: .dateTime.hour().minute())")
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("Cancel") { Task { await store.stopWaiting() } }
        }
        .padding(24)
        .navigationTitle("Let This iPhone In")
    }

    private func entry(_ earlier: UnlockState.Parked?) -> some View {
        Form {
            Section {
                MailKeyField(account: account, text: $typed, submit: enter)
                ProblemLine(text: store.problem)
            } footer: {
                Text(
                    earlier == nil
                        ? "From your password app, or from the PDF you saved."
                        : "The Mail Key of the mailbox you set aside. It comes back as it was, and the one in use now is set aside instead."
                )
            }
            Section {
                Button(action: enter) {
                    HStack {
                        Spacer()
                        if store.isBusy { ProgressView() } else { Text("Continue").bold() }
                        Spacer()
                    }
                }
                .disabled(typed.isEmpty || store.isBusy)
                Button("Other Ways") { if earlier == nil { store.chooseAgain() } else { restart() } }
                    .disabled(store.isBusy)
            }
        }
        .navigationTitle("Your Mail Key")
    }

    private func enter() { Task { await store.enter(mailKey: typed) } }
    private func restart() { Task { await store.start() } }

    // MARK: An earlier mailbox

    private func reopening(_ parked: UnlockState.Parked) -> some View {
        Form {
            Section {
                Text(
                    "You started over on \(parked.parkedAt, format: .dateTime.day().month(.wide).year()), and your earlier mailbox was set aside. This iPhone still opens it."
                )
                Button {
                    Task { await store.reopen() }
                } label: {
                    HStack {
                        Text("Bring It Back").bold()
                        if store.isBusy {
                            Spacer()
                            ProgressView()
                        }
                    }
                }
                Button("Leave It Where It Is") { Task { await store.leaveEarlier() } }
            } footer: {
                Text(
                    "Nothing is deleted either way. What you have now is set aside when the earlier mailbox comes back."
                )
            }
            .disabled(store.isBusy)
            ProblemLine(text: store.problem)
        }
        .navigationTitle("Your Earlier Mailbox")
    }
}

/// Blank for a moment, since most of the time there is nothing to see here.
private struct CheckingView: View {
    @State private var isSlow = false

    var body: some View {
        ZStack {
            Color(.systemBackground).ignoresSafeArea()
            if isSlow { ProgressView("Opening your mailbox") }
        }
        .task {
            try? await Task.sleep(for: .seconds(0.8))
            isSlow = true
        }
    }
}

/// "Nothing left": what stays and what is set aside, in numbers, before the one button.
private struct StartOverView: View {
    let store: MVDeviceSetupStore
    let summary: StartOverSummary

    @State private var asking = false

    var body: some View {
        Form {
            Section {
                Text(
                    "Without another device or your Mail Key nobody can open this mailbox, not even whoever runs the server. You can start over with an empty one."
                )
            }
            Section("Comes Back") {
                Label(summary.staysLine, systemImage: "checkmark.circle").foregroundStyle(.primary)
            }
            if !summary.setAsideLines.isEmpty {
                Section {
                    ForEach(summary.setAsideLines, id: \.self) { Text($0) }
                } header: {
                    Text("Exists Only Here")
                } footer: {
                    Text(
                        "This is set aside, not deleted. It opens again whenever your Mail Key or an old device turns up."
                    )
                }
            }
            ProblemLine(text: store.problem)
            Section {
                Button("Start Over", role: .destructive) { asking = true }
                Button("Go Back") { store.chooseAgain() }
            }
            .disabled(store.isBusy)
        }
        .navigationTitle("Start Over?")
        .confirmationDialog("Start over with an empty mailbox?", isPresented: $asking, titleVisibility: .visible) {
            Button("Start Over", role: .destructive) { Task { await store.startOver() } }
        } message: {
            Text("You add your mail accounts again afterwards. The old mailbox is set aside, not deleted.")
        }
    }
}

/// What the last attempt came to, where the person is looking.
struct ProblemLine: View {
    let text: String?

    var body: some View {
        if let text {
            Text(text).font(.footnote).foregroundStyle(.red).accessibilityIdentifier("problem-line")
        }
    }
}
