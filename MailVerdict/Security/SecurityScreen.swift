import MailVerdictKit
import SwiftUI

/// Settings > Security: the ways back in, the devices, the Mail Key, agents, and what happened after
/// the server restarted.
struct SecurityScreen: View {
    let environment: AppEnvironment
    let connection: AppEnvironment.Connection

    @State private var store: MVSecurityStore
    @State private var sheet: SheetKind?
    @State private var removing: SetUpDevice?
    @State private var renaming: SetUpDevice?
    @State private var newName = ""
    @State private var removingAgent: AgentKey?
    @State private var changingLocks = false
    @State private var askingForNewKey = false

    private enum SheetKind: String, Identifiable {
        case check, new
        var id: String { rawValue }
    }

    init(environment: AppEnvironment, connection: AppEnvironment.Connection) {
        self.environment = environment
        self.connection = connection
        _store = State(initialValue: MVSecurityStore(api: connection.apiClient, prover: connection.prover))
    }

    var body: some View {
        content
            .navigationTitle("Security")
            .accessibilityIdentifier("security-screen")
            #if DEBUG
                .screenshotReady(route: .security, environment: environment, connection: connection)
                .onChange(of: FixtureStage.shared.question) { _, question in
                    switch question {
                    case .newMailKey: askingForNewKey = true
                    case .newMailKeySheet: sheet = .new
                    case .checkMailKey: sheet = .check
                    case .removeDevice: removing = store.devices.first { !$0.current }
                    case .changeLocks: changingLocks = true
                    default: break
                    }
                }
            #endif
            .task {
                #if DEBUG
                    SecurityFixtures.activeStore = store
                #endif
                store.renamedThisDevice = { name in
                    await PushCoordinator.shared.renamedInSecurity(
                        to: name, environment: environment, connection: connection)
                }
                store.subscribeToLive(connection.liveEventHub)
                await store.reload()
                await connection.aiProviders.load()
            }
            .onDisappear { store.unsubscribeFromLive(connection.liveEventHub) }
            .refreshable { await store.reload() }
            .sheet(item: $sheet, onDismiss: { store.doneWithNewMailKey() }) { kind in
                switch kind {
                case .check: MailKeyCheckSheet(store: store, account: account)
                case .new: NewMailKeySheet(store: store, account: account, serverURL: environment.backendURL)
                }
            }
            .modifier(
                RemovalQuestions(
                    store: store, removing: $removing, removingAgent: $removingAgent, renaming: $renaming,
                    newName: $newName)
            )
            .modifier(
                NewMailKeyQuestion(isAsking: $askingForNewKey) {
                    Task { if await store.makeMailKey() { sheet = .new } }
                }
            )
            .modifier(LocksQuestion(environment: environment, store: store, isAsking: $changingLocks))
    }

    private var account: String { connection.me.me?.email ?? connection.me.me?.displayName ?? "" }

    @ViewBuilder
    private var content: some View {
        switch store.load {
        case .loading: ProgressView()
        case .failed(let error): ErrorStateView(error: error) { Task { await store.reload() } }
        case .loaded:
            List {
                waysBack
                devices
                AiProviderSwitches(store: connection.aiProviders)
                if !store.agentKeys.isEmpty { agents }
                if let parked = store.state?.parked, !parked.isEmpty { earlier(parked) }
                if !store.restarts.isEmpty { restarts }
                rare
            }
            .disabled(store.isBusy)
        }
    }

    // MARK: Sections

    private var waysBack: some View {
        Section {
            Text(store.waysBackLine).accessibilityIdentifier("security-ways-back")
            LabeledContent("Mail Key", value: store.mailKeyLine)
            if store.state?.waysIn?.mailKey == .unproven {
                Button("Try Your Mail Key") { sheet = .check }.accessibilityIdentifier("security-check-key")
            }
            Button("Make a New Mail Key…") { askingForNewKey = true }
            ProblemLine(text: store.problem)
        } header: {
            Text("Ways Back In")
        } footer: {
            Text("A new Mail Key replaces the one before. You do not need the old one for it.")
        }
    }

    private var devices: some View {
        Section {
            ForEach(connection.waysIn.waiting) { device in
                Button {
                    connection.waysIn.askAgain(device)
                } label: {
                    HStack {
                        Label(device.shownName, systemImage: "person.badge.key")
                        Spacer()
                        Text("Wants in").foregroundStyle(MVPalette.calendarWaits)
                    }
                }
            }
            ForEach(store.devices) { device in
                DeviceRow(
                    device: device,
                    rename: {
                        newName = device.label ?? ""
                        renaming = device
                    }, remove: { removing = device })
            }
        } header: {
            Text("Devices")
        } footer: {
            Text(
                "Each device that is let in opens your mailbox and unlocks the server after a restart. To add one, sign in there."
            )
        }
    }

    private var agents: some View {
        Section {
            ForEach(store.agentKeys) { key in
                VStack(alignment: .leading, spacing: 2) {
                    Text(key.label ?? "Agent")
                    Text(key.canUnlock ? "Can unlock the server" : "Waits while the server is locked")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .swipeActions { Button("Remove", role: .destructive) { removingAgent = key } }
                .contextMenu { Button("Remove", role: .destructive) { removingAgent = key } }
            }
        } header: {
            Text("Agent Keys")
        } footer: {
            Text("New agent keys are made on the web, next to the access key they belong to.")
        }
    }

    private func earlier(_ parked: [UnlockState.Parked]) -> some View {
        Section {
            ForEach(parked, id: \.id) { mailbox in
                Button("Open the Mailbox Set Aside \(MVDateFormat.day(mailbox.parkedAt))…") {
                    environment.openEarlierMailbox(mailbox)
                }
            }
        } header: {
            Text("Earlier Mailboxes")
        } footer: {
            Text("It opens with the Mail Key it had, and the one you use now is set aside then.")
        }
    }

    /// What is needed once in a while, at the end of the page.
    private var rare: some View {
        Section {
            NavigationLink("What the Operator Can See", value: Route.operatorView)
                .accessibilityIdentifier("security-operator-view")
            Button("Change All Locks…") { changingLocks = true }
                .accessibilityIdentifier("security-change-locks")
        } footer: {
            Text(
                "Change all locks when somebody may have got hold of a copy of the server or of a key. Everything is encrypted with new keys; your devices and your Mail Key go on working. For a lost device, choose Lost or Stolen when you remove it in the list above; that changes the locks too."
            )
        }
    }

    private var restarts: some View {
        Section {
            ForEach(Array(store.restarts.prefix(10).enumerated()), id: \.offset) { _, entry in
                LabeledContent(entry.line(devices: store.devices)) { Text(MVDateFormat.since(entry.at)) }
            }
        } header: {
            Text("After a Restart")
        } footer: {
            Text(
                "When everything restarts at once, the server waits for one of your devices. No mail is lost meanwhile."
            )
        }
    }
}

private struct DeviceRow: View {
    let device: SetUpDevice
    let rename: () -> Void
    let remove: () -> Void

    var body: some View {
        HStack {
            Label {
                VStack(alignment: .leading, spacing: 2) {
                    Text(device.shownName)
                    Text(device.activityLine()).font(.caption).foregroundStyle(.secondary)
                }
            } icon: {
                Image(systemName: device.symbol)
            }
            Spacer()
            Menu {
                if device.setUp { Button("Rename…", action: rename) }
                if !device.current { Button("Remove…", role: .destructive, action: remove) }
            } label: {
                Image(systemName: "ellipsis.circle").accessibilityLabel("Options for \(device.shownName)")
            }
        }
        .accessibilityIdentifier("security-device-\(device.id)")
    }
}

/// The page's questions, apart from its body: that many presentations on one expression are more than
/// the compiler types in time.
private struct RemovalQuestions: ViewModifier {
    let store: MVSecurityStore
    @Binding var removing: SetUpDevice?
    @Binding var removingAgent: AgentKey?
    @Binding var renaming: SetUpDevice?
    @Binding var newName: String

    func body(content: Content) -> some View {
        content
            .confirmationDialog(
                "Remove \(removing?.shownName ?? "this device")?", isPresented: isPresented($removing),
                titleVisibility: .visible, presenting: removing
            ) { device in
                Button(device.setUp ? "I Still Have It: Remove" : "Remove", role: .destructive) {
                    Task { await store.remove(device) }
                }
                if device.setUp {
                    Button("Lost or Stolen: Remove and Change All Locks", role: .destructive) {
                        Task { await store.removeLost(device) }
                    }
                }
            } message: { device in
                Text(
                    "It is out at once and signed out. To use it again, sign in there and let it in."
                        + (device.setUp
                            ? " If it is lost or stolen, change the locks too: what it knew then opens nothing here any more. Copies of the server made before still open with it."
                            : ""))
            }
            .confirmationDialog(
                "Remove this agent key?", isPresented: isPresented($removingAgent), titleVisibility: .visible,
                presenting: removingAgent
            ) { key in
                Button("Remove", role: .destructive) { Task { await store.remove(key) } }
            } message: { _ in
                Text("The agent reads nothing any more until it gets a new one.")
            }
            .alert("Rename Device", isPresented: isPresented($renaming), presenting: renaming) { device in
                TextField("Name", text: $newName)
                Button("Save") { Task { await store.rename(device, to: newName) } }
                Button("Cancel", role: .cancel) {}
            }
    }

    private func isPresented<T>(_ item: Binding<T?>) -> Binding<Bool> {
        Binding(get: { item.wrappedValue != nil }, set: { if !$0 { item.wrappedValue = nil } })
    }
}

private struct NewMailKeyQuestion: ViewModifier {
    @Binding var isAsking: Bool
    let make: () -> Void

    func body(content: Content) -> some View {
        content
            .confirmationDialog("Make a new Mail Key?", isPresented: $isAsking, titleVisibility: .visible) {
                Button("Make a New Mail Key", action: make)
            } message: {
                Text(
                    "The one you have stops working at that moment. Have the place at hand where you keep the new one.")
            }
    }
}

private struct LocksQuestion: ViewModifier {
    let environment: AppEnvironment
    let store: MVSecurityStore
    @Binding var isAsking: Bool

    func body(content: Content) -> some View {
        content
            .confirmationDialog("Change all locks?", isPresented: $isAsking, titleVisibility: .visible) {
                Button("Change All Locks") {
                    Task {
                        if await store.changeAllLocks() {
                            environment.toasts.show(MVToast(variant: .success, message: "All locks are changed"))
                        }
                    }
                }
            } message: {
                Text(
                    "Your mail is encrypted anew in the background, which takes a while and which you do not notice. Copies of the server made before still open with the ways in of that time."
                )
            }
    }
}

/// The saved Mail Key filled in once, which makes it count.
struct MailKeyCheckSheet: View {
    let store: MVSecurityStore
    let account: String

    @Environment(\.dismiss) private var dismiss
    @State private var typed = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    MailKeyField(account: account, text: $typed, submit: check)
                    ProblemLine(text: store.problem)
                } footer: {
                    Text("Fill in the Mail Key you saved. From then on it is a way back in you can count on.")
                }
                Section {
                    CentredButton(title: "Check", isBusy: store.isBusy, action: check)
                        .disabled(typed.isEmpty || store.isBusy)
                }
            }
            .navigationTitle("Try Your Mail Key")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .hideKeyboardButton()
        }
        .interactiveDismissDisabled(!typed.isEmpty)
        .onDisappear { store.problem = nil }
    }

    private func check() { Task { if await store.prove(mailKey: typed) { dismiss() } } }
}

/// A new Mail Key, kept like the first one. The one before it opens nothing any more, so the sheet does
/// not close by a slip.
private struct NewMailKeySheet: View {
    let store: MVSecurityStore
    let account: String
    let serverURL: String

    @Environment(\.dismiss) private var dismiss
    @State private var kept = false
    @State private var typed = ""
    @State private var pdf: MailKeyPDFFile?

    var body: some View {
        NavigationStack {
            Form {
                if let mailKey = store.newMailKey {
                    Section { Text("This is your Mail Key now. The one before opens nothing any more.") }
                    MailKeyKeeping(
                        mailKey: mailKey, account: account, serverURL: serverURL, onOffered: { kept = true },
                        pdf: $pdf)
                    MailKeyProof(
                        account: account, shown: mailKey, isProven: store.newMailKeyIsProven, text: $typed,
                        check: { Task { await store.checkNewMailKey(typed) } })
                    ProblemLine(text: store.problem)
                    if !canLeave {
                        Section {
                        } footer: {
                            Text(MailKeyKeeping.waysOn)
                        }
                    }
                }
            }
            .mailKeyPDFSheet($pdf) { kept = true }
            .navigationTitle("Your New Mail Key")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() }.disabled(!canLeave) }
            }
            .hideKeyboardButton()
        }
        .interactiveDismissDisabled(!canLeave)
        .onDisappear { store.problem = nil }
    }

    private var canLeave: Bool { kept || store.newMailKeyIsProven }
}

/// The one card about ways back in, on Mailboxes while only one is proven.
struct WaysInCard: View {
    let environment: AppEnvironment
    let waysIn: MVWaysInStore

    var body: some View {
        if waysIn.showsCard {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Label("One way in so far", systemImage: "key")
                        .font(.headline)
                    Text(waysIn.cardText)
                        .font(.subheadline).foregroundStyle(.secondary)
                    HStack(spacing: 20) {
                        Button("Open Security") { environment.navigationPath.append(.security) }.bold()
                        Button("Later") { waysIn.later() }.foregroundStyle(.secondary)
                    }
                    // Two buttons in one list row each need their own target.
                    .buttonStyle(.borderless)
                    .padding(.top, 4)
                }
                .padding(.vertical, 4)
                .accessibilityIdentifier("ways-in-card")
            }
        }
    }
}
