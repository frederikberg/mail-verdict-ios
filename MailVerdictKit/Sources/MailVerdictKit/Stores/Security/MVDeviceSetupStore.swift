import Foundation
import Observation
import PushEnvelope

/// Between the sign-in and the mailbox: gives this phone its way in, or finds that it has one.
///
/// Most of the time nothing of this is seen: a phone that holds a secret unlocks with it and is let
/// through. The steps are what is left for a person who is new, a phone that is new, or a mailbox
/// nobody can open any more. docs/unlock.md → *What a client does* is the order it follows.
///
/// A secret is stored before it is sent anywhere. Whatever ends the app in between, the next start
/// finds it and asks the server with it, so no way in is ever made that nobody holds.
@Observable
@MainActor
public final class MVDeviceSetupStore {
    public enum Step: Equatable {
        case checking
        /// The server or this phone's store could not answer; the sentence says which.
        case failed(String)
        /// The person's Mail Key, shown this once.
        case mailKey(MVMailKey)
        /// The key shown before could not be replaced, so it still works.
        case mailKeyNotReplaced
        /// Set up elsewhere, new here.
        case choosing
        /// Set up was begun elsewhere and never finished, so no other device may be there to ask.
        case unfinished
        /// Shows the digits another device is asked for.
        case waiting(DeviceApprovalRequest)
        /// The request to be let in ended without a yes.
        case notLetIn(expired: Bool)
        /// `earlier` is the mailbox set aside that the key is for, `nil` for the one in use.
        case enteringMailKey(earlier: UnlockState.Parked?)
        /// No way in left: what stays and what is set aside.
        case nothingLeft(StartOverSummary)
        /// This phone opens a mailbox that was set aside earlier.
        case reopening(UnlockState.Parked)
        case done
    }

    /// What the person did with the Mail Key on show. Copying alone does not count: a clipboard is
    /// gone with the next copy.
    public enum Kept: Equatable, Sendable {
        /// The password manager was asked to save it; whether the person agreed is not told.
        case offeredToPasswords
        case savedAsPDF
        /// Filled back in and accepted by the server: a proven way back in.
        case proven
    }

    public private(set) var step: Step = .checking
    /// Who is signed in, as the password manager files the Mail Key.
    public private(set) var account: String?
    public private(set) var kept: Kept?
    /// The Mail Key on show takes the place of one that was on show before and may have been written down.
    public private(set) var replacesShownKey = false
    /// The AI providers in use, for a person who is being set up. Asked with one switch beside the Mail
    /// Key, which is on until the person turns it off.
    public private(set) var aiProviders: [AiProvider] = []
    public var usesAi = true
    /// A button is waiting for the server.
    public private(set) var isBusy = false
    /// One sentence under the field or button the last attempt came from.
    public private(set) var problem: String?

    private let api: MVApiClient
    private let keys: any DeviceKeyStoring
    private let access: MVDeviceAccess
    private let serverURL: String
    private let serverOrigin: String
    private let label: String
    private let pollEvery: TimeInterval
    @ObservationIgnored private var polling: Task<Void, Never>?

    public init(
        api: MVApiClient, keys: any DeviceKeyStoring, access: MVDeviceAccess, serverURL: String,
        serverOrigin: String, deviceName: String, pollEvery: TimeInterval = 2
    ) {
        self.api = api
        self.keys = keys
        self.access = access
        self.serverURL = serverURL
        self.serverOrigin = serverOrigin
        label = deviceName
        self.pollEvery = pollEvery
    }

    // MARK: Finding out

    /// Reads where the person and this phone stand and goes as far as it can without asking.
    public func start() async {
        stopPolling()
        step = .checking
        problem = nil
        await attempt { try await goOn(offeringEarlier: true) }
    }

    private func goOn(offeringEarlier: Bool) async throws {
        let state = try await api.getUnlockState()
        await loadAccount()
        let ring = try readRing()
        aiProviders = state.aiProviders ?? []
        if state.person != .new, let key = ring.key(ofUser: state.userId) {
            // Also while the server holds a key for the person: setting up again would replace this one.
            try await comeIn(with: key) {
                if state.person == .custody {
                    try await setUp(state.userId, in: try readRing())
                } else {
                    step = withoutWayIn(state)
                }
            }
        } else if offeringEarlier, let earlier = state.parked.first(where: { ring.key(ofUser: $0.id) != nil }) {
            // Started over somewhere else, and this phone still opens what was set aside.
            step = .reopening(earlier)
        } else if state.person == .setUp {
            step = withoutWayIn(state)
        } else {
            // A request without its answer is repeated with the same way in, which the server
            // recognises.
            try await setUp(state.userId, in: ring)
        }
    }

    private func withoutWayIn(_ state: UnlockState) -> Step { state.unfinished ? .unfinished : .choosing }

    private func loadAccount() async {
        guard account == nil, let me = try? await api.getMe() else { return }
        account = me.email ?? me.displayName
    }

    /// Uses a secret this phone already holds. One the server refuses is dropped before `refused` runs.
    private func comeIn(with key: DeviceKey, refused: () async throws -> Void) async throws {
        try store { $0.use(key) }
        switch await access.comeIn() {
        case .unlocked:
            if key.stage == .settingUp || key.stage == .showingMailKey {
                // The Mail Key made with this phone was never seen, or never kept. It cannot be read
                // again, so a new one takes its place.
                replacesShownKey = key.stage == .showingMailKey
                do {
                    try await showNewMailKey()
                } catch let error as MVError where replacesShownKey && error.isAnswered {
                    step = .mailKeyNotReplaced
                }
            } else {
                try finish()
            }
        case .refused:
            try store { $0.forget(openerId: key.openerId) }
            try await refused()
        case .unavailable:
            throw MVError.catchingUp
        }
    }

    // MARK: First set-up

    /// Takes over a set-up somebody began elsewhere and left. A Mail Key shown there opens nothing then.
    public func setUpHere() async {
        guard case .unfinished = step else { return }
        await busy { try await setUp(try await api.getUnlockState().userId, in: try readRing()) }
    }

    private func setUp(_ userId: UUID, in ring: DeviceKeyRing) async throws {
        let key = ring.key(ofUser: userId).flatMap { $0.stage == .settingUp ? $0 : nil } ?? newKey(userId, .settingUp)
        try store { $0.use(key) }
        let issued: DeviceIssued
        do {
            issued = try await api.sealing(key) { [api, label] in
                try await api.setUpPerson(NewDeviceBody(wayIn: $0, label: label))
            }
        } catch let error as MVError where error.hasDetail("already_set_up") {
            // Another device was a moment faster.
            try store { $0.forget(openerId: key.openerId) }
            step = .choosing
            return
        }
        try take(issued, stage: .showingMailKey)
        if let mailKey = issued.mailKey.flatMap({ try? MVMailKey(typed: $0) }) {
            kept = nil
            step = .mailKey(mailKey)
        } else {
            try await showNewMailKey()
        }
    }

    private func showNewMailKey() async throws {
        guard let key = try readRing().current else { throw MVError.detail("device_required", statusCode: 403) }
        let text = try await api.sealing(key) { [api] in try await api.makeMailKey(proof: $0) }
        try setStage(.showingMailKey)
        kept = nil
        step = .mailKey(try MVMailKey(typed: text))
    }

    // MARK: The Mail Key on show

    public func offeredToPasswords() { if kept != .proven { keep(.offeredToPasswords) } }
    public func savedAsPDF() { if kept != .proven { keep(.savedAsPDF) } }

    /// A key put somewhere stays the key: ended before Continue, the next start goes to the mailbox
    /// instead of making another one, which would turn the saved one into a key that opens nothing.
    private func keep(_ how: Kept) {
        kept = how
        // Continue stores it again, and says so when it cannot.
        try? setStage(.ready)
    }

    /// The key filled back in where it was just saved: the one sure sign that it was.
    public func check(_ typed: String) async {
        guard case .mailKey(let shown) = step, !isBusy else { return }
        guard let given = read(typed) else { return }
        guard given == shown else {
            problem = "This is another Mail Key. The one shown here is the one that counts."
            return
        }
        await busy {
            try await api.proveMailKey(given.text)
            keep(.proven)
        }
    }

    public var canContinue: Bool { kept != nil }

    /// On to the mailbox with the key shown before, which the server did not replace.
    public func keepEarlierShownKey() {
        guard case .mailKeyNotReplaced = step else { return }
        do { try finish() } catch { problem = Self.storeProblem }
    }

    /// Goes on to the mailbox. The key may still turn out not to be saved; until it was proven the
    /// ways-in card asks for it.
    public func finishWithMailKey() async {
        guard canContinue, !isBusy else { return }
        problem = nil
        if !aiProviders.isEmpty {
            isBusy = true
            // Lost on the way, it is asked above the mail.
            _ = try? await api.answerAiProviders(
                Dictionary(aiProviders.map { ($0.address, usesAi) }, uniquingKeysWith: { first, _ in first }),
                timeout: 5)
            isBusy = false
        }
        do { try finish() } catch { problem = Self.storeProblem }
    }

    // MARK: A new device

    public func askAnotherDevice() async {
        await busy {
            let key = try await askingKey()
            let request = try await api.sealing(key) { [api, label] in
                try await api.askToBeLetIn(NewDeviceBody(wayIn: $0, label: label))
            }
            step = .waiting(request)
            poll(request)
        }
    }

    /// Back to the choice; the other device stops being asked.
    public func stopWaiting() async {
        guard case .waiting(let request) = step else { return }
        stopPolling()
        step = .choosing
        try? await api.withdrawApproval(id: request.id)
        forgetCurrent()
    }

    public func chooseMailKey() {
        problem = nil
        step = .enteringMailKey(earlier: nil)
    }

    /// Opens a mailbox set aside earlier with its Mail Key, for a phone that holds no secret for it.
    public func openEarlier(_ parked: UnlockState.Parked) {
        problem = nil
        step = .enteringMailKey(earlier: parked)
        Task { await loadAccount() }
    }

    public func chooseAgain() {
        problem = nil
        step = .choosing
    }

    public func enter(mailKey typed: String) async {
        guard case .enteringMailKey(let earlier) = step, !isBusy, let given = read(typed) else { return }
        await busy {
            do {
                if let earlier {
                    try await api.openParked(id: earlier.id, mailKey: given.text)
                    // Open now, whatever comes next: a retry must not look for it among the parked.
                    step = .enteringMailKey(earlier: nil)
                }
                let key = try await askingKey()
                let issued = try await api.sealing(key) { [api, label] in
                    try await api.addDeviceWithMailKey(NewDeviceBody(wayIn: $0, label: label, mailKey: given.text))
                }
                try take(issued, stage: .ready)
                try finish()
            } catch let error as MVError where error.hasDetail("refused") {
                problem = "This Mail Key does not open this mailbox. If you made a newer one, use that."
            }
        }
    }

    /// Looks every `pollEvery` seconds; a missed answer is asked for again, since the other device's
    /// yes stays with the server.
    private func poll(_ request: DeviceApprovalRequest) {
        stopPolling()
        polling = Task { [weak self, pollEvery] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: UInt64(pollEvery * 1_000_000_000))
                guard !Task.isCancelled, let self, case .waiting(request) = self.step else { return }
                await self.look(at: request)
            }
        }
    }

    private func look(at request: DeviceApprovalRequest) async {
        guard let state = try? await api.approvalState(id: request.id), case .waiting(request) = step else { return }
        switch state {
        case .waiting: return
        case .approved:
            guard let key = try? readRing().current else { return }
            // Kept waiting when the server does not answer: the next look tries again.
            guard case .unlocked = await access.comeIn() else { return }
            stopPolling()
            try? store { ring in
                guard var current = ring.current, current.openerId == key.openerId else { return }
                current.stage = .ready
                ring.use(current)
            }
            step = .done
        case .refused, .expired:
            stopPolling()
            forgetCurrent()
            step = .notLetIn(expired: state == .expired)
        }
    }

    // MARK: Nothing left, and coming back

    public func showWhatStartingOverMeans() async {
        await busy { step = .nothingLeft(try await api.getStartOverSummary()) }
    }

    public func startOver() async {
        await busy { try await api.startOver() }
        // The person's id is another one now, so everything is read again.
        if problem == nil { await start() }
    }

    /// Opens the mailbox set aside with the secret this phone kept for it.
    public func reopen() async {
        guard case .reopening(let parked) = step else { return }
        await busy {
            guard let key = try readRing().key(ofUser: parked.id) else { return }
            do {
                try await api.sealing(key) { [api] in try await api.openParked(id: parked.id, with: $0) }
            } catch let error as MVError where error.hasDetail("refused") {
                try store { $0.forget(openerId: key.openerId) }
            }
        }
        if problem == nil { await start() }
    }

    /// Leaves the earlier mailbox where it is and goes on to the one in use now.
    public func leaveEarlier() async {
        guard case .reopening = step else { return }
        await busy { try await goOn(offeringEarlier: false) }
    }

    // MARK: Shared

    private static let storeProblem =
        "This iPhone could not keep its part of the lock. Restart it and try again."

    private struct StoreFailure: Error {}

    private func readRing() throws -> DeviceKeyRing {
        do { return try keys.ring(serverOrigin: serverOrigin) } catch { throw StoreFailure() }
    }

    private func store(_ change: (inout DeviceKeyRing) -> Void) throws {
        do { try keys.update(serverOrigin: serverOrigin, change) } catch { throw StoreFailure() }
        access.reload()
    }

    private func forgetCurrent() {
        try? store { ring in
            if let current = ring.current { ring.forget(openerId: current.openerId) }
        }
    }

    private func newKey(_ userId: UUID, _ stage: DeviceKey.Stage) -> DeviceKey {
        DeviceKey.generate(userId: userId, serverURL: serverURL, stage: stage)
    }

    /// A new way in for a request to be let in, stored before it is sent.
    private func askingKey() async throws -> DeviceKey {
        let key = newKey(try await api.getUnlockState().userId, .asking)
        try store { $0.use(key) }
        return key
    }

    private func take(_ issued: DeviceIssued, stage: DeviceKey.Stage) throws {
        try store { ring in
            guard var key = ring.current, key.openerId == issued.openerId else { return }
            key.session = issued.session
            key.stage = stage
            ring.use(key)
        }
    }

    private func setStage(_ stage: DeviceKey.Stage) throws {
        try store { ring in
            guard var key = ring.current else { return }
            key.stage = stage
            ring.use(key)
        }
    }

    private func finish() throws {
        try setStage(.ready)
        step = .done
    }

    private func stopPolling() {
        polling?.cancel()
        polling = nil
    }

    private func read(_ typed: String) -> MVMailKey? {
        do throws(MVMailKey.Problem) {
            problem = nil
            return try MVMailKey(typed: typed)
        } catch {
            problem = error.message.isEmpty ? nil : error.message
            return nil
        }
    }

    private func sentence(_ error: Error) -> String {
        if error is StoreFailure { return Self.storeProblem }
        if error.mvIsServerUnreachable {
            return "The server does not answer right now. Check the connection and try again."
        }
        if (error as? MVError)?.statusCode == 429 { return "That was a lot of tries. Wait a few minutes." }
        return error.mvUserMessage
    }

    /// For what runs on its own: a failure takes the whole screen, with Try Again.
    private func attempt(_ work: () async throws -> Void) async {
        do { try await work() } catch { step = .failed(sentence(error)) }
    }

    /// For what the person tapped: a failure is one sentence where they are.
    private func busy(_ work: () async throws -> Void) async {
        guard !isBusy else { return }
        isBusy = true
        problem = nil
        defer { isBusy = false }
        do { try await work() } catch { problem = sentence(error) }
    }

    #if DEBUG
        /// A fixture run's way to a step the server would lead to.
        public func show(
            _ step: Step, kept: Kept? = nil, problem: String? = nil, aiProviders: [AiProvider] = [],
            replacesShownKey: Bool = false
        ) {
            self.replacesShownKey = replacesShownKey
            account = "mum@example.com"
            self.aiProviders = aiProviders
            self.step = step
            self.kept = kept
            self.problem = problem
        }
    #endif
}
