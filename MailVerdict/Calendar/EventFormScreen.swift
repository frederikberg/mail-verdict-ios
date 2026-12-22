import MailVerdictKit
import SwiftUI
import UIKit

/// How an event form closed.
enum EventFormOutcome {
    case saved(MVEventFormStore.Outcome)
    case cancelled
}

/// The full event form, as a full-height sheet with Cancel and Save: title, all-day, Starts and
/// Ends, Repeat, Calendar, Place, Guests, reminders, Show as and Notes. Closing it with changes
/// asks first, a swipe down included; what was typed is kept as a draft through the app being
/// closed. Every rule lives in `MVEventFormStore`; this view draws it and hands every change back.
struct EventFormScreen: View {
    let connection: AppEnvironment.Connection
    let onFinish: (EventFormOutcome) -> Void

    @State private var store: MVEventFormStore
    @State private var askDiscard = false
    @State private var customReminder = false
    @State private var repeatOpen = false
    @FocusState private var titleFocused: Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase

    init(
        request: EventFormRequest, connection: AppEnvironment.Connection, serverURL: String,
        onFinish: @escaping (EventFormOutcome) -> Void
    ) {
        self.connection = connection
        self.onFinish = onFinish
        let holder = CalendarStoreHolder.shared
        let calendarStore = holder.store(for: connection, serverURL: serverURL)
        _store = State(
            initialValue: MVEventFormStore(
                mode: request.mode, calendarStore: calendarStore, drafts: holder.drafts, now: holder.clock))
    }

    private var clock: MVCalendarClock { MVCalendarClock.current() }

    var body: some View {
        NavigationStack {
            content
                .navigationTitle(store.title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { toolbar }
        }
        .interactiveDismissDisabled(store.isDirty)
        .background(DismissAttemptObserver { attemptClose() })
        .confirmationDialog("Discard changes?", isPresented: $askDiscard, titleVisibility: .visible) {
            Button("Discard", role: .destructive) {
                Task {
                    await store.discard()
                    close(.cancelled)
                }
            }
            Button("Keep editing", role: .cancel) {}
        }
        .sheet(isPresented: questionShown) { questionSheet }
        .sheet(isPresented: $customReminder) { customReminderSheet }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { Task { await store.flushDraft() } }
        }
        .onDisappear { Task { await store.flushDraft() } }
        #if DEBUG
            .onChange(of: debugKey, initial: true) { _, _ in CalendarEditDebugState.shared.record(nil) }
        #endif
        .task {
            #if DEBUG
                CalendarEditing.shared.activeFormStore = store
            #endif
            if !store.isOpen {
                await store.open()
                if store.isNew, store.form.title.isEmpty { titleFocused = true }
            }
        }
    }

    // MARK: - Frame

    @ViewBuilder
    private var content: some View {
        if let failure = store.openFailure {
            ContentUnavailableView(failure, systemImage: "calendar.badge.exclamationmark")
        } else if !store.isOpen {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            form
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            Button("Cancel") { attemptClose() }
        }
        ToolbarItem(placement: .confirmationAction) {
            Button("Save") { Task { await save() } }
                .buttonStyle(.borderedProminent)
                .disabled(!store.canSave)
                .accessibilityHint(store.saveBlockReason ?? "")
        }
        ToolbarItemGroup(placement: .keyboard) {
            Spacer()
            Button {
                hideKeyboard()
            } label: {
                Label("Hide", systemImage: "keyboard.chevron.compact.down")
            }
        }
    }

    private func hideKeyboard() {
        titleFocused = false
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }

    private func attemptClose() {
        if store.isDirty {
            askDiscard = true
        } else {
            Task {
                await store.discard()
                close(.cancelled)
            }
        }
    }

    private func close(_ outcome: EventFormOutcome) {
        onFinish(outcome)
        dismiss()
    }

    private func save() async {
        hideKeyboard()
        if let outcome = await store.save() { close(.saved(outcome)) }
    }

    // MARK: - The question

    private var questionShown: Binding<Bool> {
        Binding(get: { store.question != nil }, set: { if !$0 { store.cancelQuestion() } })
    }

    @ViewBuilder
    private var questionSheet: some View {
        if let question = store.question {
            EventQuestionSheet(
                question: question,
                onConfirm: { mail, whole in
                    Task {
                        if let outcome = await store.answer(mail: mail, wholeSeries: whole) { close(.saved(outcome)) }
                    }
                },
                onCancel: { store.cancelQuestion() })
        }
    }

    // MARK: - The form

    private var form: some View {
        Form {
            notices
            Section {
                TextField("Title", text: titleBinding, axis: .vertical)
                    .font(.title3.weight(.semibold))
                    .focused($titleFocused)
            }
            whenSection
            whereSection
            remindersSection
            Section {
                Picker(selection: freeBinding) {
                    Text("Busy").tag(false)
                    Text("Free").tag(true)
                } label: {
                    Label("Show as", systemImage: "briefcase")
                }
            }
            Section {
                TextField("Notes", text: notesBinding, axis: .vertical)
                    .lineLimit(3...)
            } header: {
                Text("Notes")
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .contentMargins(.top, 4, for: .scrollContent)
        .safeAreaInset(edge: .bottom, spacing: 0) { footer }
        .navigationDestination(isPresented: $repeatOpen) { EventRepeatScreen(store: store) }
        #if DEBUG
            .onChange(of: CalendarEditing.shared.formShowsRepeat) { _, show in
                if show {
                    CalendarEditing.shared.formShowsRepeat = false
                    repeatOpen = true
                }
            }
        #endif
    }

    /// The restored draft, above everything else so it is read before the fields.
    @ViewBuilder
    private var notices: some View {
        if let line = store.restoredLine {
            Section {
                HStack(alignment: .firstTextBaseline) {
                    Label(line, systemImage: "arrow.uturn.backward.circle").font(.subheadline)
                    Spacer(minLength: 8)
                    Button("Discard") { Task { await store.discardRestored() } }
                        .font(.subheadline.weight(.semibold))
                        .buttonStyle(.borderless)
                }
            }
        }
    }

    /// At the bottom, under the fields wherever the form is scrolled: why the last save did not go
    /// through, why Save is off, and Undo for a line just removed. It never pushes the fields
    /// around: it sits below them, over the keyboard when one is up.
    @ViewBuilder
    private var footer: some View {
        if let removal = store.removal {
            footerLine(removal.message, symbol: "trash", tint: .secondary, action: ("Undo", { store.undoRemoval() }))
        } else if let failure = store.saveFailure {
            footerLine(failure, symbol: "exclamationmark.triangle", tint: MVPalette.destructive, action: nil)
        } else if let reason = store.saveBlockReason,
            reason != "Add a title" || !store.form.title.isEmpty || !store.isNew
        {
            footerLine("Save is off: \(reason)", symbol: "info.circle", tint: .secondary, action: nil)
        }
    }

    private func footerLine(_ text: String, symbol: String, tint: Color, action: (String, () -> Void)?) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: symbol).foregroundStyle(tint)
            Text(text).font(.subheadline).foregroundStyle(tint == .secondary ? Color.primary : tint)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            if let action {
                Button(action.0, action: action.1)
                    .font(.subheadline.weight(.semibold))
                    .frame(minHeight: 44)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity)
        .background(.bar)
    }

    // MARK: - When

    private var whenSection: some View {
        Section {
            Toggle(isOn: allDayBinding) {
                Label("All day", systemImage: "clock")
            }
            startsRow
            endsRow
            if let zone = store.otherZoneName {
                LabeledContent("Time zone") {
                    Text("Times shown here are yours; the event keeps \(zone)'s")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.trailing)
                }
            }
            Button {
                repeatOpen = true
            } label: {
                LabeledContent {
                    HStack(spacing: 6) {
                        Text(store.form.repeatText(timeZone: clock.timeZone)).lineLimit(2)
                        Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                    }
                } label: {
                    Label("Repeat", systemImage: "repeat")
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    private var startsRow: some View {
        let form = store.form
        return HStack {
            Text("Starts").padding(.leading, 40)
            Spacer(minLength: 8)
            CalendarDatePicker(
                day: form.startDay, minute: form.startMinute, mode: .date, style: .compact, timeZone: clock.timeZone
            ) { day, _ in
                store.update { $0.setStart(day: day, minute: $0.startMinute) }
            }
            .fixedSize()
            if !form.allDay {
                CalendarDatePicker(
                    day: form.startDay, minute: form.startMinute, mode: .time, style: .compact,
                    timeZone: clock.timeZone
                ) { _, minute in
                    store.update { $0.setStart(day: $0.startDay, minute: minute) }
                }
                .fixedSize()
            }
        }
    }

    private var endsRow: some View {
        let form = store.form
        return VStack(alignment: .trailing, spacing: 4) {
            HStack {
                Text("Ends").padding(.leading, 40)
                Spacer(minLength: 8)
                CalendarDatePicker(
                    day: form.endDay, minute: form.endMinute, mode: .date, style: .compact, timeZone: clock.timeZone
                ) { day, _ in
                    store.update { $0.setEnd(day: day, minute: $0.endMinute) }
                }
                .fixedSize()
                if !form.allDay {
                    CalendarDatePicker(
                        day: form.endDay, minute: form.endMinute, mode: .time, style: .compact,
                        timeZone: clock.timeZone
                    ) { _, minute in
                        store.update { $0.setEnd(day: $0.endDay, minute: minute) }
                    }
                    .fixedSize()
                }
            }
            if form.endsBeforeStart {
                Text("Ends before it starts")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(MVPalette.destructive)
            }
        }
    }

    // MARK: - Calendar, place, guests

    private var whereSection: some View {
        Section {
            NavigationLink {
                EventCalendarChoice(store: store)
            } label: {
                calendarLabel
            }
            HStack {
                Image(systemName: "mappin").foregroundStyle(.secondary).frame(width: 28)
                TextField("Place", text: placeBinding)
            }
            guestsRow
        }
    }

    private var calendarLabel: some View {
        LabeledContent {
            if let calendar = store.calendar(store.form.calendarId) {
                HStack(spacing: 6) {
                    Circle().fill(MVPalette.calendarColor(hex: CalendarColor.resolve(calendar))).frame(
                        width: 9, height: 9)
                    Text(calendar.displayName)
                }
            } else {
                Text("None")
            }
        } label: {
            Label("Calendar", systemImage: "calendar")
        }
    }

    @ViewBuilder
    private var guestsRow: some View {
        if let reason = store.guestsBlockReason, store.form.guests.isEmpty {
            VStack(alignment: .leading, spacing: 2) {
                Label("Guests", systemImage: "person.2").foregroundStyle(.secondary)
                Text(reason).font(.footnote).foregroundStyle(.secondary).padding(.leading, 40)
            }
        } else {
            NavigationLink {
                EventGuestPicker(
                    guests: store.form.guests, from: store.invitationsFrom,
                    calendarName: store.calendar(store.form.calendarId)?.displayName, connection: connection
                ) { guests in
                    store.update { $0.guests = guests }
                }
            } label: {
                LabeledContent {
                    Text(guestsText)
                } label: {
                    Label("Guests", systemImage: "person.2")
                }
            }
        }
    }

    private var guestsText: String {
        let count = store.form.guests.count
        if count == 0 { return "None" }
        return count == 1 ? store.form.guests[0].shown : "\(count) guests"
    }

    // MARK: - Reminders

    private var remindersSection: some View {
        let form = store.form
        let today = MVWallClock(Date(), in: clock.timeZone).day
        return Section {
            ForEach(Array(form.reminders.enumerated()), id: \.offset) { index, reminder in
                HStack {
                    Image(systemName: "bell").foregroundStyle(.secondary).frame(width: 28).opacity(index == 0 ? 1 : 0)
                    Text(MVReminderPresets.text(reminder, allDay: form.allDay, clock: clock, today: today))
                    Spacer(minLength: 8)
                    Button {
                        store.removeReminder(at: index)
                    } label: {
                        Image(systemName: "minus.circle").foregroundStyle(.secondary)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Remove reminder")
                }
            }
            addReminderMenu
        } header: {
            Text("Reminders")
        }
    }

    private var addReminderMenu: some View {
        let form = store.form
        return Menu {
            ForEach(store.reminderPresets, id: \.self) { offset in
                Button(MVReminderPresets.text(offsetMinutes: offset, allDay: form.allDay, clock: clock)) {
                    store.update { form in
                        let reminder = MVEventForm.Reminder(offsetMinutes: offset)
                        if !form.reminders.contains(reminder) { form.reminders.append(reminder) }
                    }
                }
            }
            Button("Custom…") { customReminder = true }
        } label: {
            Text("Add reminder").padding(.leading, 40)
        }
    }

    private var customReminderSheet: some View {
        EventCustomReminderSheet(allDay: store.form.allDay, clock: clock) { offset in
            store.update { form in
                let reminder = MVEventForm.Reminder(offsetMinutes: offset)
                if !form.reminders.contains(reminder) { form.reminders.append(reminder) }
            }
            customReminder = false
        }
    }

    #if DEBUG
        /// What `/calendar/edit/state` reports of the form, joined so one change records it.
        private var debugKey: String {
            [
                store.form.title, store.saveBlockReason ?? "", store.saveFailure ?? "", store.question?.title ?? "",
                store.restoredLine ?? "", String(store.isOpen),
            ].joined(separator: "|")
        }
    #endif

    // MARK: - Bindings

    private var titleBinding: Binding<String> {
        Binding(get: { store.form.title }, set: { value in store.update { $0.title = value } })
    }

    private var placeBinding: Binding<String> {
        Binding(get: { store.form.place }, set: { value in store.update { $0.place = value } })
    }

    private var notesBinding: Binding<String> {
        Binding(get: { store.form.notes }, set: { value in store.update { $0.notes = value } })
    }

    private var allDayBinding: Binding<Bool> {
        Binding(get: { store.form.allDay }, set: { value in store.setAllDay(value) })
    }

    private var freeBinding: Binding<Bool> {
        Binding(get: { store.form.free }, set: { value in store.update { $0.free = value } })
    }
}

/// The calendars an event can be in, the current one ticked.
private struct EventCalendarChoice: View {
    let store: MVEventFormStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List(store.calendarChoices) { calendar in
            Button {
                store.setCalendar(calendar.id)
                dismiss()
            } label: {
                row(calendar)
            }
            .buttonStyle(.plain)
        }
        .navigationTitle("Calendar")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func row(_ calendar: MVCalendar) -> some View {
        HStack(spacing: 10) {
            Circle().fill(MVPalette.calendarColor(hex: CalendarColor.resolve(calendar))).frame(width: 12, height: 12)
            VStack(alignment: .leading, spacing: 2) {
                Text(calendar.displayName)
                Text(calendar.davAccountName).font(.footnote).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            if calendar.id == store.form.calendarId {
                Image(systemName: "checkmark").foregroundStyle(MVPalette.tint)
            }
        }
        .contentShape(Rectangle())
    }
}

/// A reminder the presets do not have: a number and a unit before the start, or for an all-day
/// event a number of days before at a time.
private struct EventCustomReminderSheet: View {
    let allDay: Bool
    let clock: MVCalendarClock
    let done: (Int) -> Void

    @State private var amount = 1
    @State private var unit = 60
    @State private var minute = 9 * 60
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Stepper(value: $amount, in: 0...99) {
                    Text(allDay ? "\(amount) days before" : "\(amount)")
                }
                if allDay {
                    CalendarDatePicker(
                        day: MVCalendarDay(year: 2026, month: 1, day: 1), minute: minute, mode: .time, style: .compact,
                        timeZone: clock.timeZone
                    ) { _, value in
                        minute = value
                    }
                } else {
                    Picker("Unit", selection: $unit) {
                        Text("minutes before").tag(1)
                        Text("hours before").tag(60)
                        Text("days before").tag(1440)
                        Text("weeks before").tag(10080)
                    }
                }
            }
            .navigationTitle("Custom reminder")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") { done(offset) }
                }
            }
        }
        .presentationDetents([.medium])
    }

    private var offset: Int {
        allDay
            ? MVReminderPresets.customAllDay(daysBefore: amount, minute: minute)
            : MVReminderPresets.custom(amount: amount, unitMinutes: unit)
    }
}
