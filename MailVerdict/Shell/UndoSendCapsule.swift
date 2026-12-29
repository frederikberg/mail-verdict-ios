import MailVerdictKit
import SwiftUI

/// The root undo-send host: one glass capsule per send still inside the server's undo window,
/// counting down, with Undo. It sits above the toast overlay. It is also where the composer's
/// launch-time checks live, since it is the one piece of the composer mounted for as long as the
/// app is connected: pending sends are fetched on appearance and on every return to the
/// foreground, the addresses to send from are kept for writing offline, and mail that was cut off is
/// named.
struct UndoSendCapsule: View {
    let environment: AppEnvironment
    let connection: AppEnvironment.Connection
    /// How far above the usual place it sits: the shell's bar height while the bar shows.
    let lift: CGFloat

    @State private var store: UndoSendStore
    @State private var accountNames: [UUID: String] = [:]
    @State private var liveSubscription: MVSubscriptionToken?
    @Environment(\.scenePhase) private var scenePhase

    init(environment: AppEnvironment, connection: AppEnvironment.Connection, lift: CGFloat = 0) {
        self.environment = environment
        self.connection = connection
        self.lift = lift
        _store = State(initialValue: UndoSendStore(dependencies: .live(client: connection.apiClient)))
    }

    var body: some View {
        VStack(spacing: 8) {
            Spacer()
            if !store.pending.isEmpty {
                TimelineView(.periodic(from: .now, by: 0.25)) { context in
                    VStack(spacing: 8) {
                        ForEach(store.visibleRows(now: context.date)) { row in
                            capsule(for: row, now: context.date)
                        }
                    }
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .padding(.bottom, 64 + lift)
        .animation(.default, value: store.pending.map(\.id))
        .allowsHitTesting(!store.pending.isEmpty)
        .task {
            ComposerServices.shared.undoSend = store
            if liveSubscription == nil { liveSubscription = connection.liveEventHub.subscribe(store) }
            nameWhatWasCutOff()
            await store.refresh()
            let accounts = await readAddresses()
            accountNames = Dictionary(uniqueKeysWithValues: accounts.map { ($0.id, $0.name) })
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await store.refresh() } }
        }
        .onDisappear {
            if let liveSubscription { connection.liveEventHub.unsubscribe(liveSubscription) }
            liveSubscription = nil
        }
    }

    private func capsule(for row: PendingSendResponse, now: Date) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "paperplane")
                .foregroundStyle(.secondary)
            Text("Sending in \(UndoSendStore.secondsRemaining(until: row.sendAfter, now: now))s…")
                .font(.subheadline)
                .monospacedDigit()
            if accountNames.count > 1, let name = accountNames[row.accountId] {
                Chip(text: name)
            }
            Button("Undo") { Task { await undo(row) } }
                .font(.subheadline.weight(.semibold))
                .disabled(store.cancelling.contains(row.id))
                .accessibilityIdentifier("undo-send")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.thinMaterial, in: Capsule())
        .shadow(radius: 8)
        .padding(.horizontal)
    }

    private func undo(_ row: PendingSendResponse) async {
        switch await store.undo(row.id) {
        case .restored(let intent):
            environment.toasts.show(MVToast(variant: .success, message: "Send cancelled"))
            environment.presentedCompose = intent
        case .tooLate:
            environment.toasts.show(MVToast(variant: .warning, message: "Too late — the message already sent"))
        case .ignored:
            break
        }
    }

    private func readAddresses() async -> [AccountResponse] {
        guard let accounts = try? await connection.apiClient.listAccounts() else { return [] }
        if let identities = try? await connection.apiClient.listIdentities() {
            await connection.offlineCache?.saveAddressBook(
                ComposeAddressBook(accounts: accounts, identities: identities))
        }
        return accounts
    }

    /// Said once per mail; the mail itself stays on Mailboxes until it is opened or removed. With a
    /// composer coming back by itself, its own text is on screen already.
    private func nameWhatWasCutOff() {
        guard environment.presentedCompose == nil, let news = connection.unsent.takeNews() else { return }
        let environment = environment
        let intent = news.mail.map { connection.unsent.intent(for: $0) }
        environment.toasts.show(
            MVToast(
                variant: .info, message: news.message, duration: 12, actionTitle: intent == nil ? "Show" : "Open",
                action: {
                    Task { @MainActor in
                        if let intent { environment.presentedCompose = intent } else { environment.land(on: []) }
                    }
                }))
    }
}
