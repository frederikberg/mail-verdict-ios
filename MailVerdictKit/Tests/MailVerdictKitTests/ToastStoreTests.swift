import XCTest
@testable import MailVerdictKit

@MainActor
final class ToastStoreTests: XCTestCase {

    /// VoiceOver hears the message and then the button's word, as the Android client reads it.
    func testWhatVoiceOverSaysIsTheMessageAndThenItsButton() {
        XCTAssertEqual(MVToast(variant: .success, message: "Event deleted").spoken, "Event deleted")
        XCTAssertEqual(
            MVToast(variant: .success, message: "Event deleted", actionTitle: "Undo", action: {}).spoken,
            "Event deleted. Undo.")
        XCTAssertEqual(
            MVToast(variant: .info, message: "Moved. The guests were not mailed.", actionTitle: "Undo", action: {})
                .spoken,
            "Moved. The guests were not mailed. Undo.")
    }

    func testShowingAToastSetsCurrent() {
        let store = MVToastStore()
        store.show(MVToast(variant: .info, message: "Hi", duration: 0))
        XCTAssertEqual(store.current?.message, "Hi")
    }

    func testADurationOfZeroIsPersistentUntilDismissed() async throws {
        let store = MVToastStore()
        let toast = MVToast(variant: .info, message: "Persistent", duration: 0)
        store.show(toast)
        try await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertNotNil(store.current)
        store.dismiss(id: toast.id)
        XCTAssertNil(store.current)
    }

    func testANewerToastReplacesTheCurrentOne() {
        let store = MVToastStore()
        store.show(MVToast(variant: .info, message: "First", duration: 0))
        store.show(MVToast(variant: .error, message: "Second", duration: 0))
        XCTAssertEqual(store.current?.message, "Second")
    }

    /// A delayed auto-dismiss firing for a toast that was already replaced must never dismiss
    /// the one that replaced it.
    func testDismissingByIdIgnoresAStaleToast() {
        let store = MVToastStore()
        let first = MVToast(variant: .info, message: "First", duration: 0)
        store.show(first)
        store.show(MVToast(variant: .info, message: "Second", duration: 0))
        store.dismiss(id: first.id)
        XCTAssertEqual(store.current?.message, "Second")
    }

    func testAutoDismissesAfterItsDuration() async throws {
        let store = MVToastStore()
        store.show(MVToast(variant: .success, message: "Brief", duration: 0.05))
        XCTAssertNotNil(store.current)
        try await Task.sleep(nanoseconds: 150_000_000)
        XCTAssertNil(store.current)
    }
}

/// What a toast shown late and a refusal on show do: the time counts from what happened, and a
/// refusal is never replaced by a lesser toast.
@MainActor
final class ToastTimingTests: XCTestCase {
    private final class Clock: @unchecked Sendable {
        var now = Date(timeIntervalSince1970: 1_000_000)
    }

    func testAToastShownLateStandsOnlyForTheTimeLeftAndNotAtAllPastIt() async throws {
        let clock = Clock()
        let store = MVToastStore(now: { clock.now })
        let happened = clock.now
        clock.now = happened.addingTimeInterval(7)
        store.show(
            MVToast(
                variant: .success, message: "Added: Gym", duration: 6, actionTitle: "Undo", action: {}, at: happened))
        XCTAssertNil(store.current, "past its window it is never shown")

        store.show(MVToast(variant: .info, message: "Moved", duration: 6))
        clock.now = clock.now.addingTimeInterval(1)
        store.show(
            MVToast(
                variant: .success, message: "Added: Run", duration: 0.2, actionTitle: "Undo", action: {},
                at: clock.now.addingTimeInterval(-0.15)))
        XCTAssertEqual(store.current?.message, "Added: Run", "inside its window it shows")
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertNil(store.current, "and leaves when what was left of it is over, not a whole duration later")
    }

    func testARefusalIsNotReplacedByALesserToastWhichShowsOnceItIsClosed() {
        let clock = Clock()
        let store = MVToastStore(now: { clock.now })
        let refusal = MVToast(variant: .warning, message: "Not moved: the server refused it.", duration: 0)
        store.show(refusal)
        store.show(MVToast(variant: .success, message: "Reply sent", duration: 5))
        store.show(MVToast(variant: .info, message: "Copied", duration: 5))
        XCTAssertEqual(store.current?.message, refusal.message, "the refusal stays until it is closed")

        clock.now = clock.now.addingTimeInterval(2)
        store.dismiss(id: refusal.id)
        XCTAssertEqual(store.current?.message, "Copied", "the latest one that waited shows now")

        let second = MVToast(variant: .error, message: "Not saved.", duration: 0)
        store.show(second)
        XCTAssertEqual(store.current?.message, "Not saved.", "a refusal replaces anything")
        let late = MVToast(variant: .success, message: "Added", duration: 5)
        store.show(late)
        clock.now = clock.now.addingTimeInterval(6)
        store.dismiss(id: second.id)
        XCTAssertNil(store.current, "one that waited past its own time is not shown")
    }

    /// An Undo stands ten seconds from the action, and with VoiceOver on long enough to be reached
    /// by swiping; a toast with nothing to press is not kept longer.
    func testUndoStandsTenSecondsFromTheActionAndLongerWithVoiceOver() async {
        let clock = Clock()
        let store = MVToastStore(now: { clock.now })
        func undo(at: Date) -> MVToast {
            MVToast(
                variant: .success, message: "Moved", duration: MVToast.undoSeconds, actionTitle: "Undo", action: {},
                at: at)
        }
        store.show(undo(at: clock.now.addingTimeInterval(-9)))
        XCTAssertEqual(store.current?.message, "Moved", "nine seconds after the action Undo is still offered")
        store.show(undo(at: clock.now.addingTimeInterval(-11)))
        XCTAssertEqual(store.current?.message, "Moved")
        if let shown = store.current { store.dismiss(id: shown.id) }
        store.show(undo(at: clock.now.addingTimeInterval(-11)))
        XCTAssertNil(store.current, "eleven seconds after the action it is over")

        store.assistiveTechnologyRunning = true
        store.show(undo(at: clock.now.addingTimeInterval(-25)))
        XCTAssertEqual(store.current?.message, "Moved", "with VoiceOver an Undo is still there after 25 s")
        if let shown = store.current { store.dismiss(id: shown.id) }
        store.show(MVToast(variant: .info, message: "Copied", duration: 5, at: clock.now.addingTimeInterval(-6)))
        XCTAssertNil(store.current, "nothing to press, nothing kept longer")
    }

    func testEachToastIsSaidAloudOnceWhateverNumberOfOverlaysShowIt() async {
        let store = MVToastStore()
        let toast = MVToast(variant: .success, message: "Added", duration: 0)
        store.show(toast)
        XCTAssertTrue(store.claimAnnouncement(toast.id))
        XCTAssertFalse(store.claimAnnouncement(toast.id))
    }
}

final class SymbolsTests: XCTestCase {
    func testFolderIconBySpecialUse() {
        XCTAssertEqual(MVSymbols.folderIcon(specialUse: "inbox"), "tray")
        XCTAssertEqual(MVSymbols.folderIcon(specialUse: "trash"), "trash")
        XCTAssertEqual(MVSymbols.folderIcon(specialUse: nil), "folder")
        XCTAssertEqual(MVSymbols.folderIcon(specialUse: "something-else"), "folder")
    }

    /// `kind == "glacier"` overrides `specialUse` entirely -- the synthetic per-account row
    /// always carries `specialUse == nil`, but the check has to win regardless of what a caller
    /// happens to pass there.
    func testFolderIconForTheGlacierOverridesSpecialUse() {
        XCTAssertEqual(MVSymbols.folderIcon(specialUse: nil, kind: "glacier"), "snowflake")
        XCTAssertEqual(MVSymbols.folderIcon(specialUse: "inbox", kind: "glacier"), "snowflake")
        XCTAssertEqual(MVSymbols.folderIcon(specialUse: "inbox", kind: "imap"), "tray")
    }

    func testOrderIconByServerValue() {
        XCTAssertEqual(MVSymbols.orderIcon("package"), "shippingbox")
        XCTAssertEqual(MVSymbols.orderIcon("plane"), "airplane")
        XCTAssertEqual(MVSymbols.orderIcon("receipt"), "doc.text")
        XCTAssertEqual(MVSymbols.orderIcon("something-unknown"), "doc.text")
    }
}
