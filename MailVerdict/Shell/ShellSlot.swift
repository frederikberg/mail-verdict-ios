import MailVerdictKit
import SwiftUI

/// The one slot directly above the bar, shared by the three root screens. A toast (Undo among
/// them) is drawn alone in it by the root toast host; while one shows, the slot steps aside.
/// Otherwise it holds the area's offline capsule and its Today pill side by side, the capsule in
/// its short form while Today is beside it (`MVShellSlot`).
struct ShellSlot<Capsule: View, Today: View>: View {
    let toasts: MVToastStore
    let todayWanted: Bool
    let capsule: (_ besideToday: Bool) -> Capsule
    let today: () -> Today

    init(
        toasts: MVToastStore, todayWanted: Bool, @ViewBuilder capsule: @escaping (_ besideToday: Bool) -> Capsule,
        @ViewBuilder today: @escaping () -> Today
    ) {
        self.toasts = toasts
        self.todayWanted = todayWanted
        self.capsule = capsule
        self.today = today
    }

    var body: some View {
        let layout = MVShellSlot.layout(toastShowing: toasts.current != nil, todayWanted: todayWanted)
        HStack(spacing: 8) {
            if layout.showsCapsule { capsule(layout.capsuleBesideToday) }
            if layout.showsToday { today() }
        }
    }
}

extension ShellSlot where Today == EmptyView {
    /// An area without a Today pill.
    init(toasts: MVToastStore, @ViewBuilder capsule: @escaping (_ besideToday: Bool) -> Capsule) {
        self.init(toasts: toasts, todayWanted: false, capsule: capsule) { EmptyView() }
    }
}
