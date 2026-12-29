import MailVerdictKit
import SwiftUI
import UIKit

/// How an event form closed.
enum EventFormOutcome {
    case saved(MVEventFormStore.Outcome)
    /// Closed with nothing changed.
    case cancelled
    /// Closed by Discard: what was typed is thrown away.
    case discarded
}

/// The toast after a form's save: its message, and for a new event Undo while nobody was mailed,
/// for the same time as the quick sheet's.
@MainActor
enum EventFormToast {
    static func show(_ outcome: MVEventFormStore.Outcome, calendarStore: MVCalendarStore, toasts: MVToastStore) {
        guard outcome.canUndo else {
            toasts.show(MVToast(variant: .success, message: outcome.message))
            return
        }
        let undo: @Sendable () -> Void = {
            Task { @MainActor in
                if let failure = await MVEventFormStore.undo(outcome, in: calendarStore) {
                    toasts.show(MVToast(variant: .error, message: failure, duration: 0))
                }
            }
        }
        toasts.show(
            MVToast(
                variant: .success, message: outcome.message, duration: MVToast.undoSeconds,
                actionTitle: "Undo", action: undo))
    }
}

/// The full event form, as a full-height sheet with Cancel and Save: title, all-day, Starts and
/// Ends, Repeat, Calendar, Place, Guests, reminders, Show as and Notes. Closing it with changes
/// asks first, a swipe down included; what was typed is kept as a draft through the app being
/// closed. Every rule lives in `MVEventFormStore`; this view draws it and hands every change back.
struct EventFormScreen: View {
    let connection: AppEnvironment.Connection
    /// Opened by the quick sheet's More: Discard throws the sheet's line away too, and says so.
    let fromQuickSheet: Bool
    let onFinish: (EventFormOutcome) -> Void

    @State private var store: MVEventFormStore
    @State private var askDiscard = false
    @State private var customReminder = false
    @State private var repeatOpen = false
    /// Which of Starts' and Ends' wheels shows under its row.
    @State private var openPicker: WhenPicker?
    @FocusState private var titleFocused: Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase

    init(
        request: EventFormRequest, connection: AppEnvironment.Connection, serverURL: String,
        fromQuickSheet: Bool = false, onFinish: @escaping (EventFormOutcome) -> Void
    ) {
        self.connection = connection
        self.fromQuickSheet = fromQuickSheet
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
                    close(.discarded)
                }
            }
            Button("Keep editing", role: .cancel) {}
        } message: {
            Text(fromQuickSheet ? MVQuickEventStore.formDiscardText : MVQuickEventStore.discardText)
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
        ScrollViewReader { proxy in
            formSections
                #if DEBUG
                    .onChange(of: CalendarEditing.shared.formScrollsToReminders, initial: true) { _, scroll in
                        if scroll {
                            CalendarEditing.shared.formScrollsToReminders = false
                            proxy.scrollTo(Self.remindersId, anchor: .center)
                        }
                    }
                #endif
        }
    }

    private static let remindersId = "reminders"

    private var formSections: some View {
        Form {
            notices
            Section {
                TextField("Title", text: titleBinding, axis: .vertical)
                    .font(.title3.weight(.semibold))
                    .focused($titleFocused)
                    .submitLabel(.done)
                    .accessibilityLabel("Title")
            }
            whenSection
            whereSection
            remindersSection
            Section {
                Picker(selection: freeBinding) {
                    Text("Busy").tag(false)
                    Text("Free").tag(true)
                } label: {
                    rowLabel("Show as", symbol: "briefcase")
                }
            }
            Section {
                TextField("Notes", text: notesBinding, axis: .vertical)
                    .lineLimit(3...)
                    .accessibilityLabel("Notes")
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
            .onChange(of: CalendarEditing.shared.formOpensStartTime) { _, open in
                if open {
                    CalendarEditing.shared.formOpensStartTime = false
                    openPicker = .startTime
                }
            }
        #endif
    }

    /// Every row's symbol in one quiet colour: the symbols tell the rows apart, colour is kept
    /// for what carries meaning.
    private func rowLabel(_ title: String, symbol: String) -> some View {
        Label {
            Text(title)
        } icon: {
            Image(systemName: symbol).foregroundStyle(.secondary)
        }
    }

    /// The restored draft and an earlier one waiting, above everything else so they are read
    /// before the fields. Discard has Undo in the bottom line.
    @ViewBuilder
    private var notices: some View {
        if let line = store.restoredLine {
            Section {
                noticeRow(line, action: "Discard") { store.discardRestored() }
            }
        }
        if let title = store.earlierDraftTitle {
            Section {
                noticeRow(
                    "Earlier draft: \(title)", action: "Use", perform: { Task { await store.useEarlierDraft() } },
                    dismiss: { Task { await store.dismissEarlierDraft() } })
            }
        } else if store.dismissedEarlier != nil {
            Section {
                noticeRow("Earlier draft removed", action: "Undo") { Task { await store.undoDismissEarlier() } }
            }
        }
    }

    /// A notice with its action and, for an earlier draft, the x that puts it away, as the quick
    /// sheet's line has.
    private func noticeRow(
        _ text: String, action: String, perform: @escaping () -> Void, dismiss: (() -> Void)? = nil
    ) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Label(text, systemImage: "arrow.uturn.backward.circle").font(.subheadline)
            Spacer(minLength: 8)
            Button(action, action: perform)
                .font(.subheadline.weight(.semibold))
                .buttonStyle(.borderless)
            if let dismiss {
                Button(action: dismiss) {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Remove earlier draft")
            }
        }
    }

    /// At the bottom, under the fields wherever the form is scrolled: why the last save did not go
    /// through, why Save is off, and Undo for a line just removed. It never pushes the fields
    /// around: it sits below them, over the keyboard when one is up.
    @ViewBuilder
    private var footer: some View {
        if let removal = store.removal {
            footerLine(
                removal.message, symbol: Self.symbol(for: removal.item), tint: .secondary,
                action: ("Undo", { store.undoRemoval() }))
        } else if let failure = store.saveFailure {
            footerLine(failure, symbol: "exclamationmark.triangle", tint: MVPalette.destructive, action: nil)
        } else if let reason = store.saveBlockReason,
            reason != "Add a title" || !store.form.title.isEmpty || !store.isNew
        {
            footerLine("Cannot save yet: \(reason)", symbol: "info.circle", tint: .secondary, action: nil)
        }
    }

    private static func symbol(for item: MVEventFormStore.Removal.Item) -> String {
        switch item {
        case .reminder, .guest: return "trash"
        case .restoredDraft: return "arrow.uturn.backward.circle"
        case .reminders: return "bell"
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
            // The words toggle it as the switch does: the whole row is the control.
            Toggle(isOn: allDayBinding) {
                rowLabel("All day", symbol: "clock")
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .onTapGesture { allDayBinding.wrappedValue.toggle() }
            }
            startsRow
            if openPicker == .startDay || openPicker == .startTime { wheel }
            endsRow
            if openPicker == .endDay || openPicker == .endTime { wheel }
            if let zone = store.otherZoneName {
                LabeledContent("Time zone") {
                    Text("Times shown here are yours; the event keeps \(zone)'s")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.trailing)
                }
            }
            repeatRow
        }
    }

    /// The chevron stands at the row's end, as on the Calendar row below it, also where large text
    /// puts the value under the label.
    private var repeatRow: some View {
        Button {
            repeatOpen = true
        } label: {
            HStack(spacing: 6) {
                LabeledContent {
                    Text(store.form.repeatText(timeZone: clock.timeZone)).lineLimit(2)
                } label: {
                    rowLabel("Repeat", symbol: "repeat")
                }
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var startsRow: some View {
        let text = store.whenText
        return whenRow("Starts", day: text.startDay, time: text.startTime, dayPicker: .startDay, timePicker: .startTime)
    }

    private var endsRow: some View {
        let text = store.whenText
        return VStack(alignment: .trailing, spacing: 4) {
            whenRow("Ends", day: text.endDay, time: text.endTime, dayPicker: .endDay, timePicker: .endTime)
            if store.form.endsBeforeStart {
                Text("Ends before it starts")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(MVPalette.destructive)
            }
        }
    }

    /// "Starts", then its day and its time, each a chip that opens its wheel under the row. When
    /// the chips do not fit beside the word (large text), they go under it. Starts and Ends decide
    /// this once for both: each row tries to fit the wider of the two pairs (`widest`, laid out
    /// hidden under its own), so one card never has one row beside and one under.
    private func whenRow(
        _ label: String, day: String, time: String?, dayPicker: WhenPicker, timePicker: WhenPicker
    ) -> some View {
        let text = store.whenText
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                // As wide as the longer of the two words, which the decision is made by as well.
                ZStack(alignment: .leading) {
                    Text("Starts").hidden().accessibilityHidden(true)
                    Text(label)
                }
                .padding(.leading, 40)
                Spacer(minLength: 8)
                ZStack(alignment: .trailing) {
                    widest(text)
                    whenChips(day: day, time: time, dayPicker: dayPicker, timePicker: timePicker)
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                Text(label).padding(.leading, 40)
                whenChips(day: day, time: time, dayPicker: dayPicker, timePicker: timePicker)
                    .padding(.leading, 40)
            }
        }
    }

    /// Both rows' chips, invisible, for the width the decision is made by.
    private func widest(_ text: MVEventFormStore.WhenText) -> some View {
        ZStack {
            whenChips(day: text.startDay, time: text.startTime, dayPicker: .startDay, timePicker: .startTime)
            whenChips(day: text.endDay, time: text.endTime, dayPicker: .endDay, timePicker: .endTime)
        }
        .hidden()
        .accessibilityHidden(true)
    }

    private func whenChips(day: String, time: String?, dayPicker: WhenPicker, timePicker: WhenPicker) -> some View {
        HStack(spacing: 8) {
            whenChip(day, picker: dayPicker)
            if let time { whenChip(time, picker: timePicker) }
        }
    }

    private func whenChip(_ text: String, picker: WhenPicker) -> some View {
        let isOpen = openPicker == picker
        return Button {
            // A wheel never opens under the keyboard: whichever field was typing in lets go first.
            if !isOpen {
                titleFocused = false
                UIApplication.shared.sendAction(
                    #selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
            }
            withAnimation(.snappy) { openPicker = isOpen ? nil : picker }
        } label: {
            Text(text)
                .monospacedDigit()
                .foregroundStyle(isOpen ? MVPalette.tint : Color.primary)
                .padding(.horizontal, 12)
                .frame(minHeight: 36)
                .background(
                    isOpen ? MVPalette.tint.opacity(0.14) : Color(uiColor: .tertiarySystemFill), in: Capsule())
        }
        .buttonStyle(.borderless)
        .accessibilityAddTraits(isOpen ? .isSelected : [])
    }

    /// The open chip's wheel, full width under its row.
    @ViewBuilder
    private var wheel: some View {
        if let openPicker {
            let form = store.form
            let starts = openPicker == .startDay || openPicker == .startTime
            CalendarDatePicker(
                day: starts ? form.startDay : form.endDay, minute: starts ? form.startMinute : form.endMinute,
                mode: openPicker == .startDay || openPicker == .endDay ? .date : .time, style: .wheels,
                timeZone: clock.timeZone
            ) { day, minute in
                pick(openPicker, day: day, minute: minute)
            }
            .frame(maxWidth: .infinity)
            // A day wheel and a time wheel are different pickers, not one picker changing mode.
            .id(openPicker)
        }
    }

    private func pick(_ picker: WhenPicker, day: MVCalendarDay, minute: Int) {
        switch picker {
        case .startDay: store.update { $0.setStart(day: day, minute: $0.startMinute) }
        case .startTime: store.update { $0.setStart(day: $0.startDay, minute: minute) }
        case .endDay: store.update { $0.setEnd(day: day, minute: $0.endMinute) }
        case .endTime: store.update { $0.setEnd(day: $0.endDay, minute: minute) }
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
            // A label like the rows around it, so its symbol, its words and the separator under
            // it line up with theirs.
            Label {
                TextField("Place", text: placeBinding, axis: .vertical)
                    .submitLabel(.done)
                    .accessibilityLabel("Place")
            } icon: {
                Image(systemName: "mappin").foregroundStyle(.secondary)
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
            rowLabel("Calendar", symbol: "calendar")
        }
    }

    @ViewBuilder
    private var guestsRow: some View {
        if let reason = store.guestsBlockReason, store.form.guests.isEmpty {
            VStack(alignment: .leading, spacing: 2) {
                rowLabel("Guests", symbol: "person.2").foregroundStyle(.secondary)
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
                    rowLabel("Guests", symbol: "person.2")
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
                        Image(systemName: "minus.circle.fill").foregroundStyle(MVPalette.destructive)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Remove reminder")
                }
            }
            // One row's identity, never the Section's: an id on a Section reaches each of its rows.
            addReminderMenu.id(Self.remindersId)
        } header: {
            Text("Reminders")
        } footer: {
            reminderLine
        }
    }

    /// What keeps the reminders from showing on this phone, said under them.
    @ViewBuilder
    private var reminderLine: some View {
        if let line = store.reminderLine(ReminderObstacleSource.current) {
            ReminderObstacleLine(line: line).padding(.top, 4)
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

    /// Return in the title or the place confirms it: the line break is left out and the
    /// keyboard goes.
    private var titleBinding: Binding<String> {
        Binding(
            get: { store.form.title },
            set: { value in
                if store.setTitle(value) { hideKeyboard() }
            })
    }

    private var placeBinding: Binding<String> {
        Binding(
            get: { store.form.place },
            set: { value in
                if store.setPlace(value) { hideKeyboard() }
            })
    }

    private var notesBinding: Binding<String> {
        Binding(get: { store.form.notes }, set: { value in store.update { $0.notes = value } })
    }

    private var allDayBinding: Binding<Bool> {
        Binding(
            get: { store.form.allDay },
            set: { value in
                store.setAllDay(value)
                if value, openPicker == .startTime || openPicker == .endTime { openPicker = nil }
            })
    }

    private var freeBinding: Binding<Bool> {
        Binding(get: { store.form.free }, set: { value in store.update { $0.free = value } })
    }
}

/// Which of Starts' and Ends' wheels is open.
private enum WhenPicker: Hashable {
    case startDay, startTime, endDay, endTime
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
