import MailVerdictKit
import SwiftUI

/// The calendar servers as a section of a settings form: each server's state in words and the one
/// thing the phone can do about it, Sync now or, where the server says the sign-in was refused,
/// Change password (`MVCalendarServerRow`). Adding, pausing and removing a server happen on the
/// web. A form that embeds the section also applies `CalendarServersPasswordSheet` to itself,
/// since a sheet hung on a section belongs to its rows and goes with them.
struct CalendarServersSection: View {
    let store: MVCalendarServersStore
    let sheet: CalendarServersSheetState

    var body: some View {
        Section {
            if let accounts = store.accounts, accounts.isEmpty {
                Text("No calendar server is connected.").foregroundStyle(.secondary)
            } else if store.accounts == nil, let failure = store.loadFailure {
                HStack {
                    Text(failure).foregroundStyle(.secondary)
                    Spacer()
                    Button("Retry") { Task { await store.load() } }.fontWeight(.semibold)
                }
            } else if store.accounts == nil {
                ProgressView().frame(maxWidth: .infinity)
            }
            ForEach(store.rows) { row in
                CalendarServerRowView(
                    row: row, working: store.working == row.id, failure: store.actionFailure[row.id]
                ) { action in
                    switch action {
                    case .syncNow: Task { await store.syncNow(row.id) }
                    case .changePassword: sheet.changingPassword = row
                    }
                }
            }
        } header: {
            Text("Calendar servers")
        } footer: {
            Text("Servers are added and removed on the web.")
        }
    }
}

/// Which server's password is being changed; the rows write it, the form's sheet reads it.
@Observable
@MainActor
final class CalendarServersSheetState {
    var changingPassword: MVCalendarServerRow?
}

/// Hung on the form that embeds `CalendarServersSection`.
struct CalendarServersPasswordSheet: ViewModifier {
    let store: MVCalendarServersStore
    @Bindable var sheet: CalendarServersSheetState

    func body(content: Content) -> some View {
        content.sheet(item: $sheet.changingPassword) { row in
            CalendarServerPasswordForm(row: row, store: store)
        }
    }
}

private struct CalendarServerRowView: View {
    let row: MVCalendarServerRow
    let working: Bool
    let failure: String?
    let act: (MVCalendarServerRow.Action) -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// The state beside the remedies; at the accessibility sizes the remedies go under it, where
    /// two narrow columns would hyphenate both.
    var body: some View {
        let large = dynamicTypeSize.isAccessibilitySize
        let layout =
            large ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: 12))
        return layout {
            state
            if !large { Spacer(minLength: 8) }
            remedies(alignment: large ? .leading : .trailing)
        }
        .accessibilityElement(children: .combine)
    }

    private var state: some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: symbol)
                .foregroundStyle(tint)
                .frame(width: 24)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(row.name).font(.body)
                Text(row.detail)
                    .font(.subheadline)
                    .foregroundStyle(detailTint)
                if let failure {
                    Text(failure).font(.footnote).foregroundStyle(MVPalette.destructive)
                }
            }
        }
    }

    /// The remedies one under the other, the first in the tint's weight.
    @ViewBuilder
    private func remedies(alignment: HorizontalAlignment) -> some View {
        if working {
            ProgressView()
        } else if !row.actions.isEmpty {
            VStack(alignment: alignment, spacing: 0) {
                ForEach(Array(row.actions.enumerated()), id: \.offset) { index, action in
                    actionButton(action, primary: index == 0)
                }
            }
        }
    }

    private func actionButton(_ action: MVCalendarServerRow.Action, primary: Bool) -> some View {
        Button(action.title) { act(action) }
            .buttonStyle(.borderless)
            .fontWeight(primary ? .semibold : .regular)
            .multilineTextAlignment(dynamicTypeSize.isAccessibilitySize ? .leading : .trailing)
            .frame(minHeight: 44)
    }

    private var symbol: String {
        switch row.status {
        case .healthy: return "checkmark"
        // Synced and listing nothing reads as a server that let nobody in, never as all fine.
        case .listsNothing: return "exclamationmark.circle"
        case .syncing: return "arrow.triangle.2.circlepath"
        case .retrying: return "exclamationmark.arrow.triangle.2.circlepath"
        case .failing: return "exclamationmark.triangle"
        case .paused: return "pause.circle"
        }
    }

    private var tint: Color {
        switch row.status {
        case .healthy: return .green
        case .syncing, .paused: return .secondary
        case .retrying, .listsNothing: return MVPalette.calendarWaits
        case .failing: return MVPalette.destructive
        }
    }

    private var detailTint: Color {
        switch row.status {
        case .failing: return MVPalette.destructive
        case .retrying: return MVPalette.calendarWaits
        case .healthy, .listsNothing, .syncing, .paused: return .secondary
        }
    }
}

/// A new password for one server. What was typed stays when the server refuses it, beside the
/// reason; the sheet cannot be swiped away while it holds a password.
private struct CalendarServerPasswordForm: View {
    let row: MVCalendarServerRow
    let store: MVCalendarServersStore

    @Environment(\.dismiss) private var dismiss
    @State private var password = ""
    @State private var refusal: String?
    @State private var saving = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    SecureField("New password", text: $password)
                        .textContentType(.password)
                        .submitLabel(.done)
                        .onSubmit(save)
                } footer: {
                    footer
                }
            }
            .navigationTitle(row.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbar }
            .interactiveDismissDisabled(!password.isEmpty)
        }
    }

    @ViewBuilder
    private var footer: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Use an app password where the server offers one. The server connects again with it.")
            if let refusal {
                Text(refusal).foregroundStyle(MVPalette.destructive)
            }
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            Button("Cancel") { dismiss() }
        }
        ToolbarItem(placement: .confirmationAction) {
            Button("Save", action: save).disabled(password.isEmpty || saving)
        }
    }

    private func save() {
        guard !saving, !password.isEmpty else { return }
        saving = true
        Task {
            let reason = await store.changePassword(row.id, to: password)
            saving = false
            if let reason {
                refusal = reason
            } else {
                dismiss()
            }
        }
    }
}

/// The servers' section on a screen of its own, until the calendar's settings screen embeds it;
/// reached from Settings → Calendar and contacts.
struct CalendarServersScreen: View {
    let environment: AppEnvironment
    let connection: AppEnvironment.Connection

    @State private var sheet = CalendarServersSheetState()

    var body: some View {
        Form {
            CalendarServersSection(store: connection.calendarServers, sheet: sheet)
        }
        .navigationTitle("Calendar and contacts")
        .navigationBarTitleDisplayMode(.inline)
        .modifier(CalendarServersPasswordSheet(store: connection.calendarServers, sheet: sheet))
        .refreshable { await connection.calendarServers.load() }
        .task { await connection.calendarServers.load() }
        #if DEBUG
            .screenshotReady(route: .calendarServers, environment: environment, connection: connection)
        #endif
    }
}
