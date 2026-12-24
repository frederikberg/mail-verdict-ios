import Foundation
import XCTest

@testable import MailVerdictKit

/// Every method is `async`: a `@MainActor` test class whose methods are all synchronous crashes the
/// Linux test runner.
@MainActor
final class ShellTests: XCTestCase {
    private var suiteNames: [String] = []

    override func tearDown() async throws {
        for name in suiteNames { UserDefaults().removePersistentDomain(forName: name) }
        suiteNames = []
    }

    private func freshDefaults() -> UserDefaults {
        let name = "shell-tests-\(UUID().uuidString)"
        suiteNames.append(name)
        return UserDefaults(suiteName: name)!
    }

    /// A real run's shell, its server offering the areas (`on`) or not, with the calendar servers
    /// as last read (`nil`: not read).
    private func makeShell(on: Bool, servers: Bool?, defaults: UserDefaults? = nil) -> MVShell {
        let shell = MVShell(defaults: defaults ?? freshDefaults())
        _ = shell.serverAnswered(features: on ? ["calendar_contacts"] : [], path: [])
        if let servers { _ = shell.serversChanged(hasCalendarServer: servers, path: []) }
        return shell
    }

    private let event = Route.calendarEvent(MVEventKey(objectId: "e", recurrenceId: nil))
    private let folder = ListScope.folder(accountId: UUID(), folderId: UUID())

    /// Every path a push tap, a shortcut or a restored mail path can set today.
    private var mailPaths: [[Route]] {
        let messageId = UUID()
        let reader = Route.reader(ReaderContext(source: .list(folder), messageId: messageId))
        return [
            [], [.notifications], [.assistant], [.assistant, .assistantChat(UUID())],
            [.list(folder, aroundMessageId: nil)], [.list(folder, aroundMessageId: messageId), reader],
            [.orders], [.search(initialQuery: nil)], [.settings, .accounts],
        ]
    }

    // MARK: The switch off: today's app

    func testWithTheSwitchOffNothingOfTheAreasShowsWhateverTheServersAre() async {
        for servers in [true, false, nil] as [Bool?] {
            let shell = makeShell(on: false, servers: servers)
            XCTAssertFalse(shell.areasAreOffered)
            XCTAssertFalse(shell.areasAreReachable)
            XCTAssertEqual(shell.shownArea, .mail)
            XCTAssertFalse(shell.barShows(path: []), "servers \(String(describing: servers))")
            XCTAssertTrue(shell.mailboxesKeepsItsBar)
            XCTAssertFalse(shell.showsSetupRow)
            XCTAssertFalse(shell.showsSettingsRow)
            XCTAssertFalse(shell.takeAnnouncement(path: []))
        }
    }

    func testWithTheSwitchOffEveryPathLandsExactlyAsGivenAndOnMailboxes() async {
        let shell = makeShell(on: false, servers: true)
        let paths = mailPaths + [[.calendar], [event], [.contacts, .person(.contact(UUID()))]]
        for path in paths {
            XCTAssertEqual(shell.land(on: path), path)
            XCTAssertNil(shell.normalized(path))
            XCTAssertEqual(shell.shownArea, .mail)
        }
        XCTAssertNil(shell.serversChanged(hasCalendarServer: false, path: [.settings, .accounts]))
    }

    func testWithTheSwitchOffNoDestinationOfTheAreasOpens() async {
        let shell = makeShell(on: false, servers: true)
        let areaRoutes: [Route] = [
            .calendar, event, .calendarInvitations, .calendarSearch, .calendarSettings, .calendarPage(UUID()),
            .calendarSetup, .calendarServers, .contacts, .contactsSearch, .person(.contact(UUID())),
            .person(.address(email: "a@example.org", name: nil)), .contactGroup("Family"), .addressBooks,
        ]
        for route in areaRoutes {
            XCTAssertTrue(route.isCalendarOrContacts, "\(route)")
            XCTAssertFalse(shell.allows(route, fixtureMode: false), "\(route)")
        }
        for route in mailPaths.flatMap({ $0 }) {
            XCTAssertTrue(shell.allows(route, fixtureMode: false), "\(route)")
        }
    }

    func testARealRunOffersNothingBeforeTheServerSaysSo() async {
        let shell = MVShell(defaults: freshDefaults())
        XCTAssertNil(shell.switchIsOn)
        XCTAssertFalse(shell.areasAreOffered)
    }

    // MARK: When the bar shows

    func testTheBarShowsOnARootOnlyWithTheSwitchAServerAndNoSelection() async {
        for on in [false, true] {
            for servers in [true, false, nil] as [Bool?] {
                for selecting in [false, true] {
                    for path in [[], [Route.settings]] {
                        let shell = makeShell(on: on, servers: servers)
                        shell.rootSelectionActive = selecting
                        let expected = on && servers == true && !selecting && path.isEmpty
                        XCTAssertEqual(
                            shell.barShows(path: path), expected,
                            "on \(on) servers \(String(describing: servers)) selecting \(selecting) path \(path)")
                        XCTAssertEqual(shell.mailboxesKeepsItsBar, !(on && servers == true))
                    }
                }
            }
        }
    }

    // MARK: Areas

    func testATabOpensItsAreaAndTheAreaOnShowGoesBackToItsTop() async {
        let shell = makeShell(on: true, servers: true)
        XCTAssertEqual(shell.shownArea, .mail)
        shell.select(.calendar)
        XCTAssertEqual(shell.shownArea, .calendar)
        XCTAssertNil(shell.request)
        shell.select(.calendar)
        XCTAssertEqual(shell.request?.kind, .returnToTop)
        XCTAssertEqual(shell.request?.area, .calendar)
        let first = shell.request
        shell.select(.calendar)
        XCTAssertNotEqual(shell.request?.id, first?.id, "pressed twice asks twice")
        shell.finish(first!)
        XCTAssertNotNil(shell.request, "an older request finishing leaves the newer one")
        shell.select(.contacts)
        XCTAssertEqual(shell.shownArea, .contacts)
        shell.ask(.create)
        XCTAssertEqual(shell.request?.kind, .create)
        XCTAssertEqual(shell.request?.area, .contacts)
    }

    func testAColdStartRestoresTheAreaAndATabDoesNothingWithoutTheAreas() async {
        let defaults = freshDefaults()
        let before = makeShell(on: true, servers: true, defaults: defaults)
        before.select(.contacts)
        let after = MVShell(defaults: defaults)
        XCTAssertEqual(after.shownArea, .contacts, "the area and the last known server came back")
        XCTAssertTrue(after.barShows(path: []))

        let without = makeShell(on: true, servers: false)
        without.select(.calendar)
        XCTAssertEqual(without.shownArea, .mail)
        XCTAssertNil(without.request)
    }

    func testAPathFromOutsideOpensInTheAreaItBelongsTo() async {
        let shell = makeShell(on: true, servers: true)
        shell.select(.contacts)
        for path in mailPaths {
            shell.select(.contacts)
            XCTAssertEqual(shell.land(on: path), path, "a mail path is set as it is")
            XCTAssertEqual(shell.shownArea, .mail, "\(path)")
        }
        XCTAssertEqual(shell.land(on: [event]), [event])
        XCTAssertEqual(shell.shownArea, .calendar)
        XCTAssertEqual(shell.land(on: [.contacts, .person(.contact(UUID()))]).count, 1, "the root is not pushed")
        XCTAssertEqual(shell.shownArea, .contacts)
        XCTAssertEqual(shell.land(on: [.calendarSetup]), [.calendarSetup])
        XCTAssertEqual(shell.shownArea, .mail)
    }

    func testEveryShortcutLandsWhereItDidOnMailboxesSide() async {
        let targets: [MVShortcutTarget] = [
            .newMessage, .orders(OrderViewState()), .list(folder), .search, .newAssistantChat,
        ]
        for on in [false, true] {
            let shell = makeShell(on: on, servers: true)
            for target in targets {
                guard let path = target.path else { continue }
                shell.select(.contacts)
                XCTAssertEqual(shell.land(on: path), path, "\(target)")
                XCTAssertEqual(shell.shownArea, .mail, "\(target)")
            }
        }
    }

    func testAPathSetToAnAreasRootShowsThatAreaInsteadOfPushingIt() async {
        let shell = makeShell(on: true, servers: true)
        XCTAssertEqual(shell.normalized([.calendar]), [])
        XCTAssertEqual(shell.shownArea, .calendar)
        XCTAssertNil(shell.normalized([event]))
        XCTAssertNil(shell.normalized([.list(folder, aroundMessageId: nil), .calendar]), "only a path's start")
        XCTAssertEqual(shell.normalized([.contacts, .person(.contact(UUID()))])?.count, 1)
        XCTAssertEqual(shell.shownArea, .contacts)
    }

    func testShowInCalendarFromAMailKeepsTheWayBackAndFromTheCalendarLeavesNothingAbove() async {
        let reader = Route.reader(ReaderContext(source: .list(folder), messageId: UUID()))
        let fromMail: [Route] = [.list(folder, aroundMessageId: nil), reader, event]
        let shell = makeShell(on: true, servers: true)
        // From a mail: the List above the page, so Back returns to the event, then to the mail.
        XCTAssertEqual(shell.showCalendar(from: fromMail), fromMail + [.calendar])
        XCTAssertEqual(shell.shownArea, .mail, "the mail's area stays, holding the way back")
        // A List already on the stack is gone back to, not pushed again.
        XCTAssertEqual(shell.showCalendar(from: fromMail + [.calendar, event]), fromMail + [.calendar])

        // From the calendar itself: its List, nothing above it.
        shell.select(.calendar)
        XCTAssertEqual(shell.showCalendar(from: [event]), [])
        XCTAssertEqual(shell.shownArea, .calendar)

        // Without the areas (a fixture run with the switch off) the same rule as from a mail.
        let off = makeShell(on: false, servers: true)
        XCTAssertEqual(off.showCalendar(from: fromMail), fromMail + [.calendar])
        XCTAssertEqual(off.showCalendar(from: [.calendar, event]), [.calendar])
        XCTAssertEqual(off.shownArea, .mail)
    }

    func testTheLastServerGoneMovesAPersonOutOfTheAreasAndOffTheirPages() async {
        let inCalendar = makeShell(on: true, servers: true)
        inCalendar.select(.calendar)
        XCTAssertEqual(inCalendar.serversChanged(hasCalendarServer: false, path: [event]), [])
        XCTAssertEqual(inCalendar.shownArea, .mail)
        XCTAssertFalse(inCalendar.barShows(path: []))

        let onRoot = makeShell(on: true, servers: true)
        onRoot.select(.contacts)
        XCTAssertNil(onRoot.serversChanged(hasCalendarServer: false, path: []))
        XCTAssertEqual(onRoot.shownArea, .mail)

        let inSettings = makeShell(on: true, servers: true)
        XCTAssertEqual(
            inSettings.serversChanged(hasCalendarServer: false, path: [.settings, .calendarServers]), [.settings])

        let stays = makeShell(on: true, servers: true)
        stays.select(.calendar)
        XCTAssertNil(stays.serversChanged(hasCalendarServer: true, path: [event]))
        XCTAssertEqual(stays.shownArea, .calendar)
    }

    func testSigningOutForgetsTheServersAndOpensOnMailboxes() async {
        let defaults = freshDefaults()
        let shell = makeShell(on: true, servers: true, defaults: defaults)
        shell.select(.calendar)
        shell.rootSelectionActive = true
        shell.signedOut()
        XCTAssertEqual(shell.shownArea, .mail)
        XCTAssertNil(shell.hasCalendarServer)
        XCTAssertFalse(shell.rootSelectionActive)
        XCTAssertNil(MVShell(defaults: defaults).hasCalendarServer)
    }

    // MARK: Without a calendar server

    func testTheSetUpRowShowsOnlyKnownWithoutAServerAndGoesForGoodOnNotInterested() async {
        XCTAssertFalse(makeShell(on: true, servers: nil).showsSetupRow, "not before the servers are known")
        XCTAssertFalse(makeShell(on: true, servers: true).showsSetupRow)
        let defaults = freshDefaults()
        let shell = makeShell(on: true, servers: false, defaults: defaults)
        XCTAssertTrue(shell.showsSetupRow)
        shell.dismissSetupRow()
        XCTAssertFalse(shell.showsSetupRow)
        let relaunched = MVShell(defaults: defaults)
        XCTAssertFalse(relaunched.showsSetupRow, "put away on this phone for good")
        XCTAssertTrue(relaunched.showsSettingsRow, "the page stays in Settings")
        XCTAssertEqual(relaunched.settingsRowRoute, .calendarSetup)
        XCTAssertTrue(relaunched.allows(.calendarSetup, fixtureMode: false))
        XCTAssertFalse(relaunched.allows(.calendarServers, fixtureMode: false))
    }

    func testSettingsLeadsToTheServersOnceThereIsOne() async {
        let shell = makeShell(on: true, servers: true)
        XCTAssertEqual(shell.settingsRowRoute, .calendarSettings)
        XCTAssertTrue(shell.allows(.calendarSettings, fixtureMode: false))
        XCTAssertTrue(shell.allows(.calendarServers, fixtureMode: false))
    }

    func testTheSetUpPageAlwaysHasSomethingToPress() async {
        XCTAssertEqual(
            MVAreasSetupOffer.make(assistantCanSetUpAccounts: true, backendURL: "https://mail.example.org"), .assistant)
        XCTAssertEqual(
            MVAreasSetupOffer.make(assistantCanSetUpAccounts: false, backendURL: " https://mail.example.org/ "),
            .web(URL(string: "https://mail.example.org/")!))
        XCTAssertEqual(
            MVAreasSetupOffer.make(assistantCanSetUpAccounts: false, backendURL: "javascript:alert(1)"), .unavailable)
    }

    // MARK: Announcement and slot

    func testTheBarIsAnnouncedOnceOnMailboxes() async {
        let defaults = freshDefaults()
        let shell = makeShell(on: true, servers: true, defaults: defaults)
        shell.select(.calendar)
        XCTAssertFalse(shell.takeAnnouncement(path: []), "not over the calendar")
        shell.select(.mail)
        XCTAssertFalse(shell.takeAnnouncement(path: [.settings]), "not under a pushed screen")
        XCTAssertTrue(shell.takeAnnouncement(path: []))
        XCTAssertFalse(shell.takeAnnouncement(path: []))
        XCTAssertFalse(MVShell(defaults: defaults).takeAnnouncement(path: []))
    }

    func testTheSlotShowsAToastAloneElseTheCapsuleAndTodaySideBySide() async {
        let toast = MVShellSlot.layout(toastShowing: true, todayWanted: true)
        XCTAssertFalse(toast.showsCapsule)
        XCTAssertFalse(toast.showsToday)
        let both = MVShellSlot.layout(toastShowing: false, todayWanted: true)
        XCTAssertTrue(both.showsCapsule && both.showsToday && both.capsuleBesideToday)
        let alone = MVShellSlot.layout(toastShowing: false, todayWanted: false)
        XCTAssertTrue(alone.showsCapsule)
        XCTAssertFalse(alone.showsToday || alone.capsuleBesideToday, "alone, the capsule is written out")
    }

    // MARK: The server's answer

    func testOnlyAServerListingTheFeatureOffersTheAreas() async {
        let answers: [([String], Bool)] = [
            ([], false), (["something_later"], false), (["something_later", "calendar_contacts"], true),
        ]
        for (features, offered) in answers {
            let shell = MVShell(defaults: freshDefaults())
            _ = shell.serverAnswered(features: features, path: [])
            _ = shell.serversChanged(hasCalendarServer: true, path: [])
            XCTAssertEqual(shell.areasAreOffered, offered, "\(features)")
            XCTAssertEqual(shell.barShows(path: []), offered, "\(features)")
            XCTAssertEqual(shell.mailboxesKeepsItsBar, !offered, "\(features)")
        }
    }

    /// Without a connection at launch the phone keeps what the server said last: the areas do not
    /// vanish under a person who had them yesterday, and a saved path into them comes back.
    func testALaunchWithoutAnAnswerKeepsWhatTheServerSaidLast() async {
        let defaults = freshDefaults()
        let yesterday = makeShell(on: true, servers: true, defaults: defaults)
        yesterday.select(.calendar)
        MVPersistedPath.save([event], areasAreReachable: yesterday.areasAreReachable, to: defaults)

        let today = MVShell(defaults: defaults)
        XCTAssertTrue(today.areasAreOffered)
        XCTAssertTrue(today.barShows(path: []))
        XCTAssertEqual(today.shownArea, .calendar)
        XCTAssertEqual(MVPersistedPath.load(from: defaults, areasAreReachable: today.areasAreReachable), [event])

        let never = MVShell(defaults: freshDefaults())
        XCTAssertFalse(never.areasAreOffered, "a phone the server never answered shows today's app")
    }

    func testAServerThatStopsOfferingTheAreasTakesThemAway() async {
        let defaults = freshDefaults()
        let inCalendar = makeShell(on: true, servers: true, defaults: defaults)
        inCalendar.select(.calendar)
        XCTAssertEqual(inCalendar.serverAnswered(features: [], path: [event]), [])
        XCTAssertEqual(inCalendar.shownArea, .mail)
        XCTAssertFalse(inCalendar.barShows(path: []))
        XCTAssertFalse(inCalendar.showsSetupRow)
        XCTAssertFalse(MVShell(defaults: defaults).areasAreOffered, "and the next launch knows it")

        let inMail = makeShell(on: true, servers: true)
        let list = Route.list(folder, aroundMessageId: nil)
        XCTAssertEqual(inMail.serverAnswered(features: [], path: [list, .person(.contact(UUID()))]), [list])
        XCTAssertNil(inMail.serverAnswered(features: [], path: [list]), "the same answer again changes nothing")
    }

    func testSigningOutForgetsWhatTheServerSaid() async {
        let defaults = freshDefaults()
        makeShell(on: true, servers: true, defaults: defaults).signedOut()
        XCTAssertFalse(MVShell(defaults: defaults).areasAreOffered)
    }

    /// A fixture run decides by its own switch, so a mail screen's picture is the released app's
    /// whatever the fixture server lists.
    func testAFixtureRunsSwitchOutranksTheServer() async {
        let off = MVShell(defaults: freshDefaults(), switchIsOn: false)
        _ = off.serverAnswered(features: ["calendar_contacts"], path: [])
        XCTAssertFalse(off.areasAreOffered)
        let on = MVShell(defaults: freshDefaults(), switchIsOn: true)
        _ = on.serverAnswered(features: [], path: [])
        XCTAssertTrue(on.areasAreOffered)
    }

    func testTheBadgeCountsWaitingInvitationsOnly() async {
        XCTAssertNil(MVShellBadge.text(nil))
        XCTAssertNil(MVShellBadge.text(0))
        XCTAssertEqual(MVShellBadge.text(4), "4")
    }
}
