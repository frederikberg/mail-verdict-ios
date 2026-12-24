import MailVerdictKit
import Push
import SwiftUI

/// The calendar's settings on one screen: on top, when something keeps reminders or invitations
/// from showing, the line that says so; what new events start with (the person's server settings,
/// the same on the web and every phone); what this phone shows, its two notification switches
/// first; the calendars; and the calendar servers with their state.
struct CalendarSettingsScreen: View {
    let environment: AppEnvironment
    let connection: AppEnvironment.Connection

    @State private var store: MVCalendarSettingsStore
    @State private var calendarStore: MVCalendarStore
    @State private var manage: MVCalendarManageStore
    @State private var servers = CalendarServersSheetState()
    @State private var showsCalendars = false

    init(environment: AppEnvironment, connection: AppEnvironment.Connection) {
        self.environment = environment
        self.connection = connection
        let calendar = CalendarStoreHolder.shared.store(for: connection, serverURL: environment.backendURL)
        _calendarStore = State(initialValue: calendar)
        _store = State(
            initialValue: MVCalendarSettingsStore(
                calendarStore: calendar, backend: CalendarListsHolder.shared.settingsBackend(connection)))
        _manage = State(
            initialValue: MVCalendarManageStore(calendarStore: calendar, backend: CalendarWrites.backend(connection)))
    }

    var body: some View {
        Form {
            CalendarSettingsNewEvents(store: store)
            notifications
            warning
            display
            calendars
            CalendarServersSection(store: connection.calendarServers, sheet: servers)
        }
        .navigationTitle("Calendar settings")
        .navigationBarTitleDisplayMode(.inline)
        .modifier(CalendarServersPasswordSheet(store: connection.calendarServers, sheet: servers))
        .sheet(isPresented: $showsCalendars) {
            CalendarsSheet(manage: manage, toasts: environment.toasts) { failure in
                if let failure { environment.toasts.show(MVToast(variant: .warning, message: failure, duration: 0)) }
            }
        }
        .task {
            await calendarStore.load()
            await store.load()
        }
        .task { await connection.calendarServers.load() }
        .refreshable {
            await store.load()
            await connection.calendarServers.load()
        }
        #if DEBUG
            .screenshotReady(route: .calendarSettings, environment: environment, connection: connection)
        #endif
    }

    /// What keeps reminders or invitations from showing, under the switches it is about: a switch
    /// turned on that brings it never moves under the finger.
    @ViewBuilder
    private var warning: some View {
        if let settings = CalendarNotifications.shared.settings {
            CalendarNotificationsWarning(settings: settings, environment: environment)
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
        }
    }

    /// The two notification switches under a header that says what they switch.
    @ViewBuilder
    private var notifications: some View {
        if let settings = CalendarNotifications.shared.settings {
            Section {
                CalendarNotificationRows(settings: settings, environment: environment)
            } header: {
                Text("Notifications on this phone")
            }
        }
    }

    private var display: some View {
        Section {
            Toggle(isOn: weekNumbers) {
                Text("Week numbers")
            }
            Toggle(isOn: declined) {
                CalendarSettingsLabel(title: "Show declined events", detail: "Struck through, in every view")
            }
        } header: {
            Text("Display")
        } footer: {
            Text("The first day of the week and the 12- or 24-hour clock follow the phone's Language & Region.")
        }
    }

    private var calendars: some View {
        Section {
            Button {
                showsCalendars = true
            } label: {
                CalendarSettingsLink(title: "Calendars", detail: "Show, hide, colours, reminders")
            }
            .buttonStyle(.plain)
            Button {
                environment.navigationPath.append(.calendarSetup)
            } label: {
                CalendarSettingsLink(title: "How to connect another server", detail: nil)
            }
            .buttonStyle(.plain)
        }
    }

    private var weekNumbers: Binding<Bool> {
        Binding(get: { calendarStore.showsWeekNumbers }, set: { calendarStore.showsWeekNumbers = $0 })
    }

    private var declined: Binding<Bool> {
        Binding(get: { calendarStore.showsDeclined }, set: { calendarStore.showsDeclined = $0 })
    }
}

/// "New events": the calendar, the length and the reminder a new event starts with, each written
/// at once; a refusal is said under the section with the value that stays.
struct CalendarSettingsNewEvents: View {
    let store: MVCalendarSettingsStore

    var body: some View {
        Section {
            if store.settings == nil, let failure = store.loadFailure {
                Text(failure).foregroundStyle(.secondary)
            } else {
                calendarPicker
                if let note = store.lastPickNote {
                    Text(note).font(.footnote).foregroundStyle(.secondary)
                }
                lengthPicker
                reminderPicker
            }
        } header: {
            Text("New events")
        } footer: {
            footer
        }
    }

    /// A refusal stands above the explanation, which stays.
    private var footer: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let failure = store.failure {
                Text(failure).foregroundStyle(MVPalette.destructive)
            }
            Text(
                "What a new event starts with, on the web and on every phone. A calendar picked for one event is kept for the next on this phone."
            )
        }
    }

    /// A menu of the calendars' names, its row drawing the chosen one's dot in that calendar's own
    /// colour: a menu picker draws a symbol in its label in the app's tint instead.
    private var calendarPicker: some View {
        Menu {
            Picker("Calendar", selection: calendarChoice) {
                ForEach(store.calendarChoices) { calendar in
                    Text(calendar.displayName).tag(Optional(calendar.id))
                }
            }
        } label: {
            CalendarSettingsCalendarLabel(calendar: store.calendar)
        }
        .disabled(store.settings == nil || store.saving.contains(.calendar))
    }

    private var lengthPicker: some View {
        Picker("Length", selection: lengthChoice) {
            ForEach(MVCalendarSettingsStore.lengths, id: \.self) { minutes in
                Text(MVCalendarSettingsStore.lengthText(minutes)).tag(minutes)
            }
        }
        .pickerStyle(.menu)
        .disabled(store.settings == nil || store.saving.contains(.length))
    }

    private var reminderPicker: some View {
        Picker("Reminder", selection: reminderChoice) {
            ForEach(Array(MVCalendarSettingsStore.reminderChoices.enumerated()), id: \.offset) { _, minutes in
                Text(MVCalendarSettingsStore.reminderText(minutes)).tag(minutes)
            }
        }
        .pickerStyle(.menu)
        .disabled(store.settings == nil || store.saving.contains(.reminder))
    }

    private var calendarChoice: Binding<UUID?> {
        Binding(
            get: { store.calendar?.id },
            set: { id in
                guard let calendar = store.calendarChoices.first(where: { $0.id == id }) else { return }
                Task { await store.setCalendar(calendar) }
            })
    }

    private var lengthChoice: Binding<Int> {
        Binding(
            get: { store.settings?.defaultEventDurationMinutes ?? 60 },
            set: { minutes in Task { await store.setLength(minutes) } })
    }

    private var reminderChoice: Binding<Int?> {
        Binding(
            get: { store.settings?.defaultReminderMinutes },
            set: { minutes in Task { await store.setReminder(minutes) } })
    }
}

/// "Calendar", then the chosen calendar's dot in its colour and its name, as a menu's value.
struct CalendarSettingsCalendarLabel: View {
    let calendar: MVCalendar?

    var body: some View {
        HStack(spacing: 6) {
            // The label's own colour, not the hierarchical `.primary`, which a menu's label resolves
            // to the tint: it reads as the Length and Reminder labels under it.
            Text("Calendar").foregroundStyle(Color(uiColor: .label))
            Spacer(minLength: 8)
            if let calendar {
                Circle()
                    .fill(MVPalette.calendarColor(hex: CalendarColor.resolve(calendar)))
                    .frame(width: 10, height: 10)
                Text(calendar.displayName).foregroundStyle(MVPalette.tint)
            }
            Image(systemName: "chevron.up.chevron.down")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(MVPalette.tint)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Calendar, \(calendar?.displayName ?? "none")")
    }
}

/// A title with a smaller line under it.
struct CalendarSettingsLabel: View {
    let title: String
    let detail: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
            if let detail { Text(detail).font(.footnote).foregroundStyle(.secondary) }
        }
    }
}

/// A row that opens something, with the chevron that says so.
struct CalendarSettingsLink: View {
    let title: String
    let detail: String?

    var body: some View {
        HStack {
            CalendarSettingsLabel(title: title, detail: detail)
            Spacer(minLength: 8)
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }
}
