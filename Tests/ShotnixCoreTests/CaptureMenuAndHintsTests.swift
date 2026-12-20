import AppKit
import XCTest
@testable import ShotnixCore

/// Menu rows and on-screen hints: Capture All Displays is reachable on
/// multi-display Macs, and hints name the user's real shortcuts.
@MainActor
final class CaptureMenuAndHintsTests: XCTestCase {

    override func setUp() async throws {
        _ = NSApplication.shared
    }

    func testCaptureAllDisplaysRowOnlyWithSeveralDisplays() throws {
        let delegate = AppDelegate()
        let single = try XCTUnwrap(delegate.commandCenterSections(screenCount: 1).first { $0.id == "capture" })
        XCTAssertFalse(single.actions.map(\.id).contains("capture.all-displays"), "one display: nothing extra to capture")

        let dual = try XCTUnwrap(delegate.commandCenterSections(screenCount: 2).first { $0.id == "capture" })
        let ids = dual.actions.map(\.id)
        let fullscreen = try XCTUnwrap(ids.firstIndex(of: "capture.fullscreen"))
        XCTAssertEqual(ids[fullscreen + 1], "capture.all-displays", "sits right under Capture Fullscreen")
        XCTAssertEqual(dual.actions[fullscreen + 1].title, "Capture All Displays")
    }

    func testLoadFromClipboardIsInToolsMenu() throws {
        let delegate = AppDelegate()
        let tools = try XCTUnwrap(delegate.commandCenterSections(screenCount: 1).first { $0.id == "tools" })
        let row = try XCTUnwrap(tools.actions.first { $0.id == "tools.clipboard" })
        XCTAssertEqual(row.title, "Load from Clipboard")
        XCTAssertEqual(row.symbolName, "doc.on.clipboard")
    }

    func testCaptureAllDisplaysHasAnAssignableShortcut() {
        XCTAssertTrue(ShotnixShortcut.allCases.contains(.captureAllDisplays))
        XCTAssertEqual(ShotnixShortcut.captureAllDisplays.title, "Capture All Displays")
        XCTAssertEqual(ShotnixShortcut.captureAllDisplays.name.rawValue, "captureAllDisplays")
    }

    func testWelcomeHintsNameTheBoundShortcuts() {
        let bound: [ShotnixShortcut: String] = [.captureArea: "⌃⌥4", .captureFullscreenNative: "⇧⌘3"]
        XCTAssertEqual(
            WelcomeWindowController.shortcutsHint(shortcut: { bound[$0] }),
            "⌃⌥4 area · ⇧⌘3 fullscreen — Shotnix lives in your menu bar"
        )
        XCTAssertEqual(WelcomeWindowController.shortcutsHint(shortcut: { _ in nil }), "Shotnix lives in your menu bar")
        XCTAssertEqual(WelcomeWindowController.captureHint(captureAreaShortcut: "⌃⌥4"), "Press ⌃⌥4 anytime — or try it right now.")
        XCTAssertFalse(WelcomeWindowController.captureHint(captureAreaShortcut: nil).contains("⌘"))
    }

    func testHiddenMenuBarIconToastNamesTheBoundShortcut() {
        XCTAssertTrue(AppDelegate.hiddenIconMessage(captureAreaShortcut: "⇧⌘4").contains("⇧⌘4 still captures"))
        let unassigned = AppDelegate.hiddenIconMessage(captureAreaShortcut: nil)
        XCTAssertTrue(unassigned.contains("your shortcuts still work"))
        XCTAssertFalse(unassigned.contains("⌘"))
    }

    func testCommandCenterPanelSitsUnderTheIconAndClampsInsideTheScreen() {
        let screen = NSRect(x: 0, y: 0, width: 1512, height: 944)
        let content = CGSize(width: ShotnixMenuMetrics.commandCenterWidth, height: 620)
        let arrowHeight = ShotnixMenuMetrics.arrowHeight

        let centered = ShotnixMenuPanelPlacement.frame(
            anchor: NSRect(x: 737, y: 944, width: 38, height: 24),
            contentSize: content,
            arrowHeight: arrowHeight,
            visibleFrame: screen
        )
        XCTAssertEqual(centered.frame, NSRect(x: 576, y: 314, width: 360, height: 630), "directly under the status icon")
        XCTAssertEqual(centered.arrow.centerX, 180, "pointer sits over the middle of the icon")

        let leftEdge = ShotnixMenuPanelPlacement.frame(
            anchor: NSRect(x: 0, y: 944, width: 38, height: 24),
            contentSize: content,
            arrowHeight: arrowHeight,
            visibleFrame: screen
        )
        let pointerInset = ShotnixMenuMetrics.cornerRadius + ShotnixMenuMetrics.arrowWidth / 2 + 4
        XCTAssertEqual(leftEdge.frame.minX, 8, "panel stays 8 pt in from the screen edge")
        XCTAssertEqual(leftEdge.arrow.centerX, pointerInset, "pointer moves inward to stay on the straight top edge")
        XCTAssertGreaterThan(leftEdge.arrow.centerX - ShotnixMenuMetrics.arrowWidth / 2, ShotnixMenuMetrics.cornerRadius, "pointer base clears the rounded corner")

        let rightEdge = ShotnixMenuPanelPlacement.frame(
            anchor: NSRect(x: 1500, y: 944, width: 38, height: 24),
            contentSize: content,
            arrowHeight: arrowHeight,
            visibleFrame: screen
        )
        XCTAssertEqual(rightEdge.frame.maxX, 1512 - 8)
        XCTAssertEqual(rightEdge.arrow.centerX, 360 - pointerInset)
    }
}
