#if DEBUG

    import Foundation
    import MailVerdictKit
    import UserNotifications

    /// `/reminders/state` — what iOS holds for this app: whether notifications are allowed, every
    /// reminder waiting with when it fires, and the ones delivered and still in Notification Center.
    /// Read from the notification centre itself, so it answers what the phone will show rather than
    /// what the scheduler meant to ask for.
    enum RemindersDebugRoutes {
        static func register(_ router: inout DebugRouter) {
            router.register("GET", "/reminders/state") { _ in .encoding(snapshot()) }
        }

        private static func snapshot() -> RemindersSnapshot {
            let center = UNUserNotificationCenter.current()
            let box = SnapshotBox()
            let group = DispatchGroup()
            group.enter()
            center.getNotificationSettings { settings in
                box.update { $0.authorization = name(of: settings.authorizationStatus) }
                group.leave()
            }
            group.enter()
            center.getPendingNotificationRequests { requests in
                let formatter = ISO8601DateFormatter()
                let pending = requests.map { request in
                    RemindersSnapshot.Pending(
                        identifier: request.identifier, title: request.content.title,
                        firesAt: (request.trigger as? UNTimeIntervalNotificationTrigger)?.nextTriggerDate()
                            .map(formatter.string(from:)))
                }
                box.update { $0.pending = pending }
                group.leave()
            }
            group.enter()
            center.getDeliveredNotifications { notifications in
                let delivered = notifications.map {
                    RemindersSnapshot.Delivered(identifier: $0.request.identifier, title: $0.request.content.title)
                }
                box.update { $0.delivered = delivered }
                group.leave()
            }
            _ = group.wait(timeout: .now() + 3)
            return box.value
        }

        private static func name(of status: UNAuthorizationStatus) -> String {
            switch status {
            case .notDetermined: "notDetermined"
            case .denied: "denied"
            case .authorized: "authorized"
            case .provisional: "provisional"
            case .ephemeral: "ephemeral"
            @unknown default: "unknown"
            }
        }
    }

    struct RemindersSnapshot: Encodable, Sendable {
        struct Pending: Encodable, Sendable {
            let identifier: String
            let title: String
            let firesAt: String?
        }

        struct Delivered: Encodable, Sendable {
            let identifier: String
            let title: String
        }

        var authorization: String?
        var pending: [Pending]?
        var delivered: [Delivered]?
    }

    /// The three answers arrive on the notification centre's own queues.
    private final class SnapshotBox: @unchecked Sendable {
        private let lock = NSLock()
        private var snapshot = RemindersSnapshot()

        var value: RemindersSnapshot {
            lock.lock()
            defer { lock.unlock() }
            return snapshot
        }

        func update(_ change: (inout RemindersSnapshot) -> Void) {
            lock.lock()
            defer { lock.unlock() }
            change(&snapshot)
        }
    }

#endif
