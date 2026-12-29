import MailVerdictKit
import SwiftUI

#if DEBUG

    /// One screen the Mac workflow can drive the app into and capture — a stable id (matches
    /// `-MVFixtureScreen <id>` and what `GET /screen/current` reports), a destination to
    /// navigate to, and an optional async step run after arriving (ticking a row into select
    /// mode, opening a sheet over it, …) for a state that is not itself a `Route`/`ComposeIntent`.
    struct MVScreenshotEntry: Sendable {
        enum Destination: Sendable, Equatable {
            /// Mailboxes — the root, already on screen with no navigation needed.
            case root
            /// An area's root under the shell's bar, restored at launch like a cold start; its
            /// root screen reports itself as Mailboxes or as the area's root route does.
            case area(MVRootArea)
            case route(Route)
            case compose(ComposeIntent)
            /// The screens between the sign-in and the mailbox, which take the shell's place.
            case deviceSetup
        }

        let id: String
        let destination: Destination
        /// The phone on its side. Every launch turns the screen to what its entry (or the launch's
        /// `-MVFixtureLandscape`) asks for before navigating (`FixtureOrientation`), so a landscape
        /// picture never leaves the simulator on its side for the next screen of a sweep.
        let landscape: Bool
        let prepare: (@MainActor @Sendable (AppEnvironment, AppEnvironment.Connection) async -> Void)?

        init(
            id: String, destination: Destination, landscape: Bool = false,
            prepare: (@MainActor @Sendable (AppEnvironment, AppEnvironment.Connection) async -> Void)? = nil
        ) {
            self.id = id
            self.destination = destination
            self.landscape = landscape
            self.prepare = prepare
        }

        var isRoot: Bool {
            destination == .root || destination == .area(.mail)
        }

        func matchesRoute(_ route: Route) -> Bool {
            if case .area(let area) = destination { return area.rootRoute == route }
            return destination == .route(route)
        }

        func matchesCompose(_ intent: ComposeIntent) -> Bool {
            destination == .compose(intent)
        }
    }

    /// Turns the screen upright or on its side for a fixture launch, before anything is navigated
    /// to: the simulator keeps the orientation the last app asked for, and nothing else turns it back.
    @MainActor
    enum FixtureOrientation {
        static func turn(landscape: Bool) {
            guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first
            else { return }
            let wanted: UIInterfaceOrientationMask = landscape ? .landscapeRight : .portrait
            scene.requestGeometryUpdate(.iOS(interfaceOrientations: wanted))
        }
    }

    /// The one list every feature's own screenshot entries concatenate into — never edited by a
    /// feature block. A block adds entries to its own `<Feature>Screenshots.entries` (one stub
    /// file per feature directory, exactly like the route stubs) and this file needs no change to
    /// pick them up.
    enum ScreenshotRegistry {
        static let all: [MVScreenshotEntry] =
            MailboxesScreenshots.entries
            + MailListScreenshots.entries
            + ReaderScreenshots.entries
            + ComposerScreenshots.entries
            + SearchScreenshots.entries
            + SpamReviewScreenshots.entries
            + OrdersScreenshots.entries
            + NotificationsScreenshots.entries
            + SettingsScreenshots.entries
            + AccountsScreenshots.entries
            + PushScreenshots.entries
            + AssistantScreenshots.entries
            + ContactsScreenshots.entries
            + CalendarScreenshots.entries
            + CalendarGridScreenshots.entries
            + ShellScreenshots.entries
            + CalendarEditingScreenshots.entries
            + SecurityScreenshots.entries

        static func entry(id: String) -> MVScreenshotEntry? {
            all.first { $0.id == id }
        }
    }

    /// What `GET /screen/current` reports — set by the screen itself once it has actually
    /// appeared (`View.screenshotReady*` below), never by whatever triggered the navigation. A
    /// sign-in gate or a crash never calls this, so the debug bridge can never be made to claim a
    /// screen it never reached.
    final class ScreenshotReporter: @unchecked Sendable {
        static let shared = ScreenshotReporter()

        private let lock = NSLock()
        private var _currentId: String?

        var currentId: String? {
            lock.lock()
            defer { lock.unlock() }
            return _currentId
        }

        func report(_ id: String) {
            lock.lock()
            defer { lock.unlock() }
            _currentId = id
        }
    }

    extension View {
        /// Applied by the root (Mailboxes) screen only — the one entry point with no `Route` of
        /// its own to match against.
        func screenshotReadyRoot(environment: AppEnvironment, connection: AppEnvironment.Connection) -> some View {
            task {
                guard MVFixtureLaunch.isEnabled(), let targetId = MVFixtureLaunch.targetScreenId(),
                    let entry = ScreenshotRegistry.entry(id: targetId), entry.isRoot
                else { return }
                await entry.prepare?(environment, connection)
                ScreenshotReporter.shared.report(entry.id)
            }
        }

        /// Applied by the set-up screen, which has no connection of its own to show; the fixture run's
        /// stays underneath.
        func screenshotReadyDeviceSetup(environment: AppEnvironment) -> some View {
            task {
                guard MVFixtureLaunch.isEnabled(), let targetId = MVFixtureLaunch.targetScreenId(),
                    let entry = ScreenshotRegistry.entry(id: targetId), entry.destination == .deviceSetup,
                    let connection = environment.connection
                else { return }
                await entry.prepare?(environment, connection)
                ScreenshotReporter.shared.report(entry.id)
            }
        }

        /// Applied by a route-reached screen to its own body, passing the exact `Route` it was
        /// constructed with — `RootView`'s `navigationDestination` switch already has this value
        /// for every case, so there is nothing to re-derive.
        func screenshotReady(
            route: Route, environment: AppEnvironment, connection: AppEnvironment.Connection
        ) -> some View {
            task {
                guard MVFixtureLaunch.isEnabled(), let targetId = MVFixtureLaunch.targetScreenId(),
                    let entry = ScreenshotRegistry.entry(id: targetId), entry.matchesRoute(route)
                else { return }
                await entry.prepare?(environment, connection)
                ScreenshotReporter.shared.report(entry.id)
            }
        }

        /// Applied by `ComposerScreen` to its own body, passing the `ComposeIntent` it was
        /// presented with.
        func screenshotReady(
            compose intent: ComposeIntent, environment: AppEnvironment, connection: AppEnvironment.Connection
        ) -> some View {
            task {
                guard MVFixtureLaunch.isEnabled(), let targetId = MVFixtureLaunch.targetScreenId(),
                    let entry = ScreenshotRegistry.entry(id: targetId), entry.matchesCompose(intent)
                else { return }
                await entry.prepare?(environment, connection)
                ScreenshotReporter.shared.report(entry.id)
            }
        }
    }

#endif
