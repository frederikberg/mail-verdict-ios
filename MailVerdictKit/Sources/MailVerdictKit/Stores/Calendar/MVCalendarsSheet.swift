import Foundation
import Observation

/// The calendars sheet: every calendar grouped by its server, a circle for shown or hidden, a
/// second line only where a calendar is special, then the phone's own Birthdays, and at the end
/// New calendar, the calendars taken out of the list (the way back to them) and the task lists,
/// which hold no events.
public struct MVCalendarsSheet: Equatable, Sendable {
    public struct Row: Equatable, Sendable, Identifiable {
        public let id: UUID
        public let name: String
        public let colorHex: String
        /// Filled circle: its events are drawn.
        public let isShown: Bool
        /// "New events go here · Answers as sam@example.com", "Hidden"; `nil` for an ordinary one.
        public let detail: String?
        public let readOnly: Bool
    }

    public struct Group: Equatable, Sendable, Identifiable {
        public let id: UUID
        /// "Home server · sam".
        public let title: String
        public let rows: [Row]
        /// "Personal and Work answer invitations as sam@example.com.": said once under the group
        /// when every calendar of it that answers does so as the same address, instead of on
        /// each row.
        public let answersLine: String?
    }

    public let groups: [Group]
    /// Above the calendars: what a tap on one does, and where. The circle and the row hide a
    /// calendar on every device and on the web, which nothing else on the row could say.
    public let visibilityLine = "A tap shows or hides a calendar on every device and on the web."
    /// A calendar server that cannot sync, in the server's words: "Home server: <error>".
    public let serverErrors: [String]
    public let birthdaysShown: Bool
    /// The calendars taken out of the list ("Show in Calendars" off), each with its switch.
    public let notShown: [Row]
    /// "2 calendars not shown in this list"; `nil` when there are none.
    public let notShownLine: String?
    /// "1 task list is not shown here: it holds tasks, not events."; `nil` when there are none.
    public let todoLine: String?
    /// Under Birthdays: where they come from and where they show.
    public static let birthdaysLine = "From your MailVerdict contacts · shown on this phone only"

    /// - Parameter newEventsGoTo: The calendar a new event on this phone starts in
    ///   (`MVCalendarStore.newEventDefaults`), which its row says.
    public init(
        calendars: [MVCalendar], links: CalendarLinksOut?, newEventsGoTo: UUID?,
        servers: [DavAccountResponse], birthdaysShown: Bool
    ) {
        let addresses = MVCalendarDrawRules(calendars: calendars, links: links, showsDeclined: false)
            .addressByCalendar
        func row(_ calendar: MVCalendar, sharedAddress: String? = nil) -> Row {
            var parts: [String] = []
            if calendar.id == newEventsGoTo { parts.append("New events go here") }
            if let address = addresses[calendar.id], address != sharedAddress { parts.append("Answers as \(address)") }
            if !calendar.isVisible { parts.append("Hidden") }
            return Row(
                id: calendar.id, name: calendar.displayName, colorHex: CalendarColor.resolve(calendar),
                isShown: calendar.isVisible, detail: parts.isEmpty ? nil : parts.joined(separator: " · "),
                readOnly: calendar.readOnly)
        }
        let serversById = Dictionary(servers.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let listed = calendars.filter { $0.holdsEvents && $0.isEnabled }
        var order: [UUID] = []
        var byServer: [UUID: [MVCalendar]] = [:]
        var names: [UUID: String] = [:]
        for calendar in listed {
            if byServer[calendar.davAccountId] == nil { order.append(calendar.davAccountId) }
            byServer[calendar.davAccountId, default: []].append(calendar)
            names[calendar.davAccountId] = calendar.davAccountName
        }
        groups = order.map { id in
            let name = names[id] ?? ""
            let user = serversById[id]?.username ?? ""
            let members = byServer[id] ?? []
            let answering = members.filter { addresses[$0.id] != nil }
            let shared = Set(answering.compactMap { addresses[$0.id] })
            // The calendars answering as one address: one sentence under the group, never the
            // address on every row.
            let sharedAddress = shared.count == 1 ? shared.first : nil
            let answersLine = sharedAddress.map { address in
                "\(Self.listed(answering.map(\.displayName))) \(answering.count == 1 ? "answers" : "answer") invitations as \(address)."
            }
            // The server's name and the account on it, said once where they are the same word.
            let sameWord = user.isEmpty || user.caseInsensitiveCompare(name) == .orderedSame
            return Group(
                id: id, title: sameWord ? name : "\(name) · \(user)",
                rows: members.map { row($0, sharedAddress: sharedAddress) }, answersLine: answersLine)
        }
        serverErrors = servers.filter { $0.state == "error" }.map { server in
            server.stateError.map { "\(server.name): \($0)" } ?? "\(server.name) cannot sync."
        }
        self.birthdaysShown = birthdaysShown
        notShown = calendars.filter { $0.holdsEvents && !$0.isEnabled }.map { row($0) }
        notShownLine =
            notShown.isEmpty
            ? nil
            : notShown.count == 1
                ? "1 calendar not shown in this list" : "\(notShown.count) calendars not shown in this list"
        let todos = calendars.filter { !$0.holdsEvents }.count
        todoLine =
            todos == 0
            ? nil
            : todos == 1
                ? "1 task list is not shown here: it holds tasks, not events."
                : "\(todos) task lists are not shown here: they hold tasks, not events."
    }

    /// "Personal and Work", "Personal, Work and Family".
    static func listed(_ names: [String]) -> String {
        guard names.count > 1 else { return names.first ?? "" }
        return "\(names.dropLast().joined(separator: ", ")) and \(names[names.count - 1])"
    }
}

/// A calendar's own page: its name, its colour, the two reminder rows that read apart, which
/// address answers its invitations, and whether it is in the list at all.
public struct MVCalendarPageModel: Equatable, Sendable {
    /// What a new event in this calendar starts with.
    public enum DefaultReminder: Hashable, Sendable {
        /// The general setting, whatever it is.
        case general
        case none
        case minutes(Int)
    }

    public struct DefaultReminderOption: Hashable, Sendable {
        public let value: DefaultReminder
        public let title: String
    }

    public let id: UUID
    public let name: String
    /// A read-only calendar cannot be renamed on its server.
    public let canRename: Bool
    public let colorHex: String
    /// The colour the calendar server gives it, the first swatch: picking it removes the phone's
    /// own choice.
    public let serverColorHex: String
    /// A colour picked over the server's is in use; otherwise the server's swatch is ticked.
    public let hasColorOverride: Bool
    /// The twelve colours, the web's palette.
    public let palette: [String]
    /// Under the colours: where the colour picked here shows.
    public let colorLine =
        "Shows in MailVerdict on every device and on the web. Other calendar apps keep the server's colour."
    public let defaultReminder: DefaultReminder
    /// "10 min", "None", "General (15 min)".
    public let defaultReminderValue: String
    /// "Overrides the general setting (15 min) for this calendar"; `nil` while it follows the
    /// general setting, which the value "General (15 min)" already says.
    public let defaultReminderLine: String?
    public let defaultReminderOptions: [DefaultReminderOption]
    /// "Reminders from this calendar"; `nil` from a server that does not say, so no switch shows.
    public let notifies: Bool?
    public let notifyLine = "Off: its events never remind you, on any device"
    /// The address replies go out from; `nil` when none is linked.
    public let answersAs: String?
    /// Above the invitation lines, once: where they are set. Without an address: why invitations
    /// here cannot be answered.
    public let answersLine: String
    /// Whether new invitations to that address land in this calendar; `nil` without an address.
    public let receivesInvitations: Bool?
    /// The invitation facts as plain sentences, nothing on this page changes them: "Replies go out
    /// from sam@example.com.", "New invitations land in this calendar."
    public let invitationLines: [String]
    public let isEnabled: Bool
    public let enabledLine =
        "Off removes it from the list on every device. It comes back from “calendars not shown” at the end of that list."
    public let readOnly: Bool

    static let defaultMinutes = [0, 5, 10, 15, 30, 60, 120, 1440]
    /// The twelve calendar colours, the web's palette.
    public static let paletteColors = CalendarColor.palette

    /// `calendars` name the calendar invitations land in when it is another one.
    public init(
        calendar: MVCalendar, links: CalendarLinksOut?, settings: MVCalendarSettings?, calendars: [MVCalendar] = []
    ) {
        id = calendar.id
        name = calendar.displayName
        canRename = !calendar.readOnly
        colorHex = CalendarColor.resolve(calendar)
        serverColorHex = CalendarColor.serverColor(calendar)
        hasColorOverride = CalendarColor.hasOverride(calendar)
        palette = Self.paletteColors
        let general = settings?.defaultReminderMinutes
        let generalText = general.map(Self.minutesText) ?? "none"
        if calendar.remindersEnabled == false {
            defaultReminder = .none
            defaultReminderValue = "None"
            defaultReminderLine = "New events in this calendar start without a reminder"
        } else if let minutes = calendar.defaultReminderMinutes {
            defaultReminder = .minutes(minutes)
            defaultReminderValue = Self.minutesText(minutes)
            defaultReminderLine = "Overrides the general setting (\(generalText)) for this calendar"
        } else {
            defaultReminder = .general
            defaultReminderValue = "General (\(generalText))"
            defaultReminderLine = nil
        }
        var options = [DefaultReminderOption(value: .general, title: "General setting (\(generalText))")]
        options += Self.defaultMinutes.map { DefaultReminderOption(value: .minutes($0), title: Self.minutesText($0)) }
        if case .minutes(let minutes) = defaultReminder, !Self.defaultMinutes.contains(minutes) {
            options.append(DefaultReminderOption(value: .minutes(minutes), title: Self.minutesText(minutes)))
        }
        options.append(DefaultReminderOption(value: .none, title: "None"))
        defaultReminderOptions = options
        notifies = calendar.notifyReminders
        let address = MVCalendarDrawRules(calendars: [calendar], links: links, showsDeclined: false)
            .addressByCalendar[calendar.id]
        answersAs = address
        answersLine =
            address == nil
            ? "No address is linked: invitations in this calendar cannot be answered here."
            : "Set on the web, in Settings, Calendar."
        let receives =
            address == nil
            ? nil
            : links?.rows.contains { $0.receivesInvitationsCalendarId == calendar.id } ?? false
        receivesInvitations = receives
        // The calendar the address's invitations land in, named, when it is not this one.
        let landsIn = links?.rows.first { $0.calendarIds.contains(calendar.id) }?.receivesInvitationsCalendarId
            .flatMap { id in calendars.first { $0.id == id }?.displayName }
        invitationLines =
            address.map { address in
                [
                    "Replies go out from \(address).",
                    receives == true
                        ? "New invitations land in this calendar."
                        : landsIn.map { "New invitations to \(address) land in \($0)." }
                            ?? "New invitations land in another calendar.",
                ]
            } ?? []
        isEnabled = calendar.isEnabled
        readOnly = calendar.readOnly
    }

    /// "At the start", "10 min", "1 h", "1 day".
    static func minutesText(_ minutes: Int) -> String {
        if minutes == 0 { return "At the start" }
        if minutes % 1440 == 0 { return minutes == 1440 ? "1 day" : "\(minutes / 1440) days" }
        return MVCalendarRelativeText.duration(minutes: minutes)
    }

    /// The change that sets the default reminder: the general setting clears both of the
    /// calendar's own values, None switches its default off, minutes set them.
    public static func request(for value: DefaultReminder) -> CalendarUpdateRequest {
        switch value {
        case .general: return CalendarUpdateRequest(defaultReminderMinutes: .some(nil), remindersEnabled: .some(nil))
        case .none: return CalendarUpdateRequest(remindersEnabled: .some(false))
        case .minutes(let minutes):
            return CalendarUpdateRequest(defaultReminderMinutes: .some(minutes), remindersEnabled: .some(nil))
        }
    }
}

/// The calendars sheet's and a calendar's page's writes, each one request to the server whose
/// answer replaces the calendar in the calendar store, so the List, the strips and the sheet show
/// it at once. Nothing here mails anyone.
@Observable
@MainActor
public final class MVCalendarManageStore {
    public let calendarStore: MVCalendarStore
    public private(set) var settings: MVCalendarSettings?
    public private(set) var servers: [DavAccountResponse] = []
    /// Calendars with a change on its way.
    public private(set) var saving: Set<UUID> = []

    private let backend: any MVCalendarWriteBackend

    public init(calendarStore: MVCalendarStore, backend: any MVCalendarWriteBackend) {
        self.calendarStore = calendarStore
        self.backend = backend
    }

    public var sheet: MVCalendarsSheet {
        MVCalendarsSheet(
            calendars: calendarStore.calendars, links: calendarStore.links,
            newEventsGoTo: calendarStore.newEventDefaults.calendar?.id, servers: servers,
            birthdaysShown: calendarStore.showsBirthdays)
    }

    public func page(_ id: UUID) -> MVCalendarPageModel? {
        calendarStore.calendar(id).map {
            MVCalendarPageModel(
                calendar: $0, links: calendarStore.links, settings: settings, calendars: calendarStore.calendars)
        }
    }

    /// Reads what the sheet names beyond the calendars: the general settings (the default
    /// calendar and reminder) and the servers (their names and errors). A failure leaves the
    /// sheet without those lines.
    public func load() async {
        async let settings = try? backend.getCalendarSettings()
        async let servers = try? backend.listDavAccounts()
        let (readSettings, readServers) = await (settings, servers)
        if let readSettings {
            self.settings = readSettings
            calendarStore.takeEventSettings(readSettings)
        }
        if let readServers { self.servers = readServers }
    }

    /// The circle: shown or hidden, on every device.
    public func toggleShown(_ id: UUID) async -> String? {
        guard let calendar = calendarStore.calendar(id) else { return nil }
        let stays = calendar.isVisible ? "is still shown" : "is still hidden"
        return await update(id, CalendarUpdateRequest(isVisible: !calendar.isVisible)) {
            "Not changed: \($1). \($0.displayName) \(stays)."
        }
    }

    /// "Show in Calendars": in the list, or taken out of it.
    public func setEnabled(_ id: UUID, _ enabled: Bool) async -> String? {
        await update(id, CalendarUpdateRequest(isEnabled: enabled)) {
            "Not changed: \($1). \($0.displayName) is still \($0.isEnabled ? "in" : "not shown in") the list."
        }
    }

    /// Renames the calendar on its server. An empty name changes nothing.
    public func rename(_ id: UUID, to name: String) async -> String? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != calendarStore.calendar(id)?.displayName else { return nil }
        // Not drawn ahead of the answer: a refusal would then hand the page's field the old name
        // over what was typed, which stays there to send again.
        return await update(id, CalendarUpdateRequest(displayName: trimmed), drawsAtOnce: false) {
            "Not renamed: \($1). It is still called “\($0.displayName)”."
        }
    }

    /// One of the palette's colours over the server's own; `nil` goes back to the server's.
    public func setColor(_ id: UUID, _ hex: String?) async -> String? {
        await update(id, CalendarUpdateRequest(colorOverride: .some(hex))) {
            "Not changed: \($1). \($0.displayName) keeps its colour."
        }
    }

    public func setDefaultReminder(_ id: UUID, _ value: MVCalendarPageModel.DefaultReminder) async -> String? {
        let settings = self.settings
        return await update(id, MVCalendarPageModel.request(for: value)) { calendar, reason in
            let kept = MVCalendarPageModel(calendar: calendar, links: nil, settings: settings).defaultReminderValue
            return "Not changed: \(reason). New events in \(calendar.displayName) still start with \(kept)."
        }
    }

    /// "Reminders from this calendar", for the person on every device.
    public func setNotifies(_ id: UUID, _ on: Bool) async -> String? {
        await update(id, CalendarUpdateRequest(notifyReminders: .some(on))) {
            "Not changed: \($1). Reminders from \($0.displayName) stay \($0.notifyReminders == false ? "off" : "on")."
        }
    }

    public func setBirthdaysShown(_ shown: Bool) {
        calendarStore.showsBirthdays = shown
    }

    public struct Server: Equatable, Sendable, Identifiable {
        public let id: UUID
        public let name: String
    }

    /// The servers a new calendar can be made on: those holding the person's writable calendars.
    public var serversForNew: [Server] {
        var seen: Set<UUID> = []
        return calendarStore.calendars.filter { !$0.readOnly }.compactMap { calendar in
            seen.insert(calendar.davAccountId).inserted
                ? Server(id: calendar.davAccountId, name: calendar.davAccountName) : nil
        }
    }

    /// New calendar: name, server, colour. Returns the server's refusal, if any.
    public func create(name: String, serverId: UUID, colorHex: String?) async -> String? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "A calendar needs a name." }
        do {
            let made = try await backend.createCalendar(
                CalendarCreateRequest(davAccountId: serverId, displayName: trimmed, color: colorHex))
            calendarStore.take(made)
            return nil
        } catch {
            return error.mvIsCancellation ? nil : error.mvUserMessage
        }
    }

    /// Applies the change to the calendar store at once, so the circle, the List and the page move
    /// on the tap; the server's answer then replaces it, and a refusal puts the calendar back as it
    /// was, with a sentence naming what stays (`refusal` gets the calendar as it was and the reason).
    private func update(
        _ id: UUID, _ request: CalendarUpdateRequest, drawsAtOnce: Bool = true,
        refusal: (MVCalendar, String) -> String
    ) async -> String? {
        guard let before = calendarStore.calendar(id) else { return nil }
        if drawsAtOnce { calendarStore.take(before.applying(request)) }
        saving.insert(id)
        defer { saving.remove(id) }
        do {
            calendarStore.take(try await backend.updateCalendar(id: id, request))
            return nil
        } catch {
            guard !error.mvIsCancellation else { return nil }
            calendarStore.take(before)
            return refusal(before, error.mvUserMessage)
        }
    }
}

extension MVCalendar {
    /// The calendar as the change will leave it, for drawing it before the server answers. What the
    /// server works out from it (the resolved default reminder) stays until its answer arrives.
    func applying(_ request: CalendarUpdateRequest) -> MVCalendar {
        MVCalendar(
            id: id, davAccountId: davAccountId, davAccountName: davAccountName,
            displayName: request.displayName ?? displayName, color: color,
            colorOverride: request.colorOverride ?? colorOverride, isVisible: request.isVisible ?? isVisible,
            isEnabled: request.isEnabled ?? isEnabled, readOnly: readOnly, identityId: request.identityId ?? identityId,
            intake: request.intake ?? intake, supportedComponents: supportedComponents, holdsEvents: holdsEvents,
            syncError: syncError, initialSyncDone: initialSyncDone, totalCount: totalCount,
            defaultReminderMinutes: request.defaultReminderMinutes ?? defaultReminderMinutes,
            remindersEnabled: request.remindersEnabled ?? remindersEnabled,
            resolvedDefaultReminderMinutes: resolvedDefaultReminderMinutes,
            notifyReminders: request.notifyReminders.map { $0 ?? true } ?? notifyReminders)
    }
}
