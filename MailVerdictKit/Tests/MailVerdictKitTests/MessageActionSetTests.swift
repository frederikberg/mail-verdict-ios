import XCTest
@testable import MailVerdictKit

final class MessageActionSetTests: XCTestCase {

    private func context(
        surface: MVMessageActionSurface, source: MVMessageActionSource = .list, isRead: Bool = false,
        isStarred: Bool = false, isInTrash: Bool = false, isInJunk: Bool = false,
        isInGlacier: Bool = false,
        verdict: MVMessageVerdictContext? = nil, hasBlockedImages: Bool = false, scheme: MVMessageSchemeContext = .none
    ) -> MVMessageContext {
        MVMessageContext(
            surface: surface, source: source, isRead: isRead, isStarred: isStarred,
            isInTrash: isInTrash, isInJunk: isInJunk, isInGlacier: isInGlacier, verdict: verdict,
            hasBlockedImages: hasBlockedImages, scheme: scheme
        )
    }

    private func actions(_ groups: [MVMessageActionGroup], in kind: MVMessageActionGroup.Kind) -> [MVMessageUIAction]? {
        groups.first { $0.kind == kind }?.actions
    }

    func testRespondGroupIsAlwaysFirstAndAlwaysPresent() {
        let groups = MessageActionSet.actions(for: context(surface: .swipeSheet))
        XCTAssertEqual(groups.first?.kind, .respond)
        XCTAssertEqual(actions(groups, in: .respond), [.reply, .replyAll, .forward])
    }

    /// The reader's bar acts on the open mail, so the whole conversation is an entry of its own.
    func testAConversationIsOfferedAsAWholeWhereItHasSeveralMails() {
        func offered(
            _ surface: MVMessageActionSurface = .readerOptionsMenu, mails: Int = 3, archive: Bool = false,
            trash: Bool = false
        ) -> [MVMessageUIAction]? {
            let context = MVMessageContext(
                surface: surface, source: .list, isRead: true, isStarred: false, isInTrash: trash, isInJunk: false,
                isInArchive: archive, mailsInConversation: mails)
            return actions(MessageActionSet.actions(for: context), in: .conversation)
        }
        XCTAssertEqual(offered(), [.archiveConversation, .deleteConversation])
        XCTAssertEqual(offered(archive: true), [.deleteConversation])
        XCTAssertNil(offered(mails: 1))
        XCTAssertNil(offered(trash: true))
        XCTAssertNil(offered(.swipeSheet), "a row in the list is the conversation already")
    }

    func testVerdictGroupIsAbsentWithNoVerdict() {
        let groups = MessageActionSet.actions(for: context(surface: .swipeSheet, verdict: nil))
        XCTAssertNil(actions(groups, in: .verdict))
    }

    func testVerdictGroupAppearsWhenAVerdictExists() {
        let groups = MessageActionSet.actions(
            for: context(surface: .swipeSheet, verdict: MVMessageVerdictContext(isSpam: true, modelUsed: "gpt"))
        )
        XCTAssertEqual(actions(groups, in: .verdict), [.notSpam, .spam])
    }

    /// Not Spam / Spam rule the message the same way the Junk toggle does, so a message with a
    /// verdict shows only the pair.
    func testJunkToggleGivesWayToTheVerdictPair() {
        let verdict = MVMessageVerdictContext(isSpam: false, modelUsed: "gpt")
        for isInJunk in [false, true] {
            let groups = MessageActionSet.actions(
                for: context(surface: .swipeSheet, isInJunk: isInJunk, verdict: verdict))
            XCTAssertEqual(actions(groups, in: .state), [.markRead, .star, .moveTo, .archive])
        }
    }

    func testStateGroupTogglesReadStarAndJunk() {
        let unread = MessageActionSet.actions(for: context(surface: .swipeSheet, isRead: false, isStarred: false))
        XCTAssertEqual(
            actions(unread, in: .state), [.markRead, .star, .moveTo, .moveToJunk, .archive]
        )

        let readStarredJunk = MessageActionSet.actions(
            for: context(surface: .swipeSheet, isRead: true, isStarred: true, isInJunk: true)
        )
        XCTAssertEqual(
            actions(readStarredJunk, in: .state), [.markUnread, .unstar, .moveTo, .notJunk, .archive]
        )
    }

    /// Spam/not-spam rulings against a glaciered message are not supported server-side yet --
    /// everything else in the state group stays. Checked on every surface the Options set is
    /// shown on: the swipe sheet, the context menu and the reader's own Options menu.
    func testJunkToggleIsAbsentOnAGlacieredMessageOnEverySurface() {
        let swipeSheet = MessageActionSet.actions(for: context(surface: .swipeSheet, isInGlacier: true))
        XCTAssertEqual(actions(swipeSheet, in: .state), [.markRead, .star, .moveTo, .archive])

        let contextMenu = MessageActionSet.actions(for: context(surface: .contextMenu, isInGlacier: true))
        XCTAssertEqual(actions(contextMenu, in: .state), [.markRead, .star, .moveTo, .archive])

        // The reader's Options menu never repeats Archive (it lives in the bottom bar there), so
        // the glaciered state group is one item shorter than the other two surfaces'.
        let readerOptions = MessageActionSet.actions(for: context(surface: .readerOptionsMenu, isInGlacier: true))
        XCTAssertEqual(actions(readerOptions, in: .state), [.markRead, .star, .moveTo])
    }

    /// Reply, reply-all and forward need only the outbox, never the original message on the mail
    /// server -- so they stay offered for a glaciered message exactly as for a live one, on every
    /// surface.
    func testRespondGroupIsUnchangedOnAGlacieredMessageOnEverySurface() {
        for surface in [MVMessageActionSurface.swipeSheet, .contextMenu, .readerOptionsMenu] {
            let groups = MessageActionSet.actions(for: context(surface: surface, isInGlacier: true))
            XCTAssertEqual(actions(groups, in: .respond), [.reply, .replyAll, .forward], "\(surface)")
        }
    }

    /// Archive lives in the swipe sheet and context menu only — the reader has it in its own
    /// bottom bar and never repeats it in the Options menu.
    func testArchiveIsAbsentFromTheReaderOptionsMenu() {
        let groups = MessageActionSet.actions(for: context(surface: .readerOptionsMenu))
        XCTAssertFalse(actions(groups, in: .state)?.contains(.archive) ?? true)
    }

    /// The four assistant entries come together (the menu draws them as one submenu), each with
    /// its own intent, for live mail only.
    func testTheAssistantEntriesAreReaderToolsForLiveMailOnly() {
        let entries: [MVMessageUIAction] = [
            .askAboutMail, .summariseMail, .draftReplyWithAssistant, .addToCalendarWithAssistant,
        ]
        let live = actions(MessageActionSet.actions(for: context(surface: .readerOptionsMenu)), in: .tools) ?? []
        XCTAssertEqual(live.filter { $0.assistantIntent != nil }, entries)
        XCTAssertEqual(entries.map(\.assistantIntent), [.ask, .summarise, .draftReply, .addToCalendar])
        let glacier =
            actions(MessageActionSet.actions(for: context(surface: .readerOptionsMenu, isInGlacier: true)), in: .tools)
            ?? []
        XCTAssertTrue(glacier.allSatisfy { $0.assistantIntent == nil })
    }

    func testAddRuleIsAReaderToolForLiveMailOnly() {
        let live = actions(MessageActionSet.actions(for: context(surface: .readerOptionsMenu)), in: .tools) ?? []
        XCTAssertTrue(live.contains(.addRule))

        let glacier =
            actions(MessageActionSet.actions(for: context(surface: .readerOptionsMenu, isInGlacier: true)), in: .tools)
            ?? []
        XCTAssertFalse(glacier.contains(.addRule))

        for surface in [MVMessageActionSurface.swipeSheet, .contextMenu] {
            let groups = MessageActionSet.actions(for: context(surface: surface))
            XCTAssertFalse(groups.flatMap(\.actions).contains(.addRule))
        }
    }

    func testToolsGroupOnlyAppearsInTheReaderOptionsMenu() {
        XCTAssertNil(actions(MessageActionSet.actions(for: context(surface: .swipeSheet)), in: .tools))
        XCTAssertNil(actions(MessageActionSet.actions(for: context(surface: .contextMenu)), in: .tools))
        XCTAssertNotNil(actions(MessageActionSet.actions(for: context(surface: .readerOptionsMenu)), in: .tools))
    }

    func testRemoteImageActionsOnlyAppearWhenImagesAreBlocked() {
        let blocked = MessageActionSet.actions(for: context(surface: .readerOptionsMenu, hasBlockedImages: true))
        let tools = actions(blocked, in: .tools) ?? []
        XCTAssertTrue(tools.contains(.loadImagesOnce))
        XCTAssertTrue(tools.contains(.alwaysLoadFromSender))
        XCTAssertTrue(tools.contains(.alwaysLoadFromDomain))

        let notBlocked = MessageActionSet.actions(for: context(surface: .readerOptionsMenu, hasBlockedImages: false))
        let toolsNotBlocked = actions(notBlocked, in: .tools) ?? []
        XCTAssertFalse(toolsNotBlocked.contains(.loadImagesOnce))
    }

    /// The switch is named for what pressing it does: the dark drawing offers the original
    /// colours, anything else offers the dark one.
    func testTheSchemeSwitchOffersTheOtherScheme() {
        func tools(_ scheme: MVMessageSchemeContext) -> [MVMessageUIAction] {
            actions(MessageActionSet.actions(for: context(surface: .readerOptionsMenu, scheme: scheme)), in: .tools)
                ?? []
        }
        let schemeActions: Set<String> = ["showOriginalColours", "showInDark", "originalColoursOnly"]
        func schemeEntries(_ scheme: MVMessageSchemeContext) -> [String] {
            tools(scheme).map { "\($0)" }.filter(schemeActions.contains)
        }
        XCTAssertEqual(schemeEntries(.adaptive(.dark)), ["showOriginalColours"])
        XCTAssertEqual(schemeEntries(.adaptive(.light)), ["showInDark"])
        XCTAssertEqual(schemeEntries(.originalOnly), ["originalColoursOnly"])
        XCTAssertEqual(schemeEntries(.none), [])
    }

    func testShowInFolderOnlyAppearsForSearchSpamReviewAndOrderSources() {
        for source in [MVMessageActionSource.search, .spamReview, .order] {
            let tools = actions(
                MessageActionSet.actions(for: context(surface: .readerOptionsMenu, source: source)), in: .tools)
            XCTAssertTrue(tools?.contains(.showInFolder) ?? false, "\(source)")
        }
        for source in [MVMessageActionSource.list, .reader] {
            let tools = actions(
                MessageActionSet.actions(for: context(surface: .readerOptionsMenu, source: source)), in: .tools)
            XCTAssertFalse(tools?.contains(.showInFolder) ?? true, "\(source)")
        }
    }

    func testDestructiveGroupIsDeleteOrDeleteForeverInTrashForSwipeAndContextMenu() {
        for surface in [MVMessageActionSurface.swipeSheet, .contextMenu] {
            XCTAssertEqual(
                actions(MessageActionSet.actions(for: context(surface: surface, isInTrash: false)), in: .destructive),
                [.delete]
            )
            XCTAssertEqual(
                actions(MessageActionSet.actions(for: context(surface: surface, isInTrash: true)), in: .destructive),
                [.deleteForever]
            )
        }
    }

    /// A glaciered message is the only copy that exists, the same reason Trash turns Delete into
    /// Delete Forever — checked on every surface the destructive group appears on.
    func testDestructiveGroupIsDeleteForeverOnAGlacieredMessageForSwipeAndContextMenu() {
        for surface in [MVMessageActionSurface.swipeSheet, .contextMenu] {
            XCTAssertEqual(
                actions(MessageActionSet.actions(for: context(surface: surface, isInGlacier: true)), in: .destructive),
                [.deleteForever], "\(surface)"
            )
        }
    }

    /// The reader's Options menu never duplicates its own bottom-bar Delete — except for Delete
    /// Forever while in Trash or the glacier.
    func testReaderOptionsMenuHasNoDestructiveGroupExceptDeleteForeverInTrashOrTheGlacier() {
        XCTAssertNil(
            actions(
                MessageActionSet.actions(for: context(surface: .readerOptionsMenu, isInTrash: false)), in: .destructive)
        )
        XCTAssertEqual(
            actions(
                MessageActionSet.actions(for: context(surface: .readerOptionsMenu, isInTrash: true)), in: .destructive),
            [.deleteForever]
        )
        XCTAssertEqual(
            actions(
                MessageActionSet.actions(for: context(surface: .readerOptionsMenu, isInGlacier: true)), in: .destructive
            ),
            [.deleteForever]
        )
    }
}

final class MailActionServiceTests: XCTestCase {

    func testBulkActionMappingForEveryToggleAction() {
        XCTAssertEqual(MailActionService.bulkAction(for: .markRead), .markRead)
        XCTAssertEqual(MailActionService.bulkAction(for: .markUnread), .markUnread)
        XCTAssertEqual(MailActionService.bulkAction(for: .star), .flag)
        XCTAssertEqual(MailActionService.bulkAction(for: .unstar), .unflag)
        XCTAssertEqual(MailActionService.bulkAction(for: .archive), .archive)
        XCTAssertEqual(MailActionService.bulkAction(for: .moveToJunk), .spam)
        XCTAssertEqual(MailActionService.bulkAction(for: .notJunk), .notSpam)
        XCTAssertEqual(MailActionService.bulkAction(for: .delete), .trash)
        XCTAssertEqual(MailActionService.bulkAction(for: .deleteForever), .expunge)
    }

    func testMoveToNeedsATargetFolderResolvedFirst() {
        XCTAssertNil(MailActionService.bulkAction(for: .moveTo))
        XCTAssertEqual(MailActionService.bulkAction(for: .moveTo, targetFolderId: UUID()), .move)
    }

    func testNonActionableUIItemsMapToNothing() {
        XCTAssertNil(MailActionService.bulkAction(for: .reply))
        XCTAssertNil(MailActionService.bulkAction(for: .findInMessage))
    }

    func testAutoAdvancePrefersTheLastNavigatedDirection() {
        let older = UUID(), newer = UUID()
        XCTAssertEqual(
            MailActionService.autoAdvanceTarget(neighbours: (older: older, newer: newer), lastDirection: .older),
            older
        )
        XCTAssertEqual(
            MailActionService.autoAdvanceTarget(neighbours: (older: older, newer: newer), lastDirection: .newer),
            newer
        )
    }

    func testAutoAdvanceFallsBackToTheOtherSideWhenThePreferredOneIsGone() {
        let newer = UUID()
        XCTAssertEqual(
            MailActionService.autoAdvanceTarget(neighbours: (older: nil, newer: newer), lastDirection: .older),
            newer
        )
    }

    func testAutoAdvanceReturnsNilAtTheEndOfTheLoadedWindow() {
        XCTAssertNil(MailActionService.autoAdvanceTarget(neighbours: (older: nil, newer: nil), lastDirection: .older))
    }

    func testExplicitUnreadTrackerHoldsExactlyOneIdAtATime() async {
        let tracker = MVExplicitUnreadTracker()
        let a = UUID(), b = UUID()
        await tracker.markExplicit(a)
        var isExplicit = await tracker.isExplicit(a)
        XCTAssertTrue(isExplicit)

        await tracker.markExplicit(b)
        isExplicit = await tracker.isExplicit(a)
        XCTAssertFalse(isExplicit)
        isExplicit = await tracker.isExplicit(b)
        XCTAssertTrue(isExplicit)

        await tracker.clear()
        isExplicit = await tracker.isExplicit(b)
        XCTAssertFalse(isExplicit)
    }
}
