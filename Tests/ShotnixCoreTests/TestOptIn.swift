import Foundation
import ShotnixTestGuard
import XCTest

/// Tests that only run when asked for.
enum TestOptIn {
    /// Pictures of the interface for someone to look at (every screen, every
    /// language). They check nothing by themselves and take minutes:
    /// SHOTNIX_PICTURES=1 when wording or layout changed.
    static func pictures() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SHOTNIX_PICTURES"] == "1", "pictures to look at: set SHOTNIX_PICTURES=1")
    }

    /// Needs the main display and the keyboard, so whoever is using the Mac
    /// notices: SHOTNIX_FOREGROUND_TESTS=1 while nobody is.
    static func foreground() throws {
        try XCTSkipUnless(ShotnixTestsMayTakeTheForeground(), "comes to the front: set SHOTNIX_FOREGROUND_TESTS=1")
    }
}
