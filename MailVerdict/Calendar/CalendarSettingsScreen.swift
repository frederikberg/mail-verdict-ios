import MailVerdictKit
import SwiftUI

/// The calendar's settings on one screen: what new events start with (the person's server
/// settings, the same on the web and every phone), what this phone shows, the calendars, and the
/// calendar servers with their state. `notificationsSection` is the notification switches of this
/// phone, drawn as the first rows of "This phone"; it is passed in, so the screen does not know
/// how notifications are decided.
struct CalendarSettingsScreen<NotificationsSection: View>: View {
    let environment: AppEnvironment
    let connection: AppEnvironment.Connection
    let notificationsSection: NotificationsSection

    @State private var store: MVCalendarSettingsStore
    @State private var calendarStore: MVCalendarStore
    @State private var manage: MVCalendarManageStore
    @State private var servers = CalendarServersSheetState()
    @State private var showsCalendars = false

    init(
        environment: AppEnvironment, connection: AppEnvironment.Connection,
        notificationsSection: NotificationsSection
    ) {
        self.environment = environment
        self.connection = connection
        self.notificationsSection = notificationsSection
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
            thisPhone
            calendars
            CalendarServersSection(store: connection.calendarServers, sheet: servers)
        }
        .navigationTitle("Calendar settings")
        .navigationBarTitleDisplayMode(.inline)
        .modifier(CalendarServersPasswordSheet(store: connection.calendarServers, sheet: servers))
        .sheet(isPresented: $showsCalendars) {
            CalendarsSheet(manage: manage) { failure in
                if let failure { environment.toasts.show(MVToast(variant: .warning, message: failure)) }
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

    private var thisPhone: some View {
        Section {
            notificationsSection
            Toggle(isOn: weekNumbers) {
                Text("Week numbers")
            }
            Toggle(isOn: declined) {
                CalendarSettingsLabel(title: "Show declined events", detail: "Struck through, in every view")
            }
            LabeledContent("Start of week, clock") {
                Text("from the phone")
            }
        } header: {
            Text("This phone")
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
                CalendarSettingsLink(title: "Connect another calendar server", detail: nil)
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
                lengthPicker
                reminderPicker
            }
        } header: {
            Text("New events")
        } footer: {
            footer
        }
    }

    @ViewBuilder
    private var footer: some View {
        if let failure = store.failure {
            Text(failure).foregroundStyle(MVPalette.destructive)
        } else {
            Text("What a new event starts with, on the web and on every phone.")
        }
    }

    private var calendarPicker: some View {
        Picker("Calendar", selection: calendarChoice) {
            ForEach(store.calendarChoices) { calendar in
                Label {
                    Text(calendar.displayName)
                } icon: {
                    Image(systemName: "circle.fill")
                        .foregroundStyle(MVPalette.calendarColor(hex: CalendarColor.resolve(calendar)))
                }
                .tag(Optional(calendar.id))
            }
        }
        .pickerStyle(.menu)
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

/// The place the notification switches of this phone take in Calendar settings until their own
/// section is passed in: nothing in a release, a marked row in a fixture run so the pictures show
/// where they go.
struct CalendarSettingsNotificationsPlaceholder: View {
    var body: some View {
        #if DEBUG
            if MVFixtureLaunch.targetScreenId() == "c8-6" {
                CalendarSettingsLabel(title: "Event reminders · Invitations", detail: "On, but nothing can show")
                    .foregroundStyle(MVPalette.calendarWaits)
            } else if MVFixtureLaunch.isEnabled() {
                CalendarSettingsLabel(
                    title: "Notifications", detail: "Event reminders and invitations: their switches go here"
                )
                .foregroundStyle(.secondary)
            }
        #endif
    }
}
