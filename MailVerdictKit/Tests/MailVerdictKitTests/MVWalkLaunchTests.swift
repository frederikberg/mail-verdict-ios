#if DEBUG

    import XCTest
    @testable import MailVerdictKit

    final class MVWalkLaunchTests: XCTestCase {

        func testEnabledOnlyWhenTheFlagIsPresent() {
            XCTAssertTrue(MVWalkLaunch.isEnabled(arguments: ["/path/to/binary", "-MVWalk", "YES"]))
            XCTAssertFalse(MVWalkLaunch.isEnabled(arguments: ["/path/to/binary"]))
        }

        func testAFixtureLaunchIsNeverAWalk() {
            XCTAssertFalse(
                MVWalkLaunch.isEnabled(arguments: ["/path/to/binary", "-MVWalk", "YES", "-MVFixtureMode", "YES"]))
        }
    }

#endif
