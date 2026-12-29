import Foundation
import PushEnvelope

/// What the connection learnt about the server's keys, for whoever shows it.
public enum MVDeviceAccessEvent: Sendable, Equatable {
    /// The server answered that it holds no keys of this person. This phone is already unlocking it.
    case locked
    /// It has them again.
    case unlocked
    /// This phone has no way into the mailbox in use, or none any more: set-up decides what comes next.
    case refused
}

/// The second proof beside the sign-in: the device session every request carries, and the unlocking
/// that keeps a person from ever meeting a locked server.
///
/// Single-flight: however many requests find the server locked at once, it is unlocked once and all
/// of them go on. The session is read synchronously, at send time, by `MVRequestFactory`.
public final class MVDeviceAccess: Sendable {
    private let worker: Worker
    private let serverOrigin: String
    private let store: any DeviceKeyStoring

    /// How long a read waits for the unlocking before it fails and the screen draws its saved copy.
    /// Unlocking takes two short requests, so an ordinary read never notices.
    public static let readPatience: TimeInterval = 1

    /// - Parameter renewsSession: only the app asks the server for a session. A new one ends the one
    ///   before, so an extension that asked would sign the app out of its own.
    public init(
        serverOrigin: String, store: any DeviceKeyStoring, unlocker: KeyUnlocker, renewsSession: Bool = true,
        onEvent: @escaping @Sendable (MVDeviceAccessEvent) -> Void = { _ in }
    ) {
        self.serverOrigin = serverOrigin
        self.store = store
        worker = Worker(
            serverOrigin: serverOrigin, store: store, unlocker: unlocker, renewsSession: renewsSession,
            holder: SessionHolder((try? store.ring(serverOrigin: serverOrigin))?.current?.session), onEvent: onEvent)
    }

    public var session: String? { worker.holder.session }

    /// Unlocks. `noticedLocked` when the server said it is locked, which is what the person may see;
    /// without it this is the quiet precaution after a wake.
    @discardableResult
    public func unlock(noticedLocked: Bool = false) async -> UnlockOutcome {
        await worker.unlock(noticedLocked: noticedLocked)
    }

    /// `unlock` for a caller that cannot wait: `nil` once `seconds` have passed, while the unlocking
    /// itself goes on.
    func unlock(noticedLocked: Bool, waitingAtMost seconds: TimeInterval) async -> UnlockOutcome? {
        let first = FirstAnswer()
        let worker = worker
        return await withCheckedContinuation { continuation in
            first.set(continuation)
            Task { first.answer(await worker.unlock(noticedLocked: noticedLocked)) }
            Task {
                try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
                first.answer(nil)
            }
        }
    }

    /// The server did not count `refused` as a session. Answers `.unlocked` when another one is in
    /// place, which the request may be repeated with.
    func renewSession(afterRefusalOf refused: String?) async -> UnlockOutcome {
        await worker.renewSession(afterRefusalOf: refused)
    }

    /// How many sessions in a row the server may turn down before this phone stops asking for another.
    /// The first may be an older one the store still held; the second was issued on the spot.
    static let renewals = 2

    /// The server issues sessions for this phone's way in and counts none of them: the way in belongs to
    /// a mailbox the person set aside on another device.
    func sessionsDoNotCount() async { await worker.sessionsDoNotCount() }

    /// Unlocks with the way in set-up just stored and takes a session for it.
    func comeIn() async -> UnlockOutcome { await worker.newSession() }

    /// Takes over what set-up stored.
    public func reload() {
        worker.holder.session = (try? store.ring(serverOrigin: serverOrigin))?.current?.session
    }

    private final class SessionHolder: @unchecked Sendable {
        private let lock = NSLock()
        private var current: String?
        init(_ session: String?) { current = session }
        var session: String? {
            get { lock.lock(); defer { lock.unlock() }; return current }
            set { lock.lock(); defer { lock.unlock() }; current = newValue }
        }
    }

    private final class FirstAnswer: @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<UnlockOutcome?, Never>?
        func set(_ continuation: CheckedContinuation<UnlockOutcome?, Never>) {
            lock.lock()
            defer { lock.unlock() }
            self.continuation = continuation
        }
        func answer(_ outcome: UnlockOutcome?) {
            lock.lock()
            let waiting = continuation
            continuation = nil
            lock.unlock()
            waiting?.resume(returning: outcome)
        }
    }

    private actor Worker {
        let serverOrigin: String
        let store: any DeviceKeyStoring
        let unlocker: KeyUnlocker
        let renewsSession: Bool
        nonisolated let holder: SessionHolder
        let onEvent: @Sendable (MVDeviceAccessEvent) -> Void

        private var unlocking: Task<UnlockOutcome, Never>?
        private var renewing: Task<UnlockOutcome, Never>?
        private var saidLocked = false

        init(
            serverOrigin: String, store: any DeviceKeyStoring, unlocker: KeyUnlocker, renewsSession: Bool,
            holder: SessionHolder, onEvent: @escaping @Sendable (MVDeviceAccessEvent) -> Void
        ) {
            self.serverOrigin = serverOrigin
            self.store = store
            self.unlocker = unlocker
            self.renewsSession = renewsSession
            self.holder = holder
            self.onEvent = onEvent
        }

        func unlock(noticedLocked: Bool) async -> UnlockOutcome {
            if noticedLocked, !saidLocked {
                saidLocked = true
                onEvent(.locked)
            }
            if let renewing { return settle(await renewing.value) }
            if let unlocking { return await unlocking.value }
            let task = Task { settle(await ask(wantsSession: false)) }
            unlocking = task
            let outcome = await task.value
            unlocking = nil
            return outcome
        }

        func renewSession(afterRefusalOf refused: String?) async -> UnlockOutcome {
            if let session = holder.session, session != refused { return .unlocked(session: session) }
            if let renewing { return await renewing.value }
            // Another process of the app may have been given a newer one.
            if let stored = (try? store.ring(serverOrigin: serverOrigin))?.current?.session, stored != refused {
                holder.session = stored
                return .unlocked(session: stored)
            }
            return await newSession()
        }

        func sessionsDoNotCount() { onEvent(.refused) }

        func newSession() async -> UnlockOutcome {
            if let renewing { return await renewing.value }
            guard renewsSession else { return .unavailable }
            let task = Task { settle(await ask(wantsSession: true)) }
            renewing = task
            let outcome = await task.value
            renewing = nil
            return outcome
        }

        private func ask(wantsSession: Bool) async -> UnlockOutcome {
            let ring: DeviceKeyRing
            do { ring = try store.ring(serverOrigin: serverOrigin) } catch { return .unavailable }
            guard let key = ring.current else { return .refused }
            let outcome = await unlocker.unlock(key, wantsSession: wantsSession)
            if case .unlocked(let session?) = outcome {
                holder.session = session
                // Kept in memory whatever the store says: a failed write costs one more unlock at the
                // next start.
                try? store.update(serverOrigin: serverOrigin) { ring in
                    guard var current = ring.current, current.openerId == key.openerId else { return }
                    current.session = session
                    ring.use(current)
                }
            }
            return outcome
        }

        private func settle(_ outcome: UnlockOutcome) -> UnlockOutcome {
            switch outcome {
            case .unlocked:
                if saidLocked {
                    saidLocked = false
                    onEvent(.unlocked)
                }
            case .refused: onEvent(.refused)
            case .unavailable: break
            }
            return outcome
        }
    }
}
