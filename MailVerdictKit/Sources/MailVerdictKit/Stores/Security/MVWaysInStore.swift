import Foundation
import Observation
import PushEnvelope

/// What the whole app needs to know of the person's ways in, one instance per connection: whether a
/// device waits to be let in, and whether the one card about ways back in shows. It also does what
/// nobody has to see: unlocks a server that would like the keys, and shows about once a month that
/// this phone's way in still opens.
@Observable
@MainActor
public final class MVWaysInStore {
    public private(set) var state: UnlockState?
    /// Devices that ask to be let in, oldest first. One the person closed the sheet on is not
    /// offered again by itself; the Security page keeps it.
    public private(set) var waiting: [WaitingDevice] = []
    private var putOff: Set<UUID> = []
    private var cardHiddenUntil: Date?

    private let api: MVApiClient
    private let prover: MVDeviceProver
    private let access: MVDeviceAccess
    private let defaults: UserDefaults
    private let cardKey: String
    private let now: () -> Date
    @ObservationIgnored private var subscription: MVSubscriptionToken?

    /// A Mail Key saved a minute ago is not asked for at once: "later and calmly" begins a day on.
    static let firstQuiet: TimeInterval = 24 * 3600
    static let laterQuiet: TimeInterval = 7 * 24 * 3600

    public init(
        api: MVApiClient, prover: MVDeviceProver, access: MVDeviceAccess, serverOrigin: String,
        defaults: UserDefaults = .standard, now: @escaping () -> Date = { Date() }
    ) {
        self.api = api
        self.prover = prover
        self.access = access
        self.defaults = defaults
        self.now = now
        cardKey = "waysInCardHiddenUntil:\(serverOrigin)"
        cardHiddenUntil = defaults.object(forKey: cardKey) as? Date
    }

    public func subscribeToLive(_ hub: LiveEventHub) {
        guard subscription == nil else { return }
        subscription = hub.subscribe(self)
    }

    /// On connecting and on every return to the front.
    public func load() async {
        guard let answer = try? await api.getUnlockState() else { return }
        state = answer
        if answer.wanted || answer.locked { await access.unlock(noticedLocked: answer.locked) }
        // A locked server cannot say which ways in there are.
        if answer.locked, let unlocked = try? await api.getUnlockState() { state = unlocked }
        if let device = state?.device, device.proofDue {
            try? await prover.prove(nil) { [api] in try await api.drill(proof: $0) }
        }
        await loadWaiting()
    }

    private func loadWaiting() async {
        guard let devices = try? await api.listWaitingDevices() else { return }
        waiting = devices
        putOff.formIntersection(devices.map(\.id))
    }

    // MARK: Letting a device in

    /// The device the app asks about by itself.
    public var asking: WaitingDevice? { waiting.first { !putOff.contains($0.id) } }

    /// Asked for from the Security page.
    public func askAgain(_ device: WaitingDevice) { putOff.remove(device.id) }

    public func putOff(_ device: WaitingDevice) { putOff.insert(device.id) }

    public enum LettingIn: Equatable, Sendable {
        case letIn
        /// The digits do not match; how often the person may still try, when the server says it.
        case wrongDigits
        /// The request ended meanwhile: the other device shows new digits when it asks again.
        case over
        case notConfirmed
        case failed(String)
    }

    public func letIn(_ device: WaitingDevice, digits: String) async -> LettingIn {
        do {
            try await prover.prove("Let \(device.shownName) in.", copy: device.copy) { [api] in
                try await api.letDeviceIn(id: device.id, body: ProvenBody(proof: $0, digits: digits))
            }
            waiting.removeAll { $0.id == device.id }
            return .letIn
        } catch is MVNotConfirmed {
            return .notConfirmed
        } catch let error as MVError where error.hasDetail("wrong_digits") {
            // The third wrong entry ends the request.
            await loadWaiting()
            return waiting.contains { $0.id == device.id } ? .wrongDigits : .over
        } catch let error as MVError where error.isTransportChanged || error.statusCode == 404 {
            await loadWaiting()
            return .over
        } catch {
            return .failed(error.mvUserMessage)
        }
    }

    public func refuse(_ device: WaitingDevice) async {
        waiting.removeAll { $0.id == device.id }
        try? await api.refuseDevice(id: device.id)
    }

    // MARK: The card

    /// What the card says; whoever runs the server is named only where they hold a key themselves.
    public var cardText: String {
        state?.waysIn?.custody == true
            ? "Your mailbox is not protected yet: whoever runs this server can still open it. Try your Mail Key once to change that."
            : "This iPhone is your only sure way into your mailbox. Try your Mail Key once, or set up a second device."
    }

    /// Shown while only one way in is proven: with this phone lost there would be no sure way back.
    public var showsCard: Bool {
        guard let waysIn = state?.waysIn, waysIn.proven < 2 else { return false }
        return cardHiddenUntil.map { now() >= $0 } ?? true
    }

    public func wasJustSetUp() { hideCard(for: Self.firstQuiet) }
    public func later() { hideCard(for: Self.laterQuiet) }

    private func hideCard(for seconds: TimeInterval) {
        cardHiddenUntil = now().addingTimeInterval(seconds)
        defaults.set(cardHiddenUntil, forKey: cardKey)
    }

    #if DEBUG
        /// A fixture run's state, without a server.
        public func show(state: UnlockState?, waiting: [WaitingDevice] = []) {
            self.state = state
            self.waiting = waiting
            cardHiddenUntil = nil
        }
    #endif
}

extension MVWaysInStore: LiveEventSubscriber {
    public func apply(_ invalidations: [MVLiveInvalidation]) {
        let concerns = invalidations.contains {
            switch $0 {
            case .deviceAsksToBeLetIn, .devicesChanged, .resync: return true
            default: return false
            }
        }
        if concerns { Task { await self.load() } }
    }
}

extension WaitingDevice {
    /// "Firefox on the laptop", or what kind of device it is.
    public var shownName: String { mvDeviceName(label: label, kind: kind) }
}

extension SetUpDevice {
    public var shownName: String { mvDeviceName(label: label, kind: kind) }

    public var symbol: String { kind == "phone" ? "iphone" : "laptopcomputer" }

    /// "This iPhone", "Last used 14:02", "Last used Sun 20:10. Signed out" or "Just this visit, until 18:30".
    public func activityLine(now: Date = Date(), calendar: Calendar = .current) -> String {
        if current { return "This iPhone" }
        if visit, let expiresAt {
            return "Just this visit, until \(MVDateFormat.since(expiresAt, now: now, calendar: calendar))"
        }
        let used =
            lastUsedAt.map { "Last used \(MVDateFormat.since($0, now: now, calendar: calendar))" } ?? "Not used yet"
        if !setUp { return "\(used). Signed in, not let in: it opens nothing. Remove it to end its notifications too." }
        return signedIn ? used : "\(used). Signed out"
    }
}

private func mvDeviceName(label: String?, kind: String) -> String {
    if let label, !label.isEmpty { return label }
    return kind == "phone" ? "a phone" : "a browser"
}
