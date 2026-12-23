import MailVerdictKit
import SwiftUI

/// What a person without a calendar server sees, from the row on Mailboxes or from Settings: what
/// the two areas are, and one way to connect a server that always works here: the assistant's
/// set-up chat where the assistant can set accounts up, otherwise MailVerdict on the web. "Not
/// interested" takes the row off Mailboxes on this phone; this page stays in Settings.
struct AreasSetupScreen: View {
    let environment: AppEnvironment
    let connection: AppEnvironment.Connection

    @Environment(\.openURL) private var openURL

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                Image(systemName: "calendar")
                    .font(.system(size: 40, weight: .medium))
                    .foregroundStyle(MVPalette.tint)
                    .frame(width: 88, height: 88)
                    .background(MVPalette.tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 24))
                    .accessibilityHidden(true)
                Text("Calendar and contacts")
                    .font(.title2.weight(.bold))
                    .multilineTextAlignment(.center)
                Text(
                    "MailVerdict shows the calendars and address books of your own server, for example Nextcloud. Connect it once; both then appear here, with their own tabs, and on the web."
                )
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                offerButton
                if offer == .assistant {
                    Text("Or connect the server in MailVerdict on the web, under Settings.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                notInterested
            }
            .padding(.horizontal, 32)
            .padding(.top, 48)
            .padding(.bottom, 24)
        }
        .navigationBarTitleDisplayMode(.inline)
        #if DEBUG
            .screenshotReady(route: .calendarSetup, environment: environment, connection: connection)
        #endif
    }

    private var offer: MVAreasSetupOffer {
        MVAreasSetupOffer.make(
            assistantCanSetUpAccounts: connection.assistant.canSetUpAccounts, backendURL: environment.backendURL)
    }

    @ViewBuilder
    private var offerButton: some View {
        switch offer {
        case .assistant:
            Button(action: setUpWithAssistant) {
                Label("Set Up with the Assistant", systemImage: AssistantSymbols.assistant)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
        case .web(let url):
            Button {
                openURL(url)
            } label: {
                Label("Open MailVerdict on the Web", systemImage: "safari")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            Text("Connect the server there, under Settings. It then appears here too.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        case .unavailable:
            Text("Connect the server in MailVerdict on the web, under Settings. It then appears here too.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
    }

    /// Only while the row is still on Mailboxes: from Settings, after it was put away, there is
    /// nothing left to put away.
    @ViewBuilder
    private var notInterested: some View {
        if environment.shell.showsSetupRow {
            VStack(spacing: 8) {
                Button("Not Interested", action: putRowAway)
                    .fontWeight(.semibold)
                    .frame(minHeight: 44)
                    .padding(.top, 12)
                Text("Takes the row off Mailboxes. This page stays under Settings.")
                    .font(.footnote)
                    .foregroundStyle(.tertiary)
                    .multilineTextAlignment(.center)
            }
        }
    }

    private func setUpWithAssistant() {
        environment.requestedSetupKind = .calendarAndContacts
        environment.navigationPath.append(.assistantSetup)
    }

    private func putRowAway() {
        environment.shell.dismissSetupRow()
        if environment.navigationPath.last == .calendarSetup { environment.navigationPath.removeLast() }
    }
}
