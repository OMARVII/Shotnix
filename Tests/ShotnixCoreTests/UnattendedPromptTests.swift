import AppKit
import XCTest
@testable import ShotnixCore

/// The prompts Shotnix opens by itself when it starts (macOS's screenshot
/// shortcuts, a crash report) wait for their answer without blocking the rest
/// of the app, and the one about shortcuts asks once instead of at every start.
@MainActor
final class UnattendedPromptTests: XCTestCase {
    private var suiteName: String!
    private var defaults: UserDefaults!
    private var windows: [NSWindow] = []

    // What the prompt did, through `NativeShortcutManager.environment`.
    private var conflict = true
    private var disableWorks = true
    private var presented: [NSAlert] = []
    private var answers: [@MainActor (NSApplication.ModalResponse) -> Void] = []
    private var disables = 0
    private var keyboardSettingsOpened = 0
    private var toasts: [String] = []

    override func setUp() async throws {
        _ = NSApplication.shared
        suiteName = "ShotnixCoreTests.UnattendedPrompt.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
        Settings.defaults = defaults
        UnattendedAlert.hostOrigin = NSPoint(x: -9000, y: -9000)
        NativeShortcutManager.environment = .init(
            conflict: { [unowned self] in self.conflict },
            disable: { [unowned self] in self.disables += 1; if self.disableWorks { self.conflict = false }; return self.disableWorks },
            present: { [unowned self] alert, completion in self.presented.append(alert); self.answers.append(completion) },
            openKeyboardSettings: { [unowned self] in self.keyboardSettingsOpened += 1 },
            showToast: { [unowned self] in self.toasts.append($0) }
        )
    }

    override func tearDown() async throws {
        NativeShortcutManager.environment = .init()
        UnattendedAlert.hostOrigin = nil
        for sheet in UnattendedAlert.sheets { sheet.sheetParent?.endSheet(sheet, returnCode: .abort) }
        windows.forEach { $0.orderOut(nil) }
        windows.removeAll()
        defaults.removePersistentDomain(forName: suiteName)
        Settings.defaults = .standard
    }

    // MARK: Support

    /// Shotnix starts.
    private func launch(onDisabled: (() -> Void)? = nil) {
        NativeShortcutManager.promptIfNeeded(onDisabled: onDisabled)
    }

    /// The person presses the prompt's button.
    private func answer(_ response: NSApplication.ModalResponse) {
        guard !answers.isEmpty else { return XCTFail("no prompt is waiting") }
        answers.removeFirst()(response)
    }

    private func pump(_ seconds: TimeInterval) {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            if let event = NSApp.nextEvent(matching: .any, until: Date().addingTimeInterval(0.02), inMode: .default, dequeue: true) {
                NSApp.sendEvent(event)
            }
        }
    }

    /// A window of Shotnix's with one button, off the screen.
    private func otherWindow(pressed: @escaping () -> Void) -> (NSWindow, NSButton) {
        let window = NSWindow(contentRect: NSRect(x: -9000, y: -8000, width: 240, height: 140), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let target = Press(pressed)
        let button = NSButton(title: "Settings", target: target, action: #selector(Press.run))
        button.frame = NSRect(x: 20, y: 20, width: 200, height: 100)
        objc_setAssociatedObject(button, &Press.key, target, .OBJC_ASSOCIATION_RETAIN)
        window.contentView?.addSubview(button)
        window.orderFrontRegardless()
        windows.append(window)
        return (window, button)
    }

    // MARK: Waiting without blocking

    func testAnAlertShotnixOpensByItselfRunsNoModalSession() async throws {
        _ = otherWindow(pressed: {})
        var response: NSApplication.ModalResponse?
        let alert = NativeShortcutManager.makeConflictAlert()
        UnattendedAlert.show(alert) { response = $0 }
        pump(0.6)

        XCTAssertNil(NSApp.modalWindow, "an app-wide modal session makes AppKit drop every click in Shotnix's other windows")
        XCTAssertTrue(UnattendedAlert.isWaiting)
        let sheet = try XCTUnwrap(UnattendedAlert.sheets.first, "the alert hangs on its own invisible window")
        XCTAssertTrue(sheet.isVisible)
        let host = try XCTUnwrap(sheet.sheetParent)
        XCTAssertFalse(host.ignoresMouseEvents, "an alert on a window that ignores the mouse ignores it too: clicks on its buttons went to the window under it")
        XCTAssertFalse(sheet.ignoresMouseEvents)
        XCTAssertTrue(host.collectionBehavior.contains(.canJoinAllSpaces), "it joins every desktop, for the alert to follow the user")
        XCTAssertNil(response, "it waits")

        alert.buttons[1].performClick(nil)
        pump(0.6)
        XCTAssertEqual(response, .alertSecondButtonReturn)
        XCTAssertFalse(UnattendedAlert.isWaiting)
        XCTAssertFalse(host.isVisible, "nothing is left behind")
    }

    func testAClickInAnotherWindowArrivesWhileTheAlertWaits() async throws {
        var presses = 0
        let (window, button) = otherWindow(pressed: { presses += 1 })
        UnattendedAlert.show(NativeShortcutManager.makeConflictAlert()) { _ in }
        pump(0.5)
        XCTAssertTrue(UnattendedAlert.isWaiting)

        // Through the app's event queue, where a modal session filters.
        let point = button.convert(NSPoint(x: button.bounds.midX, y: button.bounds.midY), to: nil)
        let now = ProcessInfo.processInfo.systemUptime
        for (type, time) in [(NSEvent.EventType.leftMouseDown, now), (.leftMouseUp, now + 0.05)] {
            let event = try XCTUnwrap(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: time, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0))
            NSApp.postEvent(event, atStart: false)
        }
        pump(0.8)
        XCTAssertEqual(presses, 1, "the button in Shotnix's other window still works")
    }

    func testNoDialogWaitingMeansTheMenuOpensAsUsual() {
        XCTAssertNil(NSApp.modalWindow)
        XCTAssertFalse(WaitingDialog.bringForward(), "nothing to bring forward")
    }

    // MARK: Asking once

    func testAConflictIsAskedAboutOnceNotAtEveryStart() {
        launch()
        XCTAssertEqual(presented.count, 1)
        answer(.alertSecondButtonReturn)
        XCTAssertEqual(keyboardSettingsOpened, 1, "Open Keyboard Settings")
        XCTAssertEqual(disables, 0, "which changes nothing by itself")

        launch()
        launch()
        XCTAssertEqual(presented.count, 1, "macOS's shortcuts are still on, and the person has answered")
    }

    func testAPromptNobodyAnsweredComesBackAtTheNextStart() {
        launch()
        answers.removeAll()
        launch()
        XCTAssertEqual(presented.count, 2)
    }

    func testDisablingFromThePromptTellsTheCallerAndThePerson() {
        var registered = 0
        launch(onDisabled: { registered += 1 })
        XCTAssertEqual(registered, 0)
        answer(.alertFirstButtonReturn)
        XCTAssertEqual(disables, 1)
        XCTAssertEqual(registered, 1, "Shotnix registers its shortcuts again")
        XCTAssertEqual(toasts.count, 1)

        launch(onDisabled: { registered += 1 })
        XCTAssertEqual(presented.count, 1, "no conflict, no prompt")
        XCTAssertEqual(registered, 2)
    }

    func testAFailedDisableSaysHowToDoItByHand() {
        disableWorks = false
        launch()
        answer(.alertFirstButtonReturn)
        XCTAssertEqual(presented.count, 2, "the instructions, in an alert that doesn't block either")
        XCTAssertTrue(toasts.isEmpty)
        answer(.alertFirstButtonReturn)
        XCTAssertEqual(keyboardSettingsOpened, 1)
    }

    func testAConflictThatComesBackLaterIsAskedAboutAgain() {
        launch()
        answer(.alertSecondButtonReturn)
        conflict = false
        launch()
        conflict = true
        launch()
        XCTAssertEqual(presented.count, 2, "macOS's shortcuts were turned on again since")
        answer(.alertSecondButtonReturn)
        launch()
        XCTAssertEqual(presented.count, 2)
    }

    func testDontAskAgainHoldsForLaterConflictsToo() {
        launch()
        answer(.alertThirdButtonReturn)
        launch()
        conflict = false
        launch()
        conflict = true
        launch()
        XCTAssertEqual(presented.count, 1)
    }

    func testRestoringApplesShortcutsInSettingsIsNotFollowedByTheQuestion() {
        conflict = false
        launch()
        // Settings > Shortcuts > Restore Apple Shortcuts.
        NativeShortcutManager.noteRestoredByChoice()
        conflict = true
        launch()
        launch()
        XCTAssertTrue(presented.isEmpty, "they asked for both sets of shortcuts")
    }

    func testReturnDoesNotAnswerThePrompt() {
        let alert = NativeShortcutManager.makeConflictAlert()
        XCTAssertEqual(alert.buttons.count, 3)
        XCTAssertEqual(alert.buttons[0].keyEquivalent, "", "Return would turn macOS's shortcuts off")
        XCTAssertFalse(alert.buttons.contains { $0.keyEquivalent == "\r" })
    }

    // MARK: Settings

    func testSettingsComesToTheDesktopInUse() throws {
        let behavior = try XCTUnwrap(PreferencesWindowController.shared.window).collectionBehavior
        XCTAssertTrue(behavior.contains(.moveToActiveSpace), "left open on another desktop, it stayed there")
        XCTAssertTrue(behavior.contains(.fullScreenAuxiliary))
    }
}

private final class Press: NSObject {
    static var key = 0
    private let work: () -> Void
    init(_ work: @escaping () -> Void) { self.work = work }
    @objc func run() { work() }
}
