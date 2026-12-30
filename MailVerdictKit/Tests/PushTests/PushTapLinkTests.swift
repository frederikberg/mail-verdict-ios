import MailVerdictKit
import PushEnvelope
import XCTest

@testable import Push

/// Where a tap leads for an alert that names no message: what its link says.
final class PushTapLinkTests: XCTestCase {

    private func target(_ kind: String, _ url: String) -> PushTapTarget {
        PushTapTarget(userInfo: [PushNotificationKeys.kind: kind, PushNotificationKeys.url: url])
    }

    func testAnAlertsLinkIsWhereItsTapLeads() {
        XCTAssertEqual(
            target("calendar_refused", "/calendar?view=day&date=2027-01-04"),
            .calendarDay(MVCalendarDay(isoString: "2027-01-04")))
        XCTAssertEqual(target("calendar_waiting", "/calendar"), .calendarDay(nil))
        XCTAssertEqual(target("calendar_refused", "/contacts"), .contacts)
        XCTAssertEqual(target("calendar_waiting", "/settings/accounts"), .accounts)
        XCTAssertEqual(target("mail_summary", "/"), .mailboxes)
        XCTAssertEqual(target("something_new", "/somewhere/else?x=1"), .notifications)
        XCTAssertEqual(target("something_new", "http://[broken"), .notifications)
    }

    func testAPhoneWithoutTheCalendarIsNotSentIntoIt() {
        let info = [PushNotificationKeys.kind: "calendar_refused", PushNotificationKeys.url: "/contacts"]
        XCTAssertEqual(PushTapTarget(userInfo: info).resolved(calendarShown: false, userInfo: info), .notifications)
    }
}
