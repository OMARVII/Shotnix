import AppKit
import Carbon.HIToolbox
import SwiftUI
import XCTest
@testable import ShotnixCore

/// "Freeze the screen while selecting": the stills are taken before the
/// overlays show, the displays show them, and the shot is cut from the still
/// of the display it was selected on. The stills here are plain pictures; the
/// real ones are checked in ScreenshotFreezeIntegrationTests.
@MainActor
final class CaptureFreezeTests: XCTestCase {

    private var suiteName: String!
    private var selection: AreaSelectionWindow?
    private var engine: CaptureEngine!
    private var completions: [CGRect?] = []
    private var deadline: TimeInterval = 0

    override func setUp() async throws {
        _ = NSApplication.shared
        suiteName = "ShotnixCoreTests.CaptureFreeze.\(UUID().uuidString)"
        Settings.defaults = UserDefaults(suiteName: suiteName)!
        deadline = AreaSelectionWindow.freezeDeadline
        engine = CaptureEngine()
        completions = []
    }

    override func tearDown() async throws {
        if selection?.isShowingOverlays == true { selection?.cancel() }
        selection = nil
        engine = nil
        AreaSelectionWindow.freezeDeadline = deadline
        Settings.defaults.removePersistentDomain(forName: suiteName)
        Settings.defaults = .standard
    }

    // MARK: Support

    private func picture(_ color: NSColor, size: CGSize = CGSize(width: 64, height: 36)) -> CGImage {
        let context = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(color.usingColorSpace(.sRGB)!.cgColor)
        context.fill(CGRect(origin: .zero, size: size))
        return context.makeImage()!
    }

    /// A selection whose stills are `pictures` (by display), each ready
    /// after `delay`. `asked` counts the stills taken.
    private func makeSelection(mode: SelectionMode = .area, freezes: Bool, delay: TimeInterval, pictures: [CGImage?]? = nil, onStill: (() -> Void)? = nil) -> AreaSelectionWindow {
        let selection = AreaSelectionWindow(mode: mode, freezesScreen: freezes) { [weak self] rect, _ in
            self?.completions.append(rect)
        }
        let screens = NSScreen.screens
        let stills = pictures ?? screens.map { _ in picture(.systemGreen) }
        selection.stillProvider = { screen in
            onStill?()
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard let index = screens.firstIndex(of: screen), stills.indices.contains(index), let image = stills[index] else { return nil }
            return FrozenScreen(image: image, screenFrame: screen.frame)
        }
        self.selection = selection
        return selection
    }

    private func sleep(_ seconds: TimeInterval) async throws {
        try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
    }

    /// The selection views now on screen, by display.
    private func overlayViews() -> [(view: SelectionOverlayView, screen: NSScreen)] {
        NSApp.windows.filter(\.isVisible).compactMap { window in
            guard let view = window.contentView?.subviews.compactMap({ $0 as? SelectionOverlayView }).first,
                  let screen = NSScreen.screens.first(where: { $0.frame == window.frame }) else { return nil }
            return (view, screen)
        }
    }

    /// Drags out a selection on `screen`'s overlay, as the mouse would.
    private func select(on screen: NSScreen) async throws {
        let view = try XCTUnwrap(overlayViews().first { $0.screen == screen }?.view)
        view.captureImmediately = true
        let number = try XCTUnwrap(view.window).windowNumber
        func event(_ type: NSEvent.EventType, _ point: CGPoint) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: number, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        }
        view.mouseDown(with: event(.leftMouseDown, CGPoint(x: 100, y: 100)))
        view.mouseDragged(with: event(.leftMouseDragged, CGPoint(x: 200, y: 180)))
        view.mouseDragged(with: event(.leftMouseDragged, CGPoint(x: 300, y: 250)))
        view.mouseUp(with: event(.leftMouseUp, CGPoint(x: 300, y: 250)))
        // The completion fires on the next turn of the run loop.
        try await sleep(0.2)
    }

    // MARK: Live, as before

    func testWithoutFreezingTheCrosshairIsUpAtOnceAndTheShotIsTakenLive() async throws {
        let selection = makeSelection(freezes: false, delay: 0.15)
        let started = Date()
        await selection.prepareAndShow(engine: engine)
        XCTAssertLessThan(Date().timeIntervalSince(started), 0.1, "the overlays don't wait for the stills")
        XCTAssertTrue(selection.isShowingOverlays)
        XCTAssertEqual(selection.showsFrozenScreens, NSScreen.screens.map { _ in false })

        try await sleep(0.4)
        XCTAssertEqual(selection.showsFrozenScreens, NSScreen.screens.map { _ in false }, "the stills only feed the loupe")
        try await select(on: NSScreen.screens[0])
        XCTAssertEqual(completions.count, 1)
        XCTAssertEqual(completions.first??.size, CGSize(width: 200, height: 150))
        XCTAssertNil(selection.selectedFrozenScreen, "captured live")
    }

    func testWindowModeStaysLiveWithoutTheWindowsAtTheShortcut() async throws {
        var asked = 0
        let selection = makeSelection(mode: .window, freezes: true, delay: 0, onStill: { asked += 1 })
        await selection.prepareAndShow(engine: engine)
        XCTAssertTrue(selection.isShowingOverlays)
        try await sleep(0.1)
        XCTAssertEqual(asked, 0, "a window is picked on the live screen: no stills at all")
        XCTAssertEqual(selection.showsFrozenScreens, NSScreen.screens.map { _ in false })
    }

    private func window(_ id: CGWindowID, at x: CGFloat, width: CGFloat = 300) -> OpenMenus.Window {
        OpenMenus.Window(layer: 0, ownerPID: 4242, bounds: CGRect(x: x, y: 100, width: width, height: 200), alpha: 1, id: id)
    }

    private func click(_ window: OpenMenus.Window, on screen: NSScreen) throws {
        let view = try XCTUnwrap(overlayViews().first { $0.screen == screen }?.view)
        let number = try XCTUnwrap(view.window).windowNumber
        func event(_ type: NSEvent.EventType) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: CGPoint(x: window.bounds.midX, y: screen.frame.height - window.bounds.midY), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: number, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        }
        view.mouseMoved(with: event(.mouseMoved))
        view.mouseDown(with: event(.leftMouseDown))
        view.mouseUp(with: event(.leftMouseUp))
    }

    /// Whatever window is clicked, its picture is the one from the shortcut.
    /// The one in front may have a menu of its own open: it's taken before
    /// the overlays close that.
    func testAnyWindowIsTheOneOnTheStill() async throws {
        Settings.windowCaptureShadow = false
        let screen = NSScreen.screens[0]
        let front = window(71, at: 100), covered = window(72, at: 150, width: 100), behind = window(73, at: 500)
        for clicked in [front, behind] {
            completions = []
            let selection = AreaSelectionWindow(mode: .window, freezesScreen: true, openWindows: [front, covered, behind]) { [weak self] rect, _ in self?.completions.append(rect) }
            self.selection = selection
            selection.stillProvider = { [self] screen in FrozenScreen(image: picture(.systemGreen), screenFrame: screen.frame) }
            var shots: [CGWindowID: NSImage] = [:]
            selection.panelShotProvider = { [unowned selection] window in
                if window == front { XCTAssertFalse(selection.isShowingOverlays, "taken before Shotnix takes the foreground") }
                shots[window.id] = NSImage(size: window.bounds.size)
                return shots[window.id]
            }
            await selection.prepareAndShow(engine: engine)
            XCTAssertEqual(selection.showsFrozenScreens, NSScreen.screens.map { _ in true })
            try await sleep(0.1)
            XCTAssertEqual(Set(shots.keys), [front.id, behind.id], "no click reaches the covered one")

            try click(clicked, on: screen)
            try await sleep(0.2)
            XCTAssertEqual(completions.count, 1)
            XCTAssertEqual(selection.selectedWindowID, clicked.id)
            XCTAssertNotNil(selection.selectedPanelShot)
            XCTAssertTrue(selection.selectedPanelShot === shots[clicked.id])
        }
    }

    /// The front window with no picture: live, its menu would be gone by now.
    func testAFrontWindowWithoutAPictureIsCutFromTheStill() async throws {
        let screen = NSScreen.screens[0]
        let front = window(71, at: 100)
        let selection = AreaSelectionWindow(mode: .window, freezesScreen: true, openWindows: [front]) { [weak self] rect, _ in self?.completions.append(rect) }
        self.selection = selection
        selection.stillProvider = { [self] screen in FrozenScreen(image: picture(.systemGreen), screenFrame: screen.frame) }
        selection.panelShotProvider = { _ in nil }
        await selection.prepareAndShow(engine: engine)
        try click(front, on: screen)
        try await sleep(0.2)
        XCTAssertEqual(completions.count, 1)
        XCTAssertNil(selection.selectedWindowID)
        XCTAssertNotNil(selection.selectedFrozenScreen)
    }

    /// The last shot's thumbnail closes while the next is being picked.
    func testAClosingThumbnailLeavesTheSelectionInFront() async throws {
        let selection = AreaSelectionWindow(mode: .window, freezesScreen: true, openWindows: [window(71, at: 100)]) { [weak self] rect, _ in self?.completions.append(rect) }
        self.selection = selection
        selection.stillProvider = { [self] screen in FrozenScreen(image: picture(.systemGreen), screenFrame: screen.frame) }
        selection.panelShotProvider = { NSImage(size: $0.bounds.size) }
        await selection.prepareAndShow(engine: engine)
        NSApp.restoreBackgroundOnlyActivationPolicyIfNeeded()
        XCTAssertNotEqual(NSApp.activationPolicy(), .prohibited)
        try await sleep(0.2)
        XCTAssertEqual(selection.showsFrozenScreens, NSScreen.screens.map { _ in true })
    }

    /// ⌘Tab or another Space, with the selection open: the window gone to
    /// isn't on the still.
    func testGoingToAnotherAppPicksLiveWindows() async throws {
        let windows = OpenMenus.onScreenWindows
        defer { OpenMenus.onScreenWindows = windows }
        let screen = NSScreen.screens[0]
        let front = window(71, at: 100), broughtForward = window(74, at: 100)
        for (center, name) in [
            (NotificationCenter.default, NSApplication.didResignActiveNotification),
            (NSWorkspace.shared.notificationCenter, NSWorkspace.activeSpaceDidChangeNotification),
        ] {
            completions = []
            let selection = AreaSelectionWindow(mode: .window, freezesScreen: true, openWindows: [front]) { [weak self] rect, _ in self?.completions.append(rect) }
            self.selection = selection
            selection.stillProvider = { [self] screen in FrozenScreen(image: picture(.systemGreen), screenFrame: screen.frame) }
            selection.panelShotProvider = { NSImage(size: $0.bounds.size) }
            await selection.prepareAndShow(engine: engine)
            XCTAssertEqual(selection.showsFrozenScreens, NSScreen.screens.map { _ in true })

            OpenMenus.onScreenWindows = { [broughtForward, front] }
            center.post(name: name, object: nil)
            try await sleep(0.05)
            XCTAssertEqual(selection.showsFrozenScreens, NSScreen.screens.map { _ in false })
            try click(broughtForward, on: screen)
            try await sleep(0.2)
            XCTAssertEqual(selection.selectedWindowID, broughtForward.id)
            XCTAssertNil(selection.selectedPanelShot, "captured live")
            XCTAssertNil(selection.selectedFrozenScreen)
        }
    }

    /// Raycast, a menu bar popover, Shotnix's Command Center (here): gone once Shotnix is in front, so it's
    /// photographed first and picked on the still.
    func testAWindowIsPickedOnTheStillWhenAPanelIsOpen() async throws {
        let screen = NSScreen.screens[0]
        let commandCenter = NSPanel(contentViewController: NSHostingController(rootView: ShotnixCommandCenterView(sections: [], healthRows: [], healthActions: [:], dismiss: {})))
        commandCenter.isReleasedWhenClosed = false
        commandCenter.orderFrontRegardless()
        defer { commandCenter.orderOut(nil) }
        let id = CGWindowID(commandCenter.windowNumber)
        let panel = OpenMenus.Window(layer: 3, ownerPID: ProcessInfo.processInfo.processIdentifier, bounds: CGRect(x: 100, y: 100, width: 300, height: 200), alpha: 1, id: id)
        let shot = NSImage(size: panel.bounds.size)
        let selection = AreaSelectionWindow(mode: .window, freezesScreen: true, openWindows: [panel]) { [weak self] rect, _ in self?.completions.append(rect) }
        self.selection = selection
        selection.stillProvider = { [self] screen in FrozenScreen(image: picture(.systemGreen), screenFrame: screen.frame) }
        var overlaysUpWhenAsked: Bool?
        selection.panelShotProvider = { [unowned selection] _ in
            overlaysUpWhenAsked = selection.isShowingOverlays
            return shot
        }
        await selection.prepareAndShow(engine: engine)
        commandCenter.orderOut(nil)
        XCTAssertEqual(overlaysUpWhenAsked, false, "taken before Shotnix takes the foreground")
        XCTAssertEqual(selection.showsFrozenScreens, NSScreen.screens.map { _ in true })

        let view = try XCTUnwrap(overlayViews().first { $0.screen == screen }?.view)
        let number = try XCTUnwrap(view.window).windowNumber
        func event(_ type: NSEvent.EventType) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: CGPoint(x: 200, y: screen.frame.height - 200), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: number, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        }
        view.mouseMoved(with: event(.mouseMoved))
        view.mouseDown(with: event(.leftMouseDown))
        view.mouseUp(with: event(.leftMouseUp))
        try await sleep(0.2)
        XCTAssertEqual(completions, [CGRect(x: 100, y: screen.frame.height - 300, width: 300, height: 200)])
        XCTAssertEqual(selection.selectedWindowID, id)
        XCTAssertTrue(selection.selectedPanelShot === shot)
        XCTAssertNotNil(selection.selectedFrozenScreen)
    }

    /// On the icon: the icon and its panel in one picture, clear beside the
    /// icon. On the panel: only the panel.
    func testPointingAtTheIconTakesItWithItsPanel() async throws {
        let screen = NSScreen.screens[0]
        let height = screen.frame.height
        let panel = OpenMenus.Window(layer: 25, ownerPID: 4242, bounds: CGRect(x: 100, y: 24, width: 300, height: 200), alpha: 1, id: 71)
        let icon = OpenMenus.Window(layer: 25, ownerPID: 4242, bounds: CGRect(x: 220, y: 0, width: 40, height: 24), alpha: 1, id: 72)
        for (point, rect, pointsAtIcon) in [
            (CGPoint(x: 240, y: height - 10), CGRect(x: 100, y: height - 224, width: 300, height: 224), true),
            (CGPoint(x: 240, y: height - 100), CGRect(x: 100, y: height - 224, width: 300, height: 200), false),
        ] {
            completions = []
            let shot = CaptureEngine.nsImage(from: picture(.systemBlue, size: panel.bounds.size), logicalSize: panel.bounds.size)
            let selection = AreaSelectionWindow(mode: .window, freezesScreen: true, openWindows: [panel, icon]) { [weak self] rect, _ in self?.completions.append(rect) }
            self.selection = selection
            selection.stillProvider = { [self] screen in FrozenScreen(image: picture(.systemGreen, size: screen.frame.size), screenFrame: screen.frame) }
            let iconShot = CaptureEngine.nsImage(from: picture(.gray, size: icon.bounds.size), logicalSize: icon.bounds.size)
            selection.panelShotProvider = { $0 == icon ? iconShot : shot }
            await selection.prepareAndShow(engine: engine)
            let view = try XCTUnwrap(overlayViews().first { $0.screen == screen }?.view)
            let number = try XCTUnwrap(view.window).windowNumber
            func event(_ type: NSEvent.EventType) -> NSEvent {
                NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: number, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
            }
            view.mouseMoved(with: event(.mouseMoved))
            view.mouseDown(with: event(.leftMouseDown))
            try await sleep(0.2)
            XCTAssertEqual(completions, [rect])
            let taken = try XCTUnwrap(selection.selectedPanelShot)
            guard pointsAtIcon else { XCTAssertTrue(taken === shot); continue }
            XCTAssertEqual(taken.size, rect.size)
            let bitmap = try XCTUnwrap(taken.representations.first as? NSBitmapImageRep)
            func alpha(_ x: CGFloat, _ y: CGFloat) -> CGFloat? {
                bitmap.colorAt(x: Int(x / rect.width * CGFloat(bitmap.pixelsWide)), y: Int(y / rect.height * CGFloat(bitmap.pixelsHigh)))?.alphaComponent
            }
            XCTAssertEqual(alpha(140, 10), 1, "the icon")
            XCTAssertEqual(alpha(20, 10), 0, "clear beside it")
            XCTAssertEqual(alpha(20, 120), 1, "the panel")
        }
    }

    /// It closed by then, so its window ID can't be captured either.
    func testAPanelWithNoPictureIsCutFromTheStill() async throws {
        let screen = NSScreen.screens[0]
        let panel = OpenMenus.Window(layer: 25, ownerPID: 4242, bounds: CGRect(x: 100, y: 24, width: 300, height: 200), alpha: 1, id: 71)
        let selection = AreaSelectionWindow(mode: .window, freezesScreen: true, openWindows: [panel]) { [weak self] rect, _ in self?.completions.append(rect) }
        self.selection = selection
        selection.stillProvider = { [self] screen in FrozenScreen(image: picture(.systemGreen), screenFrame: screen.frame) }
        selection.panelShotProvider = { _ in nil }
        await selection.prepareAndShow(engine: engine)
        let view = try XCTUnwrap(overlayViews().first { $0.screen == screen }?.view)
        let number = try XCTUnwrap(view.window).windowNumber
        for type in [NSEvent.EventType.mouseMoved, .leftMouseDown] {
            let event = try XCTUnwrap(NSEvent.mouseEvent(with: type, location: CGPoint(x: 200, y: screen.frame.height - 100), modifierFlags: [], timestamp: 0, windowNumber: number, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
            type == .mouseMoved ? view.mouseMoved(with: event) : view.mouseDown(with: event)
        }
        try await sleep(0.2)
        XCTAssertEqual(completions.count, 1)
        XCTAssertNil(selection.selectedWindowID)
        XCTAssertNil(selection.selectedPanelShot)
        XCTAssertNotNil(selection.selectedFrozenScreen)
    }

    // MARK: Frozen

    func testFrozenTheStillsAreTakenBeforeAnythingShowsAndTheDisplaysShowThem() async throws {
        let screens = NSScreen.screens
        let pictures: [CGImage?] = screens.indices.map { picture($0 == 0 ? .systemGreen : .systemBlue) }
        var overlaysUpWhenAsked: [Bool] = []
        var selection: AreaSelectionWindow!
        selection = makeSelection(freezes: true, delay: 0.1, pictures: pictures, onStill: { overlaysUpWhenAsked.append(selection.isShowingOverlays) })
        XCTAssertFalse(selection.isShowingOverlays)
        await selection.prepareAndShow(engine: engine)

        XCTAssertEqual(overlaysUpWhenAsked, screens.map { _ in false }, "every display's still, with nothing of Shotnix's on screen yet")
        XCTAssertTrue(selection.isShowingOverlays)
        XCTAssertEqual(selection.showsFrozenScreens, screens.map { _ in true })
        XCTAssertEqual(overlayViews().count, screens.count)

        let screen = try XCTUnwrap(screens.last)
        try await select(on: screen)
        XCTAssertEqual(completions.count, 1)
        let frozen = try XCTUnwrap(selection.selectedFrozenScreen)
        XCTAssertTrue(frozen.image === pictures[screens.count - 1], "the still of the display the selection was made on")
        XCTAssertEqual(frozen.screenFrame, screen.frame)
        XCTAssertFalse(selection.isShowingOverlays)
    }

    func testEscCancelsAFrozenSelection() async throws {
        let selection = makeSelection(freezes: true, delay: 0)
        await selection.prepareAndShow(engine: engine)
        let view = try XCTUnwrap(overlayViews().first?.view)
        let escape = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: try XCTUnwrap(view.window).windowNumber, context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53))
        view.keyDown(with: escape)
        XCTAssertEqual(completions.count, 1)
        XCTAssertNil(completions.first ?? nil)
        XCTAssertFalse(selection.isShowingOverlays)
        XCTAssertNil(selection.selectedFrozenScreen)
    }

    /// After Mission Control another app has the keyboard with the selection
    /// still up: only a hot key hears Esc. The key can't be taken twice, so
    /// failing to take it here means the selection holds it.
    func testASelectionHoldsEscWhicheverAppHasTheKeyboardAndLetsGoOfItAfter() async throws {
        func escIsFree() -> Bool {
            guard let hotKey = TemporaryHotKey(keyCode: UInt32(kVK_Escape), action: {}) else { return false }
            hotKey.unregister()
            return true
        }
        try XCTSkipUnless(escIsFree(), "another app holds Esc")
        for mode in [SelectionMode.window, .area] {
            let selection = makeSelection(mode: mode, freezes: false, delay: 0)
            await selection.prepareAndShow(engine: engine)
            XCTAssertFalse(escIsFree(), "\(mode): Esc is the selection's")
            selection.cancel()
            XCTAssertTrue(escIsFree(), "\(mode): Esc is everyone's again")
        }
    }

    func testAStillThatTakesTooLongDoesNotHoldTheCrosshair() async throws {
        AreaSelectionWindow.freezeDeadline = 0.15
        let selection = makeSelection(freezes: true, delay: 1.2)
        let started = Date()
        await selection.prepareAndShow(engine: engine)
        let waited = Date().timeIntervalSince(started)
        XCTAssertGreaterThan(waited, 0.12)
        XCTAssertLessThan(waited, 0.6, "the deadline, not the still")
        XCTAssertTrue(selection.isShowingOverlays)
        XCTAssertEqual(selection.showsFrozenScreens, NSScreen.screens.map { _ in false }, "live until its still is there")

        try await select(on: NSScreen.screens[0])
        XCTAssertEqual(completions.count, 1)
        XCTAssertNil(selection.selectedFrozenScreen, "selected on the live screen, so captured live")
        // The still arriving after the selection is over changes nothing.
        try await sleep(1.3)
        XCTAssertFalse(selection.isShowingOverlays)
        XCTAssertNil(selection.selectedFrozenScreen)
    }

    func testALateStillFreezesItsDisplayWhenItArrives() async throws {
        AreaSelectionWindow.freezeDeadline = 0.1
        let green = picture(.systemGreen)
        let selection = makeSelection(freezes: true, delay: 0.45, pictures: NSScreen.screens.map { _ in green })
        await selection.prepareAndShow(engine: engine)
        XCTAssertEqual(selection.showsFrozenScreens, NSScreen.screens.map { _ in false })
        try await sleep(0.6)
        XCTAssertEqual(selection.showsFrozenScreens, NSScreen.screens.map { _ in true })
        try await select(on: NSScreen.screens[0])
        XCTAssertTrue(try XCTUnwrap(selection.selectedFrozenScreen).image === green, "selected on the still, so cut from it")
    }

    func testAStillThatFailsLeavesItsDisplayLive() async throws {
        let selection = makeSelection(freezes: true, delay: 0.05, pictures: NSScreen.screens.map { _ in nil })
        await selection.prepareAndShow(engine: engine)
        XCTAssertTrue(selection.isShowingOverlays)
        XCTAssertEqual(selection.showsFrozenScreens, NSScreen.screens.map { _ in false })
        try await select(on: NSScreen.screens[0])
        XCTAssertEqual(completions.count, 1)
        XCTAssertNil(selection.selectedFrozenScreen)
    }

    func testCancellingWhileTheStillsAreTakenShowsNothing() async throws {
        let selection = makeSelection(freezes: true, delay: 0.4)
        let showing = Task { @MainActor in await selection.prepareAndShow(engine: engine) }
        try await sleep(0.1)
        XCTAssertFalse(selection.isShowingOverlays)
        selection.cancel()
        XCTAssertEqual(completions.count, 1)
        XCTAssertNil(completions.first ?? nil)
        await showing.value
        XCTAssertFalse(selection.isShowingOverlays, "the stills arriving afterwards bring up no overlays")
        try await sleep(0.2)
        XCTAssertTrue(overlayViews().isEmpty)
        XCTAssertEqual(completions.count, 1, "told once")
    }

    // MARK: The setting

    func testFreezingIsOnUnlessTurnedOff() {
        XCTAssertTrue(Settings.freezeScreenWhileSelecting)
        Settings.defaults.set(false, forKey: "freezeScreenWhileSelecting")
        XCTAssertFalse(Settings.freezeScreenWhileSelecting, "the key the Settings window binds to")
        Settings.freezeScreenWhileSelecting = true
        XCTAssertTrue(Settings.freezeScreenWhileSelecting)
    }

    // MARK: F

    private func press(_ type: NSEvent.EventType, after seconds: TimeInterval = 0, repeats: Bool = false) throws {
        let number = try XCTUnwrap(overlayViews().first?.view.window).windowNumber
        let event = try XCTUnwrap(NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [], timestamp: 100 + seconds, windowNumber: number, context: nil, characters: "f", charactersIgnoringModifiers: "f", isARepeat: repeats, keyCode: 3))
        NSApp.sendEvent(event)
    }

    /// Held, the screen runs. Let go, it's frozen as it is then.
    func testHoldingFFreezesAnotherMoment() async throws {
        let pictures = [picture(.systemRed), picture(.systemGreen)]
        var now = pictures[0]
        let selection = AreaSelectionWindow(mode: .area, freezesScreen: true) { [weak self] rect, _ in self?.completions.append(rect) }
        self.selection = selection
        selection.stillProvider = { FrozenScreen(image: now, screenFrame: $0.frame) }
        await selection.prepareAndShow(engine: engine)
        let view = try XCTUnwrap(overlayViews().first?.view)
        XCTAssertEqual(view.freezeState, .frozen)

        try press(.keyDown)
        try press(.keyDown, after: 0.4, repeats: true)
        XCTAssertEqual(selection.showsFrozenScreens, NSScreen.screens.map { _ in false }, "the screen runs")
        XCTAssertEqual(view.freezeState, .liveWhileHeld)
        try await sleep(0.05)
        now = pictures[1]
        try press(.keyUp, after: 1)
        try await sleep(0.05)
        XCTAssertEqual(selection.showsFrozenScreens, NSScreen.screens.map { _ in true })
        XCTAssertEqual(view.freezeState, .frozen)

        try await select(on: NSScreen.screens[0])
        XCTAssertTrue(selection.selectedFrozenScreen?.image === pictures[1], "the moment F was let go")
    }

    func testTappingFSwitchesBetweenFrozenAndLive() async throws {
        let selection = makeSelection(freezes: true, delay: 0)
        await selection.prepareAndShow(engine: engine)
        try press(.keyDown)
        try press(.keyUp, after: 0.1)
        try await sleep(0.05)
        XCTAssertEqual(selection.showsFrozenScreens, NSScreen.screens.map { _ in false }, "stays live")
        XCTAssertEqual(overlayViews().first?.view.freezeState, .live)
        try press(.keyDown, after: 2)
        try press(.keyUp, after: 3)
        try await sleep(0.05)
        XCTAssertEqual(selection.showsFrozenScreens, NSScreen.screens.map { _ in true })
        try press(.keyDown, after: 4)
        try press(.keyUp, after: 4.1)
        try await select(on: NSScreen.screens[0])
        XCTAssertEqual(completions.count, 1)
        XCTAssertNil(selection.selectedFrozenScreen, "captured live")
    }

    /// Another app takes the keyboard: F let go is never heard.
    func testLosingTheKeyboardForgetsFIsHeld() async throws {
        let selection = makeSelection(freezes: true, delay: 0)
        await selection.prepareAndShow(engine: engine)
        try press(.keyDown)
        NotificationCenter.default.post(name: NSApplication.didResignActiveNotification, object: NSApp)
        XCTAssertEqual(overlayViews().first?.view.freezeState, .live)
    }

    /// A still of the moment before, arriving late, mustn't show.
    func testALateStillOfAnotherMomentIsDropped() async throws {
        let late = picture(.systemRed), current = picture(.systemGreen)
        var asked = 0
        let selection = AreaSelectionWindow(mode: .area, freezesScreen: false) { [weak self] rect, _ in self?.completions.append(rect) }
        self.selection = selection
        selection.stillProvider = { [self] screen in
            asked += 1
            guard asked <= NSScreen.screens.count else { return FrozenScreen(image: current, screenFrame: screen.frame) }
            try? await sleep(0.2)
            return FrozenScreen(image: late, screenFrame: screen.frame)
        }
        await selection.prepareAndShow(engine: engine)
        try await sleep(0.05)
        try press(.keyDown)
        try await sleep(0.3)
        try await select(on: NSScreen.screens[0])
        XCTAssertTrue(selection.selectedFrozenScreen?.image === current)
    }

    /// A countdown or a recording follows: there's no moment to hold.
    func testFDoesNothingWhenWhatsCapturedComesLater() async throws {
        let selection = AreaSelectionWindow(mode: .area) { [weak self] rect, _ in self?.completions.append(rect) }
        self.selection = selection
        selection.stillProvider = { [self] in FrozenScreen(image: picture(.systemGreen), screenFrame: $0.frame) }
        await selection.prepareAndShow(engine: engine)
        try press(.keyDown)
        try await sleep(0.05)
        XCTAssertEqual(selection.showsFrozenScreens, NSScreen.screens.map { _ in false })
        XCTAssertNil(try XCTUnwrap(overlayViews().first?.view).freezeText)
    }

    /// Frozen again, the windows are the ones on screen by then.
    func testFreezingAgainPicksTheWindowsOfThatMoment() async throws {
        Settings.windowCaptureShadow = false
        let onScreen = OpenMenus.onScreenWindows
        defer { OpenMenus.onScreenWindows = onScreen }
        let screen = NSScreen.screens[0]
        let before = window(71, at: 100), after = window(74, at: 100)
        let selection = AreaSelectionWindow(mode: .window, freezesScreen: true, openWindows: [before]) { [weak self] rect, _ in self?.completions.append(rect) }
        self.selection = selection
        selection.stillProvider = { [self] screen in FrozenScreen(image: picture(.systemGreen), screenFrame: screen.frame) }
        var shots: [CGWindowID: NSImage] = [:]
        selection.panelShotProvider = { window in
            shots[window.id] = NSImage(size: window.bounds.size)
            return shots[window.id]
        }
        await selection.prepareAndShow(engine: engine)
        OpenMenus.onScreenWindows = { [after] }
        try press(.keyDown)
        try press(.keyUp, after: 1)
        for _ in 0..<40 where shots[after.id] == nil { try await sleep(0.05) }
        try await sleep(0.05)
        try click(after, on: screen)
        try await sleep(0.2)
        XCTAssertEqual(selection.selectedWindowID, after.id)
        XCTAssertNotNil(selection.selectedPanelShot)
        XCTAssertTrue(selection.selectedPanelShot === shots[after.id])
    }
}
