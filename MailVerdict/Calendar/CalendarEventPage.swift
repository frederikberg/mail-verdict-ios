import MailVerdictKit
import SwiftUI

/// An event's page, pushed from the row that was tapped. It draws at once from what the phone
/// holds and fills in from the server; every line and button comes from `MVEventPage`, which
/// decides what the event's state and the person's part in it allow.
struct CalendarEventPage: View {
    let key: MVEventKey
    let environment: AppEnvironment
    let connection: AppEnvironment.Connection

    @State private var store: MVCalendarStore
    @State private var page: MVEventPageStore
    @State private var ownSide: MVEventOwnSideStore
    @State private var discarding: String?
    /// The person's pick of This event or Whole series; `nil` until they pick, when the page's
    /// default holds.
    @State private var showsReminders = false
    @State private var showsMovePicker = false
    @State private var editing: EventPageEditing?
    @Environment(\.openURL) private var openURL

    init(key: MVEventKey, environment: AppEnvironment, connection: AppEnvironment.Connection) {
        self.key = key
        self.environment = environment
        self.connection = connection
        let holder = CalendarStoreHolder.shared
        let store = holder.store(for: connection, serverURL: environment.backendURL)
        _store = State(initialValue: store)
        let page = MVEventPageStore(
            key: key, calendarStore: store, backend: holder.backend ?? connection.apiClient,
            reminderObstacle: Self.reminderObstacle, now: holder.clock)
        _page = State(initialValue: page)
        _ownSide = State(
            initialValue: MVEventOwnSideStore(
                page: page, backend: CalendarWrites.backend(connection), mail: CalendarWrites.mail(connection)))
    }

    var body: some View {
        content
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbar }
            .safeAreaInset(edge: .bottom) { answerBar }
            .modifier(
                EventOwnSideSheets(
                    ownSide: ownSide, clock: store.clock, report: report, showsReminders: $showsReminders,
                    showsMovePicker: $showsMovePicker)
            )
            .confirmationDialog(
                "Discard this event?", isPresented: discardIsAsked, titleVisibility: .visible,
                presenting: discarding
            ) { uid in
                Button("Discard event", role: .destructive) { discard(uid) }
            } message: { _ in
                Text("It was never saved to the calendar and cannot be brought back.")
            }
            #if DEBUG
                .screenshotReady(route: .calendarEvent(key), environment: environment, connection: connection)
                .onChange(of: page.phase, initial: true) { _, phase in CalendarEventDebugState.shared.record(phase) }
            #endif
            .task {
                await store.load()
                await page.refresh()
            }
            .task {
                while !Task.isCancelled {
                    store.tick()
                    try? await Task.sleep(for: .seconds(15))
                }
            }
            .onChange(of: store.event(key) == nil) { _, gone in
                if gone { Task { await page.calendarCopyChanged() } }
            }
            .onChange(of: Self.reminderObstacle) { _, obstacle in page.reminderObstacle = obstacle }
            .modifier(NotificationAnswerOpener(key: key, ownSide: ownSide, environment: environment))
            .modifier(
                EventPageEditingModifier(
                    editing: $editing, page: page, connection: connection, serverURL: environment.backendURL,
                    toasts: environment.toasts, leave: { leave() }))
    }

    private var discardIsAsked: Binding<Bool> {
        Binding(get: { discarding != nil }, set: { if !$0 { discarding = nil } })
    }

    /// Every state on the page's own grouped grey, so opening an event not on the phone does not
    /// flash white first.
    private var content: some View {
        phaseView
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(uiColor: .systemGroupedBackground))
    }

    @ViewBuilder
    private var phaseView: some View {
        switch page.phase {
        case .loading:
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .shown(let model):
            EventPageBody(
                model: model.withReply(ownSide.status), open: open,
                openGuest: { environment.navigationPath.append($0.route) },
                statusAction: perform, changeReminders: { showsReminders = true }, turnOn: turnOn)
        case .deleted:
            // A 404 also follows a calendar unshared or switched off: "no longer in your calendars"
            // is true in every case, and names the event the person was reading.
            ContentUnavailableView {
                Label(
                    "\(page.deletedTitle ?? "This event") is no longer in your calendars",
                    systemImage: "calendar.badge.minus")
            } actions: {
                Button("Back to the calendar") { leave() }
            }
        case .unavailable(let failure):
            ContentUnavailableView {
                Label(
                    failure == .unreachable ? "This event is not on this phone" : "This event could not be loaded",
                    systemImage: "exclamationmark.triangle")
            } description: {
                switch failure {
                case .unreachable: Text("The server cannot be reached, and no copy of it is saved here.")
                case .failed(let message): Text(message)
                }
            } actions: {
                Button("Try again") { Task { await page.refresh() } }.buttonStyle(.borderedProminent)
            }
        }
    }

    private var model: MVEventPage? {
        if case .shown(let model) = page.phase { return model }
        return nil
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            if let model, model.canEdit {
                Button("Edit") { editing = .form(EventFormRequest(mode: .edit(key))) }
            }
        }
        ToolbarItem(placement: .topBarTrailing) {
            if let model, !model.menu.isEmpty {
                Menu {
                    ForEach(model.menu, id: \.title) { entry in
                        menuItem(entry, model: model)
                    }
                } label: {
                    Image(systemName: MVSymbols.options)
                }
                .accessibilityLabel("More")
            }
        }
    }

    @ViewBuilder
    private func menuItem(_ entry: MVEventPage.MenuEntry, model: MVEventPage) -> some View {
        if entry.kind == .shareAsText {
            ShareLink(item: model.shareText) { Label(entry.title, systemImage: entry.symbol) }
        } else {
            Button(role: entry.isDestructive ? .destructive : nil) {
                menuAction(entry.kind, model: model)
            } label: {
                Label(entry.title, systemImage: entry.symbol)
            }
            .disabled(!entry.isEnabled)
        }
    }

    private func menuAction(_ kind: MVEventPage.MenuEntry.Kind, model: MVEventPage) {
        switch kind {
        case .showInCalendar: showInCalendar(model.firstDay)
        case .moveToCalendar: showsMovePicker = true
        case .showAsFree: Task { report(await ownSide.setFree(true)) }
        case .showAsBusy: Task { report(await ownSide.setFree(false)) }
        case .duplicate:
            if let prefill = page.duplicatePrefill {
                editing = .form(EventFormRequest(mode: .new(prefill: prefill)))
            }
        case .delete:
            if let question = page.deleteQuestion { editing = .delete(question) }
        case .shareAsText, .removeFromCalendar: break
        }
    }

    @ViewBuilder
    private var answerBar: some View {
        if let model, let bar = model.answerBar {
            EventAnswerBar(
                bar: bar, status: model.barStatus(ownSide.status), isBusy: ownSide.isAnswering, answer: answer,
                sendAgain: { ownSide.sendAgain() }, sendOne: { ownSide.sendLate() })
        }
    }

    /// The confirmation's "Applies to" starts where the page says; an answer that needs no
    /// confirmation (an event without organizer) takes that too.
    private func answer(_ reply: RespondRequest.Reply) {
        let wholeSeries = model?.answersWholeSeriesFirst ?? true
        Task { report(await ownSide.answer(reply, wholeSeries: wholeSeries)) }
    }

    /// A write the server refused, said where the person is, until they close it.
    private func report(_ failure: String?) {
        guard let failure else { return }
        environment.toasts.show(.init(variant: .warning, message: failure, duration: 0))
    }

    // MARK: - Hand-offs

    private func open(_ action: MVEventPage.Action) {
        switch action {
        case .join(let url, _), .openLink(let url, _), .directions(let url):
            if let target = URL(string: url) { openURL(target) }
        case .mailGuests(let addresses, let subject):
            environment.presentedCompose = ComposeIntent(kind: .mailto(MailtoLink(to: addresses, subject: subject)))
        case .sourceMail(let messageId, _):
            Task {
                switch await connection.placeResolver.resolve(messageId: messageId) {
                case .route(let path):
                    if let reader = path.last { environment.navigationPath.append(reader) }
                case .notFound(let message):
                    environment.toasts.show(.init(variant: .warning, message: message))
                }
            }
        }
    }

    /// What the phone's own reminder check says, followed while the page is open.
    private static var reminderObstacle: MVReminderObstacle? {
        #if DEBUG
            if MVFixtureLaunch.isEnabled() { return CalendarFixtures.reminderObstacle }
        #endif
        return CalendarNotifications.shared.settings?.obstacle
    }

    /// "Turn on" at the end of the line under the reminders.
    private func turnOn(_ target: MVEventPage.ObstacleLine.TurnOn) {
        switch target {
        case .systemSettings:
            if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
        case .thisPhone:
            Task { await CalendarNotifications.shared.settings?.setReminders(true) }
        case .calendar(let id):
            let manage = MVCalendarManageStore(calendarStore: store, backend: CalendarWrites.backend(connection))
            Task { report(await manage.setNotifies(id, true)) }
        }
    }

    private func perform(_ action: MVEventPage.StatusLine.Action) {
        switch action {
        case .discardQueued(let uid): discarding = uid
        case .editQueued(let uid):
            if let prefill = page.refusedQueuedPrefill(uid: uid) {
                editing = .form(EventFormRequest(mode: .new(prefill: prefill), replacesQueued: uid))
            }
        case .showDeclined: page.showDeclined()
        case .hideDeclined: page.hideDeclined()
        case .sendAgain: ownSide.sendAgain()
        case .openInvitations: environment.navigationPath.append(.calendarInvitations)
        }
    }

    /// Leaves first, then lets the event go, so the page never says it was deleted.
    private func discard(_ uid: String) {
        leave()
        Task { await page.discardQueued(uid: uid) }
    }

    /// The Calendar area on the event's day, the event brought into view.
    private func showInCalendar(_ day: MVCalendarDay) {
        store.show(key, on: day)
        environment.navigationPath = environment.shell.showCalendar(from: environment.navigationPath)
    }

    private func leave() {
        if environment.navigationPath.last == .calendarEvent(key) { environment.navigationPath.removeLast() }
    }
}

/// The page's content, top to bottom: status lines, calendar, title, when, hand-off buttons,
/// place and reminders, who is invited, notes.
private struct EventPageBody: View {
    let model: MVEventPage
    let open: (MVEventPage.Action) -> Void
    let openGuest: (MVEventPage.Person) -> Void
    let statusAction: (MVEventPage.StatusLine.Action) -> Void
    let changeReminders: () -> Void
    let turnOn: (MVEventPage.ObstacleLine.TurnOn) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                // What and when first; what is special about it after.
                EventHeader(model: model)
                if !model.statusLines.isEmpty {
                    VStack(spacing: 8) {
                        ForEach(model.statusLines, id: \.kind) { line in
                            EventStatusLineView(line: line, perform: statusAction)
                        }
                    }
                }
                if !model.actions.isEmpty {
                    EventActionButtons(actions: model.actions, joinIsProminent: model.joinIsProminent, open: open)
                }
                EventDetailsCard(model: model, open: open, changeReminders: changeReminders, turnOn: turnOn)
                EventPeople(model: model, openGuest: openGuest)
                if !model.notes.isEmpty { EventNotesView(parts: model.notes) }
                if model.showsAsFree {
                    Label("Show as: Free", systemImage: "circle.dashed")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Color(uiColor: .systemGroupedBackground))
    }
}

private struct EventStatusLineView: View {
    let line: MVEventPage.StatusLine
    let perform: (MVEventPage.StatusLine.Action) -> Void

    private var tint: Color {
        switch line.tone {
        case .plain: .secondary
        case .warning: MVPalette.calendarWaits
        case .failure: MVPalette.destructive
        }
    }

    private var background: Color {
        switch line.tone {
        case .plain: Color(uiColor: .secondarySystemFill)
        case .warning: MVPalette.calendarWaits.opacity(0.12)
        case .failure: MVPalette.destructive.opacity(0.1)
        }
    }

    var body: some View {
        if line.kind == .readOnly {
            // A fact about the calendar, not something that happened: a quiet line, not a box.
            Label([line.lead, line.text].compactMap { $0 }.joined(separator: " "), systemImage: line.symbol)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            EventParagraphCard(
                symbol: line.symbol, tint: tint, background: background,
                outline: line.tone == .warning ? MVPalette.calendarWaitsOutline : nil, paragraph: paragraph
            ) { url in
                act(url)
            }
        }
    }

    private func act(_ url: URL) {
        if url.absoluteString == EventParagraphCard.secondLink, let second = line.secondAction {
            perform(second)
        } else if let action = line.action {
            perform(action)
        }
    }

    /// One paragraph: the lead in bold, the rest after it (the answer card's under it, a line a
    /// sentence), and the actions as links at its end,
    /// so a card is as tall as its words. A lead that is a sentence (the overlap) reads in the
    /// text's own colour with only the events it names in bold.
    private var paragraph: AttributedString {
        var text: AttributedString
        if line.emphasized.isEmpty {
            text = AttributedString(line.lead)
            text.font = .subheadline.weight(.semibold)
            if tint != .secondary { text.foregroundColor = tint }
        } else {
            text = EventEmphasis.paragraph(line.lead, bold: line.emphasized)
        }
        // The answer card says several things: each on a line of its own under its lead.
        if let rest = line.text { text += AttributedString(line.isAnswerCard ? "\n\(rest)" : " \(rest)") }
        if let title = line.actionTitle, line.action != nil {
            text += EventParagraphCard.link(title, url: EventParagraphCard.firstLink)
        }
        if let title = line.secondActionTitle, line.secondAction != nil {
            text += AttributedString(" ·")
            text += EventParagraphCard.link(title, url: EventParagraphCard.secondLink)
        }
        return text
    }
}

/// A status card: its symbol, one paragraph, and any action as a link inside it, handed back by
/// the link's address.
struct EventParagraphCard: View {
    static let firstLink = "mailverdict-action:first"
    static let secondLink = "mailverdict-action:second"

    let symbol: String
    let tint: Color
    let background: Color
    /// The amber outline of a card that waits for the person.
    var outline: Color?
    let paragraph: AttributedString
    let act: (URL) -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: symbol).foregroundStyle(tint).accessibilityHidden(true)
            Text(paragraph)
                .font(.subheadline)
                .frame(maxWidth: .infinity, alignment: .leading)
                .environment(
                    \.openURL,
                    OpenURLAction { url in
                        act(url)
                        return .handled
                    })
        }
        .padding(12)
        .background(background, in: RoundedRectangle(cornerRadius: 14))
        .overlay {
            if let outline { RoundedRectangle(cornerRadius: 14).strokeBorder(outline, lineWidth: 1) }
        }
    }

    static func link(_ title: String, url: String) -> AttributedString {
        var link = AttributedString(" \(title)")
        link.link = URL(string: url)
        link.font = .subheadline.weight(.semibold)
        link.foregroundColor = MVPalette.tint
        return link
    }
}

private struct EventHeader: View {
    let model: MVEventPage

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let calendar = model.calendar {
                let color = MVPalette.calendarColor(hex: calendar.colorHex)
                HStack(spacing: 6) {
                    Circle().fill(color).frame(width: 10, height: 10)
                    Text(calendar.name)
                    if calendar.readOnly {
                        Image(systemName: "lock").imageScale(.small).accessibilityLabel("read-only")
                    }
                }
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(color.opacity(0.15), in: Capsule())
                .accessibilityElement(children: .combine)
            }
            Text(model.title)
                .font(.title2.weight(.bold))
                .strikethrough(model.isStruck)
                .foregroundStyle(model.isStruck ? .secondary : .primary)
                .fixedSize(horizontal: false, vertical: true)
            // The time on one line, the pill beside it while both fit, else under it.
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(model.when).font(.headline).fixedSize()
                    if let pill = model.pill { EventPill(pill: pill) }
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text(model.when).font(.headline).fixedSize(horizontal: false, vertical: true)
                    if let pill = model.pill { EventPill(pill: pill) }
                }
            }
            if let zone = model.otherZone {
                Label(zone, systemImage: "globe").font(.subheadline).foregroundStyle(.secondary)
            }
            if let sentence = model.repeatSentence {
                Label(sentence, systemImage: "repeat").font(.subheadline).foregroundStyle(.secondary)
            }
        }
    }
}

private struct EventPill: View {
    let pill: MVEventPage.Pill

    private var color: Color {
        switch pill.tone {
        case .now: MVPalette.calendarNow
        case .soon: MVPalette.calendarSoon
        case .plain: .secondary
        }
    }

    var body: some View {
        Text(pill.text)
            .font(.footnote.weight(.semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(color.opacity(0.14), in: Capsule())
            .lineLimit(1)
    }
}

private struct EventActionButtons: View {
    let actions: [MVEventPage.Action]
    /// Filled while the meeting is ahead or running, plain once it is over.
    let joinIsProminent: Bool
    let open: (MVEventPage.Action) -> Void

    /// As many buttons on a line as fit, the rest on the next, so three short ones share one row
    /// and a long one at a large text size gets a row of its own.
    var body: some View {
        CalendarFlowLayout(spacing: 8) { buttons }
    }

    @ViewBuilder
    private var buttons: some View {
        ForEach(Array(actions.enumerated()), id: \.offset) { index, action in
            let label = Label(action.title, systemImage: action.symbol).lineLimit(1)
            if index == 0, joinIsProminent, case .join = action {
                Button {
                    open(action)
                } label: {
                    label
                }.buttonStyle(.borderedProminent)
            } else {
                Button {
                    open(action)
                } label: {
                    label
                }.buttonStyle(.bordered)
            }
        }
    }
}

/// The place and the reminders, in one card.
private struct EventDetailsCard: View {
    let model: MVEventPage
    let open: (MVEventPage.Action) -> Void
    let changeReminders: () -> Void
    let turnOn: (MVEventPage.ObstacleLine.TurnOn) -> Void

    var body: some View {
        if model.place != nil || model.reminders != nil {
            VStack(alignment: .leading, spacing: 0) {
                if let place = model.place {
                    placeRow(place)
                        .contextMenu {
                            Button("Copy", systemImage: "doc.on.doc") {
                                UIPasteboard.general.string = [place.title, place.detail].compactMap { $0 }.joined(
                                    separator: ", ")
                            }
                        }
                        .padding(12)
                }
                if let reminders = model.reminders {
                    if model.place != nil { Divider().padding(.leading, 44) }
                    reminderRows(reminders)
                }
            }
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
            if let obstacle = model.reminders?.obstacle { obstacleLine(obstacle) }
        }
    }

    /// Somewhere to go opens in the maps app, with a chevron that says so; a room has nowhere to
    /// go, so its row is only text (a long press still copies it).
    @ViewBuilder
    private func placeRow(_ place: MVEventPage.Place) -> some View {
        if place.directionsURL != nil {
            Button {
                open(.directions(mapsURL: place.mapsURL))
            } label: {
                placeLabel(place, opens: true)
            }
            .buttonStyle(.plain)
        } else {
            placeLabel(place, opens: false)
        }
    }

    private func placeLabel(_ place: MVEventPage.Place, opens: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: "mappin").foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(place.title).foregroundStyle(.primary)
                if let detail = place.detail {
                    Text(detail).font(.subheadline).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
            if opens {
                Image(systemName: "chevron.right").font(.footnote).foregroundStyle(.tertiary)
            }
        }
        .contentShape(Rectangle())
    }

    private func reminderRows(_ reminders: MVEventPage.Reminders) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(reminders.lines.enumerated()), id: \.offset) { index, line in
                HStack(spacing: 12) {
                    Image(systemName: "bell").foregroundStyle(.secondary).opacity(index == 0 ? 1 : 0)
                        .accessibilityHidden(true)
                    Text(line)
                    if index == 0, let title = reminders.changeTitle {
                        Spacer(minLength: 8)
                        changeButton(title)
                    }
                }
            }
            if let note = reminders.note {
                Text(note).font(.subheadline).foregroundStyle(.secondary).padding(.leading, 32)
            }
        }
        .padding(12)
    }

    /// One Change for the group: it opens the list of this event's reminders.
    private func changeButton(_ title: String) -> some View {
        Button(action: changeReminders) {
            Text(title).frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(MVPalette.tint)
        .accessibilityLabel(title == "Add" ? "Add a reminder" : "Change the reminders")
    }

    /// The same one-paragraph card as the status lines, "Turn on" inside its last line.
    private func obstacleLine(_ obstacle: MVEventPage.ObstacleLine) -> some View {
        let tint: Color = obstacle.isWarning ? MVPalette.calendarWaits : .secondary
        var paragraph = AttributedString(obstacle.lead)
        paragraph.font = .subheadline.weight(.semibold)
        if obstacle.isWarning { paragraph.foregroundColor = tint }
        if let text = obstacle.text { paragraph += AttributedString(" \(text)") }
        if obstacle.turnOn != nil {
            paragraph += EventParagraphCard.link("Turn on", url: EventParagraphCard.firstLink)
        }
        return EventParagraphCard(
            symbol: "bell.slash", tint: tint,
            background: obstacle.isWarning
                ? MVPalette.calendarWaits.opacity(0.12) : Color(uiColor: .secondarySystemFill),
            outline: obstacle.isWarning ? MVPalette.calendarWaitsOutline : nil, paragraph: paragraph
        ) { _ in
            if let target = obstacle.turnOn { turnOn(target) }
        }
    }
}

/// "Invited by" with the organizer of someone else's event, "Organized by" with the organizer of
/// the person's own, then the guests under their count.
private struct EventPeople: View {
    let model: MVEventPage
    let openGuest: (MVEventPage.Person) -> Void

    var body: some View {
        if let organizer = model.invitedBy {
            section(title: "Invited by", people: [organizer])
        }
        if let organizer = model.organizedBy {
            section(title: "Organized by", people: [organizer])
        }
        if !model.guests.isEmpty {
            section(title: model.guestsLine, people: model.guests)
        }
    }

    private func section(title: String?, people: [MVEventPage.Person]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if let title {
                Text(title).font(.subheadline).foregroundStyle(.secondary).padding(.leading, 4)
            }
            VStack(spacing: 0) {
                ForEach(Array(people.enumerated()), id: \.offset) { _, person in
                    Button {
                        openGuest(person)
                    } label: {
                        EventPersonRow(person: person)
                    }
                    .buttonStyle(.plain)
                }
            }
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
        }
    }
}

private struct EventPersonRow: View {
    let person: MVEventPage.Person

    var body: some View {
        HStack(spacing: 12) {
            AvatarView(identity: person.email, displayName: person.name, diameter: 36)
            VStack(alignment: .leading, spacing: 2) {
                Text(person.name).lineLimit(1)
                if let subtitle = person.subtitle {
                    // An address cut in the middle is no address: it may take a second line.
                    Text(subtitle).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                }
            }
            Spacer(minLength: 8)
            if let answer = person.answer {
                VStack(alignment: .trailing, spacing: 2) {
                    EventAnswerLabel(answer: answer)
                    if let note = person.replyNote {
                        Text(note)
                            .font(.footnote.weight(person.replyNoteWarns ? .semibold : .regular))
                            .foregroundStyle(person.replyNoteWarns ? MVPalette.calendarWaits : .secondary)
                    }
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

private struct EventAnswerLabel: View {
    let answer: MVEventPage.Person.Answer

    var body: some View {
        switch answer {
        case .accepted:
            Label(answer.title, systemImage: "checkmark").foregroundStyle(MVPalette.calendarAccepted)
                .font(.subheadline.weight(.semibold))
        case .tentative:
            Label(answer.title, systemImage: "questionmark.circle").foregroundStyle(MVPalette.calendarWaits)
                .font(.subheadline.weight(.semibold))
        case .declined:
            Label(answer.title, systemImage: "xmark").foregroundStyle(MVPalette.destructive)
                .font(.subheadline.weight(.semibold))
        case .none:
            Text(answer.title).foregroundStyle(.secondary).font(.subheadline)
        }
    }
}

private struct EventNotesView: View {
    let parts: [MVEventNotes.Part]

    private var text: AttributedString {
        var text = AttributedString()
        for part in parts {
            switch part {
            case .text(let plain):
                text += AttributedString(plain)
            case .link(let shown, let url):
                var link = AttributedString(shown)
                link.link = URL(string: url)
                text += link
            }
        }
        return text
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Notes").font(.subheadline).foregroundStyle(.secondary).padding(.leading, 4)
            Text(text)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
        }
    }
}

/// Lays its children out left to right and starts a new line when the next one does not fit.
struct CalendarFlowLayout: Layout {
    var spacing: CGFloat = 8

    private struct Placed {
        let index: Int
        let origin: CGPoint
        let size: CGSize
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        let placed = arrange(width: width, subviews: subviews)
        let height = placed.map { $0.origin.y + $0.size.height }.max() ?? 0
        let used = placed.map { $0.origin.x + $0.size.width }.max() ?? 0
        return CGSize(width: proposal.width ?? used, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for item in arrange(width: bounds.width, subviews: subviews) {
            subviews[item.index].place(
                at: CGPoint(x: bounds.minX + item.origin.x, y: bounds.minY + item.origin.y),
                proposal: ProposedViewSize(item.size))
        }
    }

    private func arrange(width: CGFloat, subviews: Subviews) -> [Placed] {
        var placed: [Placed] = []
        var x: CGFloat = 0
        var y: CGFloat = 0
        var lineHeight: CGFloat = 0
        for index in subviews.indices {
            var size = subviews[index].sizeThatFits(.unspecified)
            size.width = min(size.width, width)
            if x > 0, x + size.width > width {
                x = 0
                y += lineHeight + spacing
                lineHeight = 0
            }
            placed.append(Placed(index: index, origin: CGPoint(x: x, y: y), size: size))
            x += size.width + spacing
            lineHeight = max(lineHeight, size.height)
        }
        return placed
    }
}
