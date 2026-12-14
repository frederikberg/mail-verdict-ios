import MailVerdictKit
import Push

extension PushCoordinator: LiveEventSubscriber {
    /// A dismissal anywhere — the web's bell, another device, this app's own reader — can leave a
    /// banner on this phone for mail already dealt with, and changes the badge; so does a sync
    /// notification raised or acknowledged.
    func apply(_ invalidations: [MVLiveInvalidation]) {
        guard PushReconciler.changesBadge(invalidations) else { return }
        Task { await reconcile() }
    }
}
