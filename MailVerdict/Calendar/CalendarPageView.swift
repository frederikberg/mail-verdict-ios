import MailVerdictKit
import SwiftUI

/// A calendar's own page: its name (a rename on its server), its colour, under Reminders the
/// default for new events and the switch for whether its events remind at all, which address
/// answers its invitations, and Show in Calendars.
struct CalendarPageView: View {
    let manage: MVCalendarManageStore
    let calendarId: UUID
    let report: @MainActor (String?) -> Void

    @State private var name = ""
    @FocusState private var editingName: Bool

    var body: some View {
        Group {
            if let page = manage.page(calendarId) {
                form(page)
            } else {
                ContentUnavailableView("This calendar is no longer on the server", systemImage: "calendar.badge.minus")
            }
        }
        .navigationTitle(manage.page(calendarId)?.name ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { name = manage.page(calendarId)?.name ?? "" }
        // Opened as its own screen the calendar arrives after the page; a rename from another
        // device arrives the same way. A name being typed is left alone.
        .onChange(of: manage.page(calendarId)?.name) { _, latest in
            if let latest, !editingName { name = latest }
        }
        .onChange(of: editingName) { _, editing in
            if !editing { rename() }
        }
        .onDisappear { rename() }
    }

    private func form(_ page: MVCalendarPageModel) -> some View {
        Form {
            nameSection(page)
            Section {
                CalendarPalette(
                    palette: page.palette, selected: page.hasColorOverride ? page.colorHex : nil,
                    serverHex: page.serverColorHex
                ) { hex in
                    Task { report(await manage.setColor(calendarId, hex)) }
                }
            } header: {
                Text("Colour")
            } footer: {
                Text(page.colorLine)
            }
            CalendarPageReminders(page: page, manage: manage, report: report)
            invitationsSection(page)
            Section {
                Toggle(isOn: enabled(page)) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Show in Calendars")
                        Text(page.enabledLine).font(.subheadline).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .disabled(manage.saving.contains(calendarId))
    }

    private func nameSection(_ page: MVCalendarPageModel) -> some View {
        Section {
            if page.canRename {
                TextField("Name", text: $name)
                    .focused($editingName)
                    .submitLabel(.done)
                    .onSubmit { rename() }
            } else {
                LabeledContent("Name") {
                    Label(page.name, systemImage: "lock").labelStyle(.titleAndIcon)
                }
            }
        } header: {
            Text("Name")
        } footer: {
            if page.canRename { Text("Renames it on the calendar server, for every app that shows it.") }
        }
    }

    /// Facts set on the web, said as sentences: nothing here looks like a setting that will not
    /// move.
    private func invitationsSection(_ page: MVCalendarPageModel) -> some View {
        Section("Invitations") {
            Text(page.answersLine).font(.subheadline).foregroundStyle(.secondary)
            ForEach(page.invitationLines, id: \.self) { line in
                Text(line)
            }
        }
    }

    private func enabled(_ page: MVCalendarPageModel) -> Binding<Bool> {
        Binding(
            get: { page.isEnabled },
            set: { on in Task { report(await manage.setEnabled(calendarId, on)) } })
    }

    private func rename() {
        guard manage.page(calendarId)?.canRename == true else { return }
        let wanted = name
        Task { report(await manage.rename(calendarId, to: wanted)) }
    }
}

/// The two reminder rows, which read apart: what a new event starts with, and whether this
/// calendar's events remind the person at all.
private struct CalendarPageReminders: View {
    let page: MVCalendarPageModel
    let manage: MVCalendarManageStore
    let report: @MainActor (String?) -> Void

    var body: some View {
        Section("Reminders") {
            Picker(selection: defaultReminder) {
                ForEach(page.defaultReminderOptions, id: \.self) { option in
                    Text(option.title).tag(option.value)
                }
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Default for new events")
                    if let line = page.defaultReminderLine {
                        Text(line).font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 4)
            }
            .pickerStyle(.menu)
            if page.notifies != nil {
                Toggle(isOn: notifies) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Reminders from this calendar")
                        Text(page.notifyLine).font(.subheadline).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private var defaultReminder: Binding<MVCalendarPageModel.DefaultReminder> {
        let id = page.id
        return Binding(
            get: { page.defaultReminder },
            set: { value in Task { report(await manage.setDefaultReminder(id, value)) } })
    }

    private var notifies: Binding<Bool> {
        let id = page.id
        return Binding(
            get: { page.notifies ?? true },
            set: { on in Task { report(await manage.setNotifies(id, on)) } })
    }
}

/// A calendar's page reached as its own screen (`Route.calendarPage`), outside the sheet.
struct CalendarPageScreen: View {
    let calendarId: UUID
    let environment: AppEnvironment
    let connection: AppEnvironment.Connection

    @State private var manage: MVCalendarManageStore

    init(calendarId: UUID, environment: AppEnvironment, connection: AppEnvironment.Connection) {
        self.calendarId = calendarId
        self.environment = environment
        self.connection = connection
        let store = CalendarStoreHolder.shared.store(for: connection, serverURL: environment.backendURL)
        _manage = State(
            initialValue: MVCalendarManageStore(calendarStore: store, backend: CalendarWrites.backend(connection)))
    }

    var body: some View {
        CalendarPageView(manage: manage, calendarId: calendarId, report: report)
            .task {
                await manage.calendarStore.load()
                await manage.load()
            }
            #if DEBUG
                .screenshotReady(route: .calendarPage(calendarId), environment: environment, connection: connection)
            #endif
    }

    /// A refusal names what stays and is closed by the person, never by a timer.
    private func report(_ failure: String?) {
        guard let failure else { return }
        environment.toasts.show(.init(variant: .warning, message: failure, duration: 0))
    }
}
