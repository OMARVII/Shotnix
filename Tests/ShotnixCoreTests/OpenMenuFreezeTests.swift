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
    private var webApp: (() -> pid_t?)!

    override func setUp() async throws {
        suiteName = "ShotnixCoreTests.OpenMenuFreeze.\(UUID().uuidString)"
        Settings.defaults = UserDefaults(suiteName: suiteName)!
        windows = OpenMenus.onScreenWindows
        webApp = OpenMenus.webAppInFront
        OpenMenus.webAppInFront = { nil }
    }

    override func tearDown() async throws {
        OpenMenus.onScreenWindows = windows
        OpenMenus.webAppInFront = webApp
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
        XCTAssertTrue(OpenMenus.anyOpen())
    }

    func testNothingElseCounts() {
        let screen = NSScreen.screens[0].frame.size
        OpenMenus.onScreenWindows = { [self] in [
            window(layer: 0, of: otherApp), window(layer: 3, of: otherApp),
            OpenMenus.Window(layer: 25, ownerPID: otherApp, bounds: CGRect(x: 900, y: 0, width: 140, height: 37), alpha: 1),
            OpenMenus.Window(layer: 23, ownerPID: otherApp, bounds: CGRect(origin: .zero, size: screen), alpha: 1),
        ] }
        XCTAssertFalse(OpenMenus.anyOpen(), "ordinary and floating windows, menu bar items and Notification Center aren't open menus")
        OpenMenus.onScreenWindows = { [self] in [menu(of: me)] }
        XCTAssertFalse(OpenMenus.anyOpen(), "Shotnix's own menu closes as its item starts the capture")
        OpenMenus.onScreenWindows = { [self] in [menu(of: otherApp, alpha: 0)] }
        XCTAssertFalse(OpenMenus.anyOpen(), "an invisible one")
        OpenMenus.onScreenWindows = { [self] in [menu(of: otherApp, size: CGSize(width: 2, height: 2))] }
        XCTAssertFalse(OpenMenus.anyOpen(), "a speck")
        OpenMenus.onScreenWindows = { [] }
        XCTAssertFalse(OpenMenus.anyOpen())
    }

    /// The levels and sizes Raycast, Maccy and Vorssaint really use.
    func testPanelsThatCloseWithoutTheForegroundCount() {
        let part = OpenMenus.Window(layer: 8, ownerPID: otherApp, bounds: CGRect(x: 615, y: 268, width: 268, height: 299), alpha: 1, id: 1)
        let raycast = OpenMenus.Window(layer: 8, ownerPID: otherApp, bounds: CGRect(x: 374, y: 200, width: 750, height: 474), alpha: 1, id: 2)
        let popover = OpenMenus.Window(layer: 25, ownerPID: 4343, bounds: CGRect(x: 926, y: 30, width: 358, height: 268), alpha: 1, id: 3)
        let displays = [CGSize(width: 1512, height: 982)]
        XCTAssertEqual(OpenMenus.openOnes(in: [part, raycast, popover], displays: displays), [raycast, popover], "a window inside the panel is part of it")
        XCTAssertEqual(OpenMenus.openOnes(in: [popover], ownPID: 4343, displays: displays), [], "Shotnix's own chrome")
        XCTAssertEqual(OpenMenus.openOnes(in: [popover], ownPID: 4343, ownPanels: [3], displays: displays), [popover], "Shotnix's Command Center")
    }

    func testAnIconIsPairedWithThePanelUnderIt() {
        func at(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat, of pid: pid_t, id: CGWindowID) -> OpenMenus.Window {
            OpenMenus.Window(layer: 25, ownerPID: pid, bounds: CGRect(x: x, y: y, width: width, height: height), alpha: 1, id: id)
        }
        let popover = at(926, 30, 358, 268, of: otherApp, id: 1)
        let icon = at(1091, 0, 42, 37, of: otherApp, id: 2)
        let otherDisplay = at(1091, -1080, 42, 24, of: otherApp, id: 3)
        let otherApps = at(1000, 0, 38, 37, of: 4343, id: 4)
        let pairs = OpenMenus.groups(of: [popover], in: [popover, otherDisplay, otherApps, icon])
        XCTAssertEqual(pairs.map(\.target), [icon])
        XCTAssertEqual(pairs.map(\.parts), [[icon, popover]])
        let neighbor = at(1140, 0, 42, 37, of: otherApp, id: 6), unnumbered = at(1090, 0, 42, 37, of: otherApp, id: 0)
        XCTAssertEqual(OpenMenus.groups(of: [popover], in: [popover, neighbor, unnumbered, icon]).map(\.target), [icon], "the one it hangs from")
        let centered = at(926, 300, 358, 268, of: otherApp, id: 5)
        XCTAssertTrue(OpenMenus.groups(of: [centered], in: [icon]).isEmpty, "a panel elsewhere on screen isn't hanging from the icon")
    }

    func testAWindowIsPairedWithItsAppsMenusOverIt() {
        func at(_ layer: Int, _ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat, of pid: pid_t, id: CGWindowID) -> OpenMenus.Window {
            OpenMenus.Window(layer: layer, ownerPID: pid, bounds: CGRect(x: x, y: y, width: width, height: height), alpha: 1, id: id)
        }
        let submenu = at(101, 1038, 80, 150, 90, of: otherApp, id: 1)
        let menu = at(101, 640, 50, 400, 90, of: otherApp, id: 2)
        let window = at(0, 0, 0, 900, 530, of: otherApp, id: 3)
        let behind = at(0, 100, 20, 900, 530, of: otherApp, id: 4)
        let otherApps = at(0, 600, 0, 900, 530, of: 4343, id: 5)
        let groups = OpenMenus.groups(of: [submenu, menu], in: [submenu, menu, window, behind, otherApps])
        XCTAssertEqual(groups.map(\.target), [window], "the front window of the menu's app, no other")
        XCTAssertEqual(groups.map(\.parts), [[window, menu, submenu]], "the submenu reaches it through its menu")

        let icon = at(25, 700, 0, 40, 24, of: otherApp, id: 6)
        let iconMenu = at(101, 700, 24, 200, 200, of: otherApp, id: 7)
        XCTAssertEqual(OpenMenus.groups(of: [iconMenu], in: [iconMenu, icon, window]).map(\.target), [icon], "a menu bar icon's menu isn't the window's")
        let iconSubmenu = at(101, 898, 60, 150, 90, of: otherApp, id: 8)
        XCTAssertEqual(OpenMenus.groups(of: [iconSubmenu, iconMenu], in: [iconSubmenu, iconMenu, icon, window]).map(\.parts), [[icon, iconMenu, iconSubmenu]])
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

    /// A page draws its menus itself: no window tells that one is open.
    func testTheSelectionFreezesWithAWebPageInFront() {
        OpenMenus.onScreenWindows = { [self] in [window(layer: 0, of: otherApp)] }
        OpenMenus.webAppInFront = { [self] in otherApp }
        XCTAssertTrue(CaptureEngine.freezesSelection)
    }

    func testTheWebWindowIsTheFrontOneOfTheAppInFront() {
        let address = OpenMenus.Window(layer: 0, ownerPID: otherApp, bounds: CGRect(x: 0, y: 576, width: 300, height: 24), alpha: 1, id: 1)
        let otherApps = OpenMenus.Window(layer: 0, ownerPID: 4343, bounds: CGRect(x: 0, y: 0, width: 800, height: 600), alpha: 1, id: 2)
        let front = OpenMenus.Window(layer: 0, ownerPID: otherApp, bounds: CGRect(x: 0, y: 0, width: 800, height: 600), alpha: 1, id: 3)
        let behind = OpenMenus.Window(layer: 0, ownerPID: otherApp, bounds: CGRect(x: 50, y: 50, width: 800, height: 600), alpha: 1, id: 4)
        XCTAssertNil(OpenMenus.webWindow(in: [address, otherApps, front, behind]), "the app in front shows no web pages")
        OpenMenus.webAppInFront = { [self] in otherApp }
        XCTAssertEqual(OpenMenus.webWindow(in: [address, otherApps, front, behind]), front, "not the link's address over it")
    }

    /// The real thing (opt-in, SHOTNIX_MENU_HOLD=<path to a helper that
    /// keeps a menu open, its first argument in seconds>): a menu another
    /// process holds open is seen, and gone once it closes.
    func testARealMenuOfAnotherAppIsSeen() throws {
        guard let helper = ProcessInfo.processInfo.environment["SHOTNIX_MENU_HOLD"], !helper.isEmpty else {
            throw XCTSkip("set SHOTNIX_MENU_HOLD to the menu helper to check a real menu")
        }
        XCTAssertFalse(OpenMenus.anyOpen(), "no menu open before")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: helper)
        process.arguments = ["2"]
        try process.run()
        let deadline = Date().addingTimeInterval(1.5)
        var seen = false
        while Date() < deadline, !seen {
            seen = OpenMenus.anyOpen()
            if !seen { RunLoop.current.run(until: Date().addingTimeInterval(0.05)) }
        }
        XCTAssertTrue(seen, "the helper's open menu")
        XCTAssertTrue(CaptureEngine.freezesSelection, "so the selection freezes")
        process.waitUntilExit()
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        XCTAssertFalse(OpenMenus.anyOpen(), "and not once it closed")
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
