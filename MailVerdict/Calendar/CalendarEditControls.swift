import MailVerdictKit
import SwiftUI
import UIKit

/// The system date and time picker in the phone's zone, with the minute step the kit decides:
/// five minutes for a time on such a step, one for a time someone set off it (08:12 stays as it
/// is). SwiftUI's own picker cannot set the step, so this hosts `UIDatePicker`.
struct CalendarDatePicker: UIViewRepresentable {
    enum Mode {
        case date
        case time
    }

    let day: MVCalendarDay
    let minute: Int
    let mode: Mode
    let style: UIDatePickerStyle
    let timeZone: TimeZone
    let onChange: (MVCalendarDay, Int) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onChange: onChange, timeZone: timeZone) }

    func makeUIView(context: Context) -> UIDatePicker {
        let picker = UIDatePicker()
        picker.preferredDatePickerStyle = style
        picker.datePickerMode = mode == .date ? .date : .time
        picker.timeZone = timeZone
        picker.addTarget(context.coordinator, action: #selector(Coordinator.changed(_:)), for: .valueChanged)
        picker.setContentHuggingPriority(.required, for: .horizontal)
        return picker
    }

    func updateUIView(_ picker: UIDatePicker, context: Context) {
        context.coordinator.onChange = onChange
        picker.minuteInterval = MVEventForm.minuteStep(for: minute)
        let date = MVEventForm.date(day: day, minute: minute, timeZone: timeZone)
        if abs(picker.date.timeIntervalSince(date)) >= 1 { picker.date = date }
    }

    @MainActor
    final class Coordinator: NSObject {
        var onChange: (MVCalendarDay, Int) -> Void
        let timeZone: TimeZone

        init(onChange: @escaping (MVCalendarDay, Int) -> Void, timeZone: TimeZone) {
            self.onChange = onChange
            self.timeZone = timeZone
        }

        @objc func changed(_ picker: UIDatePicker) {
            let wall = MVWallClock(picker.date, in: timeZone)
            onChange(wall.day, wall.minuteOfDay)
        }
    }
}

/// The one question before a save or a delete that would mail someone or touch several events,
/// as a sheet from the bottom: which events, whether the guests are told, and a button that says
/// the outcome.
struct EventQuestionSheet: View {
    let question: MVEventQuestion
    let onConfirm: (_ mail: Bool, _ wholeSeries: Bool) -> Void
    let onCancel: () -> Void

    @State private var wholeSeries = false
    @State private var mail = true
    @State private var height: CGFloat = 420

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header
                if let scope = question.scope { scopeCard(scope) }
                if let part = question.mail, question.kind != .sendInvitations { mailCard(part) }
                buttons
            }
            .padding(20)
            .onGeometryChange(for: CGFloat.self) { proxy in
                proxy.size.height
            } action: { value in
                height = value
            }
        }
        .scrollBounceBehavior(.basedOnSize)
        .presentationDetents([.height(height + 24)])
        .presentationDragIndicator(.visible)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(question.title).font(.title3.weight(.bold))
            if let message = question.message {
                Text(message).font(.subheadline).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func scopeCard(_ scope: MVEventQuestion.ScopeChoice) -> some View {
        VStack(spacing: 0) {
            scopeRow(scope.thisLabel, chosen: !wholeSeries) { wholeSeries = false }
            Divider().padding(.leading, 44)
            scopeRow(scope.allLabel, chosen: wholeSeries) { wholeSeries = true }
        }
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
    }

    private func scopeRow(_ title: String, chosen: Bool, choose: @escaping () -> Void) -> some View {
        Button(action: choose) {
            HStack(spacing: 12) {
                Image(systemName: chosen ? "largecircle.fill.circle" : "circle")
                    .foregroundStyle(chosen ? MVPalette.tint : Color.secondary)
                    .imageScale(.large)
                Text(title).foregroundStyle(.primary)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .frame(minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }

    private func mailCard(_ part: MVEventQuestion.MailPart) -> some View {
        Toggle(isOn: $mail) {
            VStack(alignment: .leading, spacing: 2) {
                Text(part.switchTitle)
                if let detail = part.detail {
                    Text(detail).font(.footnote).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                ForEach(part.lines, id: \.self) { line in
                    Text(line).font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
        .padding(12)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
    }

    @ViewBuilder
    private var buttons: some View {
        if question.kind == .sendInvitations {
            wideButton(question.confirmTitle(mail: true, wholeSeries: false), prominent: true) {
                onConfirm(true, false)
            }
            wideButton(question.confirmTitle(mail: false, wholeSeries: false), prominent: false) {
                onConfirm(false, false)
            }
        } else {
            wideButton(question.confirmTitle(mail: mail, wholeSeries: wholeSeries), prominent: true) {
                onConfirm(mail, wholeSeries)
            }
        }
        Button("Cancel", action: onCancel)
            .frame(maxWidth: .infinity, minHeight: 44)
    }

    private func wideButton(_ title: String, prominent: Bool, action: @escaping () -> Void) -> some View {
        let tint: Color = question.isDestructive ? MVPalette.destructive : MVPalette.tint
        return Group {
            if prominent {
                Button(action: action) {
                    Text(title).fontWeight(.semibold).frame(maxWidth: .infinity, minHeight: 32)
                }
                .buttonStyle(.borderedProminent)
            } else {
                Button(action: action) {
                    Text(title).frame(maxWidth: .infinity, minHeight: 32)
                }
                .buttonStyle(.bordered)
            }
        }
        .tint(tint)
        .controlSize(.large)
    }
}

/// Picking guests: the chosen ones as chips, a field that searches contacts first and then the
/// people from the mail, an address that is not known added as typed, and from which address
/// invitations go. Nothing is mailed here: that is asked when the event is saved.
struct EventGuestPicker: View {
    let initial: [MVEventForm.Guest]
    let from: String?
    let calendarName: String?
    let connection: AppEnvironment.Connection
    let onDone: ([MVEventForm.Guest]) -> Void

    @State private var guests: [MVEventForm.Guest]
    @State private var query = ""
    /// The guest just removed and where they stood, for Undo.
    @State private var removed: (guest: MVEventForm.Guest, index: Int)?
    @State private var suggestions: RecipientSuggestionStore
    @FocusState private var focused: Bool

    init(
        guests: [MVEventForm.Guest], from: String?, calendarName: String?, connection: AppEnvironment.Connection,
        onDone: @escaping ([MVEventForm.Guest]) -> Void
    ) {
        initial = guests
        self.from = from
        self.calendarName = calendarName
        self.connection = connection
        self.onDone = onDone
        _guests = State(initialValue: guests)
        let client = connection.apiClient
        _suggestions = State(
            initialValue: RecipientSuggestionStore { query in
                try await client.searchContacts(query: query, includeRecent: true)
            })
    }

    var body: some View {
        List {
            Section {
                chosen
                if let removed {
                    HStack {
                        Text("\(removed.guest.shown) removed").font(.subheadline).foregroundStyle(.secondary)
                        Spacer(minLength: 8)
                        Button("Undo") { undoRemoval() }.font(.subheadline.weight(.semibold))
                    }
                }
                TextField("Name or address", text: $query)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.emailAddress)
                    .focused($focused)
                    .onSubmit { addTyped() }
                    .onChange(of: query) { _, value in suggestions.update(query: value) }
            }
            if let typed = typedAddress {
                Section {
                    Button("Add \(typed)") { addTyped() }
                }
            }
            suggestionSection("Contacts", hits: suggestions.results.filter { $0.contactId != nil })
            suggestionSection("From your mail", hits: suggestions.results.filter { $0.contactId == nil })
            Section {
            } footer: {
                Text(footer)
            }
        }
        .navigationTitle("Guests")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Done") { onDone(guests) }
            }
        }
        .onAppear { focused = true }
    }

    private var footer: String {
        guard let from else { return "This calendar has no address to send invitations from." }
        let calendar = calendarName.map { " linked to the \($0) calendar" } ?? ""
        return "Invitations go from \(from), the address\(calendar). Nothing is mailed until you save and say so."
    }

    @ViewBuilder
    private var chosen: some View {
        if !guests.isEmpty {
            CalendarFlowLayout(spacing: 6) {
                ForEach(guests) { guest in
                    Button {
                        remove(guest)
                    } label: {
                        Label(guest.shown, systemImage: "xmark.circle.fill")
                            .labelStyle(TrailingIconLabelStyle())
                            .font(.subheadline)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(MVPalette.tint.opacity(0.12), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Remove \(guest.shown)")
                }
            }
        }
    }

    @ViewBuilder
    private func suggestionSection(_ title: String, hits: [ContactSearchHitOut]) -> some View {
        if !hits.isEmpty {
            Section(title) {
                ForEach(hits) { hit in
                    Button {
                        add(MVEventForm.Guest(email: hit.email, name: hit.name.isEmpty ? nil : hit.name))
                    } label: {
                        suggestionRow(hit)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func suggestionRow(_ hit: ContactSearchHitOut) -> some View {
        HStack(spacing: 12) {
            AvatarView(identity: hit.email, displayName: hit.name.isEmpty ? hit.email : hit.name, diameter: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text(hit.name.isEmpty ? hit.email : hit.name)
                Text(hit.email).font(.footnote).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
    }

    /// What was typed, when it reads as an address no suggestion holds.
    private var typedAddress: String? {
        let text = query.trimmingCharacters(in: .whitespaces)
        guard text.contains("@"), text.contains("."), !text.contains(" "),
            !suggestions.results.contains(where: { $0.email.lowercased() == text.lowercased() })
        else { return nil }
        return text
    }

    private func remove(_ guest: MVEventForm.Guest) {
        guard let index = guests.firstIndex(where: { $0.id == guest.id }) else { return }
        guests.remove(at: index)
        removed = (guest, index)
    }

    private func undoRemoval() {
        guard let removed else { return }
        if !guests.contains(where: { $0.id == removed.guest.id }) {
            guests.insert(removed.guest, at: min(removed.index, guests.count))
        }
        self.removed = nil
    }

    private func addTyped() {
        if let typed = typedAddress { add(MVEventForm.Guest(email: typed)) }
    }

    private func add(_ guest: MVEventForm.Guest) {
        if !guests.contains(where: { $0.id == guest.id }) { guests.append(guest) }
        removed = nil
        query = ""
        suggestions.clear()
    }
}

/// The title first, its symbol after it: a chip whose cross removes it.
struct TrailingIconLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) {
            configuration.title
            configuration.icon.foregroundStyle(.secondary)
        }
    }
}
