import MailVerdictKit
import SwiftUI

/// Another device asks to be let in: the two digits it shows, then Face ID. Presented over whatever is
/// on screen, once per request.
struct LetDeviceInSheet: View {
    let device: WaitingDevice
    let waysIn: MVWaysInStore
    /// Closes the sheet; the text is what a toast says afterwards.
    let close: (MVToast?) -> Void

    @State private var digits = ""
    @State private var isBusy = false
    @State private var problem: String?
    @State private var isOver = false
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("Device", value: device.shownName)
                    if device.visit { LabeledContent("For", value: "Just this visit, 12 hours at most") }
                } footer: {
                    Text("It will read and send your mail. Only let in a device you have in front of you.")
                }
                if isOver {
                    Section {
                        Text("This request has ended. Ask again on the other device; it then shows new digits.")
                    }
                } else {
                    Section {
                        // A prompt as large as the digits themselves would read as a headline.
                        TextField("The two digits it shows", text: $digits, prompt: Text("– –"))
                            .font(.system(size: 44, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .multilineTextAlignment(.center)
                            .keyboardType(.numberPad)
                            .focused($focused)
                            .disabled(isBusy)
                            .accessibilityIdentifier("let-in-digits")
                            .onChange(of: digits) { _, typed in
                                let kept = String(typed.filter { ("0"..."9").contains($0) }.prefix(2))
                                if kept != typed { digits = kept }
                                if kept.count == 1 { problem = nil }
                                // The number pad has no key that ends it, and what comes next is under it.
                                if kept.count == 2 { focused = false }
                            }
                        ProblemLine(text: problem)
                    } header: {
                        Text("The Digits It Shows")
                    }
                    Section {
                        CentredButton(title: "Let It In", isBusy: isBusy) { Task { await letIn() } }
                            .disabled(digits.count != 2 || isBusy)
                            .accessibilityIdentifier("let-in-confirm")
                    }
                    Section {
                        Button("No, That Is Not Mine", role: .destructive) {
                            Task {
                                await waysIn.refuse(device)
                                close(MVToast(variant: .info, message: "\(device.shownName) was not let in"))
                            }
                        }
                        .disabled(isBusy)
                    }
                }
            }
            .navigationTitle("Let a Device In?")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(isOver ? "Done" : "Later") {
                        close(nil)
                    }
                }
            }
        }
        .onAppear { focused = true }
        .interactiveDismissDisabled(isBusy)
    }

    private func letIn() async {
        isBusy = true
        problem = nil
        let outcome = await waysIn.letIn(device, digits: digits)
        isBusy = false
        switch outcome {
        case .letIn: close(MVToast(variant: .success, message: "\(device.shownName) is in"))
        case .wrongDigits:
            digits = ""
            problem = "These are not the digits it shows. Look again."
            focused = true
        case .over: isOver = true
        case .notConfirmed: break
        case .failed(let sentence): problem = sentence
        }
    }
}

/// Shows the sheet by itself when a device asks, and never twice for one the person put off.
struct LetDeviceInPresenter: ViewModifier {
    let environment: AppEnvironment
    let connection: AppEnvironment.Connection

    @State private var shown: WaitingDevice?

    func body(content: Content) -> some View {
        content
            .onChange(of: connection.waysIn.asking, initial: true) { _, _ in present() }
            // A composer is never covered; the question waits until it is closed.
            .onChange(of: environment.presentedCompose == nil) { _, _ in present() }
            .sheet(item: $shown, onDismiss: present) { device in
                LetDeviceInSheet(device: device, waysIn: connection.waysIn) { toast in
                    shown = nil
                    if let toast { environment.toasts.show(toast) }
                }
            }
    }

    /// Asked once it is shown, however the sheet is closed. The sheet keeps the device itself, so a
    /// request that ends elsewhere does not pull it away from under the person's fingers.
    private func present() {
        guard shown == nil, environment.presentedCompose == nil, let asking = connection.waysIn.asking else { return }
        connection.waysIn.putOff(asking)
        shown = asking
    }
}
