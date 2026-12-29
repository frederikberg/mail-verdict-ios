import MailVerdictKit
import SwiftUI
import UIKit

/// The quick sheet: half height, the keyboard up, one line. What the line was read as is tinted in
/// it and shown as the event that will be saved, each understood value with an x that takes it
/// back; the chips under it change any value without typing, each opening its picker in place of
/// the keyboard so the sheet does not jump. Return adds and the sheet stays for the next one.
/// Every rule is `MVQuickEventStore`'s; this view draws it and hands every change back.
struct QuickEventSheet: View {
    let store: MVQuickEventStore
    let connection: AppEnvironment.Connection
    let serverURL: String
    let toasts: MVToastStore

    @State private var contentHeight: CGFloat = 230
    @State private var chipsHeight: CGFloat = 50
    @State private var choosingGuests = false
    /// "More": the full form with everything typed so far.
    @State private var moreForm: EventFormRequest?
    @State private var lineFocused = true
    /// The preview's bottom edge and the chips' top on the screen, and whether rows of chips were
    /// found to leave the preview cut (`MVQuickChipRows.crowdsPreview`).
    @State private var previewBottom: CGFloat = 0
    @State private var chipsTop: CGFloat = 0
    @State private var chipsCrowdPreview = false
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase

    /// The sheet is as tall as what it holds; when that is more than the screen allows (large
    /// text, a long notice) the content scrolls instead of running off the top. The chips stay
    /// pinned at the sheet's bottom, directly above the keyboard or a picker, outside what scrolls:
    /// they are the correction under the thumb. The keyboard's Hide button stands at the chips'
    /// end rather than in a bar of its own over the keyboard, so no band without a ground lies
    /// between the chips and the keyboard for the preview to show through.
    var body: some View {
        ScrollView {
            content
                .onGeometryChange(for: CGFloat.self) { proxy in
                    proxy.size.height
                } action: { value in
                    contentHeight = value
                }
        }
        .scrollBounceBehavior(.basedOnSize)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            chipsRow
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(Color(uiColor: .systemBackground))
                .onGeometryChange(for: CGFloat.self) { proxy in
                    proxy.size.height
                } action: { value in
                    chipsHeight = value
                }
                .onGeometryChange(for: CGFloat.self) { proxy in
                    proxy.frame(in: .global).minY
                } action: { value in
                    chipsTop = value
                }
        }
        .task(id: [previewBottom, chipsTop]) { await settleChipRows() }
        .onChange(of: typeSize) { _, _ in chipsCrowdPreview = false }
        .presentationDetents([.height(contentHeight + chipsHeight)])
        .presentationDragIndicator(.visible)
        .presentationBackgroundInteraction(.disabled)
        .sheet(isPresented: $choosingGuests) { guestPicker }
        .sheet(item: $moreForm) { request in
            EventFormScreen(request: request, connection: connection, serverURL: serverURL, fromQuickSheet: true) {
                outcome in formFinished(outcome)
            }
        }
        .sheet(isPresented: questionShown) { questionSheet }
        .task {
            // What the sheet before this one wrote of its line lands first.
            await CalendarEditing.shared.quickDraftWrite?.value
            if !store.isOpen { await store.open() }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { Task { await store.flushDraft() } }
        }
        .onDisappear { closed() }
        #if DEBUG
            .onChange(of: debugKey, initial: true) { _, _ in CalendarEditDebugState.shared.record(store) }
            .onChange(of: CalendarEditing.shared.quickOpensMore) { _, more in
                guard more else { return }
                CalendarEditing.shared.quickOpensMore = false
                tap(.more)
            }
            .onChange(of: CalendarEditing.shared.quickShowsGuests) { _, show in
                guard show else { return }
                CalendarEditing.shared.quickShowsGuests = false
                tap(.guests)
            }
        #endif
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 10) {
            topLines
            lineRow
            if let preview = store.preview {
                QuickEventPreviewCard(
                    preview: preview, takeBack: { store.takeBack($0) }, invite: { store.invitePerson() }
                )
                .onGeometryChange(for: CGFloat.self) { proxy in
                    proxy.frame(in: .global).maxY
                } action: { value in
                    previewBottom = value
                }
                if let line = store.reminderLine(ReminderObstacleSource.current) {
                    ReminderObstacleLine(line: line)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 20)
        .padding(.bottom, 2)
    }

    /// The line and, at its end, Add: Return is not the only way, since the keyboard can be
    /// hidden or a wheel can stand in its place.
    private var lineRow: some View {
        HStack(alignment: .bottom, spacing: 8) {
            QuickLineField(
                text: store.line, placeholder: store.placeholder, tinted: tintedRanges,
                activeChip: store.activeChip, isFocused: $lineFocused,
                onChange: { store.setLine($0) },
                onReturn: { add() },
                picker: { chip in pickerPanel(chip) })
            Button {
                add()
            } label: {
                Image(systemName: "arrow.up.circle.fill")
                    .font(.system(size: 30))
                    .symbolRenderingMode(.hierarchical)
                    .frame(minWidth: 44, minHeight: 44)
            }
            .buttonStyle(.plain)
            .foregroundStyle(store.canAdd ? MVPalette.tint : Color.secondary)
            .disabled(!store.canAdd)
            .accessibilityLabel("Add event")
        }
    }

    #if DEBUG
        /// What `/calendar/edit/state` reports, joined so one change records it.
        private var debugKey: String {
            [
                store.line, String(store.isOpen), store.notice ?? "", store.addedMessage ?? "",
                store.question?.title ?? "", store.activeChip?.rawValue ?? "", String(store.chips.count),
                store.earlierDraft?.line ?? "",
            ].joined(separator: "|")
        }
    #endif

    // MARK: - Lines above the field

    @ViewBuilder
    private var topLines: some View {
        if let earlier = store.earlierDraft {
            QuickSheetLine(
                symbol: "arrow.uturn.backward.circle", text: "Earlier draft: \(earlier.line)", tint: .secondary,
                actionTitle: "Use", action: { store.useEarlierDraft() }, dismiss: { store.dismissEarlierDraft() })
        } else if store.dismissedEarlier != nil {
            QuickSheetLine(
                symbol: "trash", text: "Earlier draft removed", tint: .secondary, actionTitle: "Undo",
                action: { store.undoDismissEarlier() })
        }
        if let message = store.addedMessage {
            addedLine(message)
        }
        if let notice = store.notice {
            QuickSheetLine(symbol: "exclamationmark.triangle", text: notice, tint: MVPalette.calendarWaits)
        }
    }

    /// "Added: …" with Undo for as long as the line stands, unless the add mailed someone.
    @ViewBuilder
    private func addedLine(_ message: String) -> some View {
        if store.canUndo {
            QuickSheetLine(
                symbol: "checkmark", text: message, tint: MVPalette.calendarAccepted, actionTitle: "Undo",
                action: { Task { await store.undo() } })
        } else {
            QuickSheetLine(symbol: "checkmark", text: message, tint: MVPalette.calendarAccepted)
        }
    }

    // MARK: - The line

    private var tintedRanges: [NSRange] {
        let result = store.result
        return result.readings.map { NSRange(location: $0.range.lowerBound, length: $0.range.count) }
    }

    private func add() {
        Task {
            await store.add()
            #if DEBUG
                CalendarEditDebugState.shared.record(store)
            #endif
            if store.added != nil {
                UINotificationFeedbackGenerator().notificationOccurred(.success)
            }
        }
    }

    // MARK: - Chips

    /// Every chip whole, on as many rows as the width and the text size need, with More (the way
    /// to the full form) and the keyboard's Hide together at the end, unless the rows would leave
    /// the preview cut (`MVQuickChipRows.wraps`): then the value chips scroll in one row, fading
    /// out before More, so a chip cut by the edge reads as one that goes on.
    @ViewBuilder
    private var chipsRow: some View {
        if !wrapsChips {
            scrollingChips
        } else {
            // Hide keeps its place while a picker stands in for the keyboard, so the rows never
            // reflow and the sheet never changes height on a chip's tap.
            QuickChipsFlow(keptTogether: 2) {
                valueChips
                moreChip
                hideKeyboardButton
                    .opacity(showsHideButton ? 1 : 0)
                    .disabled(!showsHideButton)
                    .accessibilityHidden(!showsHideButton)
            }
        }
    }

    private var showsHideButton: Bool { lineFocused && store.activeChip == nil }

    private var wrapsChips: Bool {
        MVQuickChipRows.wraps(
            shortWindow: AppEnvironment.shared.shell.isShortWindow, accessibilityText: typeSize.isAccessibilitySize,
            crowdsPreview: chipsCrowdPreview)
    }

    /// Once the sheet has held still for a moment (its height animates as it opens and grows),
    /// rows that leave the preview cut give way to the one row; they come back only with another
    /// text size, so the chips never flip between the two forms under the person.
    private func settleChipRows() async {
        guard wrapsChips, store.preview != nil else { return }
        try? await Task.sleep(for: .milliseconds(400))
        guard !Task.isCancelled else { return }
        if MVQuickChipRows.crowdsPreview(previewBottom: Double(previewBottom), chipsTop: Double(chipsTop)) {
            chipsCrowdPreview = true
        }
    }

    private var scrollingChips: some View {
        HStack(spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) { valueChips }
                    .padding(.vertical, 2)
                    .padding(.trailing, 16)
            }
            .mask {
                HStack(spacing: 0) {
                    Color.black
                    LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing)
                        .frame(width: 16)
                }
            }
            moreChip
            if showsHideButton { hideKeyboardButton }
        }
    }

    @ViewBuilder
    private var valueChips: some View {
        ForEach(store.chips.filter { $0.chip != .more }) { state in
            QuickChipButton(state: state, isActive: store.activeChip == state.chip) { tap(state.chip) }
        }
    }

    @ViewBuilder
    private var moreChip: some View {
        if let more = store.chips.first(where: { $0.chip == .more }) {
            // Its sign alone at the accessibility sizes, so the values keep the row.
            QuickChipButton(state: more, isActive: false, signOnly: typeSize.isAccessibilitySize) { tap(.more) }
        }
    }

    /// Puts the keyboard away; the sheet stays, with its chips. A picker has its own Done.
    private var hideKeyboardButton: some View {
        Button {
            lineFocused = false
        } label: {
            Image(systemName: "keyboard.chevron.compact.down")
                .frame(minWidth: 44, minHeight: 36)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(MVPalette.tint)
        .accessibilityLabel("Hide keyboard")
    }

    private func tap(_ chip: MVQuickEventStore.Chip) {
        switch chip {
        case .guests:
            store.activeChip = nil
            choosingGuests = true
        case .more:
            store.activeChip = nil
            lineFocused = false
            moreForm = EventFormRequest(mode: .new(prefill: store.prefill))
        default:
            store.toggleChip(chip)
            lineFocused = true
        }
    }

    // MARK: - Pickers in place of the keyboard

    @ViewBuilder
    private func pickerPanel(_ chip: MVQuickEventStore.Chip) -> some View {
        QuickPickerPanel(store: store, chip: chip) { store.activeChip = nil }
    }

    private var guestPicker: some View {
        NavigationStack {
            EventGuestPicker(
                guests: store.form.guests, from: store.invitationsFrom, calendarName: store.calendar?.displayName,
                connection: connection
            ) { guests in
                store.setGuests(guests)
            }
        }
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
                onConfirm: { mail, _ in
                    Task { await store.answer(mail: mail) }
                },
                onCancel: { store.cancelQuestion() })
        }
    }

    /// The full form saved what the line held: the line's work is done, and the sheet closes
    /// with the form's message.
    /// Saved: the sheet's work is done. Discarded: the line goes with the form, and so does the
    /// sheet. Closed with nothing changed: back to the sheet as it was.
    /// The line's write is handed to the next sheet, which reads the stored line only after it.
    private func formFinished(_ outcome: EventFormOutcome) {
        let store = self.store
        if case .discarded = outcome {
            CalendarEditing.shared.quickDraftWrite = Task { await store.formDiscarded() }
            dismiss()
            return
        }
        guard case .saved(let saved) = outcome else { return }
        CalendarEditing.shared.quickDraftWrite = Task { await store.formSaved() }
        EventFormToast.show(
            saved, calendarStore: CalendarStoreHolder.shared.store(for: connection, serverURL: serverURL),
            toasts: toasts)
        dismiss()
    }

    // MARK: - Closing

    /// The draft is written, and an Undo still offered lives on as a toast for what is left of its
    /// time, counted from the add; past it, nothing is said.
    private func closed() {
        let store = self.store
        let before = CalendarEditing.shared.quickDraftWrite
        CalendarEditing.shared.quickDraftWrite = Task {
            await before?.value
            await store.flushDraft()
        }
        guard let added = store.added, let message = store.addedMessage, store.canUndo else { return }
        toasts.show(
            MVToast(
                variant: .success, message: message, duration: MVToast.undoSeconds,
                actionTitle: "Undo", action: { Task { @MainActor in await store.undo() } }, at: added.at))
    }
}

/// One line above the field: an earlier draft, what was added with Undo, what happened to the
/// input. The text is never cut: a server's reason can be long.
private struct QuickSheetLine: View {
    let symbol: String
    let text: String
    let tint: Color
    var actionTitle: String?
    var action: (() -> Void)?
    /// The small x that puts the line's subject away.
    var dismiss: (() -> Void)?

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: symbol).foregroundStyle(tint)
            Text(text).font(.subheadline).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            actionButton
            dismissButton
        }
    }

    @ViewBuilder
    private var actionButton: some View {
        if let actionTitle, let action {
            Button(actionTitle, action: action)
                .font(.subheadline.weight(.semibold))
                .buttonStyle(.borderless)
                .frame(minHeight: 32)
        }
    }

    @ViewBuilder
    private var dismissButton: some View {
        if let dismiss {
            Button(action: dismiss) {
                Image(systemName: "xmark.circle.fill")
                    .foregroundStyle(.tertiary)
                    .frame(minWidth: 32, minHeight: 32)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Remove earlier draft")
        }
    }
}

/// The event that will be saved: the calendar's colour, the title, when (each understood value with
/// an x), the place, and for "New event with Lena" that she is not invited, with Invite.
private struct QuickEventPreviewCard: View {
    let preview: MVQuickEventStore.Preview
    let takeBack: (String) -> Void
    let invite: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            RoundedRectangle(cornerRadius: 2)
                .fill(preview.colorHex.map { MVPalette.calendarColor(hex: $0) } ?? Color.secondary)
                .frame(width: 4)
            VStack(alignment: .leading, spacing: 4) {
                Text(preview.title).font(.headline).lineLimit(2)
                partsLine(symbol: "clock", parts: preview.when)
                ForEach(Array(preview.extra.enumerated()), id: \.offset) { _, part in
                    extraLine(part)
                }
                if let guests = preview.guests {
                    Label(guests, systemImage: "person.2").font(.subheadline).foregroundStyle(.secondary)
                }
                if let uninvited = preview.uninvited {
                    uninvitedLine(uninvited)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
        .fixedSize(horizontal: false, vertical: true)
    }

    /// The parts on one row when they fit, else one under the other, each wrapping rather than
    /// cut: the day number is what this card exists to show.
    private func partsLine(symbol: String, parts: [MVQuickEventStore.PreviewPart]) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: symbol).font(.footnote).foregroundStyle(.secondary)
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 4) { partViews(parts) }
                VStack(alignment: .leading, spacing: 2) { partViews(parts) }
            }
        }
    }

    private func partViews(_ parts: [MVQuickEventStore.PreviewPart]) -> some View {
        ForEach(Array(parts.enumerated()), id: \.offset) { _, part in
            partView(part)
        }
    }

    /// A place behind a pin, a rule behind the repeat symbol, a calendar behind its colour.
    @ViewBuilder
    private func extraLine(_ part: MVQuickEventStore.PreviewPart) -> some View {
        if case .calendar(let hex) = part.kind {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Circle()
                    .fill(hex.map { MVPalette.calendarColor(hex: $0) } ?? Color.secondary)
                    .frame(width: 9, height: 9)
                partView(part)
            }
        } else {
            partsLine(symbol: part.kind == .repeatRule ? "repeat" : "mappin", parts: [part])
        }
    }

    @ViewBuilder
    private func partView(_ part: MVQuickEventStore.PreviewPart) -> some View {
        HStack(spacing: 2) {
            Text(part.text)
                .font(.subheadline)
                .foregroundStyle(part.isQuiet ? .tertiary : .secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let words = part.takeBack {
                Button {
                    takeBack(words)
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.footnote)
                        .foregroundStyle(.tertiary)
                        .frame(minWidth: 28, minHeight: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Take back \(words)")
            }
        }
    }

    private func uninvitedLine(_ text: String) -> some View {
        HStack(spacing: 6) {
            Label(text, systemImage: "person.badge.minus").font(.subheadline).foregroundStyle(.secondary)
            Spacer(minLength: 4)
            Button("Invite", action: invite).font(.subheadline.weight(.semibold)).buttonStyle(.borderless)
        }
    }
}

/// Lays the chips out in rows by `MVQuickChipRows`: each at its own width (never wider than the
/// row), rows as tall as their tallest chip, the last `keptTogether` at the end of the last row.
private struct QuickChipsFlow: Layout {
    let keptTogether: Int
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        let placed = arrange(subviews, width: width)
        return CGSize(width: proposal.width ?? placed.usedWidth, height: placed.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let placed = arrange(subviews, width: bounds.width)
        for (index, frame) in placed.frames.enumerated() {
            subviews[index].place(
                at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.midY), anchor: .leading,
                proposal: ProposedViewSize(width: frame.width, height: frame.height))
        }
    }

    private struct Arrangement {
        var frames: [CGRect]
        var height: CGFloat
        var usedWidth: CGFloat
    }

    private func arrange(_ subviews: Subviews, width: CGFloat) -> Arrangement {
        let sizes = subviews.map { subview -> CGSize in
            let ideal = subview.sizeThatFits(.unspecified)
            return CGSize(width: min(ideal.width, width), height: ideal.height)
        }
        let rows = MVQuickChipRows.rows(
            widths: sizes.map { Double($0.width) }, keptTogether: keptTogether, available: Double(width),
            spacing: Double(spacing))
        let tailStart = sizes.count - keptTogether
        var frames = Array(repeating: CGRect.zero, count: sizes.count)
        var y: CGFloat = 0
        var usedWidth: CGFloat = 0
        for row in rows {
            let rowHeight = row.map { sizes[$0].height }.max() ?? 0
            let rowWidth = row.map { sizes[$0].width }.reduce(0, +) + spacing * CGFloat(max(row.count - 1, 0))
            usedWidth = max(usedWidth, rowWidth)
            var x: CGFloat = 0
            for index in row {
                // More and Hide stand at the row's end, where the chips stop.
                if index == tailStart, width.isFinite {
                    let tailWidth =
                        row.filter { $0 >= tailStart }.map { sizes[$0].width }.reduce(0, +)
                        + spacing * CGFloat(max(row.filter { $0 >= tailStart }.count - 1, 0))
                    x = max(x, width - tailWidth)
                }
                frames[index] = CGRect(x: x, y: y, width: sizes[index].width, height: rowHeight)
                x += sizes[index].width + spacing
            }
            y += rowHeight + spacing
        }
        return Arrangement(frames: frames, height: max(y - spacing, 0), usedWidth: usedWidth)
    }
}

/// One chip: tinted when its value was typed or picked, amber when the day is the calendar's and
/// not today, dimmed for a length that waits for a time.
private struct QuickChipButton: View {
    let state: MVQuickEventStore.ChipState
    let isActive: Bool
    var signOnly = false
    let action: () -> Void

    private var tint: Color {
        if state.isAmber { return MVPalette.calendarWaits }
        return state.isSet ? MVPalette.tint : Color.primary
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                icon
                if !signOnly { Text(state.text).lineLimit(1) }
            }
            .font(.subheadline.weight(state.isSet ? .semibold : .regular))
            .foregroundStyle(tint)
            .padding(.horizontal, 12)
            .frame(minHeight: 36)
            .background(background, in: Capsule())
            .overlay(Capsule().strokeBorder(isActive ? tint : Color.clear, lineWidth: 1.5))
            .opacity(state.isDimmed ? 0.55 : 1)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(state.text)
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }

    private var background: Color {
        if state.isAmber { return MVPalette.calendarWaits.opacity(0.15) }
        return state.isSet ? MVPalette.tint.opacity(0.12) : Color(uiColor: .secondarySystemFill)
    }

    @ViewBuilder
    private var icon: some View {
        if let hex = state.colorHex {
            Circle().fill(MVPalette.calendarColor(hex: hex)).frame(width: 9, height: 9)
        } else {
            Image(systemName: Self.symbol(state.chip))
        }
    }

    static func symbol(_ chip: MVQuickEventStore.Chip) -> String {
        switch chip {
        case .day: return "calendar"
        case .time: return "clock"
        case .length: return "hourglass"
        case .calendar: return "circle.fill"
        case .reminder: return "bell"
        case .repeatRule: return "repeat"
        case .guests: return "person.2"
        case .more: return "ellipsis"
        }
    }
}

// MARK: - The line as a UIKit text view

/// The quick sheet's line: a text view, because it tints the words it understood inside the text
/// and shows a chip's picker in place of the keyboard (its input view). Return is the system's
/// own key and adds the event.
struct QuickLineField<Picker: View>: UIViewRepresentable {
    let text: String
    let placeholder: String
    /// UTF-16 ranges of what was understood.
    let tinted: [NSRange]
    let activeChip: MVQuickEventStore.Chip?
    @Binding var isFocused: Bool
    let onChange: (String) -> Void
    let onReturn: () -> Void
    let picker: (MVQuickEventStore.Chip) -> Picker

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> QuickLineTextView {
        let view = QuickLineTextView()
        view.delegate = context.coordinator
        view.font = UIFont.preferredFont(forTextStyle: .title3)
        view.adjustsFontForContentSizeCategory = true
        view.isScrollEnabled = false
        view.backgroundColor = .clear
        view.textContainerInset = UIEdgeInsets(top: 6, left: 0, bottom: 6, right: 0)
        view.textContainer.lineFragmentPadding = 0
        view.returnKeyType = .default
        view.autocapitalizationType = .sentences
        view.accessibilityLabel = "New event"
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return view
    }

    func updateUIView(_ view: QuickLineTextView, context: Context) {
        context.coordinator.parent = self
        view.placeholder = placeholder
        if view.text != text || context.coordinator.lastTinted != tinted {
            let selection = view.selectedRange
            view.attributedText = attributed(text, font: view.font)
            context.coordinator.lastTinted = tinted
            let length = (text as NSString).length
            view.selectedRange = NSRange(location: min(selection.location, length), length: 0)
        }
        view.updatePlaceholder()
        context.coordinator.showPicker(activeChip, in: view)
        if isFocused, !view.isFirstResponder, view.window != nil {
            DispatchQueue.main.async { view.becomeFirstResponder() }
        } else if !isFocused, view.isFirstResponder {
            DispatchQueue.main.async { view.resignFirstResponder() }
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: QuickLineTextView, context: Context) -> CGSize? {
        let width = proposal.width ?? 320
        let size = uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        return CGSize(width: width, height: max(size.height, 44))
    }

    private func attributed(_ text: String, font: UIFont?) -> NSAttributedString {
        let result = NSMutableAttributedString(
            string: text,
            attributes: [
                .font: font ?? UIFont.preferredFont(forTextStyle: .title3), .foregroundColor: UIColor.label,
            ])
        let length = result.length
        for range in tinted where range.location + range.length <= length {
            result.addAttributes(
                [
                    .foregroundColor: UIColor.systemBlue,
                    .backgroundColor: UIColor.systemBlue.withAlphaComponent(0.12),
                ], range: range)
        }
        return result
    }

    @MainActor
    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: QuickLineField
        var lastTinted: [NSRange] = []
        private var shownChip: MVQuickEventStore.Chip?
        private var host: UIHostingController<Picker>?

        init(_ parent: QuickLineField) {
            self.parent = parent
        }

        func textViewDidChange(_ textView: UITextView) {
            parent.onChange(textView.text)
            (textView as? QuickLineTextView)?.updatePlaceholder()
        }

        func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
            guard text == "\n" else { return true }
            parent.onReturn()
            return false
        }

        func textViewDidBeginEditing(_ textView: UITextView) {
            if !parent.isFocused { parent.isFocused = true }
        }

        func textViewDidEndEditing(_ textView: UITextView) {
            if parent.isFocused { parent.isFocused = false }
        }

        /// A picker chip puts its panel where the keyboard was, so the sheet does not jump; none
        /// brings the keyboard back. The panel is as tall as it lays out at the text size plus the
        /// home indicator's room it keeps below its content (never less than a keyboard, never
        /// more than half the screen, the rest scrolling inside it), so the system leaves it that
        /// room and its header is never pushed out at the top.
        func showPicker(_ chip: MVQuickEventStore.Chip?, in view: UITextView) {
            guard chip != shownChip else { return }
            shownChip = chip
            if let chip {
                let controller = UIHostingController(rootView: parent.picker(chip))
                let width = view.window?.bounds.width ?? view.bounds.width
                let fitting = controller.sizeThatFits(in: CGSize(width: width, height: .greatestFiniteMagnitude))
                let screen = view.window?.bounds.height ?? 800
                let bottom = view.window?.safeAreaInsets.bottom ?? 0
                let height = min(max(fitting.height + bottom, 290), screen * 0.5)
                controller.view.frame = CGRect(x: 0, y: 0, width: width, height: height)
                controller.view.autoresizingMask = [.flexibleWidth]
                controller.view.clipsToBounds = true
                controller.view.backgroundColor = .secondarySystemBackground
                host = controller
                view.inputView = controller.view
            } else {
                host = nil
                view.inputView = nil
            }
            view.reloadInputViews()
            if !view.isFirstResponder, view.window != nil { view.becomeFirstResponder() }
        }
    }
}

/// A text view with a placeholder that names the day the event goes to.
final class QuickLineTextView: UITextView {
    private let placeholderLabel = UILabel()

    var placeholder: String {
        get { placeholderLabel.text ?? "" }
        set { placeholderLabel.text = newValue }
    }

    override init(frame: CGRect, textContainer: NSTextContainer?) {
        super.init(frame: frame, textContainer: textContainer)
        placeholderLabel.textColor = .placeholderText
        placeholderLabel.font = UIFont.preferredFont(forTextStyle: .title3)
        placeholderLabel.adjustsFontForContentSizeCategory = true
        placeholderLabel.numberOfLines = 1
        placeholderLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(placeholderLabel)
        NSLayoutConstraint.activate([
            placeholderLabel.leadingAnchor.constraint(equalTo: leadingAnchor),
            placeholderLabel.topAnchor.constraint(equalTo: topAnchor, constant: 6),
            placeholderLabel.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor),
        ])
    }

    required init?(coder: NSCoder) {
        nil
    }

    func updatePlaceholder() {
        placeholderLabel.isHidden = !text.isEmpty
    }
}

/// A chip's picker, at the keyboard's height: the day, the time with the common lengths, the
/// length, the calendar, the reminder, the repeat rule.
private struct QuickPickerPanel: View {
    let store: MVQuickEventStore
    let chip: MVQuickEventStore.Chip
    let done: () -> Void

    /// The header holds the top: content taller than the room the panel was given gives way at
    /// the bottom, never by cutting Done and All day.
    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            content.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private var header: some View {
        HStack {
            if chip == .time {
                Button("All day") {
                    store.pickAllDay()
                    done()
                }
                .buttonStyle(.bordered)
            }
            Spacer(minLength: 4)
            Text(title).font(.subheadline).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.7)
            Spacer(minLength: 4)
            Button("Done", action: done).fontWeight(.semibold)
        }
        .lineLimit(1)
        .padding(.horizontal, 16)
        .frame(minHeight: 48)
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }

    private var title: String {
        switch chip {
        case .day: return "Day"
        case .time: return "Starts"
        case .length: return "Length"
        case .calendar: return "Calendar"
        case .reminder: return "Reminder"
        case .repeatRule: return "Repeat"
        case .guests, .more: return ""
        }
    }

    private var clock: MVCalendarClock { MVCalendarClock.current() }

    @ViewBuilder
    private var content: some View {
        switch chip {
        case .day: dayPicker
        case .time: timePicker
        case .length: lengthList
        case .calendar: calendarList
        case .reminder: reminderList
        case .repeatRule: repeatList
        case .guests, .more: EmptyView()
        }
    }

    private var dayPicker: some View {
        let form = store.form
        return CalendarDatePicker(
            day: form.startDay, minute: 12 * 60, mode: .date, style: .wheels, timeZone: clock.timeZone
        ) { day, _ in
            store.pickDay(day)
        }
    }

    private var timePicker: some View {
        let form = store.form
        return VStack(spacing: 8) {
            CalendarDatePicker(
                day: form.startDay, minute: store.timeWheelMinute, mode: .time, style: .wheels,
                timeZone: clock.timeZone
            ) { _, minute in
                store.pickTime(minute: minute)
            }
            lengthRows
        }
        .padding(.bottom, 8)
    }

    /// The common lengths in one row, which scrolls sideways when large text does not fit five.
    private var lengthRows: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            lengthRow([15, 30, 45, 60, 120])
                .padding(.horizontal, 16)
        }
    }

    private func lengthRow(_ lengths: [Int]) -> some View {
        HStack(spacing: 8) {
            ForEach(lengths, id: \.self) { minutes in
                lengthButton(minutes)
            }
        }
    }

    private func lengthButton(_ minutes: Int) -> some View {
        let chosen = !store.form.allDay && store.form.lengthMinutes == minutes
        return Button(MVQuickEventStore.lengthText(minutes)) { store.pickLength(minutes: minutes) }
            .buttonStyle(.bordered)
            .tint(chosen ? MVPalette.tint : Color.secondary)
            .font(.footnote)
            .fixedSize()
    }

    private var lengthList: some View {
        choiceList(
            [15, 30, 45, 60, 90, 120, 180, 240, 480].map { minutes in
                Choice(title: MVQuickEventStore.lengthText(minutes), chosen: store.form.lengthMinutes == minutes) {
                    store.pickLength(minutes: minutes)
                }
            })
    }

    private var calendarList: some View {
        let current = store.calendar?.id
        return choiceList(
            store.writableCalendars.map { calendar in
                Choice(
                    title: calendar.displayName, chosen: calendar.id == current,
                    colorHex: CalendarColor.resolve(calendar)
                ) {
                    store.pickCalendar(calendar.id)
                }
            })
    }

    private var reminderList: some View {
        let form = store.form
        var choices = [
            Choice(title: "No reminder", chosen: form.reminders.isEmpty) { store.pickReminders([]) }
        ]
        for offset in MVReminderPresets.offsets(allDay: form.allDay) {
            let reminder = MVEventForm.Reminder(offsetMinutes: offset)
            choices.append(
                Choice(
                    title: MVReminderPresets.text(offsetMinutes: offset, allDay: form.allDay, clock: clock),
                    chosen: form.reminders == [reminder]
                ) { store.pickReminders([reminder]) })
        }
        return choiceList(choices)
    }

    private var repeatList: some View {
        let form = store.form
        var choices = [Choice(title: "Never", chosen: form.rrule == nil) { store.pickRepeat(nil) }]
        for preset in RepeatRule.presets(for: form.startDay) {
            choices.append(
                Choice(title: preset.label, chosen: form.rrule == preset.rrule) { store.pickRepeat(preset.rrule) })
        }
        return choiceList(choices)
    }

    private struct Choice {
        let title: String
        let chosen: Bool
        var colorHex: String?
        let pick: () -> Void

        init(title: String, chosen: Bool, colorHex: String? = nil, pick: @escaping () -> Void) {
            self.title = title
            self.chosen = chosen
            self.colorHex = colorHex
            self.pick = pick
        }
    }

    private func choiceList(_ choices: [Choice]) -> some View {
        ScrollView {
            VStack(spacing: 0) {
                ForEach(Array(choices.enumerated()), id: \.offset) { _, choice in
                    choiceRow(choice)
                    Divider().padding(.leading, 16)
                }
            }
        }
    }

    private func choiceRow(_ choice: Choice) -> some View {
        Button(action: choice.pick) {
            HStack(spacing: 10) {
                if let hex = choice.colorHex {
                    Circle().fill(MVPalette.calendarColor(hex: hex)).frame(width: 10, height: 10)
                }
                Text(choice.title).foregroundStyle(.primary)
                Spacer(minLength: 0)
                if choice.chosen { Image(systemName: "checkmark").foregroundStyle(MVPalette.tint) }
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
