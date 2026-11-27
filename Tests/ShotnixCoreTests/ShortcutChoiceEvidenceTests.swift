import AppKit
import KeyboardShortcuts
import SwiftUI
import XCTest
@testable import ShotnixCore

/// Pictures of the shortcut choice for a person to look at, written to the
/// folder named by `SHOTNIX_SHORTCUT_EVIDENCE` (skipped without it):
///
///     SHOTNIX_SHORTCUT_EVIDENCE=~/Desktop/evidence swift test --filter ShortcutChoiceEvidenceTests
///
/// They are Shotnix's real views (the Shortcuts tab, the menu, the Welcome
/// window, the alert), drawn with macOS's screenshot shortcuts stood in for:
/// the Mac's own settings are neither read for the pictures nor changed.
/// With `SHOTNIX_SHORTCUT_EVIDENCE_LIVE=1` the two alerts also come up on the
/// screen, each waiting for a real click.
@MainActor
final class ShortcutChoiceEvidenceTests: XCTestCase {
    private var folder: URL!
    private var suiteName: String!
    private var defaults: UserDefaults!
    private var world: ShortcutWorld!
    private var stored: StoredShotnixShortcuts!
    private var pages: [HiddenPage] = []

    override func setUp() async throws {
        guard let path = ProcessInfo.processInfo.environment["SHOTNIX_SHORTCUT_EVIDENCE"], !path.isEmpty else {
            throw XCTSkip("set SHOTNIX_SHORTCUT_EVIDENCE to a folder to write the pictures")
        }
        folder = URL(fileURLWithPath: (path as NSString).expandingTildeInPath, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        _ = NSApplication.shared
        suiteName = "ShotnixCoreTests.ShortcutEvidence.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
        Settings.defaults = defaults
        L10n.use("en")
        world = ShortcutWorld()
        world.install()
        stored = StoredShotnixShortcuts()
    }

    override func tearDown() async throws {
        guard folder != nil else { return }
        pages.forEach { $0.close() }
        pages.removeAll()
        for sheet in UnattendedAlert.sheets { sheet.sheetParent?.endSheet(sheet, returnCode: .abort) }
        UnattendedAlert.hostOrigin = nil
        stored.restore()
        ShortcutWorld.uninstall()
        L10n.use(nil)
        defaults.removePersistentDomain(forName: suiteName)
        Settings.defaults = .standard
    }

    // MARK: Support

    private func write(_ picture: NSBitmapImageRep, _ name: String, in subfolder: String? = nil) throws {
        var url = folder!
        if let subfolder {
            url.appendPathComponent(subfolder, isDirectory: true)
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        }
        try XCTUnwrap(picture.representation(using: .png, properties: [:])).write(to: url.appendingPathComponent("\(name).png"))
    }

    private func subviews(of view: NSView) -> [NSView] {
        view.subviews + view.subviews.flatMap(subviews(of:))
    }

    /// The top of a picture, `height` points tall.
    private func top(_ picture: NSBitmapImageRep, points height: CGFloat, of pageHeight: CGFloat) throws -> NSBitmapImageRep {
        let scale = CGFloat(picture.pixelsHigh) / pageHeight
        let rect = CGRect(x: 0, y: 0, width: CGFloat(picture.pixelsWide), height: min(CGFloat(picture.pixelsHigh), height * scale))
        let cropped = try XCTUnwrap(picture.cgImage?.cropping(to: rect))
        return NSBitmapImageRep(cgImage: cropped)
    }

    private func openShortcutsTab(height: CGFloat = 1110) async -> HiddenPage {
        world.shotnix = nil
        let page = HiddenPage(ShortcutsSettingsView(), size: CGSize(width: 560, height: height), defaults: defaults)
        pages.append(page)
        await page.settle(0.7)
        nameEmptyFields(on: page)
        return page
    }

    /// The test run can't load the shortcut fields' own strings, so an empty
    /// field would show the raw key ("record_shortcut"). In the app it reads:
    private func nameEmptyFields(on page: HiddenPage) {
        for field in subviews(of: page.host).compactMap({ $0 as? KeyboardShortcuts.RecorderCocoa }) where field.placeholderString?.contains("_") == true {
            field.placeholderString = "Record Shortcut"
        }
    }

    private func fields(in page: HiddenPage) -> [(shortcut: ShotnixShortcut, field: KeyboardShortcuts.RecorderCocoa)] {
        let listed = [ShotnixShortcutSection.screenshots, .recording, .tools].flatMap { section in
            ShotnixShortcut.allCases.filter { $0.section == section }
        }
        let found = subviews(of: page.host).compactMap { $0 as? KeyboardShortcuts.RecorderCocoa }
            .sorted { $0.convert($0.bounds, to: page.host).minY < $1.convert($1.bounds, to: page.host).minY }
        return Array(zip(listed, found))
    }

    private func focus(_ shortcut: ShotnixShortcut, on page: HiddenPage) async throws {
        let field = try XCTUnwrap(fields(in: page).first { $0.shortcut == shortcut }?.field)
        stored.remember(shortcut)
        XCTAssertTrue(page.window.makeFirstResponder(field))
        if field.placeholderString?.contains("_") == true { field.placeholderString = "Press Shortcut" }
        await page.settle(0.3)
    }

    private func press(_ keyCode: UInt16, _ modifiers: NSEvent.ModifierFlags, characters: String, for shortcut: ShotnixShortcut, on page: HiddenPage) async throws {
        let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: page.window.windowNumber, context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: keyCode))
        NSApp.sendEvent(event)
        KeyboardShortcuts.disable(shortcut.name)
        page.window.makeFirstResponder(nil)
        await page.settle(0.5)
        nameEmptyFields(on: page)
    }

    /// The menu's top: its Health section and the first capture rows.
    private func menuTop() async throws -> NSBitmapImageRep {
        let page = await menu(height: 620)
        defer { page.close() }
        return try top(try page.picture(), points: 286, of: 620)
    }

    private func menu(height: CGFloat) async -> HiddenPage {
        let delegate = AppDelegate()
        var snapshot = ShotnixHealthSnapshot.live(updatesConfigured: true)
        // The other rows as on a Mac that is set up, whatever this one is like.
        snapshot = ShotnixHealthSnapshot(
            screenRecordingGranted: true, sharesKeysWithMacOS: snapshot.sharesKeysWithMacOS, updatesConfigured: true,
            autoSavePath: "/tmp", autoSaveWritable: true,
            configuredShortcutCount: 5, expectedShortcutCount: 5, optionalUnassignedShortcutCount: 10,
            version: snapshot.version, build: snapshot.build
        )
        let view = ShotnixCommandCenterView(
            sections: delegate.commandCenterSections(screenCount: 1),
            healthRows: ShotnixHealthModel.rows(snapshot: snapshot),
            healthActions: [.nativeShortcuts: { NativeShortcutManager.askAboutConflict() }],
            dismiss: {}
        )
        let page = HiddenPage(view, size: CGSize(width: ShotnixMenuMetrics.commandCenterWidth, height: height), defaults: defaults)
        pages.append(page)
        await page.settle(0.6)
        return page
    }

    private func welcome(_ name: String, in subfolder: String? = nil) throws {
        let controller = WelcomeWindowController()
        var state = WelcomeWindowController.SetupState.live
        state.hasPermission = true
        state.requestedPermission = true
        state.onboardingCompleted = false
        let content = controller.makeContent(state: state)
        // Off the screen the window's blurred backing doesn't draw, so the
        // content goes on a plain backing in the system's window color.
        let stage = NSView(frame: content.frame)
        stage.wantsLayer = true
        let appearance = TestAppearance.appearance ?? NSAppearance(named: .aqua)!
        appearance.performAsCurrentDrawingAppearance {
            stage.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        }
        stage.addSubview(content)
        let window = NSWindow(contentRect: stage.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = appearance
        window.contentView = stage
        stage.layoutSubtreeIfNeeded()
        stage.appearance = appearance
        let rep = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(stage.bounds.width * 2), pixelsHigh: Int(stage.bounds.height * 2),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ))
        rep.size = stage.bounds.size
        stage.cacheDisplay(in: stage.bounds, to: rep)
        try write(rep, name, in: subfolder)
        window.contentView = nil
        withExtendedLifetime(controller) {}
    }

    // MARK: The pictures

    /// Settings > Shortcuts through the "keep both" path: the notice names
    /// the shared keys, each field loses its mark as it gets other keys (by
    /// real key presses into the field), and the notice goes with the last.
    func testShortcutsTabWhileKeepingBothSets() async throws {
        stored.resetToDefaults()
        let page = await openShortcutsTab()
        try write(try page.picture(), "settings-1-shared-keys")

        try await focus(.captureArea, on: page)
        try write(try page.picture(), "settings-2-field-waits-for-keys")
        try await press(21, [.control, .option, .shift], characters: "4", for: .captureArea, on: page)
        try write(try page.picture(), "settings-3-one-changed")

        try await focus(.captureWindow, on: page)
        try await press(23, [.control, .option, .shift], characters: "5", for: .captureWindow, on: page)
        try write(try page.picture(), "settings-4-two-changed")

        try await focus(.captureFullscreenNative, on: page)
        try await press(20, [.control, .option, .shift], characters: "3", for: .captureFullscreenNative, on: page)
        try write(try page.picture(), "settings-5-all-changed-notice-gone")
        XCTAssertFalse(NativeShortcutManager.hasConflict)
        XCTAssertTrue(world.apple.allSatisfy(\.enabled), "macOS's shortcuts stayed on throughout")
    }

    /// The other way out: the notice's button switches macOS's shortcuts off.
    func testShortcutsTabWithMacOSShortcutsOff() async throws {
        stored.resetToDefaults()
        world.setAppleShortcuts(enabled: false)
        let page = await openShortcutsTab()
        try write(try page.picture(), "settings-6-macos-shortcuts-off")
    }

    func testMenuHealthSection() async throws {
        // The stored shortcuts, which the menu's rows show too.
        world.shotnix = nil
        stored.resetToDefaults()
        try write(try await menuTop(), "menu-1-shared-keys")

        stored.set(KeyboardShortcuts.Shortcut(.three, modifiers: [.control, .option, .shift]), for: .captureFullscreenNative)
        stored.set(KeyboardShortcuts.Shortcut(.four, modifiers: [.control, .option, .shift]), for: .captureArea)
        stored.set(KeyboardShortcuts.Shortcut(.five, modifiers: [.control, .option, .shift]), for: .captureWindow)
        XCTAssertTrue(world.apple.allSatisfy(\.enabled))
        try write(try await menuTop(), "menu-2-both-sets-on-other-keys")
    }

    func testWelcomeWindow() throws {
        // The stored shortcuts, which the window's hints show too.
        world.shotnix = nil
        stored.resetToDefaults()
        try welcome("welcome-1-shared-keys")
        stored.set(KeyboardShortcuts.Shortcut(.three, modifiers: [.control, .option, .shift]), for: .captureFullscreenNative)
        stored.set(KeyboardShortcuts.Shortcut(.four, modifiers: [.control, .option, .shift]), for: .captureArea)
        stored.set(KeyboardShortcuts.Shortcut(.five, modifiers: [.control, .option, .shift]), for: .captureWindow)
        try welcome("welcome-2-other-keys-step-done")
    }

    /// The notice, the Welcome step and the alert's wording in all seven languages.
    func testEveryLanguage() async throws {
        var wording = ""
        for language in ["en"] + L10n.translations {
            L10n.use(language)
            stored.resetToDefaults()
            let page = await openShortcutsTab(height: 420)
            // The narrowest the Settings window gets is 520 pt; this is its default width.
            try write(try top(try page.picture(), points: 330, of: 420), "settings-\(language)", in: "languages")
            page.close()
            try welcome("welcome-\(language)", in: "languages")

            for (occasion, label) in [(NativeShortcutManager.ChoiceOccasion.launch, "at launch"), (.asked, "after Fix")] {
                let alert = NativeShortcutManager.makeConflictAlert(clashes: NativeShortcutManager.clashes, occasion: occasion)
                wording += "[\(language), \(label)]\n\(alert.messageText)\n\n\(alert.informativeText)\n\nButtons: \(alert.buttons.map(\.title).joined(separator: " | "))\n\n----\n\n"
            }
        }
        try wording.write(to: folder.appendingPathComponent("languages/alert-wording.txt"), atomically: true, encoding: .utf8)
    }

    /// The two alerts on the screen, for a real click each. Writes where the
    /// buttons are, waits for the click, and writes what the click did.
    func testLiveAlertsTakeARealClick() async throws {
        guard ProcessInfo.processInfo.environment["SHOTNIX_SHORTCUT_EVIDENCE_LIVE"] == "1" else {
            throw XCTSkip("set SHOTNIX_SHORTCUT_EVIDENCE_LIVE=1 to put the alerts on the screen")
        }
        // The real presenter, on the screen. Everything it leads to stays a stand-in.
        NativeShortcutManager.environment.present = { alert, completion in
            UnattendedAlert.show(alert, completion: completion)
        }
        let live = folder.appendingPathComponent("live", isDirectory: true)
        try FileManager.default.createDirectory(at: live, withIntermediateDirectories: true)

        for (step, name) in ["launch", "fix"].enumerated() {
            let before = (world.disables, world.shortcutSettingsOpened)
            if step == 0 {
                NativeShortcutManager.promptIfNeeded()
            } else {
                NativeShortcutManager.askAboutConflict()
            }
            let shown = Date().addingTimeInterval(0.9)
            while Date() < shown {
                if let event = NSApp.nextEvent(matching: .any, until: Date().addingTimeInterval(0.05), inMode: .default, dequeue: true) {
                    NSApp.sendEvent(event)
                }
            }
            let sheet = try XCTUnwrap(UnattendedAlert.sheets.first, "the alert is up")
            let screenHeight = NSScreen.screens.first?.frame.height ?? 0
            var report = "pid \(ProcessInfo.processInfo.processIdentifier)\nsheet frame (top-left origin): \(Int(sheet.frame.minX)),\(Int(screenHeight - sheet.frame.maxY)) \(Int(sheet.frame.width))x\(Int(sheet.frame.height))\n"
            report += "modal window: \(NSApp.modalWindow == nil ? "none" : "one"); app active: \(NSApp.isActive); sheet key: \(sheet.isKeyWindow)\n"
            for button in subviews(of: sheet.contentView ?? NSView()).compactMap({ $0 as? NSButton }) where !button.title.isEmpty {
                let inWindow = button.convert(button.bounds, to: nil)
                let onScreen = sheet.convertToScreen(inWindow)
                report += "button \"\(button.title)\" center (top-left origin): \(Int(onScreen.midX)),\(Int(screenHeight - onScreen.midY))\n"
            }
            try report.write(to: live.appendingPathComponent("\(name)-ready.txt"), atomically: true, encoding: .utf8)

            // Up to three minutes for the click. A test run has no event
            // loop of its own: hand the app its events, as `NSApp.run` does.
            let deadline = Date().addingTimeInterval(180)
            while UnattendedAlert.isWaiting, Date() < deadline {
                if let event = NSApp.nextEvent(matching: .any, until: Date().addingTimeInterval(0.05), inMode: .default, dequeue: true) {
                    NSApp.sendEvent(event)
                }
                await Task.yield()
            }
            let answered = !UnattendedAlert.isWaiting
            let result = """
            answered by a click: \(answered)
            macOS shortcuts switched off: \(world.disables - before.0)
            Shotnix shortcut settings opened: \(world.shortcutSettingsOpened - before.1)
            asked again at the next start: \(!defaults.bool(forKey: "answeredNativeShortcutsConflict"))
            don't ask again: \(defaults.bool(forKey: "declinedNativeShortcutsPrompt"))
            """
            try result.write(to: live.appendingPathComponent("\(name)-result.txt"), atomically: true, encoding: .utf8)
            XCTAssertTrue(answered, "\(name): nobody clicked")
            for sheet in UnattendedAlert.sheets { sheet.sheetParent?.endSheet(sheet, returnCode: .abort) }
            NativeShortcutManager.choiceIsShowing = false
            try await Task.sleep(nanoseconds: 600_000_000)
        }
    }
}
