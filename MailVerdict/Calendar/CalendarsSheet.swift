import MailVerdictKit
import SwiftUI

/// The calendars sheet, from the calendar's "...": every calendar by server with its circle (tap =
/// shown or hidden, on every device), what is special about it, its lock, and (i) for its page;
/// the phone's own Birthdays; then New calendar, the calendars not shown in the list, and the to-do
/// lists that hold no events.
struct CalendarsSheet: View {
    let manage: MVCalendarManageStore
    let report: @MainActor (String?) -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            CalendarsList(manage: manage, report: report)
                .navigationTitle("Calendars")
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }
                    }
                }
                .navigationDestination(for: CalendarsSheetPlace.self) { place in
                    destination(place)
                }
        }
        .task { await manage.load() }
        #if DEBUG
            .onAppear { CalendarAnswerFixtures.sheetShown = true }
        #endif
    }

    @ViewBuilder
    private func destination(_ place: CalendarsSheetPlace) -> some View {
        switch place {
        case .page(let id): CalendarPageView(manage: manage, calendarId: id, report: report)
        case .notShown: CalendarsNotShownList(manage: manage, report: report)
        case .new: NewCalendarForm(manage: manage)
        }
    }
}

/// Where the sheet's own stack goes.
enum CalendarsSheetPlace: Hashable {
    case page(UUID)
    case notShown
    case new
}

private struct CalendarsList: View {
    let manage: MVCalendarManageStore
    let report: @MainActor (String?) -> Void

    var body: some View {
        let sheet = manage.sheet
        List {
            // The calendar servers' own section, with Sync now and the password, is Calendar
            // settings'; here only the line that says a server cannot sync.
            if !sheet.serverErrors.isEmpty { errors(sheet.serverErrors) }
            ForEach(sheet.groups) { group in
                Section(group.title) {
                    ForEach(group.rows) { row in
                        CalendarSheetRow(row: row, isSaving: manage.saving.contains(row.id)) {
                            Task { report(await manage.toggleShown(row.id)) }
                        }
                    }
                }
            }
            Section("On this phone") {
                BirthdaysRow(isShown: sheet.birthdaysShown) { manage.setBirthdaysShown(!sheet.birthdaysShown) }
            }
            footer(sheet)
        }
    }

    private func errors(_ lines: [String]) -> some View {
        Section {
            ForEach(lines, id: \.self) { line in
                Label(line, systemImage: "exclamationmark.octagon")
                    .font(.subheadline)
                    .foregroundStyle(MVPalette.destructive)
            }
        }
    }

    private func footer(_ sheet: MVCalendarsSheet) -> some View {
        Section {
            NavigationLink(value: CalendarsSheetPlace.new) {
                Label("New calendar", systemImage: "plus").foregroundStyle(MVPalette.tint)
            }
            if let line = sheet.notShownLine {
                NavigationLink(value: CalendarsSheetPlace.notShown) {
                    Label(line, systemImage: "nosign")
                }
            }
            if let line = sheet.todoLine {
                Label(line, systemImage: "square.3.layers.3d").foregroundStyle(.secondary)
            }
        }
    }
}

/// One calendar: its circle (filled = shown) as the button that shows or hides it, its name and
/// second line, a lock for read-only, and (i) for its page.
private struct CalendarSheetRow: View {
    let row: MVCalendarsSheet.Row
    let isSaving: Bool
    let toggle: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Button(action: toggle) {
                HStack(spacing: 12) {
                    CalendarCircle(colorHex: row.colorHex, isFilled: row.isShown)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(row.name).foregroundStyle(.primary)
                        if let detail = row.detail {
                            Text(detail).font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                    Spacer(minLength: 8)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(isSaving)
            .accessibilityLabel(row.name)
            .accessibilityValue(row.isShown ? "shown" : "hidden")
            .accessibilityHint(row.isShown ? "Hides its events" : "Shows its events")
            if row.readOnly {
                Image(systemName: "lock").foregroundStyle(.secondary).accessibilityLabel("read-only")
            }
            NavigationLink(value: CalendarsSheetPlace.page(row.id)) {
                Image(systemName: "info.circle").foregroundStyle(MVPalette.tint)
            }
            .fixedSize()
            .accessibilityLabel("About \(row.name)")
        }
    }
}

/// The phone's own Birthdays: shown or hidden on this phone only.
private struct BirthdaysRow: View {
    let isShown: Bool
    let toggle: () -> Void

    var body: some View {
        Button(action: toggle) {
            HStack(spacing: 12) {
                CalendarCircle(colorHex: MVBirthdayCalendar.colorHex, isFilled: isShown)
                VStack(alignment: .leading, spacing: 2) {
                    Text(MVBirthdayCalendar.name).foregroundStyle(.primary)
                    Text("From your contacts, on this phone only").font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(isShown ? "shown" : "hidden")
    }
}

/// Filled with a tick: the calendar's events are drawn. A ring: hidden.
struct CalendarCircle: View {
    let colorHex: String
    let isFilled: Bool

    var body: some View {
        let color = MVPalette.calendarColor(hex: colorHex)
        ZStack {
            if isFilled {
                Circle().fill(color)
                Image(systemName: "checkmark").font(.caption.weight(.bold)).foregroundStyle(.white)
            } else {
                Circle().strokeBorder(color, lineWidth: 2)
            }
        }
        .frame(width: 26, height: 26)
        .frame(minWidth: 44, minHeight: 44)
        .accessibilityHidden(true)
    }
}

/// The calendars taken out of the list, each with the switch that brings it back.
private struct CalendarsNotShownList: View {
    let manage: MVCalendarManageStore
    let report: @MainActor (String?) -> Void

    var body: some View {
        List {
            Section {
                ForEach(manage.sheet.notShown) { row in
                    Toggle(isOn: enabled(row.id)) {
                        Text(row.name)
                    }
                    .disabled(manage.saving.contains(row.id))
                }
            } footer: {
                Text("On puts a calendar back in the list, on every device.")
            }
        }
        .navigationTitle("Not shown")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func enabled(_ id: UUID) -> Binding<Bool> {
        Binding(
            get: { manage.calendarStore.calendar(id)?.isEnabled ?? false },
            set: { on in Task { report(await manage.setEnabled(id, on)) } })
    }
}

/// New calendar: its name, the server it is made on, its colour.
private struct NewCalendarForm: View {
    let manage: MVCalendarManageStore

    @State private var name = ""
    @State private var serverId: UUID?
    @State private var colorHex: String?
    @State private var failure: String?
    @State private var isSaving = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Form {
            Section("Name") {
                TextField("Name", text: $name).submitLabel(.done)
            }
            serverSection
            Section("Colour") {
                CalendarPalette(palette: CalendarPalette.colors, selected: colorHex) { colorHex = $0 }
            }
            if let failure {
                Section { Text(failure).foregroundStyle(MVPalette.destructive) }
            }
        }
        .navigationTitle("New calendar")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Add") { save() }.disabled(!canSave)
            }
        }
        .onAppear {
            if serverId == nil { serverId = manage.serversForNew.first?.id }
        }
    }

    @ViewBuilder
    private var serverSection: some View {
        let servers = manage.serversForNew
        if servers.count > 1 {
            Section("Server") {
                Picker("Server", selection: $serverId) {
                    ForEach(servers) { server in
                        Text(server.name).tag(Optional(server.id))
                    }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            }
        }
    }

    private var canSave: Bool {
        !isSaving && serverId != nil && !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func save() {
        guard let serverId else { return }
        isSaving = true
        Task {
            // A refusal keeps the form and what was typed, with the server's reason under it.
            failure = await manage.create(name: name, serverId: serverId, colorHex: colorHex)
            isSaving = false
            if failure == nil { dismiss() }
        }
    }
}

/// The twelve calendar colours, the selected one ticked.
struct CalendarPalette: View {
    static let colors = MVCalendarPageModel.paletteColors

    let palette: [String]
    let selected: String?
    let pick: (String) -> Void

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 6), spacing: 12) {
            ForEach(palette, id: \.self) { hex in
                swatch(hex)
            }
        }
        .padding(.vertical, 6)
    }

    private func swatch(_ hex: String) -> some View {
        let isSelected = hex.lowercased() == selected?.lowercased()
        return Button {
            pick(hex)
        } label: {
            ZStack {
                Circle().fill(MVPalette.calendarColor(hex: hex))
                if isSelected {
                    Image(systemName: "checkmark").font(.body.weight(.bold)).foregroundStyle(.white)
                }
            }
            .frame(width: 40, height: 40)
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Colour \(hex)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
