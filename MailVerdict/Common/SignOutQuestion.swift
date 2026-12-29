import MailVerdictKit
import SwiftUI

/// Asked before signing out, from Settings and from the set-up screens alike: what goes with it, and
/// that the way back in does not.
struct SignOutQuestion: ViewModifier {
    let environment: AppEnvironment
    @Binding var isAsking: Bool

    func body(content: Content) -> some View {
        content.confirmationDialog("Sign out on this iPhone?", isPresented: $isAsking, titleVisibility: .visible) {
            Button("Sign Out", role: .destructive) { environment.signOut() }
        } message: {
            Text(message)
        }
    }

    private var message: String {
        var parts = ["You will not need your Mail Key to come back, only your sign-in."]
        let unsent = environment.connection?.unsent.mails.count ?? 0
        if unsent > 0 {
            parts.append(
                "\(MVCount.messages(unsent)) not sent \(unsent == 1 ? "stays" : "stay") on this iPhone until you do.")
        }
        parts.append(
            "Events and contacts you have not finished, and changes still waiting for a connection, are lost.")
        return parts.joined(separator: " ")
    }
}
