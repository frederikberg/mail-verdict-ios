import MailVerdictKit
import SwiftUI

/// Between the sign-in and the mailbox. A phone that has its way in sees nothing of this but a moment's
/// pause; the rest is `MVDeviceSetupStore`'s steps, one plain screen each.
struct DeviceSetupScreen: View {
    let environment: AppEnvironment
    @Bindable var store: MVDeviceSetupStore

    @State private var typed = ""
    @State private var pdf: MailKeyPDFFile?
    /// Whether this visit set the person up, which is when the ways-in card stays away for a day.
    @State private var showedMailKey = false
    @State private var askingToSignOut = false

    private var account: String { store.account ?? "" }

    var body: some View {
        NavigationStack {
            content
                .navigationBarTitleDisplayMode(.large)
                .toolbar {
                    if opensEarlier {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Cancel") { environment.leaveEarlierMailbox() }.disabled(store.isBusy)
                        }
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        if canLeave { Button("Sign Out") { askingToSignOut = true } }
                    }
                }
        }
        .modifier(SignOutQuestion(environment: environment, isAsking: $askingToSignOut))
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
        if opensEarlier { return false }
        return store.step != .checking && store.step != .done
    }

    /// Asked for from Security, over a mailbox that is open: one can go back to it.
    private var opensEarlier: Bool {
        if case .enteringMailKey(earlier: .some) = store.step { return true }
        return false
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
        case .mailKeyNotReplaced:
            keyNotReplaced
        case .choosing:
            choice
        case .unfinished:
            unfinished
        case .waiting(let request):
            waiting(request)
        case .notLetIn(let expired):
            ContentUnavailableView {
                Label(expired ? "Nobody Answered" : "Not Let In", systemImage: "iphone.slash")
            } description: {
                Text(
                    expired
                        ? "The request ended after ten minutes. Ask again when your other device is at hand."
                        : "The other device said no, the digits did not match, or the server restarted meanwhile. You can ask again; the digits change."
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
                    "Your mail on this server is encrypted. This key opens it on a new device when no other device is at hand."
                )
                if store.replacesShownKey {
                    Text("This replaces the key you were shown before. That one opens nothing any more.").bold()
                }
            }
            MailKeyKeeping(
                mailKey: mailKey, account: account, serverURL: environment.backendURL,
                onOffered: { store.offeredToPasswords() }, pdf: $pdf)
            MailKeyProof(
                account: account, shown: mailKey, isProven: store.kept == .proven, text: $typed,
                check: { Task { await store.check(typed) } })
            ProblemLine(text: store.problem)
            if !store.aiProviders.isEmpty {
                Section {
                    Toggle(isOn: $store.usesAi) {
                        Text(
                            "Use AI features: my mail may be sent to \(MVAiProviderWords.usesText(store.aiProviders)).")
                    }
                    .accessibilityIdentifier("setup-ai-providers")
                } footer: {
                    Text("You can change this at any time under Settings, Security.")
                }
            }
            Section {
                CentredButton(title: "Continue", isBusy: store.isBusy) { Task { await store.finishWithMailKey() } }
                    .disabled(!store.canContinue || store.isBusy)
                    .accessibilityIdentifier("mail-key-continue")
            } footer: {
                if !store.canContinue {
                    Text("\(MailKeyKeeping.waysOn) A copy alone is easily lost.")
                }
            }
        }
        .mailKeyPDFSheet($pdf) { store.savedAsPDF() }
        .navigationTitle("Your Mail Key")
        .hideKeyboardButton()
        .accessibilityIdentifier("device-setup-mail-key")
    }

    /// The key shown before could not be replaced: it goes on being the one.
    private var keyNotReplaced: some View {
        Form {
            Section { Text(MVSecurityStore.keyNotReplaced) }
            ProblemLine(text: store.problem)
            Section {
                CentredButton(title: "Try Again", isBusy: false) { Task { await store.start() } }
                Button("Keep the One You Have") { store.keepEarlierShownKey() }
                    .frame(maxWidth: .infinity)
                    .accessibilityIdentifier("mail-key-keep")
            }
        }
        .navigationTitle("Your Mail Key")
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
        .navigationTitle("New iPhone")
        .accessibilityIdentifier("device-setup-choice")
    }

    private var unfinished: some View {
        Form {
            Section {
                Text(
                    "Setting up your mailbox was begun in another browser or on another device, and never finished. Finish it there, or set it up here instead."
                )
            }
            ProblemLine(text: store.problem)
            Section {
                CentredButton(title: "Set Up Here", isBusy: store.isBusy) { Task { await store.setUpHere() } }
                    .disabled(store.isBusy)
                    .accessibilityIdentifier("device-setup-here")
            } footer: {
                Text("A Mail Key you saw there opens nothing any more once you set it up here.")
            }
        }
        .navigationTitle("Set Up Here?")
    }

    private func waiting(_ request: DeviceApprovalRequest) -> some View {
        VStack(spacing: 24) {
            Spacer()
            Text(request.digits)
                .font(.system(size: 88, weight: .bold, design: .rounded))
                .monospacedDigit()
                .accessibilityLabel(request.digits.map(String.init).joined(separator: " "))
                .accessibilityIdentifier("device-setup-digits")
            Text(
                "Open MailVerdict on another device that is set up, and type these two digits there. It asks by itself."
            )
            .multilineTextAlignment(.center)
            HStack(spacing: 8) {
                ProgressView()
                Text("Waiting until \(MVDateFormat.time(request.expiresAt))")
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("Cancel") { Task { await store.stopWaiting() } }
        }
        .padding(24)
        .navigationTitle("Let It In")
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
                        : "The Mail Key the mailbox from before \(MVDateFormat.day(earlier!.parkedAt)) had. It comes back as it was, and the one in use now is set aside instead."
                )
            }
            Section {
                CentredButton(title: "Continue", isBusy: store.isBusy, action: enter)
                    .disabled(typed.isEmpty || store.isBusy)
            }
            if earlier == nil {
                Section { Button("Other Ways") { store.chooseAgain() }.disabled(store.isBusy) }
            }
        }
        .navigationTitle(earlier == nil ? "Your Mail Key" : "Earlier Mailbox")
        .hideKeyboardButton()
    }

    private func enter() { Task { await store.enter(mailKey: typed) } }

    // MARK: An earlier mailbox

    private func reopening(_ parked: UnlockState.Parked) -> some View {
        Form {
            Section {
                Text(
                    "Your earlier mailbox was set aside on \(MVDateFormat.day(parked.parkedAt)). This iPhone still opens it."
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
        .navigationTitle("Earlier Mailbox")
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
                    "Without another device or your Mail Key, this mailbox stays locked. You can start over with an empty one."
                )
            }
            if summary.accounts > 0 {
                Section {
                    Label(summary.staysLine, systemImage: "checkmark.circle").foregroundStyle(.primary)
                } header: {
                    Text("Comes Back")
                } footer: {
                    Text("From your mail provider, once you add your accounts again.")
                }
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

/// A form's one way on. It stands in a section of its own: a list insets the line under a centred label
/// from the label, which beside a button that starts at the edge looks broken.
struct CentredButton: View {
    let title: String
    var isBusy = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Group {
                if isBusy { ProgressView() } else { Text(title).bold() }
            }
            .frame(maxWidth: .infinity)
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
