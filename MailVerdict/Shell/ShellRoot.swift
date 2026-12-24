import MailVerdictKit
import SwiftUI

/// The root of the app's one navigation stack: Mailboxes, the calendar or the contacts list, with
/// the bar that switches between them as its bottom inset, or in a short window (a phone on its
/// side) as a rail at its leading edge, where a row under the content would take its height. Pushed screens cover the root and its
/// bar alike. Without the calendar and contacts areas this is Mailboxes alone, with its own
/// bottom bar, exactly as before the areas existed.
struct ShellRoot: View {
    let environment: AppEnvironment
    let connection: AppEnvironment.Connection

    @State private var calendarStore: MVCalendarStore?

    private var shell: MVShell { environment.shell }

    var body: some View {
        content
            #if DEBUG
                .onChange(of: debugSummary, initial: true) { _, summary in
                    ShellDebugState.shared.recordShell(summary)
                }
            #endif
    }

    /// Without the areas on offer, Mailboxes exactly as it was: no inset, nothing read.
    @ViewBuilder
    private var content: some View {
        if shell.areasAreOffered {
            shelled
        } else {
            MailboxesScreen(environment: environment, connection: connection)
        }
    }

    private var shelled: some View {
        root
            .safeAreaInset(edge: .bottom, spacing: 0) { if !shell.isShortWindow { bar } }
            .safeAreaInset(edge: .leading, spacing: 0) { if shell.isShortWindow { rail } }
            .task { await readServers() }
            .task(id: shell.areasAreReachable) { holdCalendarStore() }
            .onChange(of: connection.calendarServers.hasCalendarServer) { _, has in
                serversChanged(has)
            }
            .onChange(of: shell.barShows(path: environment.navigationPath), initial: true) { _, _ in
                announceBarIfDue()
            }
    }

    #if DEBUG
        private var debugSummary: [String: String] {
            [
                "offered": "\(shell.areasAreOffered)", "reachable": "\(shell.areasAreReachable)",
                "area": shell.shownArea.rawValue, "barShows": "\(shell.barShows(path: environment.navigationPath))",
                "setupRow": "\(shell.showsSetupRow)", "mailboxesKeepsItsBar": "\(shell.mailboxesKeepsItsBar)",
                "hasCalendarServer": shell.hasCalendarServer.map { "\($0)" } ?? "unknown",
                "mailDot": "\(connection.deviceBadge.showsMailDot)",
            ]
        }
    #endif

    @ViewBuilder
    private var root: some View {
        switch shell.shownArea {
        case .mail:
            MailboxesScreen(environment: environment, connection: connection)
        case .calendar:
            CalendarScreen(environment: environment, connection: connection)
        case .contacts:
            ContactsScreen(environment: environment, connection: connection, placement: .root)
        }
    }

    /// Only on a root, never while selecting there; a pushed screen covers it by construction.
    @ViewBuilder
    private var bar: some View {
        if shell.barShows(path: []) {
            ShellBar(
                shell: shell, invitations: calendarStore?.invitationCount,
                mailDot: connection.deviceBadge.showsMailDot, search: search, create: create
            )
            .onGeometryChange(for: CGFloat.self) { proxy in
                proxy.size.height
            } action: { height in
                shell.barHeight = Double(height)
            }
        }
    }

    /// The same bar standing at the leading edge; nothing floats above it, so it lifts nothing.
    @ViewBuilder
    private var rail: some View {
        if shell.barShows(path: []) {
            ShellBar(
                shell: shell, invitations: calendarStore?.invitationCount,
                mailDot: connection.deviceBadge.showsMailDot, isRail: true, search: search, create: create
            )
            .onAppear { shell.barHeight = 0 }
        }
    }

    private func search() {
        if shell.shownArea == .mail {
            environment.navigationPath.append(.search(initialQuery: nil))
        } else {
            shell.ask(.search)
        }
    }

    private func create() {
        if shell.shownArea == .mail {
            guard environment.presentedCompose == nil else { return }
            environment.presentedCompose = ComposeIntent(kind: .new(accountId: nil))
        } else {
            shell.ask(.create)
        }
    }

    /// Whether the person has a calendar server is read only where the areas are offered, so an
    /// app without them asks the server nothing new.
    private func readServers() async {
        guard shell.areasAreOffered else { return }
        connection.calendarServers.subscribeToLive(connection.liveEventHub)
        await connection.calendarServers.load()
    }

    private func serversChanged(_ has: Bool?) {
        guard let has else { return }
        if let path = shell.serversChanged(hasCalendarServer: has, path: environment.navigationPath) {
            environment.navigationPath = path
        }
    }

    /// The tab's badge reads the calendar's own count; the store is the one the calendar screens
    /// use, made here only once the bar shows. The count is read here, and the store follows it
    /// on the live events, without the List ever being opened.
    private func holdCalendarStore() {
        guard shell.areasAreReachable else { return }
        let store = CalendarStoreHolder.shared.store(for: connection, serverURL: environment.backendURL)
        calendarStore = store
        store.refreshInvitationCount()
    }

    private func announceBarIfDue() {
        guard shell.takeAnnouncement(path: environment.navigationPath) else { return }
        environment.toasts.show(MVToast(variant: .info, message: MVShell.barAnnouncement, duration: 8))
    }
}
