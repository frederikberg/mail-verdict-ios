import XCTest
@testable import MailVerdictKit

// Connection-state classification (`MVAccountConnectionState.classify`) lives in
// `Stores/Accounts/` — Mailboxes only consumes it, and its own tests belong with that type.

final class MailboxesSupportOrderFoldersTests: XCTestCase {

    private func folder(
        _ name: String, specialUse: String? = nil, isVisible: Bool = true
    ) -> FolderOrderItem {
        FolderOrderItem(
            folderId: UUID(), imapName: name, displayName: name, specialUse: specialUse,
            isVisible: isVisible
        )
    }

    func testWithASavedOrderOnlyInboxMovesToTheFront() {
        let archive = folder("Archive", specialUse: "archive")
        let inbox = folder("INBOX", specialUse: "inbox")
        let sent = folder("Sent", specialUse: "sent")
        let ordered = MailboxesSupport.orderFolders([archive, inbox, sent], hasCustomOrder: true)
        XCTAssertEqual(ordered.map(\.imapName), ["INBOX", "Archive", "Sent"])
    }

    func testWithoutASavedOrderTheFullWebLeadSequenceApplies() {
        let archive = folder("Archive", specialUse: "archive")
        let inbox = folder("INBOX", specialUse: "inbox")
        let sent = folder("Sent", specialUse: "sent")
        let ordered = MailboxesSupport.orderFolders([archive, inbox, sent], hasCustomOrder: false)
        XCTAssertEqual(ordered.map(\.imapName), ["INBOX", "Sent", "Archive"])
    }

    func testLeavesAnAlreadyLeadingInboxAlone() {
        let inbox = folder("INBOX", specialUse: "inbox")
        let archive = folder("Archive", specialUse: "archive")
        let ordered = MailboxesSupport.orderFolders([inbox, archive], hasCustomOrder: true)
        XCTAssertEqual(ordered.map(\.imapName), ["INBOX", "Archive"])
    }

    func testDropsHiddenFolders() {
        let inbox = folder("INBOX", specialUse: "inbox")
        let hidden = folder("Hidden", isVisible: false)
        let ordered = MailboxesSupport.orderFolders([inbox, hidden], hasCustomOrder: true)
        XCTAssertEqual(ordered.map(\.imapName), ["INBOX"])
    }
}

final class MailboxesSupportLeadOrderedFoldersTests: XCTestCase {

    private func folder(_ name: String, specialUse: String? = nil) -> FolderOrderItem {
        FolderOrderItem(folderId: UUID(), imapName: name, displayName: name, specialUse: specialUse)
    }

    /// Port of the web's `sortFolders` — Inbox, Drafts, Sent, Archive, Junk, Trash, in that order,
    /// whatever order they arrived in.
    func testSpecialUseFoldersLeadInTheWebsFixedSequence() {
        let trash = folder("Trash", specialUse: "trash")
        let archive = folder("Archive", specialUse: "archive")
        let sent = folder("Sent", specialUse: "sent")
        let inbox = folder("INBOX", specialUse: "inbox")
        let junk = folder("Junk", specialUse: "junk")
        let drafts = folder("Drafts", specialUse: "drafts")
        let ordered = MailboxesSupport.leadOrderedFolders([trash, archive, sent, inbox, junk, drafts])
        XCTAssertEqual(ordered.map(\.imapName), ["INBOX", "Drafts", "Sent", "Archive", "Junk", "Trash"])
    }

    func testRegularFoldersFollowTheLeadSequenceAlphabeticallyByImapName() {
        let inbox = folder("INBOX", specialUse: "inbox")
        let zebra = folder("Zebra")
        let apple = folder("Apple")
        let ordered = MailboxesSupport.leadOrderedFolders([zebra, inbox, apple])
        XCTAssertEqual(ordered.map(\.imapName), ["INBOX", "Apple", "Zebra"])
    }

    func testAnUnrecognisedSpecialUseStillLeadsAheadOfRegularFolders() {
        let inbox = folder("INBOX", specialUse: "inbox")
        let weird = folder("Weird", specialUse: "custom-role")
        let apple = folder("Apple")
        let ordered = MailboxesSupport.leadOrderedFolders([apple, weird, inbox])
        XCTAssertEqual(ordered.map(\.imapName), ["INBOX", "Weird", "Apple"])
    }

    /// The same function sorts `FolderResponse` too — the plain `/folders` list the notification
    /// folder picker reads, which carries no saved-order concept for `orderFolders` to fall back
    /// from in the first place.
    func testAlsoSortsThePlainFolderResponseShape() {
        func response(_ name: String, specialUse: String?) -> FolderResponse {
            FolderResponse(
                id: UUID(), accountId: UUID(), imapName: name, displayName: nil, specialUse: specialUse,
                mailboxId: nil, backfillTotal: nil, idleStatus: nil, lastSyncedAt: nil, syncError: nil,
                createdAt: nil)
        }
        let sent = response("Sent", specialUse: "sent")
        let inbox = response("INBOX", specialUse: "inbox")
        let projects = response("Projects", specialUse: nil)
        let ordered = MailboxesSupport.leadOrderedFolders([projects, sent, inbox])
        XCTAssertEqual(ordered.map(\.imapName), ["INBOX", "Sent", "Projects"])
    }
}

final class MailboxesSupportFolderBadgeTests: XCTestCase {

    func testDraftsShowsTheTotalCountNotTheUnreadCount() {
        XCTAssertEqual(
            MailboxesSupport.folderBadgeCount(specialUse: "drafts", unreadCount: 0, totalCount: 7), 7
        )
    }

    func testAnOrdinaryFolderShowsTheUnreadCount() {
        XCTAssertEqual(
            MailboxesSupport.folderBadgeCount(specialUse: "inbox", unreadCount: 3, totalCount: 50), 3
        )
    }
}

final class MailboxesSupportFolderTotalTests: XCTestCase {

    func testTheTotalShowsOnlyWithTheSettingOn() {
        XCTAssertEqual(MailboxesSupport.shownTotal(specialUse: "inbox", totalCount: 30, showTotals: true), 30)
        XCTAssertNil(MailboxesSupport.shownTotal(specialUse: "inbox", totalCount: 30, showTotals: false))
        XCTAssertEqual(MailboxesSupport.shownTotal(specialUse: nil, totalCount: 30, showTotals: true), 30)
    }

    func testDraftsNeverRepeatsItsTotalBesideTheBadge() {
        XCTAssertNil(MailboxesSupport.shownTotal(specialUse: "drafts", totalCount: 7, showTotals: true))
    }

    func testTheSettingIsReadFromTheMailCategoryBody() {
        XCTAssertEqual(
            MailboxesSupport.showFolderTotals(fromMailSettings: Data(#"{"show_folder_totals":true}"#.utf8)), true)
        XCTAssertEqual(
            MailboxesSupport.showFolderTotals(fromMailSettings: Data(#"{"show_folder_totals":false}"#.utf8)), false)
        XCTAssertEqual(MailboxesSupport.showFolderTotals(fromMailSettings: Data(#"{}"#.utf8)), false)
        XCTAssertNil(MailboxesSupport.showFolderTotals(fromMailSettings: Data("not json".utf8)))
    }

    func testShortCountMatchesTheWeb() {
        XCTAssertEqual(MailboxesSupport.shortCount(30), "30")
        XCTAssertEqual(MailboxesSupport.shortCount(999), "999")
        XCTAssertEqual(MailboxesSupport.shortCount(1000), "1k")
        XCTAssertEqual(MailboxesSupport.shortCount(1240), "1.2k")
        XCTAssertEqual(MailboxesSupport.shortCount(12_400), "12k")
    }
}

final class MailboxesSupportContributingAccountsTests: XCTestCase {

    private func account(_ id: UUID, name: String) -> AccountResponse {
        AccountResponse(
            id: id, name: name, imapHost: "h", imapPort: 993, imapUser: "u", smtpHost: nil,
            smtpPort: nil, smtpUser: nil, stateError: nil, capabilities: nil, createdAt: Date(),
            updatedAt: Date(), emoji: nil, folderOrder: nil, trashRetentionDays: nil,
            junkRetentionDays: nil
        )
    }

    func testDeduplicatesByAccountInFirstSeenOrder() {
        let a = UUID(), b = UUID()
        let accounts = [account(a, name: "A"), account(b, name: "B")]
        let view = UnifiedFolderResponse(
            id: UUID(), unifiedName: "Everything", emoji: nil,
            folders: [
                UnifiedFolderSource(
                    accountId: b, accountName: "B", accountEmoji: nil, folderId: UUID(), imapName: "INBOX",
                    specialUse: "inbox"
                ),
                UnifiedFolderSource(
                    accountId: a, accountName: "A", accountEmoji: nil, folderId: UUID(), imapName: "INBOX",
                    specialUse: "inbox"
                ),
                UnifiedFolderSource(
                    accountId: b, accountName: "B", accountEmoji: nil, folderId: UUID(), imapName: "Archive",
                    specialUse: "archive"
                ),
            ],
            unreadCount: 0, totalCount: 0
        )
        let contributing = MailboxesSupport.contributingAccounts(for: view, accounts: accounts)
        XCTAssertEqual(contributing.map(\.id), [b, a])
    }

    func testSkipsAFolderSourceWithNoMatchingAccount() {
        let view = UnifiedFolderResponse(
            id: UUID(), unifiedName: "Everything", emoji: nil,
            folders: [
                UnifiedFolderSource(
                    accountId: UUID(), accountName: "Gone", accountEmoji: nil, folderId: UUID(),
                    imapName: "INBOX", specialUse: "inbox"
                )
            ],
            unreadCount: 0, totalCount: 0
        )
        XCTAssertEqual(MailboxesSupport.contributingAccounts(for: view, accounts: []), [])
    }
}

final class MVUnsentNoticeTests: XCTestCase {

    private func entry(
        _ id: Int, action: String = "send", outbox: UUID? = UUID(), subject: String? = nil, to: [String] = [],
        error: String? = "Mailbox full", errorClass: String = "auth", headline: String? = nil
    ) -> NotificationResponse {
        var detail: [String: MVAnyJSON] = ["to": .array(to.map { .string($0) })]
        if let subject { detail["subject"] = .string(subject) }
        return NotificationResponse(
            id: id, accountId: UUID(), action: action, messageId: nil, folderId: nil, outboxId: outbox, error: error,
            detail: detail, acknowledgedAt: nil, revertedAt: nil, createdAt: Date(), errorClass: errorClass,
            headline: headline)
    }

    func testOneUnsentMailIsNamedWithItsReason() {
        let notices = MVUnsentNotice.notices([entry(1, subject: "Lunch", to: ["anna@example.org"])])
        XCTAssertEqual(notices.map(\.text), ["“Lunch” to anna@example.org was not sent: Mailbox full"])
        XCTAssertEqual(notices.first?.pointsToAccounts, true)
        XCTAssertEqual(
            MVUnsentNotice.notices([entry(1, action: "draft", subject: "Lunch", error: nil, errorClass: "")])
                .map(\.text),
            ["The draft “Lunch” was not saved."])
        XCTAssertEqual(
            MVUnsentNotice.notices([entry(1, errorClass: "server_refused")]).first?.pointsToAccounts, false,
            "the account's settings have nothing to do with a refused message")
    }

    /// Told that such a mail was not sent, a person sends it again, and it arrives twice.
    func testAMailThatMayHaveBeenSentIsNeverCalledUnsent() {
        let unsure = entry(1, subject: "Lunch", headline: "May have been sent")
        XCTAssertEqual(
            MVUnsentNotice.notices([unsure]).map(\.text),
            ["“Lunch” may have been sent. Check with the recipient before sending it again."])
        let both = MVUnsentNotice.notices([unsure, entry(2), entry(3)])
        XCTAssertEqual(both.map(\.kind), [.failed, .failed, .unsure])
        XCTAssertEqual(both.map { $0.entries.map(\.id) }, [[2], [3], [1]], "each is put away on its own")
    }

    func testOtherFailuresStayInTheBell() {
        XCTAssertTrue(MVUnsentNotice.notices([entry(1, action: "move"), entry(2, outbox: nil)]).isEmpty)
    }
}

final class MailboxesSupportReloadPlanTests: XCTestCase {

    private let account = UUID()
    private let folder = UUID()

    private func plan(
        _ invalidations: [MVLiveInvalidation], accountOfFolder: @escaping (UUID) -> UUID? = { _ in nil }
    ) -> MailboxesReloadPlan {
        MailboxesSupport.reloadPlan(for: invalidations, accountOfFolder: accountOfFolder)
    }

    func testStructuralChangesReloadEverything() {
        XCTAssertTrue(plan([.foldersChanged]).everything)
        XCTAssertTrue(plan([.accountsChanged]).everything)
        XCTAssertTrue(plan([.resync]).everything)
    }

    func testAnUnrelatedInvalidationOrAnEmptyBatchReloadsNothing() {
        XCTAssertTrue(plan([.settingsChanged(category: "orders")]).isEmpty)
        XCTAssertTrue(plan([]).isEmpty)
    }

    /// `mail` holds `show_folder_totals`; a change of unnamed category may be it too.
    func testAMailOrUnnamedSettingsChangeRereadsTheSettings() {
        XCTAssertEqual(plan([.settingsChanged(category: "mail")]), MailboxesReloadPlan(settings: true))
        XCTAssertEqual(plan([.settingsChanged(category: nil)]), MailboxesReloadPlan(settings: true))
    }

    /// A mail event can change a count and nothing else on this screen: no account list, sync
    /// status or dead outbox request is needed for it.
    func testAMailEventReloadsOnlyTheCountsOfItsAccount() {
        let result = plan([.mailNew(accountId: account, folderId: folder, messageId: UUID())])
        XCTAssertEqual(result, MailboxesReloadPlan(counts: true, countAccountIds: [account]))
    }

    func testAFolderOnlyEventIsAttributedToTheAccountShowingThatFolder() {
        let result = plan([.folderSynced(accountId: nil, folderId: folder)]) { $0 == self.folder ? self.account : nil }
        XCTAssertEqual(result, MailboxesReloadPlan(counts: true, countAccountIds: [account]))
    }

    func testAnEventNamingNoKnownAccountWidensToEveryAccount() {
        let result = plan([.mailDeleted(accountId: nil, folderId: UUID(), messageId: nil)])
        XCTAssertEqual(result, MailboxesReloadPlan(counts: true, countsForAllAccounts: true))
    }

    func testAFlagOnlyUpdateMovesNoCount() {
        let flagged = MVLiveInvalidation.mailUpdated(
            accountId: account, folderId: folder, messageId: UUID(), changed: ["is_flagged"])
        XCTAssertTrue(plan([flagged]).isEmpty)
    }

    func testReadAndMoveUpdatesMoveCounts() {
        for changed in [["is_seen"], ["folder_id", "imap_uid"], []] {
            let update = MVLiveInvalidation.mailUpdated(
                accountId: account, folderId: folder, messageId: UUID(), changed: changed)
            XCTAssertTrue(plan([update]).counts, "\(changed)")
        }
    }

    /// The bell's count follows alerts by itself (`MVDeviceBadgeStore`), so Mailboxes reads nothing
    /// for them.
    func testAlertAndOutboxEventsReloadOnlyTheirOwnPiece() {
        XCTAssertTrue(plan([.alertsChanged]).isEmpty)
        for event in [MVLiveInvalidation.notificationsChanged, .outboxUpdated(MVOutboxEventPayload(id: nil))] {
            XCTAssertEqual(plan([event]), MailboxesReloadPlan(unsentNotices: true))
        }
    }

    func testPlansMerge() {
        let other = UUID()
        var merged = plan([.mailNew(accountId: account, folderId: folder, messageId: nil)])
        merged.merge(plan([.mailNew(accountId: other, folderId: nil, messageId: nil), .alertsChanged]))
        XCTAssertEqual(
            merged, MailboxesReloadPlan(counts: true, countAccountIds: [account, other]))
    }
}

final class MailboxesUIStateTests: XCTestCase {

    private func makeDefaults() -> UserDefaults {
        let suite = "MailboxesUIStateTests.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        return defaults
    }

    func testCollapseStateRoundTripsAndTogglesIndependently() {
        let state = MailboxesUIState(defaults: makeDefaults())
        let accountKey = MailboxesUIState.accountKey(UUID())
        XCTAssertFalse(state.isCollapsed(accountKey))

        state.setCollapsed(true, forKey: accountKey)
        XCTAssertTrue(state.isCollapsed(accountKey))
        XCTAssertFalse(state.isCollapsed(MailboxesUIState.unifiedKey()))

        state.setCollapsed(false, forKey: accountKey)
        XCTAssertFalse(state.isCollapsed(accountKey))
    }

    func testTopVisibleRowIdRoundTripsAndDefaultsToNil() {
        let state = MailboxesUIState(defaults: makeDefaults())
        XCTAssertNil(state.topVisibleRowId())
        state.setTopVisibleRowId("unified:\(UUID())")
        XCTAssertNotNil(state.topVisibleRowId())
    }
}

final class MailboxesDiskCacheTests: XCTestCase {

    private func makeCache() -> MailboxesDiskCache {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return MailboxesDiskCache(directory: directory)
    }

    func testLoadIsNilBeforeAnythingIsSaved() {
        XCTAssertNil(makeCache().load())
    }

    func testSavedSnapshotRoundTrips() {
        let cache = makeCache()
        let snapshot = MVMailboxesCacheSnapshot(
            unified: [
                MVMailboxesCachedUnified(
                    id: UUID(), name: "Everything", emoji: "📬", unreadCount: 4,
                    contributingAccountEmojis: ["✉️"]
                )
            ],
            accounts: [], savedAt: Date()
        )
        cache.save(snapshot)
        let loaded = cache.load()
        XCTAssertEqual(loaded?.unified, snapshot.unified)
        XCTAssertEqual(loaded?.accounts, snapshot.accounts)
        // `MVDateFormatting` round-trips through an ISO-8601 string, which keeps millisecond
        // precision, not `Date`'s own sub-millisecond one — exact equality on `savedAt` itself
        // would be asserting the encoder's precision, not this cache's behaviour.
        XCTAssertEqual(
            loaded?.savedAt.timeIntervalSince1970 ?? 0, snapshot.savedAt.timeIntervalSince1970, accuracy: 0.01)
    }

    func testASnapshotOlderThan24HoursIsTreatedAsMissing() {
        let cache = makeCache()
        let old = MVMailboxesCacheSnapshot(unified: [], accounts: [], savedAt: Date(timeIntervalSinceNow: -1))
        cache.save(old)
        let farInTheFuture = Date(timeIntervalSinceNow: 25 * 3600)
        XCTAssertNil(cache.load(now: farInTheFuture))
    }
}

final class MailboxesMostRecentUnifiedViewTests: XCTestCase {

    private func view(_ id: UUID, folderIds: [UUID]) -> (id: UUID, name: String, folderIds: Set<UUID>) {
        (id: id, name: "View \(id)", folderIds: Set(folderIds))
    }

    func testPrefersTheMostRecentlyOpenedViewAmongSeveralContainingTheFolder() {
        let folderId = UUID()
        let older = view(UUID(), folderIds: [folderId])
        let newer = view(UUID(), folderIds: [folderId])
        let recentRefs = [
            MVUnifiedViewRef(id: newer.id, name: newer.name), MVUnifiedViewRef(id: older.id, name: older.name),
        ]
        let resolved = MailboxesSupport.mostRecentUnifiedView(
            among: [older, newer], recentRefs: recentRefs, containingFolderId: folderId
        )
        XCTAssertEqual(resolved?.id, newer.id)
    }

    func testFallsBackToTheFirstMatchWhenNoRecentViewContainsTheFolder() {
        let folderId = UUID()
        let onlyMatch = view(UUID(), folderIds: [folderId])
        let unrelated = view(UUID(), folderIds: [UUID()])
        let resolved = MailboxesSupport.mostRecentUnifiedView(
            among: [onlyMatch], recentRefs: [MVUnifiedViewRef(id: unrelated.id, name: unrelated.name)],
            containingFolderId: folderId
        )
        XCTAssertEqual(resolved?.id, onlyMatch.id)
    }

    func testNilWhenNoKnownViewContainsTheFolder() {
        let resolved = MailboxesSupport.mostRecentUnifiedView(
            among: [view(UUID(), folderIds: [UUID()])], recentRefs: [], containingFolderId: UUID()
        )
        XCTAssertNil(resolved)
    }
}

final class MailboxesUnifiedMembershipTests: XCTestCase {

    private func makeDefaults() -> UserDefaults {
        let suite = "MailboxesUnifiedMembershipTests.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        return defaults
    }

    func testUpdateThenLookupFindsTheContainingView() {
        let folderId = UUID()
        let viewId = UUID()
        let view = UnifiedFolderResponse(
            id: viewId, unifiedName: "Everything", emoji: nil,
            folders: [
                UnifiedFolderSource(
                    accountId: UUID(), accountName: "A", accountEmoji: nil, folderId: folderId,
                    imapName: "INBOX", specialUse: "inbox"
                )
            ],
            unreadCount: 0, totalCount: 0
        )
        let membership = MailboxesUnifiedMembership(recentViews: MVRecentViewRecord(defaults: makeDefaults()))
        membership.update(from: [view])
        XCTAssertEqual(membership.mostRecentUnifiedView(containingFolderId: folderId)?.id, viewId)
    }

    func testLookupIsNilBeforeAnyUpdate() {
        let membership = MailboxesUnifiedMembership(recentViews: MVRecentViewRecord(defaults: makeDefaults()))
        XCTAssertNil(membership.mostRecentUnifiedView(containingFolderId: UUID()))
    }
}

final class MailboxesSupportViewedRowKindTests: XCTestCase {

    private let accountId = UUID()
    private let folderId = UUID()
    private let viewId = UUID()

    func testFolderRowPushFromTheRootRecordsAFolderView() {
        let kind = MailboxesSupport.viewedRowKind(
            from: [], to: [.list(.folder(accountId: accountId, folderId: folderId), aroundMessageId: nil)])
        XCTAssertEqual(kind, .folder(accountId: accountId, folderId: folderId))
    }

    func testUnifiedRowPushFromTheRootRecordsAUnifiedView() {
        let kind = MailboxesSupport.viewedRowKind(
            from: [], to: [.list(.unified(viewId: viewId, name: "All"), aroundMessageId: nil)])
        XCTAssertEqual(kind, .unified(viewId: viewId, name: "All"))
    }

    func testResolverShapedDeepLinkRecordsNothing() {
        let scope = ListScope.folder(accountId: accountId, folderId: folderId)
        let messageId = UUID()
        let path: [Route] = [
            .list(scope, aroundMessageId: messageId),
            .reader(ReaderContext(source: .list(scope), messageId: messageId)),
        ]
        XCTAssertNil(MailboxesSupport.viewedRowKind(from: [], to: path))
    }

    func testAnchoredListAloneRecordsNothing() {
        let path: [Route] = [.list(.folder(accountId: accountId, folderId: folderId), aroundMessageId: UUID())]
        XCTAssertNil(MailboxesSupport.viewedRowKind(from: [], to: path))
    }

    func testPoppingBackToAListRecordsNothing() {
        let scope = ListScope.unified(viewId: viewId, name: "All")
        let list = Route.list(scope, aroundMessageId: nil)
        let reader = Route.reader(ReaderContext(source: .list(scope), messageId: UUID()))
        XCTAssertNil(MailboxesSupport.viewedRowKind(from: [list, reader], to: [list]))
    }

    func testNonListPushRecordsNothing() {
        XCTAssertNil(MailboxesSupport.viewedRowKind(from: [], to: [.settings]))
    }
}

final class MVUnsentNoticeWaysInTests: XCTestCase {
    private func entry(_ id: Int, error: String? = "535 5.7.8 nope", errorClass: String? = "sign_in_refused")
        -> NotificationResponse
    {
        NotificationResponse(
            id: id, accountId: UUID(), action: "send", messageId: nil, folderId: nil, outboxId: UUID(), error: error,
            detail: ["subject": .string("Lunch")], acknowledgedAt: nil, revertedAt: nil, createdAt: Date(),
            errorClass: errorClass)
    }

    func testTheReasonIsSaidInWordsAndOnlyARefusalIsQuoted() {
        XCTAssertEqual(
            MVUnsentNotice.notices([entry(1)]).map(\.text),
            ["“Lunch” was not sent: the mail server refused the password"])
        XCTAssertEqual(
            MVUnsentNotice.notices([entry(1, error: "Mailbox full.", errorClass: "server_refused")]).map(\.text),
            ["“Lunch” was not sent: Mailbox full."])
    }

    func testUpToThreeAreNamedEachWithItsWayInAndOneDealtWithHereHasNone() {
        let entries = (1...3).map { entry($0) }
        XCTAssertEqual(MVUnsentNotice.notices(entries).map(\.outboxId), entries.map(\.outboxId))
        XCTAssertEqual(
            MVUnsentNotice.notices(entries, hiding: [entries[0].outboxId!]).flatMap(\.entries).map(\.id), [2, 3])
        let four = MVUnsentNotice.notices(entries + [entry(4)])
        XCTAssertEqual(four.map(\.outboxId), [nil])
        XCTAssertEqual(four.first?.entries.count, 4)
    }
}
