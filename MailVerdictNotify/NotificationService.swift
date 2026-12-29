import Foundation
import PushEnvelope
import UserNotifications

/// Opens the sealed envelope a push carries and rewrites the relay's generic banner into the real
/// one — sender, subject, badge, thread — without anything leaving the phone. The relay and APNs
/// only ever see ciphertext.
///
/// Links `PushEnvelope` alone: an extension runs under a small memory budget, and the rest of the
/// app's package would count against it.
///
/// The one push without an envelope asks for this phone's keys after the server restarted
/// (`UnlockWake`): the extension unlocks it and says in the notification how that went.
final class NotificationService: UNNotificationServiceExtension, @unchecked Sendable {
    private var contentHandler: ((UNNotificationContent) -> Void)?
    private var bestAttemptContent: UNMutableNotificationContent?
    private var unlocking: Task<Void, Never>?
    private let deliverLock = NSLock()

    /// The system ends an extension after about thirty seconds. Its own end comes well before, so what
    /// shows is always a sentence written for the outcome.
    private static let unlockWithin: TimeInterval = 18

    override func didReceive(
        _ request: UNNotificationRequest, withContentHandler contentHandler: @escaping (UNNotificationContent) -> Void
    ) {
        self.contentHandler = contentHandler
        let content = (request.content.mutableCopy() as? UNMutableNotificationContent) ?? UNMutableNotificationContent()
        bestAttemptContent = content

        if let wake = PushEnvelope.blob(fromUserInfo: request.content.userInfo).flatMap(UnlockWake.init(blob:)) {
            unlock(wake, content)
            return
        }

        // No key (turned off, or never registered on this server), a blob that does not
        // authenticate, an unknown version: all of them deliver the relay's generic banner as it
        // came, rather than nothing.
        guard let blob = PushEnvelope.blob(fromUserInfo: request.content.userInfo), let payload = Self.open(blob)
        else {
            deliver(content)
            return
        }

        let now = Date()
        let banner = PushBanner(payload: payload, now: now)
        content.title = banner.title
        content.body = banner.body
        content.badge = NSNumber(value: banner.badge)
        if let threadIdentifier = banner.threadIdentifier { content.threadIdentifier = threadIdentifier }
        if let categoryIdentifier = banner.categoryIdentifier { content.categoryIdentifier = categoryIdentifier }
        if let interruption = banner.interruption { content.interruptionLevel = Self.level(interruption) }
        var userInfo = content.userInfo
        for (key, value) in banner.userInfo { userInfo[key] = value }
        content.userInfo = userInfo

        if let reminder = payload.reminder {
            let decision = ReminderArrival.decide(
                reminderId: reminder.reminderId, uid: reminder.uid, firesAt: reminder.firesAt,
                shown: ReminderShownKeychain.load(), pending: Self.pendingIdentifiers(), now: now)
            Self.remove(pending: decision.removePending, delivered: decision.removeDelivered)
            if decision.quiet {
                // The phone's own copy already showed this reminder: one entry in the list, no
                // second banner and no second sound.
                content.sound = nil
                content.interruptionLevel = .passive
            }
        }

        Self.withdraw(resolved: Set(payload.resolved))
        // A reminder dismissed elsewhere withdraws the phone's own copy of exactly that firing.
        Self.remove(pending: payload.resolvedReminderIds, delivered: payload.resolvedReminderIds)
        deliver(content)
    }

    override func serviceExtensionTimeWillExpire() {
        unlocking?.cancel()
        if let bestAttemptContent { deliver(bestAttemptContent) }
    }

    /// Hands the notification back once, whoever comes first: the work, its own end, or the system's.
    private func deliver(_ content: UNNotificationContent) {
        deliverLock.lock()
        let handler = contentHandler
        contentHandler = nil
        deliverLock.unlock()
        handler?(content)
    }

    /// Unlocks the server with what the Keychain holds and writes into the notification how that went.
    /// The words for "not settled" stand from the start, so running out of time says something true.
    private func unlock(_ wake: UnlockWake, _ content: UNMutableNotificationContent) {
        Self.write(wake.notice(after: nil), into: content)
        let settled = Settled(content: content)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.waitsForConnectivity = false
        let unlocker = KeyUnlocker(urlSession: URLSession(configuration: configuration))
        unlocking = Task { [weak self] in
            let outcome = await UnlockWake.unlockAll(DeviceKeychain(), unlocker: unlocker, timeout: 8)
            Self.write(wake.notice(after: outcome), into: settled.content)
            self?.deliver(settled.content)
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + Self.unlockWithin) { [weak self] in
            guard let self else { return }
            self.unlocking?.cancel()
            let late = UNMutableNotificationContent()
            Self.write(wake.notice(after: .unavailable), into: late)
            self.deliver(late)
        }
    }

    private static func write(_ notice: UnlockNotice, into content: UNMutableNotificationContent) {
        content.title = notice.title
        content.body = notice.body
        content.sound = notice.isQuiet ? nil : .default
        content.interruptionLevel = notice.isQuiet ? .passive : .active
    }

    /// Tries every server's installation this phone holds; the one the blob authenticates under is
    /// the server it came from. There is normally exactly one.
    private static func open(_ blob: String) -> PushPayload? {
        guard let installations = try? PushKeychain.loadAll() else { return nil }
        for installation in installations {
            if let payload = try? PushEnvelope.openPayload(
                blob: blob, key: installation.contentKey, installationId: installation.installationId)
            {
                return payload
            }
        }
        return nil
    }

    private static func level(_ interruption: PushInterruption) -> UNNotificationInterruptionLevel {
        switch interruption {
        case .passive: return .passive
        case .active: return .active
        case .timeSensitive: return .timeSensitive
        }
    }

    /// The pending requests' identifiers, `nil` when they do not arrive within a second: the
    /// arrival rule then judges by the own copy's time instead.
    private static func pendingIdentifiers() -> Set<String>? {
        let done = DispatchSemaphore(value: 0)
        let box = IdentifierBox()
        UNUserNotificationCenter.current().getPendingNotificationRequests { requests in
            box.set(Set(requests.map(\.identifier)))
            done.signal()
        }
        guard done.wait(timeout: .now() + 1) == .success else { return nil }
        return box.value
    }

    private static func remove(pending: [String], delivered: [String]) {
        let center = UNUserNotificationCenter.current()
        if !pending.isEmpty { center.removePendingNotificationRequests(withIdentifiers: pending) }
        if !delivered.isEmpty { center.removeDeliveredNotifications(withIdentifiers: delivered) }
    }

    /// Removes banners for alerts dismissed elsewhere, before the new one is handed back: once
    /// the content handler runs, the extension may be torn down at any moment. Waits a bounded
    /// time for the delivered list, which arrives on another queue, so a slow answer only means
    /// the next push or the app's own pass does the clearing instead.
    private static func withdraw(resolved: Set<UUID>) {
        guard !resolved.isEmpty else { return }
        let done = DispatchSemaphore(value: 0)
        UNUserNotificationCenter.current().getDeliveredNotifications { notifications in
            let delivered = notifications.map {
                DeliveredNotification(identifier: $0.request.identifier, userInfo: $0.request.content.userInfo)
            }
            let stale = PushClearing.identifiersToRemove(from: delivered, isStale: resolved.contains)
            if !stale.isEmpty {
                UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: stale)
            }
            done.signal()
        }
        _ = done.wait(timeout: .now() + 2)
    }
}

/// Hands the notification's content to the task that finishes it; nothing else writes it meanwhile.
private struct Settled: @unchecked Sendable {
    let content: UNMutableNotificationContent
}

/// Carries the pending identifiers across from the notification centre's own queue.
private final class IdentifierBox: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Set<String>?

    func set(_ value: Set<String>) {
        lock.lock()
        stored = value
        lock.unlock()
    }

    var value: Set<String>? {
        lock.lock()
        defer { lock.unlock() }
        return stored
    }
}
