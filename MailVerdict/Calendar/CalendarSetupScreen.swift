import MailVerdictKit
import SwiftUI

/// What a person without a calendar server sees: what the two areas are, and how to connect one —
/// through the assistant, or on the web.
struct CalendarSetupScreen: View {
    let environment: AppEnvironment
    let connection: AppEnvironment.Connection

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
                Text(
                    "MailVerdict shows the calendars and address books of your own server, for example Nextcloud. Connect it once; both then appear here, with their own tabs, and on the web."
                )
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                Button {
                    environment.navigationPath.append(.assistantSetup)
                } label: {
                    Label("Set up with the assistant", systemImage: "sparkles")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                Text("Or connect the server in MailVerdict on the web, under Settings.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .padding(.horizontal, 32)
            .padding(.top, 48)
        }
        #if DEBUG
            .screenshotReady(route: .calendarSetup, environment: environment, connection: connection)
        #endif
    }
}
