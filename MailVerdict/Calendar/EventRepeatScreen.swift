import MailVerdictKit
import SwiftUI

/// Repeat: Never, the common rules named for the event's own day, a stored rule the form cannot
/// show kept as it is (ticked, in words), and Custom.
struct EventRepeatScreen: View {
    let store: MVEventFormStore
    @Environment(\.dismiss) private var dismiss

    private var clock: MVCalendarClock { MVCalendarClock.current() }

    var body: some View {
        List {
            Section {
                row("Never", chosen: store.form.rrule == nil) { pick(nil) }
                ForEach(RepeatRule.presets(for: store.form.startDay), id: \.rrule) { preset in
                    row(preset.label, chosen: store.form.rrule == preset.rrule) { pick(preset.rrule) }
                }
                if store.form.keepsUnknownRule(timeZone: clock.timeZone) {
                    row("Keep: \(store.form.repeatText(timeZone: clock.timeZone))", chosen: true) { dismiss() }
                }
            }
            Section {
                NavigationLink("Custom…") {
                    EventCustomRepeatScreen(store: store, onDone: { dismiss() })
                }
            }
        }
        .navigationTitle("Repeat")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func pick(_ rrule: String?) {
        store.update { $0.rrule = rrule }
        dismiss()
    }

    private func row(_ title: String, chosen: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(title).foregroundStyle(.primary)
                Spacer(minLength: 8)
                if chosen { Image(systemName: "checkmark").foregroundStyle(MVPalette.tint) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// Every n days, weeks on chosen weekdays, months on the day or the nth weekday, or years; ending
/// never, on a date, or after a number of times. The rule is said in words on top as it is built,
/// and every change reaches the form at once, so Back keeps it as Done does. Opened on an event
/// that does not repeat, the rule it shows is the form's at once: the words on top, the rows and
/// the form's Repeat never disagree.
private struct EventCustomRepeatScreen: View {
    let store: MVEventFormStore
    let onDone: () -> Void

    @State private var rule: RepeatRule
    @State private var monthlyByWeekday = false

    init(store: MVEventFormStore, onDone: @escaping () -> Void) {
        self.store = store
        self.onDone = onDone
        let zone = MVCalendarClock.current().timeZone
        let parsed = store.form.rrule.flatMap { RepeatRule.parse($0, timeZone: zone) }
        let start = parsed ?? RepeatRule(frequency: .weekly, weekdays: [store.form.startDay.weekday])
        _rule = State(initialValue: start)
        if case .weekday = start.monthly {
            _monthlyByWeekday = State(initialValue: true)
        }
    }

    private var clock: MVCalendarClock { MVCalendarClock.current() }

    private var sentence: String {
        var form = store.form
        form.rrule = built.rrule(allDay: form.allDay, timeZone: clock.timeZone)
        return form.repeatText(timeZone: clock.timeZone)
    }

    /// The rule with the month's choice applied to the event's own day.
    private var built: RepeatRule {
        var result = rule
        if result.frequency == .monthly {
            let day = store.form.startDay
            result.monthly = monthlyByWeekday ? .weekday(nth: (day.day - 1) / 7 + 1, day.weekday) : .day(day.day)
        } else {
            result.monthly = nil
        }
        if result.frequency != .weekly { result.weekdays = [] }
        return result
    }

    var body: some View {
        Form {
            Section {
                Text(sentence).font(.headline)
            }
            Section {
                Picker("Repeats", selection: frequencyBinding) {
                    Text("Daily").tag(RepeatRule.Frequency.daily)
                    Text("Weekly").tag(RepeatRule.Frequency.weekly)
                    Text("Monthly").tag(RepeatRule.Frequency.monthly)
                    Text("Yearly").tag(RepeatRule.Frequency.yearly)
                }
                Stepper(value: intervalBinding, in: 1...99) {
                    Text("Every \(rule.interval) \(unitName)")
                }
            }
            if rule.frequency == .weekly { weekdaysSection }
            if rule.frequency == .monthly { monthlySection }
            endSection
        }
        .navigationTitle("Custom")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { if store.form.rrule == nil { apply() } }
        .onChange(of: rule) { _, _ in apply() }
        .onChange(of: monthlyByWeekday) { _, _ in apply() }
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Done") {
                    apply()
                    onDone()
                }
            }
        }
    }

    private func apply() {
        let value = built.rrule(allDay: store.form.allDay, timeZone: clock.timeZone)
        store.update { $0.rrule = value }
    }

    private var unitName: String {
        let one = rule.interval == 1
        switch rule.frequency {
        case .daily: return one ? "day" : "days"
        case .weekly: return one ? "week" : "weeks"
        case .monthly: return one ? "month" : "months"
        case .yearly: return one ? "year" : "years"
        }
    }

    private var weekdaysSection: some View {
        Section("On") {
            ForEach(MVWeekday.allCases, id: \.self) { weekday in
                Button {
                    toggle(weekday)
                } label: {
                    HStack {
                        Text(weekday.name).foregroundStyle(.primary)
                        Spacer(minLength: 8)
                        if rule.weekdays.contains(weekday) {
                            Image(systemName: "checkmark").foregroundStyle(MVPalette.tint)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func toggle(_ weekday: MVWeekday) {
        if let index = rule.weekdays.firstIndex(of: weekday) {
            if rule.weekdays.count > 1 { rule.weekdays.remove(at: index) }
        } else {
            rule.weekdays.append(weekday)
        }
    }

    private var monthlySection: some View {
        let day = store.form.startDay
        let nth = ["first", "second", "third", "fourth", "fifth"][min(4, (day.day - 1) / 7)]
        return Section {
            Picker("On", selection: $monthlyByWeekday) {
                Text("Day \(day.day)").tag(false)
                Text("The \(nth) \(day.weekday.name)").tag(true)
            }
            .pickerStyle(.inline)
            .labelsHidden()
        }
    }

    private var endSection: some View {
        Section("Ends") {
            Picker("Ends", selection: endKindBinding) {
                Text("Never").tag(0)
                Text("On a date").tag(1)
                Text("After a number of times").tag(2)
            }
            .pickerStyle(.inline)
            .labelsHidden()
            endDetail
        }
    }

    @ViewBuilder
    private var endDetail: some View {
        switch rule.end {
        case .never:
            EmptyView()
        case .until(let day):
            CalendarDatePicker(day: day, minute: 12 * 60, mode: .date, style: .compact, timeZone: clock.timeZone) {
                picked, _ in
                rule.end = .until(picked)
            }
        case .count(let count):
            Stepper(value: countBinding(count), in: 1...999) {
                Text(count == 1 ? "1 time" : "\(count) times")
            }
        }
    }

    private var frequencyBinding: Binding<RepeatRule.Frequency> {
        Binding(get: { rule.frequency }, set: { value in rule.frequency = value })
    }

    private var intervalBinding: Binding<Int> {
        Binding(get: { rule.interval }, set: { value in rule.interval = value })
    }

    private var endKindBinding: Binding<Int> {
        Binding(
            get: {
                switch rule.end {
                case .never: return 0
                case .until: return 1
                case .count: return 2
                }
            },
            set: { value in
                switch value {
                case 1: rule.end = .until(store.form.startDay.adding(days: 30))
                case 2: rule.end = .count(10)
                default: rule.end = .never
                }
            })
    }

    private func countBinding(_ count: Int) -> Binding<Int> {
        Binding(get: { count }, set: { value in rule.end = .count(value) })
    }
}
