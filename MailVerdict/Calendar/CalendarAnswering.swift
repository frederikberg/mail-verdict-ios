import MailVerdictKit
import SwiftUI

/// The answer bar at the bottom of an invitation: whom a tap tells and as whom, for this event or
/// the whole series on an occurrence, the three answers with the current one filled, and under
/// them what became of the reply.
struct EventAnswerBar: View {
    let bar: MVEventPage.AnswerBar
    let status: MVAnswerStatus?
    let isBusy: Bool
    @Binding var wholeSeries: Bool
    let answer: (RespondRequest.Reply) -> Void
    let sendAgain: () -> Void
    let sendOne: () -> Void

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            header
            answers.disabled(isBusy)
            if let status { EventAnswerStatusLine(status: status, sendAgain: sendAgain, sendOne: sendOne) }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.bar)
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
    }

    /// "Answer Mira Klein as sam@example.com, for [This event | Whole series]": the switch beside
    /// the words while both fit, else under them, never without its "for".
    @ViewBuilder
    private var header: some View {
        if bar.offersSeriesChoice {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    headerText(bar.header + ", for")
                    Spacer(minLength: 0)
                    seriesSwitch
                }
                VStack(alignment: .leading, spacing: 6) {
                    headerText(bar.header + ", for")
                    seriesSwitch
                }
            }
        } else {
            headerText(bar.header)
        }
    }

    private func headerText(_ text: String) -> some View {
        Text(text)
            .font(.footnote)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// Segments while the text is small enough for them to grow with it; a menu that grows with
    /// the text at the accessibility sizes, where segments stay small.
    @ViewBuilder
    private var seriesSwitch: some View {
        if typeSize.isAccessibilitySize {
            Picker("Answer for", selection: $wholeSeries) {
                Text("This event").tag(false)
                Text("Whole series").tag(true)
            }
            .pickerStyle(.menu)
        } else {
            Picker("Answer for", selection: $wholeSeries) {
                Text("This event").tag(false)
                Text("Whole series").tag(true)
            }
            .pickerStyle(.segmented)
            .fixedSize()
        }
    }

    /// Three across while every word fits, else one under the other: never "Tentati…". At the
    /// accessibility text sizes one button that opens the three, in the colour of the answer it
    /// shows, so the reader who needs the help keeps the colour that says it.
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
            .tint(currentColor)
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

    private var currentColor: Color {
        switch bar.current {
        case .accepted: return MVPalette.calendarAccepted
        case .tentative: return MVPalette.calendarWaits
        case .declined: return MVPalette.destructive
        case nil: return MVPalette.tint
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

/// "Reply sent to Mira Klein 14:03", "Sending to Mira Klein…", the amber "Your answer was not
/// sent to Mira Klein." with Send again, or "No reply to Mira Klein was mailed from MailVerdict."
/// with Send one, each button only while the server can be reached.
private struct EventAnswerStatusLine: View {
    let status: MVAnswerStatus
    let sendAgain: () -> Void
    let sendOne: () -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            if status.tone == .waits {
                Image(systemName: "exclamationmark.triangle").foregroundStyle(MVPalette.calendarWaits)
            }
            Text(status.text)
                .font(.footnote.weight(status.tone == .waits ? .semibold : .regular))
                .foregroundStyle(status.tone == .waits ? MVPalette.calendarWaits : .secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if status.offersSendAgain {
                actionButton("Send again", action: sendAgain)
            } else if status.offersSendOne {
                actionButton("Send one", action: sendOne)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func actionButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.footnote.weight(.semibold)).frame(minHeight: 44)
        }
        .buttonStyle(.plain)
        .foregroundStyle(MVPalette.tint)
    }
}

/// The reply confirmation for an answer given on the event's page: which event, whom it tells
/// and from which address, which events it applies to, what it overlaps, the reminder, a note,
/// and the invitation mail. Send reply and the silent answer are pinned at the sheet's bottom,
/// above the keyboard too, so the question and its answer are always on one screen. It stays
/// until the server took the answer: a refusal, or no connection, is said above Send reply with
/// everything still in place, and the note survives Cancel and the sheet swiped away (it is the
/// store's, kept per event).
struct EventReplyConfirmationSheet: View {
    let ownSide: MVEventOwnSideStore
    let model: MVReplyConfirmationModel

    @State private var reminderIndex: Int
    @State private var markRead = true
    @FocusState private var writingNote: Bool

    init(ownSide: MVEventOwnSideStore, model: MVReplyConfirmationModel) {
        self.ownSide = ownSide
        self.model = model
        let initial = model.reminderOptions.firstIndex { $0.choice == model.reminder } ?? 0
        _reminderIndex = State(initialValue: initial)
    }

    var body: some View {
        NavigationStack {
            Form {
                EventReplyEventSection(model: model)
                detailsSection
                if model.offersMarkRead {
                    Section {
                        Toggle("Mark the invitation mail as read", isOn: $markRead)
                    }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .safeAreaInset(edge: .bottom, spacing: 0) { actions }
            .navigationTitle(model.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbar }
        }
        .presentationDetents([.large])
        .interactiveDismissDisabled(ownSide.isAnswering)
        #if DEBUG
            .onAppear { CalendarAnswerFixtures.sheetShown = true }
        #endif
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            Button("Cancel") { ownSide.cancelConfirmation() }.disabled(ownSide.isAnswering)
        }
        ToolbarItemGroup(placement: .keyboard) {
            Spacer()
            Button("Hide keyboard", systemImage: "keyboard.chevron.compact.down") { writingNote = false }
        }
    }

    private var actions: some View {
        EventReplyActions(
            model: model, isBusy: ownSide.isAnswering, isOffline: ownSide.isOffline,
            failure: ownSide.confirmationFailure, hasNote: !ownSide.note.isEmpty, send: finish)
    }

    private var detailsSection: some View {
        Section {
            LabeledContent("Reply to", value: model.recipient)
            LabeledContent("From", value: model.fromAddress)
            if model.offersSeriesChoice {
                EventReplyScope(wholeSeries: wholeSeries)
            }
            if let scope = model.scopeLine {
                Text(scope)
            }
            if !model.reminderOptions.isEmpty {
                Picker("Reminder for you", selection: $reminderIndex) {
                    ForEach(Array(model.reminderOptions.enumerated()), id: \.offset) { index, option in
                        Text(option.title).tag(index)
                    }
                }
                .pickerStyle(.menu)
            }
            TextField(model.notePlaceholder, text: note, axis: .vertical)
                .lineLimit(1...6)
                .focused($writingNote)
        }
    }

    private var note: Binding<String> {
        Binding(get: { ownSide.note }, set: { ownSide.note = $0 })
    }

    private var wholeSeries: Binding<Bool> {
        Binding(
            get: { ownSide.asking?.wholeSeries ?? true },
            set: { ownSide.asking?.wholeSeries = $0 })
    }

    private var chosenReminder: MVReplyConfirmationModel.ReminderChoice? {
        guard model.reminderOptions.indices.contains(reminderIndex) else { return nil }
        return model.reminderOptions[reminderIndex].choice
    }

    /// The store closes the sheet once the server took the answer; until then it stays.
    private func finish(sendReply: Bool) {
        writingNote = false
        let reminder = chosenReminder
        let marksRead = model.offersMarkRead && markRead
        Task { await ownSide.confirm(reminder: reminder, sendReply: sendReply, markRead: marksRead) }
    }
}

/// The event being answered, at the top of the confirmation: its name, when, how it repeats, and
/// what it overlaps. A wrapped line hangs beside its symbol instead of running back under it.
private struct EventReplyEventSection: View {
    let model: MVReplyConfirmationModel

    var body: some View {
        Section {
            VStack(alignment: .leading, spacing: 4) {
                if let record = model.recordLine {
                    Text(record).font(.subheadline.weight(.semibold)).foregroundStyle(MVPalette.tint)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text(model.eventTitle).font(.headline).fixedSize(horizontal: false, vertical: true)
                Text(model.eventWhen).font(.subheadline)
                if let sentence = model.repeatSentence {
                    hanging("repeat", tint: .secondary, Text(sentence), quiet: true)
                }
            }
            .accessibilityElement(children: .combine)
            if let overlap = model.overlap {
                hanging(
                    "exclamationmark.triangle", tint: MVPalette.calendarWaits,
                    Text(EventEmphasis.paragraph(overlap, bold: model.overlapTitles))
                )
                .listRowBackground(MVPalette.calendarWaits.opacity(0.12))
            }
        }
    }

    private func hanging(_ symbol: String, tint: Color, _ text: Text, quiet: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: symbol).foregroundStyle(tint)
            text
                .foregroundStyle(quiet ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary))
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(.subheadline)
    }
}

/// "Applies to": the switch itself, so a wrong scope is set right where it is noticed.
private struct EventReplyScope: View {
    @Binding var wholeSeries: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Applies to")
            Picker("Applies to", selection: $wholeSeries) {
                Text("This event").tag(false)
                Text("Whole series").tag(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
        }
    }
}

/// Send reply and the silent answer, pinned under the form on the sheet's own ground, with what
/// keeps them from going above them: a refusal in the server's words, or no connection.
private struct EventReplyActions: View {
    let model: MVReplyConfirmationModel
    let isBusy: Bool
    let isOffline: Bool
    let failure: String?
    let hasNote: Bool
    let send: (Bool) -> Void

    var body: some View {
        VStack(spacing: 8) {
            if let line = blockingLine {
                blocking(line)
            }
            sendButton
            if let silentTitle = model.silentTitle {
                silentButton(silentTitle)
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 10)
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity)
        .background(Color(uiColor: .systemGroupedBackground))
        // A hairline where the form scrolls under the pinned buttons: a row cut there reads as
        // more above, not as a drawing fault.
        .overlay(alignment: .top) { Divider() }
    }

    private func blocking(_ line: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "exclamationmark.triangle")
            Text(line).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .font(.subheadline)
        .foregroundStyle(isOffline ? MVPalette.calendarWaits : MVPalette.destructive)
    }

    private var blockingLine: String? {
        isOffline ? MVReplyConfirmationModel.needsConnection : failure
    }

    private var sendButton: some View {
        Button {
            send(true)
        } label: {
            HStack(spacing: 8) {
                if isBusy {
                    ProgressView()
                } else {
                    Image(systemName: "paperplane")
                }
                Text(model.sendTitle)
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
        .disabled(isBusy || isOffline)
    }

    /// A plain text button: the quieter of the two ways out.
    private func silentButton(_ title: String) -> some View {
        VStack(spacing: 2) {
            Button {
                send(false)
            } label: {
                Text(title)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .disabled(isBusy || isOffline)
            if hasNote {
                Text(model.silentNoteLine).font(.footnote).foregroundStyle(.secondary)
            }
        }
    }
}

/// A sentence with some of its words set in bold: the names of the events an invitation
/// overlaps, which read faster than the sentence around them.
enum EventEmphasis {
    static func paragraph(_ text: String, bold words: [String]) -> AttributedString {
        var result = AttributedString(text)
        for word in words where !word.isEmpty {
            if let range = result.range(of: word) {
                result[range].font = .subheadline.weight(.semibold)
            }
        }
        return result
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

    /// The minus removes it; the rest of the row opens the times, and the one picked takes its
    /// place: "1 h before" becomes "30 min before" in one step.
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
            Menu {
                ForEach(Array(available.enumerated()), id: \.offset) { _, preset in
                    Button(words(preset)) { replace(at: index, with: preset) }
                }
            } label: {
                HStack {
                    Text(words(reminder)).foregroundStyle(.primary)
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.up.chevron.down").font(.footnote).foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
            }
            .accessibilityHint("Picks another time for this reminder")
        }
    }

    private var addMenu: some View {
        Menu {
            ForEach(Array(available.enumerated()), id: \.offset) { _, preset in
                Button(words(preset)) { insert(preset) }
            }
        } label: {
            Label("Add reminder", systemImage: "plus.circle.fill")
        }
        .disabled(available.isEmpty)
    }

    private func replace(at index: Int, with preset: EventReminder) {
        guard reminders.indices.contains(index) else { return }
        reminders.remove(at: index)
        insert(preset)
    }

    /// In the order the page lists them: the nearest reminder first.
    private func insert(_ preset: EventReminder) {
        reminders.append(preset)
        reminders.sort { ($0.offsetMinutes ?? Int.min) > ($1.offsetMinutes ?? Int.min) }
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
            await CalendarAnsweringScreenshots.open(ownSide: ownSide, showsReminders: $showsReminders)
        #endif
    }

    /// Shown while a confirmation waits; closed by the store once the answer was taken, or by
    /// Cancel. A swipe down while the answer is on its way is held back.
    private var confirmationShown: Binding<Bool> {
        Binding(get: { ownSide.asking != nil }, set: { if !$0 { ownSide.cancelConfirmation() } })
    }

    @ViewBuilder
    private var confirmation: some View {
        if let asking = ownSide.asking {
            EventReplyConfirmationSheet(ownSide: ownSide, model: asking.model)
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
