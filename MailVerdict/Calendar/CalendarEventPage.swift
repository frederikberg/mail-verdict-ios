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
    @State private var discarding: String?
    @State private var answersWholeSeries = false
    @State private var editing: EventPageEditing?
    @Environment(\.openURL) private var openURL

    init(key: MVEventKey, environment: AppEnvironment, connection: AppEnvironment.Connection) {
        self.key = key
        self.environment = environment
        self.connection = connection
        let holder = CalendarStoreHolder.shared
        let store = holder.store(for: connection, serverURL: environment.backendURL)
        var obstacle: MVReminderObstacle?
        #if DEBUG
            obstacle = CalendarFixtures.reminderObstacle
        #endif
        _store = State(initialValue: store)
        _page = State(
            initialValue: MVEventPageStore(
                key: key, calendarStore: store, backend: holder.backend ?? connection.apiClient,
                reminderObstacle: obstacle, now: holder.clock))
    }

    var body: some View {
        content
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbar }
            .safeAreaInset(edge: .bottom) { answerBar }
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
            .modifier(
                EventPageEditingModifier(
                    editing: $editing, page: page, connection: connection, serverURL: environment.backendURL,
                    toasts: environment.toasts, leave: { leave() }))
    }

    private var discardIsAsked: Binding<Bool> {
        Binding(get: { discarding != nil }, set: { if !$0 { discarding = nil } })
    }

    @ViewBuilder
    private var content: some View {
        switch page.phase {
        case .loading:
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .shown(let model):
            EventPageBody(
                model: model, open: open,
                openGuest: { environment.navigationPath.append($0.route) },
                statusAction: perform)
        case .deleted:
            ContentUnavailableView {
                Label("This event was deleted", systemImage: "calendar.badge.minus")
            } actions: {
                Button("Back") { leave() }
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
                perform(entry.kind, model: model)
            } label: {
                Label(entry.title, systemImage: entry.symbol)
            }
            .disabled(!entry.isEnabled)
        }
    }

    @ViewBuilder
    private var answerBar: some View {
        if let bar = model?.answerBar {
            EventAnswerBar(bar: bar, wholeSeries: $answersWholeSeries)
        }
    }

    private func perform(_ kind: MVEventPage.MenuEntry.Kind, model: MVEventPage) {
        switch kind {
        case .showInCalendar:
            showInCalendar(model.firstDay)
        case .duplicate:
            if let prefill = page.duplicatePrefill {
                editing = .form(EventFormRequest(mode: .new(prefill: prefill)))
            }
        case .delete:
            if let question = page.deleteQuestion { editing = .delete(question) }
        default:
            break
        }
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

    private func perform(_ action: MVEventPage.StatusLine.Action) {
        switch action {
        case .discardQueued(let uid): discarding = uid
        case .showDeclined: page.showDeclined()
        }
    }

    private func discard(_ uid: String) {
        Task {
            await page.discardQueued(uid: uid)
            leave()
        }
    }

    /// Back to the List, on the event's day.
    private func showInCalendar(_ day: MVCalendarDay) {
        store.open(day)
        var path = environment.navigationPath
        if let list = path.lastIndex(of: .calendar) {
            path = Array(path.prefix(through: list))
        } else {
            path.removeLast()
            path.append(.calendar)
        }
        environment.navigationPath = path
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

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if !model.statusLines.isEmpty {
                    VStack(spacing: 0) {
                        ForEach(model.statusLines, id: \.kind) { line in
                            EventStatusLineView(line: line, perform: statusAction)
                        }
                    }
                    .padding(.horizontal, -12)
                }
                EventHeader(model: model)
                if !model.actions.isEmpty { EventActionButtons(actions: model.actions, open: open) }
                EventDetailsCard(model: model, open: open)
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
            CalendarLine(
                symbol: line.symbol, tint: tint, background: background, bold: line.lead, text: line.text,
                action: action)
        }
    }

    private var action: (String, () -> Void)? {
        guard let title = line.actionTitle, let action = line.action else { return nil }
        return (title, { perform(action) })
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
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(model.when).font(.headline)
                if let pill = model.pill { EventPill(pill: pill) }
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
            if index == 0, case .join = action {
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
    @Environment(\.openURL) private var openURL

    var body: some View {
        if model.place != nil || model.reminders != nil {
            VStack(alignment: .leading, spacing: 0) {
                if let place = model.place {
                    Button {
                        open(.directions(mapsURL: place.mapsURL))
                    } label: {
                        HStack(alignment: .firstTextBaseline, spacing: 12) {
                            Image(systemName: "mappin").foregroundStyle(.secondary)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(place.title).foregroundStyle(.primary)
                                if let detail = place.detail {
                                    Text(detail).font(.subheadline).foregroundStyle(.secondary)
                                }
                            }
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.right").font(.footnote).foregroundStyle(.tertiary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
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

    private func reminderRows(_ reminders: MVEventPage.Reminders) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(reminders.lines.enumerated()), id: \.offset) { index, line in
                HStack(spacing: 12) {
                    Image(systemName: "bell").foregroundStyle(.secondary).opacity(index == 0 ? 1 : 0)
                        .accessibilityHidden(true)
                    Text(line)
                }
            }
            if let note = reminders.note {
                Text(note).font(.subheadline).foregroundStyle(.secondary).padding(.leading, 32)
            }
        }
        .padding(12)
        .accessibilityElement(children: .combine)
    }

    private func obstacleLine(_ obstacle: MVEventPage.ObstacleLine) -> some View {
        CalendarLine(
            symbol: "bell.slash", tint: obstacle.isWarning ? MVPalette.calendarWaits : .secondary,
            background: obstacle.isWarning
                ? MVPalette.calendarWaits.opacity(0.12) : Color(uiColor: .secondarySystemFill),
            bold: obstacle.lead, text: obstacle.text,
            action: obstacle.opensSystemSettings
                ? (
                    "Turn on",
                    {
                        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                    }
                ) : nil
        )
        .padding(.horizontal, -12)
    }
}

/// "Invited by" with the organizer of someone else's event, then the guests under their count.
private struct EventPeople: View {
    let model: MVEventPage
    let openGuest: (MVEventPage.Person) -> Void

    var body: some View {
        if let organizer = model.invitedBy {
            section(title: "Invited by", people: [organizer])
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
            if let answer = person.answer { EventAnswerLabel(answer: answer) }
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

/// The answer bar at the bottom of an invitation: whom the answer goes out as, This event or the
/// whole series for an occurrence, and the current answer filled. Sending an answer comes with the
/// reply confirmation; until then the three buttons are drawn disabled.
private struct EventAnswerBar: View {
    let bar: MVEventPage.AnswerBar
    @Binding var wholeSeries: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Answer as \(bar.address)")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                Spacer(minLength: 8)
                if bar.offersSeriesChoice {
                    Picker("Answer for", selection: $wholeSeries) {
                        Text("This event").tag(false)
                        Text("Whole series").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .fixedSize()
                }
            }
            // Three across while every word fits, else one under the other: never "Tentati…".
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { buttons }
                VStack(spacing: 8) { buttons }
            }
            .disabled(true)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.bar)
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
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
            } label: {
                label
            }.buttonStyle(.borderedProminent).tint(color)
        } else {
            Button {
            } label: {
                label
            }.buttonStyle(.bordered).tint(color)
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
