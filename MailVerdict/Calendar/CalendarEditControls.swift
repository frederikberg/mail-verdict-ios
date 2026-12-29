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

    /// The picker's own size at the width offered: a hosted `UIDatePicker` otherwise reports a
    /// size taken before its contents are laid out.
    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UIDatePicker, context: Context) -> CGSize? {
        let width = proposal.width ?? UIView.layoutFittingCompressedSize.width
        let fitted = uiView.systemLayoutSizeFitting(
            CGSize(width: width, height: UIView.layoutFittingCompressedSize.height),
            withHorizontalFittingPriority: proposal.width == nil ? .fittingSizeLevel : .required,
            verticalFittingPriority: .fittingSizeLevel)
        return CGSize(width: proposal.width ?? fitted.width, height: fitted.height)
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
/// as a sheet from the bottom: which events (or that it is all of them), whether the guests are
/// told, and a button that says the outcome. The buttons stay in sight at the bottom; what is
/// above them scrolls when it does not fit. At the accessibility text sizes it never fits, so there the
/// buttons come after the choices: one that mails people is not reached before the switch that says so.
struct EventQuestionSheet: View {
    let question: MVEventQuestion
    /// The answer is on its way: the buttons wait for it, so a second press sends nothing.
    var isBusy = false
    let onConfirm: (_ mail: Bool, _ wholeSeries: Bool) -> Void
    let onCancel: () -> Void

    @State private var wholeSeries = false
    @State private var mail = true
    @State private var bodyHeight: CGFloat = 240
    @State private var buttonsHeight: CGFloat = 120
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                questionBody
                    .padding(.horizontal, 20)
                    .padding(.top, 20)
                    // The last line keeps room above the buttons' panel.
                    .padding(.bottom, 12)
                if typeSize.isAccessibilitySize { buttonBar }
            }
            .onGeometryChange(for: CGFloat.self) { proxy in
                proxy.size.height
            } action: { value in
                bodyHeight = value
            }
        }
        .scrollBounceBehavior(.basedOnSize)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !typeSize.isAccessibilitySize { buttonBar }
        }
        .presentationDetents(typeSize.isAccessibilitySize ? [.large] : [.height(bodyHeight + buttonsHeight)])
        .presentationDragIndicator(.visible)
        .interactiveDismissDisabled(isBusy)
    }

    private var questionBody: some View {
        VStack(alignment: .leading, spacing: 16) {
            header
            if let scope = question.scope { scopeCard(scope) }
            if let note = question.seriesNote { noteCard(note, symbol: "repeat") }
            if let part = question.mail, question.kind != .sendInvitations { mailCard(part) }
            if let note = question.mailNote { noteCard(note, symbol: "envelope.badge.shield.half.filled") }
        }
    }

    private var buttonBar: some View {
        VStack(spacing: 10) {
            buttons
        }
        .padding(.horizontal, 20)
        .padding(.top, 12)
        .padding(.bottom, 4)
        .disabled(isBusy)
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.height
        } action: { value in
            buttonsHeight = value
        }
        // The buttons stand on the sheet's own ground, down through the home indicator's room,
        // so the scrolled text never shows through behind them.
        .background {
            Rectangle().fill(.background).ignoresSafeArea(edges: .bottom)
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(question.title).font(.title3.weight(.bold))
            if let change = question.change {
                Text(change).font(.subheadline.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let message = question.message {
                Text(message).font(.subheadline).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// A sentence where a choice would be when there is none to make.
    private func noteCard(_ text: String, symbol: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: symbol).foregroundStyle(.secondary)
            Text(text).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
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
                    HStack(spacing: 8) {
                        if isBusy { ProgressView() }
                        Text(title).fontWeight(.semibold)
                    }
                    .frame(maxWidth: .infinity, minHeight: 32)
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
/// invitations go. Every pick reaches the event at once (`MVGuestPicker`), so Back and a swipe
/// keep it; Done adds an address still in the field and goes back. Nothing is mailed here: that
/// is asked when the event is saved.
struct EventGuestPicker: View {
    let from: String?
    let calendarName: String?

    @State private var picker: MVGuestPicker
    @State private var query = ""
    @State private var suggestions: RecipientSuggestionStore
    @FocusState private var focused: Bool
    @Environment(\.dismiss) private var dismiss

    init(
        guests: [MVEventForm.Guest], from: String?, calendarName: String?, connection: AppEnvironment.Connection,
        onChange: @escaping ([MVEventForm.Guest]) -> Void
    ) {
        self.from = from
        self.calendarName = calendarName
        _picker = State(initialValue: MVGuestPicker(guests: guests, onChange: onChange))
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
                removedLine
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
                Button("Done") { done() }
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
    private var removedLine: some View {
        if let removed = picker.removed {
            HStack {
                Text("\(removed.guest.shown) removed").font(.subheadline).foregroundStyle(.secondary)
                Spacer(minLength: 8)
                Button("Undo") { picker.undoRemoval() }.font(.subheadline.weight(.semibold))
            }
        }
    }

    @ViewBuilder
    private var chosen: some View {
        if !picker.guests.isEmpty {
            FlowLayout(spacing: 6) {
                ForEach(picker.guests) { guest in
                    guestChip(guest)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func guestChip(_ guest: MVEventForm.Guest) -> some View {
        Button {
            picker.remove(guest)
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

    private var known: [String] { suggestions.results.map(\.email) }

    /// What was typed, when it reads as an address no suggestion holds.
    private var typedAddress: String? { MVGuestPicker.typedAddress(query, known: known) }

    private func addTyped() {
        if picker.finish(query: query, known: known) { clearQuery() }
    }

    private func add(_ guest: MVEventForm.Guest) {
        picker.add(guest)
        clearQuery()
    }

    private func clearQuery() {
        query = ""
        suggestions.clear()
    }

    private func done() {
        picker.finish(query: query, known: known)
        dismiss()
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
