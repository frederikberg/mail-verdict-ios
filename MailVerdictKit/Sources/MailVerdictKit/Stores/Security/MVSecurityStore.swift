import Foundation
import Observation

/// Settings > Security: the ways back in, the devices, the Mail Key, and what happened after the
/// server restarted. Each action commits by itself and re-reads what it changed.
@Observable
@MainActor
public final class MVSecurityStore {
    public enum LoadState {
        case loading
        case loaded
        case failed(Error)
    }

    public private(set) var load: LoadState = .loading
    public private(set) var state: UnlockState?
    public private(set) var devices: [SetUpDevice] = []
    public private(set) var agentKeys: [AgentKey] = []
    public private(set) var restarts: [UnlockHistoryEntry] = []
    /// A Mail Key just made, until the person is done with it.
    public private(set) var newMailKey: MVMailKey?
    /// It was filled in once from where it was kept.
    public private(set) var newMailKeyIsProven = false
    public private(set) var isBusy = false
    public var problem: String?

    private let api: MVApiClient
    private let prover: MVDeviceProver
    @ObservationIgnored private var subscription: MVSubscriptionToken?

    /// Told the new name when this phone's own row is renamed, for the other places that show it.
    @ObservationIgnored public var renamedThisDevice: (@MainActor (String) async -> Void)?

    public init(api: MVApiClient, prover: MVDeviceProver) {
        self.api = api
        self.prover = prover
    }

    public func subscribeToLive(_ hub: LiveEventHub) {
        guard subscription == nil else { return }
        subscription = hub.subscribe(self)
    }

    public func unsubscribeFromLive(_ hub: LiveEventHub) {
        subscription.map(hub.unsubscribe)
        subscription = nil
    }

    public func reload() async {
        do {
            async let state = api.getUnlockState()
            async let devices = api.listSetUpDevices()
            async let agentKeys = api.listAgentKeys()
            async let history = api.unlockHistory()
            let answer = try await (state, devices, agentKeys, history)
            self.state = answer.0
            // This phone first, then the one used last.
            self.devices = answer.1.sorted {
                ($0.current ? 1 : 0, $0.lastUsedAt ?? $0.createdAt) > (
                    $1.current ? 1 : 0, $1.lastUsedAt ?? $1.createdAt
                )
            }
            self.agentKeys = answer.2
            restarts = answer.3.filter { $0.cause == "cold_start" }
            load = .loaded
        } catch {
            // What is on screen stays; only a page with nothing to show says why.
            if case .loaded = load { return }
            load = .failed(error)
        }
    }

    // MARK: The Mail Key

    /// The words of the Mail Key's row.
    public var mailKeyLine: String {
        switch state?.waysIn?.mailKey {
        case .proven: return "Saved and checked"
        case .unproven: return "Made, not checked yet"
        case nil, .some(.none): return "None yet"
        }
    }

    /// What the page says at its top about getting back in.
    public var waysBackLine: String {
        guard let waysIn = state?.waysIn else { return "" }
        if waysIn.custody {
            return
                "Not protected yet. Whoever runs this server can still open your mailbox, until you have two ways in "
                + "of your own: this iPhone, and your Mail Key or a second device."
        }
        if waysIn.proven < 2 && waysIn.mailKey == .unproven {
            return
                "Your Mail Key was made, but you have not checked it yet. Try it once, so that you can rely on it if "
                + "this iPhone is lost, or set up a second device."
        }
        if waysIn.proven < 2 {
            return
                "If this iPhone is lost, there is no sure way back into this mailbox. Try your Mail Key, or set up "
                + "a second device."
        }
        return "You have \(waysIn.proven) ways in. Losing one of them loses nothing."
    }

    public func prove(mailKey typed: String) async -> Bool {
        let given: MVMailKey
        do { given = try MVMailKey(typed: typed) } catch {
            problem = error.message.isEmpty ? nil : error.message
            return false
        }
        return await busy {
            do {
                try await api.proveMailKey(given.text)
            } catch let error as MVError where error.hasDetail("wrong_mail_key") {
                throw Said("This is another Mail Key. Only the newest one counts.")
            }
        }
    }

    public static let keyNotReplaced = "The server made no new key. The one you have still works."

    public func makeMailKey() async -> Bool {
        await busy {
            let text: String
            do {
                text = try await prover.prove("Make a new Mail Key.") { [api] in try await api.makeMailKey(proof: $0) }
            } catch let error as MVError where error.isAnswered {
                throw Said(Self.keyNotReplaced)
            } catch is MVError {
                throw Said(
                    "The server did not answer, and may have replaced your Mail Key all the same. Make a new one before "
                        + "you rely on it.")
            }
            newMailKeyIsProven = false
            newMailKey = try MVMailKey(typed: text)
        }
    }

    /// The key just made, filled in from where the person put it.
    public func checkNewMailKey(_ typed: String) async {
        guard let newMailKey, !isBusy else { return }
        if let given = try? MVMailKey(typed: typed), given != newMailKey {
            problem = "This is another Mail Key. The one shown here is the one that counts."
            return
        }
        if await prove(mailKey: typed) { newMailKeyIsProven = true }
    }

    public func doneWithNewMailKey() {
        newMailKey = nil
        newMailKeyIsProven = false
    }

    #if DEBUG
        /// A fixture run's way to the page after a new key was made, which takes a face.
        public func showNewMailKey(_ key: MVMailKey) { newMailKey = key }
    #endif

    // MARK: Devices

    public func rename(_ device: SetUpDevice, to name: String) async {
        let label = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(200))
        guard !label.isEmpty, label != device.label else { return }
        guard await busy({ try await api.renameSetUpDevice(id: device.id, label: label) }) else { return }
        if device.current { await renamedThisDevice?(label) }
    }

    /// For a device the person still has, or gave away in good order.
    public func remove(_ device: SetUpDevice) async {
        _ = await busy {
            try await api.removeSetUpDevice(id: device.id)
        }
    }

    /// For one lost or stolen: removes it and changes every lock, so what it knew opens nothing the
    /// server stores from now on.
    public func removeLost(_ device: SetUpDevice) async {
        _ = await busy {
            try await prover.prove("Remove \(device.shownName) and change all locks.") { [api] in
                try await api.changeAllLocks(ProvenBody(proof: $0, remove: [device.id]))
            }
        }
    }

    /// For when somebody may have got hold of a copy of the server or of a key. Every device and the Mail
    /// Key go on working.
    public func changeAllLocks() async -> Bool {
        await busy {
            try await prover.prove("Change all locks.") { [api] in
                try await api.changeAllLocks(ProvenBody(proof: $0, remove: []))
            }
        }
    }

    public func remove(_ key: AgentKey) async { _ = await busy { try await api.removeAgentKey(id: key.id) } }

    // MARK: Shared

    private struct Said: Error {
        let sentence: String
        init(_ sentence: String) { self.sentence = sentence }
    }

    private func busy(_ work: () async throws -> Void) async -> Bool {
        guard !isBusy else { return false }
        isBusy = true
        problem = nil
        defer { isBusy = false }
        do {
            try await work()
        } catch is MVNotConfirmed {
            return false
        } catch let said as Said {
            problem = said.sentence
            return false
        } catch {
            problem = error.mvUserMessage
            return false
        }
        await reload()
        return true
    }
}

extension MVSecurityStore: LiveEventSubscriber {
    public func apply(_ invalidations: [MVLiveInvalidation]) {
        guard invalidations.contains(where: { $0 == .devicesChanged || $0 == .resync }) else { return }
        Task { await self.reload() }
    }
}

extension UnlockHistoryEntry {
    /// "Unlocked by Mum's iPhone".
    public func line(devices: [SetUpDevice]) -> String {
        let by: String
        if let device = devices.first(where: { $0.id == openerId }) {
            by = device.shownName
        } else {
            switch kind {
            case "mail_key": by = "your Mail Key"
            case "agent": by = "an agent"
            case "custody": by = "the server itself"
            default: by = "a device you removed"
            }
        }
        return "Unlocked by \(by)"
    }
}
