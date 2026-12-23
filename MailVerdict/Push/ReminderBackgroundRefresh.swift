import BackgroundTasks
import Foundation

/// A periodic background refresh that rebuilds the phone's own reminders while the app is not
/// opened, beside the foreground and the server's silent wake.
///
/// It runs only when `Config/Info.plist` permits it: the `fetch` background mode and this task's
/// identifier in `BGTaskSchedulerPermittedIdentifiers`. Registering an identifier the file does not
/// list ends the app, so without both nothing here registers or schedules anything.
enum ReminderBackgroundRefresh {
    static let identifier = "com.frederikberg.mailverdict.reminders"
    /// Not before; the system decides when, and whether at all.
    static let interval: TimeInterval = 3 * 3600

    static var isPermitted: Bool {
        let identifiers = Bundle.main.object(forInfoDictionaryKey: "BGTaskSchedulerPermittedIdentifiers") as? [String]
        let modes = Bundle.main.object(forInfoDictionaryKey: "UIBackgroundModes") as? [String]
        return identifiers?.contains(identifier) == true && modes?.contains("fetch") == true
    }

    /// Before launch finishes, as the system requires.
    static func register() {
        guard isPermitted else { return }
        BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: nil) { task in
            let running = RunningTask(task)
            let work = Task { @MainActor in
                await PushCoordinator.shared.backgroundWake()
                schedule()
                running.finish(success: !Task.isCancelled)
            }
            task.expirationHandler = { work.cancel() }
        }
    }

    /// Asks for the next run, while this phone keeps reminders of its own.
    @MainActor
    static func schedule() {
        guard isPermitted, CalendarNotifications.shared.calendarShown,
            CalendarNotifications.shared.settings?.remindersOn == true
        else { return }
        let request = BGAppRefreshTaskRequest(identifier: identifier)
        request.earliestBeginDate = Date(timeIntervalSinceNow: interval)
        try? BGTaskScheduler.shared.submit(request)
    }
}

/// The system's task, handed to the work that completes it.
private final class RunningTask: @unchecked Sendable {
    private let task: BGTask

    init(_ task: BGTask) {
        self.task = task
    }

    func finish(success: Bool) {
        task.setTaskCompleted(success: success)
    }
}
