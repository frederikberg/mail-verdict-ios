import Foundation
import MailVerdictKit
import Observation

/// "Can this phone show a reminder": the one check every place that lists a reminder reads (the
/// event's page, Calendar settings). The system permission comes first, then the person's own
/// switch, then whether push works; a phone without push still shows the reminders it holds.
public enum MVReminderReadiness {
    public static func obstacle(
        authorization: PushAuthorization?, remindersOn: Bool, pushWorks: Bool
    ) -> MVReminderObstacle? {
        if authorization == .denied { return .notificationsOff }
        if !remindersOn { return .offOnThisPhone }
        if !pushWorks { return .noPush }
        return nil
    }
}

/// The calendar's two switches for this phone and the question asked before anything reminds.
///
/// The person's choice is kept on the phone, per server, and the server's own copy of it on this
/// device's row (`reminders_enabled`, `invitations_enabled`, with the phone's zone) follows it:
/// reminders the phone schedules itself need no server, and a choice made offline holds and
/// reaches the server once it answers. Nothing here acts unless the calendar shows, so a phone
/// that never shows it sends nothing new and is sent nothing new.
@MainActor
@Observable
public final class MVCalendarNotificationSettings {
    /// What the person chose on this phone, and what the server was last told.
    public struct Choice: Codable, Equatable, Sendable {
        /// The first-open question was answered; nothing reminds before.
        public var answered = false
        public var reminders = false
        /// On from the moment the phone shows the calendar: an invitation's notification takes
        /// the place of the mail's own, so it doubles nothing.
        public var invitations = true
        public var synced: Synced?

        public init() {}
    }

    public struct Synced: Codable, Equatable, Sendable {
        public let subscriptionId: UUID
        public let reminders: Bool
        public let invitations: Bool
        public let timeZone: String?
    }

    /// Read only on the main actor, where `UserDefaults` is used from.
    public struct Dependencies {
        public var backend: any PushBackend
        public var records: PushRecordStore
        public var serverOrigin: String
        public var defaults: UserDefaults
        public var authorization: @Sendable () async -> PushAuthorization
        public var requestAuthorization: @Sendable () async -> Bool
        /// The phone's zone as an IANA region id.
        public var timeZone: @Sendable () -> String

        public init(
            backend: any PushBackend, records: PushRecordStore, serverOrigin: String, defaults: UserDefaults,
            authorization: @escaping @Sendable () async -> PushAuthorization,
            requestAuthorization: @escaping @Sendable () async -> Bool,
            timeZone: @escaping @Sendable () -> String = { TimeZone.current.identifier }
        ) {
            self.backend = backend
            self.records = records
            self.serverOrigin = serverOrigin
            self.defaults = defaults
            self.authorization = authorization
            self.requestAuthorization = requestAuthorization
            self.timeZone = timeZone
        }
    }

    public private(set) var choice: Choice
    /// `nil` until the system was asked.
    public private(set) var authorization: PushAuthorization?
    /// This phone is registered for push with the server and the last attempt succeeded.
    public private(set) var pushWorks = false
    /// Said once by the screen that shows it, then cleared.
    public var notice: String?

    private let dependencies: Dependencies
    /// Called after every change of what the phone may show, so its own copies follow at once.
    public var onChange: (@MainActor () -> Void)?

    public init(dependencies: Dependencies) {
        self.dependencies = dependencies
        let stored = dependencies.defaults.data(forKey: Self.storageKey(dependencies.serverOrigin))
        choice = stored.flatMap { try? JSONDecoder().decode(Choice.self, from: $0) } ?? Choice()
    }

    /// Where one server's choice is kept in the app's preferences.
    public static func storageKey(_ origin: String) -> String { "mv.calendarNotifications." + origin }

    private func save() {
        guard let data = try? JSONEncoder().encode(choice) else { return }
        dependencies.defaults.set(data, forKey: Self.storageKey(dependencies.serverOrigin))
    }

    // MARK: What shows

    /// The first-open question is due.
    public var asksQuestion: Bool { !choice.answered }

    /// Reminders show only once the person said yes.
    public var remindersOn: Bool { choice.answered && choice.reminders }

    public var obstacle: MVReminderObstacle? {
        MVReminderReadiness.obstacle(authorization: authorization, remindersOn: remindersOn, pushWorks: pushWorks)
    }

    public var section: MVCalendarNotificationSection {
        MVCalendarNotificationSection(
            authorization: authorization, remindersOn: remindersOn, invitationsOn: choice.invitations,
            pushWorks: pushWorks)
    }

    /// Reads the system permission and this phone's registration again.
    public func refreshState() async {
        authorization = await dependencies.authorization()
        let record = dependencies.records.load(serverOrigin: dependencies.serverOrigin)
        pushWorks = record?.isRegistered == true && record?.lastError == nil
    }

    // MARK: Choosing

    /// "Remind me on this phone" or "Not on this phone". Yes asks for the system's permission
    /// when it was never asked.
    public func answer(remind: Bool) async {
        choice.answered = true
        await setReminders(remind)
    }

    public func setReminders(_ on: Bool) async {
        choice.answered = true
        choice.reminders = on
        save()
        if on, await dependencies.authorization() == .notDetermined {
            _ = await dependencies.requestAuthorization()
        }
        await refreshState()
        onChange?()
        await syncServer(calendarShown: true, saying: true)
    }

    public func setInvitations(_ on: Bool) async {
        choice.invitations = on
        save()
        onChange?()
        await syncServer(calendarShown: true, saying: true)
    }

    // MARK: The server's copy

    /// Brings this device's row to the person's choice and the phone's zone; asks nothing while
    /// the row already says so. Only for a phone that shows the calendar and is registered.
    ///
    /// - Parameter saying: A choice the person just made: a server that cannot be told is said.
    @discardableResult
    public func syncServer(calendarShown: Bool, saying: Bool = false) async -> Bool {
        guard calendarShown, let record = dependencies.records.load(serverOrigin: dependencies.serverOrigin),
            record.isRegistered, let subscriptionId = record.subscriptionId
        else { return false }
        let zone = dependencies.timeZone()
        let wanted = Synced(
            subscriptionId: subscriptionId, reminders: remindersOn, invitations: choice.invitations, timeZone: zone)
        guard choice.synced != wanted else { return true }
        let known = choice.synced?.subscriptionId == subscriptionId ? choice.synced : nil
        let change = PushSubscriptionChange.calendar(
            reminders: known?.reminders == wanted.reminders ? nil : wanted.reminders,
            invitations: known?.invitations == wanted.invitations ? nil : wanted.invitations,
            timeZone: known?.timeZone == zone ? nil : zone)
        do {
            let row = try await dependencies.backend.updateSubscription(id: subscriptionId, change)
            choice.synced = Synced(
                subscriptionId: row.id, reminders: row.remindersEnabled, invitations: row.invitationsEnabled,
                timeZone: row.timeZone)
            save()
            return true
        } catch {
            if saying { notice = "Saved on this phone. The server is told once it can be reached." }
            return false
        }
    }

    /// The phone left this server: its next registration starts from nothing.
    public func forget() {
        choice = Choice()
        dependencies.defaults.removeObject(forKey: Self.storageKey(dependencies.serverOrigin))
    }
}

/// The section of Calendar settings that holds this phone's two switches, as words: the screen
/// only draws it.
public struct MVCalendarNotificationSection: Equatable, Sendable {
    public struct Row: Equatable, Sendable {
        public let title: String
        public let line: String
        /// Amber: the switch is on and nothing it promises can show.
        public let lineIsWarning: Bool
        public let isOn: Bool
    }

    /// The line on top when something keeps notifications from showing.
    public struct Warning: Equatable, Sendable {
        public enum Action: Equatable, Sendable {
            /// The system's settings for the app.
            case systemSettings
            /// This phone's notification settings, where push is turned on.
            case pushSettings
        }

        public let lead: String
        public let text: String
        public let actionTitle: String
        public let action: Action
    }

    public let reminders: Row
    public let invitations: Row
    public let warning: Warning?

    public init(authorization: PushAuthorization?, remindersOn: Bool, invitationsOn: Bool, pushWorks: Bool) {
        let denied = authorization == .denied
        let nothingShows = "On, but nothing can show"
        reminders = Row(
            title: "Event reminders",
            line: denied && remindersOn
                ? nothingShows : "A notification at each reminder's time, also without reception",
            lineIsWarning: denied && remindersOn, isOn: remindersOn)
        // An invitation reaches the phone only as a push.
        let invitationsBlocked = invitationsOn && (denied || !pushWorks)
        invitations = Row(
            title: "Invitations",
            line: invitationsBlocked
                ? nothingShows : "With Accept and Decline. Off: an invitation notifies like any other mail",
            lineIsWarning: invitationsBlocked, isOn: invitationsOn)
        if denied, remindersOn || invitationsOn {
            warning = Warning(
                lead: "This phone will not show reminders or invitations:",
                text: "notifications are off for MailVerdict in the phone's settings.", actionTitle: "Turn on",
                action: .systemSettings)
        } else if !pushWorks, remindersOn {
            warning = Warning(
                lead: "Only reminders this phone already knows will show;",
                text: invitationsOn
                    ? "changes made elsewhere may arrive late, and invitations cannot notify until the server can reach this phone."
                    : "changes made elsewhere may arrive late.",
                actionTitle: "Details", action: .pushSettings)
        } else if !pushWorks, invitationsOn {
            warning = Warning(
                lead: "Invitations cannot notify on this phone:", text: "the server cannot reach it.",
                actionTitle: "Details", action: .pushSettings)
        } else {
            warning = nil
        }
    }
}
