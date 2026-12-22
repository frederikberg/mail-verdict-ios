import MailVerdictKit
import SwiftUI

/// The answer bar at the bottom of an invitation: whom the answer goes out as, This event or the
/// whole series for an occurrence, the three answers with the current one filled, and under them
/// what became of the reply.
struct EventAnswerBar: View {
    let bar: MVEventPage.AnswerBar
    let status: MVAnswerStatus?
    let isBusy: Bool
    @Binding var wholeSeries: Bool
    let answer: (RespondRequest.Reply) -> Void
    let sendAgain: () -> Void

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            header
            answers.disabled(isBusy)
            if let status { EventAnswerStatusLine(status: status, sendAgain: sendAgain) }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.bar)
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
    }

    /// The address and the series switch side by side while both fit, else one above the other.
    private var header: some View {
        ViewThatFits(in: .horizontal) {
            HStack {
                addressLine
                Spacer(minLength: 8)
                seriesSwitch
            }
            VStack(alignment: .leading, spacing: 6) {
                addressLine
                seriesSwitch
            }
        }
    }

    private var addressLine: some View {
        Text("Answer as \(bar.address)")
            .font(.footnote)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private var seriesSwitch: some View {
        if bar.offersSeriesChoice {
            Picker("Answer for", selection: $wholeSeries) {
                Text("This event").tag(false)
                Text("Whole series").tag(true)
            }
            .pickerStyle(.segmented)
            .fixedSize()
        }
    }

    /// Three across while every word fits, else one under the other: never "Tentati…". At the
    /// accessibility text sizes one Answer button that opens the three, so the bar leaves the
    /// page its room.
    @ViewBuilder
    private var answers: some View {
        if typeSize.isAccessibilitySize {
            Menu {
                menuItem(.accepted, "Accept")
                menuItem(.tentative, "Tentative")
                menuItem(.declined, "Decline")
            } label: {
                Label(currentTitle, systemImage: "chevron.up.chevron.down").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
        } else {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { buttons }
                VStack(spacing: 8) { buttons }
            }
        }
    }

    private var currentTitle: String {
        switch bar.current {
        case .accepted: return "Accepted"
        case .tentative: return "Tentative"
        case .declined: return "Declined"
        case nil: return "Answer…"
        }
    }

    @ViewBuilder
    private func menuItem(_ reply: RespondRequest.Reply, _ title: String) -> some View {
        if bar.current == reply {
            Button(title, systemImage: "checkmark") { answer(reply) }
        } else {
            Button(title) { answer(reply) }
        }
    }

    @ViewBuilder
    private var buttons: some View {
        button(.accepted, "Accept", "checkmark", MVPalette.calendarAccepted)
        button(.tentative, "Tentative", "questionmark.circle", MVPalette.calendarWaits)
        button(.declined, "Decline", "xmark", MVPalette.destructive)
    }

    @ViewBuilder
    private func button(_ reply: RespondRequest.Reply, _ title: String, _ symbol: String, _ color: Color) -> some View {
        let label = Label(title, systemImage: symbol).fixedSize().frame(maxWidth: .infinity)
        if bar.current == reply {
            Button {
                answer(reply)
            } label: {
                label
            }
            .buttonStyle(.borderedProminent).tint(color)
            .accessibilityAddTraits(.isSelected)
        } else {
            Button {
                answer(reply)
            } label: {
                label
            }
            .buttonStyle(.bordered).tint(color)
        }
    }
}

/// "Reply sent 14:03", "Sending…", or the amber "Reply not sent" with Send again.
private struct EventAnswerStatusLine: View {
    let status: MVAnswerStatus
    let sendAgain: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            if status.tone == .waits {
                Image(systemName: "exclamationmark.triangle").foregroundStyle(MVPalette.calendarWaits)
            }
            Text(status.text)
                .font(.footnote.weight(status.tone == .waits ? .semibold : .regular))
                .foregroundStyle(status.tone == .waits ? MVPalette.calendarWaits : .secondary)
            Spacer(minLength: 0)
            if status.offersSendAgain {
                Button(action: sendAgain) {
                    Text("Send again").font(.footnote.weight(.semibold)).frame(minHeight: 44)
                }
                .buttonStyle(.plain)
                .foregroundStyle(MVPalette.tint)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// The reply confirmation for an answer given on the event's page: what the reply does before it
/// goes out. The mail card's confirmation shows the mail itself; this one adds what an answer
/// from the calendar decides: which events, what it overlaps, the reminder, and the invitation
/// mail.
struct EventReplyConfirmationSheet: View {
    let model: MVReplyConfirmationModel
    /// The note, the reminder chosen, whether the organizer is told, whether the mail is marked read.
    let onAnswer: (String, MVReplyConfirmationModel.ReminderChoice?, Bool, Bool) -> Void

    @State private var note = ""
    @State private var reminderIndex: Int
    @State private var markRead = true
    @Environment(\.dismiss) private var dismiss

    init(
        model: MVReplyConfirmationModel,
        onAnswer: @escaping (String, MVReplyConfirmationModel.ReminderChoice?, Bool, Bool) -> Void
    ) {
        self.model = model
        self.onAnswer = onAnswer
        let initial = model.reminderOptions.firstIndex { $0.choice == model.reminder } ?? 0
        _reminderIndex = State(initialValue: initial)
    }

    var body: some View {
        NavigationStack {
            Form {
                leadSection
                detailsSection
                if model.offersMarkRead {
                    Section {
                        Toggle("Mark the invitation mail as read", isOn: $markRead)
                    }
                }
                actionsSection
            }
            .navigationTitle(model.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
        .presentationDetents([.large])
        #if DEBUG
            .onAppear { CalendarAnswerFixtures.sheetShown = true }
        #endif
    }

    private var leadSection: some View {
        Section {
            Text(model.lead).font(.subheadline).foregroundStyle(.secondary)
            if let overlap = model.overlap {
                Label(overlap, systemImage: "exclamationmark.triangle")
                    .font(.subheadline)
                    .foregroundStyle(MVPalette.calendarWaits)
                    .listRowBackground(MVPalette.calendarWaits.opacity(0.12))
            }
        }
    }

    private var detailsSection: some View {
        Section {
            LabeledContent("To · from") {
                Text("\(model.recipient) · \(model.fromAddress)").multilineTextAlignment(.trailing)
            }
            if let appliesTo = model.appliesTo {
                LabeledContent("Applies to", value: appliesTo)
            }
            if !model.reminderOptions.isEmpty {
                Picker("Reminder for you", selection: $reminderIndex) {
                    ForEach(Array(model.reminderOptions.enumerated()), id: \.offset) { index, option in
                        Text(option.title).tag(index)
                    }
                }
                .pickerStyle(.menu)
            }
            TextField(model.notePlaceholder, text: $note, axis: .vertical).lineLimit(1...6)
        }
    }

    private var actionsSection: some View {
        Section {
            Button {
                finish(sendReply: true)
            } label: {
                Label(model.sendTitle, systemImage: "paperplane").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .listRowBackground(Color.clear)
            Button {
                finish(sendReply: false)
            } label: {
                Text(model.silentTitle).frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .listRowBackground(Color.clear)
        }
    }

    private var chosenReminder: MVReplyConfirmationModel.ReminderChoice? {
        guard model.reminderOptions.indices.contains(reminderIndex) else { return nil }
        return model.reminderOptions[reminderIndex].choice
    }

    private func finish(sendReply: Bool) {
        onAnswer(note, chosenReminder, sendReply, model.offersMarkRead && markRead)
        dismiss()
    }
}

/// The reminders' Change list: this event's reminders, each with a minus, and Add reminder with
/// the presets that fit the event. Done saves at once, without the form and without mailing
/// anyone.
struct EventRemindersSheet: View {
    let initial: [EventReminder]
    let allDay: Bool
    let wholeSeries: Bool
    /// The words for one reminder, as the page says them.
    let words: (EventReminder) -> String
    let onDone: ([EventReminder]) -> Void

    @State private var reminders: [EventReminder]
    @Environment(\.dismiss) private var dismiss

    init(
        initial: [EventReminder], allDay: Bool, wholeSeries: Bool, words: @escaping (EventReminder) -> String,
        onDone: @escaping ([EventReminder]) -> Void
    ) {
        self.initial = initial
        self.allDay = allDay
        self.wholeSeries = wholeSeries
        self.words = words
        self.onDone = onDone
        _reminders = State(initialValue: initial)
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(Array(reminders.enumerated()), id: \.offset) { index, reminder in
                        row(reminder, at: index)
                    }
                    addMenu
                } footer: {
                    Text(footer)
                }
            }
            .navigationTitle("Reminders")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        onDone(reminders)
                        dismiss()
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
        #if DEBUG
            .onAppear { CalendarAnswerFixtures.sheetShown = true }
        #endif
    }

    private var footer: String {
        wholeSeries
            ? "Changes the reminders of every event in the series. Nobody is mailed."
            : "Only your reminders change. Nobody is mailed."
    }

    private func row(_ reminder: EventReminder, at index: Int) -> some View {
        HStack(spacing: 12) {
            Button {
                reminders.remove(at: index)
            } label: {
                Image(systemName: "minus.circle.fill")
                    .foregroundStyle(MVPalette.destructive)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Remove \(words(reminder))")
            Text(words(reminder))
        }
    }

    private var addMenu: some View {
        Menu {
            ForEach(Array(available.enumerated()), id: \.offset) { _, preset in
                Button(words(preset)) { reminders.append(preset) }
            }
        } label: {
            Label("Add reminder", systemImage: "plus.circle.fill")
        }
        .disabled(available.isEmpty)
    }

    /// The presets not already in the list.
    private var available: [EventReminder] {
        MVReminderPresets.reminders(allDay: allDay).filter { preset in
            !reminders.contains { $0.offsetMinutes == preset.offsetMinutes && $0.at == nil }
        }
    }
}

/// "Move to another calendar": the writable calendars, the current one ticked.
struct EventMovePicker: View {
    let calendars: [MVCalendar]
    let current: UUID?
    let pick: (UUID) -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List(calendars) { calendar in
                Button {
                    pick(calendar.id)
                    dismiss()
                } label: {
                    row(calendar)
                }
                .buttonStyle(.plain)
            }
            .navigationTitle("Move to")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func row(_ calendar: MVCalendar) -> some View {
        HStack(spacing: 12) {
            Circle().fill(MVPalette.calendarColor(hex: CalendarColor.resolve(calendar))).frame(width: 12, height: 12)
            Text(calendar.displayName)
            Spacer(minLength: 0)
            if calendar.id == current {
                Image(systemName: "checkmark").foregroundStyle(MVPalette.tint).accessibilityLabel("current")
            }
        }
        .contentShape(Rectangle())
    }
}

/// The sheets the person's own side opens over an event's page, kept apart from the page's own
/// body so neither grows past what the type checker takes in one expression.
@MainActor
struct EventOwnSideSheets: ViewModifier {
    let ownSide: MVEventOwnSideStore
    let clock: MVCalendarClock
    let report: @MainActor (String?) -> Void
    @Binding var showsReminders: Bool
    @Binding var showsMovePicker: Bool

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: confirmationShown) { confirmation }
            .sheet(isPresented: $showsReminders) { remindersSheet }
            .sheet(isPresented: $showsMovePicker) { movePicker }
            .task { await prepare() }
            .onChange(of: ownSide.page.calendarStore.replyRevision) {
                // A reply's outbox row moved on: what the line under the bar says.
                Task { await ownSide.page.refresh() }
            }
    }

    /// Once the event is on screen: whether its invitation mail is still unread, which the
    /// confirmation asks about.
    private func prepare() async {
        for _ in 0..<100 where ownSide.event == nil {
            try? await Task.sleep(for: .milliseconds(50))
        }
        await ownSide.readMailState()
        #if DEBUG
            switch MVFixtureLaunch.targetScreenId() {
            case "c7-1", "c7-1-all-day":
                _ = await ownSide.answer(.accepted, wholeSeries: true)
            case "c6-6-change":
                showsReminders = true
            default:
                break
            }
        #endif
    }

    private var confirmationShown: Binding<Bool> {
        Binding(get: { ownSide.asking != nil }, set: { if !$0 { ownSide.asking = nil } })
    }

    @ViewBuilder
    private var confirmation: some View {
        if let asking = ownSide.asking {
            EventReplyConfirmationSheet(model: asking.model) { note, reminder, sendReply, markRead in
                Task {
                    report(
                        await ownSide.confirm(
                            asking, note: note, reminder: reminder, sendReply: sendReply, markRead: markRead))
                }
            }
        }
    }

    @ViewBuilder
    private var remindersSheet: some View {
        if let event = ownSide.event {
            EventRemindersSheet(
                initial: event.reminders, allDay: event.allDay, wholeSeries: event.isRecurring,
                words: { reminder in words(reminder, allDay: event.allDay) },
                onDone: { reminders in
                    Task { report(await ownSide.setReminders(reminders)) }
                })
        }
    }

    private var movePicker: some View {
        EventMovePicker(calendars: ownSide.moveTargets, current: ownSide.event?.calendarId) { calendarId in
            Task { report(await ownSide.move(to: calendarId)) }
        }
    }

    private func words(_ reminder: EventReminder, allDay: Bool) -> String {
        MVReminderPresets.text(
            reminder, allDay: allDay, clock: clock, today: MVWallClock(Date(), in: clock.timeZone).day)
    }
}
