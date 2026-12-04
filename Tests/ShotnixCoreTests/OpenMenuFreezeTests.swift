import AppKit
import XCTest
@testable import ShotnixCore

/// #47: with another app's menu open at the shortcut, an area selection
/// freezes the screen even with "Freeze the screen while selecting" off,
/// so the menu Shotnix's foreground would close is still in the shot.
@MainActor
final class OpenMenuFreezeTests: XCTestCase {
    private var suiteName: String!
    private var windows: (() -> [OpenMenus.Window])!

    override func setUp() async throws {
        suiteName = "ShotnixCoreTests.OpenMenuFreeze.\(UUID().uuidString)"
        Settings.defaults = UserDefaults(suiteName: suiteName)!
        windows = OpenMenus.onScreenWindows
    }

    override func tearDown() async throws {
        OpenMenus.onScreenWindows = windows
        Settings.defaults.removePersistentDomain(forName: suiteName)
        Settings.defaults = .standard
    }

    private let otherApp: pid_t = 4242
    private var me: pid_t { ProcessInfo.processInfo.processIdentifier }

    private func menu(of pid: pid_t, size: CGSize = CGSize(width: 220, height: 180), alpha: Double = 1) -> OpenMenus.Window {
        OpenMenus.Window(layer: OpenMenus.menuLevel, ownerPID: pid, bounds: CGRect(origin: CGPoint(x: 300, y: 200), size: size), alpha: alpha)
    }

    private func window(layer: Int, of pid: pid_t) -> OpenMenus.Window {
        OpenMenus.Window(layer: layer, ownerPID: pid, bounds: CGRect(x: 0, y: 0, width: 800, height: 600), alpha: 1)
    }

    // MARK: What counts as an open menu

    func testAnotherAppsOpenMenuCounts() {
        OpenMenus.onScreenWindows = { [self] in [window(layer: 0, of: otherApp), menu(of: otherApp)] }
        XCTAssertTrue(OpenMenus.anotherAppHasOneOpen())
    }

    func testNothingElseCounts() {
        OpenMenus.onScreenWindows = { [self] in [window(layer: 0, of: otherApp), window(layer: 3, of: otherApp), window(layer: 24, of: otherApp), window(layer: 25, of: otherApp)] }
        XCTAssertFalse(OpenMenus.anotherAppHasOneOpen(), "ordinary, floating and menu bar windows aren't open menus")
        OpenMenus.onScreenWindows = { [self] in [menu(of: me)] }
        XCTAssertFalse(OpenMenus.anotherAppHasOneOpen(), "Shotnix's own menu closes as its item starts the capture")
        OpenMenus.onScreenWindows = { [self] in [menu(of: otherApp, alpha: 0)] }
        XCTAssertFalse(OpenMenus.anotherAppHasOneOpen(), "an invisible one")
        OpenMenus.onScreenWindows = { [self] in [menu(of: otherApp, size: CGSize(width: 2, height: 2))] }
        XCTAssertFalse(OpenMenus.anotherAppHasOneOpen(), "a speck")
        OpenMenus.onScreenWindows = { [] }
        XCTAssertFalse(OpenMenus.anotherAppHasOneOpen())
    }

    // MARK: When the selection freezes

    func testTheSelectionFreezesWhenTheSettingIsOnOrAMenuIsOpen() {
        OpenMenus.onScreenWindows = { [] }
        Settings.freezeScreenWhileSelecting = false
        XCTAssertFalse(CaptureEngine.freezesSelection, "nothing open, setting off: live, the crosshair at once")
        OpenMenus.onScreenWindows = { [self] in [menu(of: otherApp)] }
        XCTAssertTrue(CaptureEngine.freezesSelection, "a menu open: frozen, setting off or not")
        Settings.freezeScreenWhileSelecting = true
        OpenMenus.onScreenWindows = { [] }
        XCTAssertTrue(CaptureEngine.freezesSelection, "the setting on: always frozen, as before")
    }

    /// The real thing (opt-in, SHOTNIX_MENU_HOLD=<path to a helper that
    /// keeps a menu open, its first argument in seconds>): a menu another
    /// process holds open is seen, and gone once it closes.
    func testARealMenuOfAnotherAppIsSeen() throws {
        guard let helper = ProcessInfo.processInfo.environment["SHOTNIX_MENU_HOLD"], !helper.isEmpty else {
            throw XCTSkip("set SHOTNIX_MENU_HOLD to the menu helper to check a real menu")
        }
        XCTAssertFalse(OpenMenus.anotherAppHasOneOpen(), "no menu open before")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: helper)
        process.arguments = ["2"]
        try process.run()
        let deadline = Date().addingTimeInterval(1.5)
        var seen = false
        while Date() < deadline, !seen {
            seen = OpenMenus.anotherAppHasOneOpen()
            if !seen { RunLoop.current.run(until: Date().addingTimeInterval(0.05)) }
        }
        XCTAssertTrue(seen, "the helper's open menu")
        XCTAssertTrue(CaptureEngine.freezesSelection, "so the selection freezes")
        process.waitUntilExit()
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        XCTAssertFalse(OpenMenus.anotherAppHasOneOpen(), "and not once it closed")
    }

    /// End to end against the real screen (opt-in like the one above, and
    /// Screen Recording permission): another app holds a menu open, Shotnix
    /// starts a selection with the setting off, takes the foreground (which
    /// closes the menu), and the shot cut from the frozen still still shows
    /// the menu, unlike a live shot of the same place afterwards.
    func testAMenuOpenAtTheShortcutStaysInTheShot() async throws {
        guard let helper = ProcessInfo.processInfo.environment["SHOTNIX_MENU_HOLD"], !helper.isEmpty else {
            throw XCTSkip("set SHOTNIX_MENU_HOLD to the menu helper to check a real menu")
        }
        guard CGPreflightScreenCaptureAccess() else { throw XCTSkip("needs Screen Recording permission") }
        _ = NSApplication.shared
        Settings.freezeScreenWhileSelecting = false
        let process = Process()
        process.executableURL = URL(fileURLWithPath: helper)
        process.arguments = ["3"]
        try process.run()
        defer { if process.isRunning { process.terminate() } }

        // The menu's place, from the window list (top-left origin).
        var menuBounds: CGRect?
        let deadline = Date().addingTimeInterval(1.5)
        while Date() < deadline, menuBounds == nil {
            menuBounds = OpenMenus.onScreenWindows().first { $0.layer == OpenMenus.menuLevel && $0.ownerPID == process.processIdentifier }?.bounds
            if menuBounds == nil { try await Task.sleep(nanoseconds: 50_000_000) }
        }
        let bounds = try XCTUnwrap(menuBounds, "the helper's menu is open")
        let screen = try XCTUnwrap(NSScreen.screens.first)
        let top = screen.frame.maxY
        // Inside the menu, clear of its rounded edge, in AppKit space.
        let inner = CGRect(x: bounds.minX + 12, y: top - bounds.maxY + 12, width: bounds.width - 24, height: bounds.height - 24)

        let engine = CaptureEngine()
        let freezes = CaptureEngine.freezesSelection
        XCTAssertTrue(freezes, "a menu is open, so the selection freezes")
        var finished: CGRect??
        let selection = AreaSelectionWindow(mode: .area, freezesScreen: freezes) { rect, _ in finished = .some(rect) }
        defer { if selection.isShowingOverlays { selection.cancel() } }
        await selection.prepareAndShow(engine: engine)
        XCTAssertEqual(selection.showsFrozenScreens.first, true, "the display shows its still")

        // Drag out the menu's area on the overlay, as the mouse would.
        let overlay = try XCTUnwrap(NSApp.windows.first { $0.isVisible && $0.frame == screen.frame && $0.contentView?.subviews.contains { $0 is SelectionOverlayView } == true })
        let view = try XCTUnwrap(overlay.contentView?.subviews.compactMap { $0 as? SelectionOverlayView }.first)
        view.captureImmediately = true
        func event(_ type: NSEvent.EventType, _ point: CGPoint) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: CGPoint(x: point.x - screen.frame.minX, y: point.y - screen.frame.minY), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: overlay.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        }
        view.mouseDown(with: event(.leftMouseDown, CGPoint(x: inner.minX, y: inner.maxY)))
        view.mouseDragged(with: event(.leftMouseDragged, CGPoint(x: inner.midX, y: inner.midY)))
        view.mouseDragged(with: event(.leftMouseDragged, CGPoint(x: inner.maxX, y: inner.minY)))
        view.mouseUp(with: event(.leftMouseUp, CGPoint(x: inner.maxX, y: inner.minY)))
        try await Task.sleep(nanoseconds: 300_000_000)
        let rect = try XCTUnwrap(finished ?? nil, "the selection finished")
        let frozen = try XCTUnwrap(selection.selectedFrozenScreen?.cut(rect)?.image, "cut from the still")

        // The menu is gone now (Shotnix took the foreground, or the helper
        // closed it): a live shot of the same place shows what's behind it.
        process.waitUntilExit()
        try await Task.sleep(nanoseconds: 300_000_000)
        let liveImage = await engine.image(of: rect, on: screen, frozen: nil, purpose: "menu test")
        let live = try XCTUnwrap(liveImage?.cgImage(forProposedRect: nil, context: nil, hints: nil))
        let difference = Self.meanDifference(frozen, live)
        XCTAssertGreaterThan(difference, 6, "the frozen shot has the menu, the live one doesn't (mean difference \(difference))")
    }

    /// Mean difference per channel (0–255) of two pictures drawn at one size.
    private static func meanDifference(_ a: CGImage, _ b: CGImage) -> Double {
        let width = 64, height = 64
        func pixels(_ image: CGImage) -> [UInt8] {
            var data = [UInt8](repeating: 0, count: width * height * 4)
            let context = CGContext(data: &data, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return data
        }
        let pa = pixels(a), pb = pixels(b)
        var total = 0
        for i in stride(from: 0, to: pa.count, by: 4) {
            for c in 0..<3 { total += abs(Int(pa[i + c]) - Int(pb[i + c])) }
        }
        return Double(total) / Double(width * height * 3)
    }

}
