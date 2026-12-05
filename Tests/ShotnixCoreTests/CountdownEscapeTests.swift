import AppKit
import XCTest
@testable import ShotnixCore

/// Esc and the timed-capture countdown: Esc cancels the countdown on
/// screen, and a countdown that's hidden or gone never takes Esc from
/// anything else (an editor's field needs it).
@MainActor
final class CountdownEscapeTests: XCTestCase {
    private func escape() -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: 0, context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53)!
    }

    private func settle(_ seconds: TimeInterval) async {
        try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
    }

    func testEscCancelsTheCountdownOnScreen() async throws {
        let screen = try XCTUnwrap(NSScreen.main)
        var outcome: Bool?
        let countdown = CountdownWindow(seconds: 5, on: screen) { finished in outcome = finished }
        countdown.start()
        await settle(0.3)
        NSApp.sendEvent(escape())
        await settle(0.3)
        XCTAssertEqual(outcome, false, "cancelled, no shot")
    }

    func testAHiddenCountdownLeavesEscAlone() async throws {
        let screen = try XCTUnwrap(NSScreen.main)
        var outcome: Bool?
        let countdown = CountdownWindow(seconds: 5, on: screen) { finished in outcome = finished }
        countdown.start()
        await settle(0.3)
        countdown.orderOut(nil)
        // Something newer watching the keyboard lets Esc through, so the
        // countdown's own watcher sees it too.
        var passedOn = 0
        let other = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == 53 { passedOn += 1 }
            return event
        }
        defer { if let other { NSEvent.removeMonitor(other) } }
        NSApp.sendEvent(escape())
        await settle(0.3)
        XCTAssertEqual(passedOn, 1)
        XCTAssertNil(outcome, "a hidden countdown doesn't take Esc (it would have cancelled itself)")
        countdown.cancel()
        await settle(0.2)
        XCTAssertEqual(outcome, false)
    }
}
