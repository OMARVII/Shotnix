import AppKit
import KeyboardShortcuts
import SwiftUI
import XCTest
@testable import ShotnixCore

/// Shotnix ships on ⌘⇧3, ⌘⇧4 and ⌘⇧5, the keys of macOS's own screenshot
/// shortcuts. It warns only while a shortcut of each, both on, really share
/// their keys; it asks which one the keys should open, with a way to keep
/// both; and "Fix" in the menu asks the same instead of switching macOS's
/// shortcuts off by itself.
@MainActor
final class ShortcutChoiceTests: XCTestCase {
    private var suiteName: String!
    private var defaults: UserDefaults!
    private var world: ShortcutWorld!
    private var stored: StoredShotnixShortcuts!
    private var pages: [HiddenPage] = []

    override func setUp() async throws {
        _ = NSApplication.shared
        suiteName = "ShotnixCoreTests.ShortcutChoice.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
        Settings.defaults = defaults
        L10n.use("en")
        world = ShortcutWorld()
        world.install()
        stored = StoredShotnixShortcuts()
    }

    override func tearDown() async throws {
        pages.forEach { $0.close() }
        pages.removeAll()
        stored.restore()
        ShortcutWorld.uninstall()
        L10n.use(nil)
        defaults.removePersistentDomain(forName: suiteName)
        Settings.defaults = .standard
    }

    // MARK: Support

    private func keys(_ key: KeyboardShortcuts.Key, _ modifiers: NSEvent.ModifierFlags) -> KeyboardShortcuts.Shortcut {
        KeyboardShortcuts.Shortcut(key, modifiers: modifiers)
    }

    /// Shotnix on keys of its own: ⌃⇧3, ⌃⇧4, ⌃⇧5.
    private func giveShotnixOtherKeys() {
        world.shotnix?[.captureFullscreenNative] = keys(.three, [.control, .shift])
        world.shotnix?[.captureArea] = keys(.four, [.control, .shift])
        world.shotnix?[.captureWindow] = keys(.five, [.control, .shift])
    }

    private func launch(onDisabled: (() -> Void)? = nil) {
        NativeShortcutManager.promptIfNeeded(onDisabled: onDisabled)
    }

    private func subviews(of view: NSView) -> [NSView] {
        view.subviews + view.subviews.flatMap(subviews(of:))
    }

    /// The Shortcuts tab with its real fields, which show the stored keys.
    private func openShortcutsTab() async -> HiddenPage {
        world.shotnix = nil
        stored.resetToDefaults()
        let page = HiddenPage(ShortcutsSettingsView(), size: CGSize(width: 560, height: 1300), defaults: defaults)
        pages.append(page)
        await page.settle(0.6)
        return page
    }

    /// The tab's fields, in the order the tab lists them.
    private func fields(in page: HiddenPage) -> [(shortcut: ShotnixShortcut, field: KeyboardShortcuts.RecorderCocoa)] {
        let listed = [ShotnixShortcutSection.screenshots, .recording, .tools].flatMap { section in
            ShotnixShortcut.allCases.filter { $0.section == section }
        }
        let found = subviews(of: page.host).compactMap { $0 as? KeyboardShortcuts.RecorderCocoa }
            .sorted { $0.convert($0.bounds, to: page.host).minY < $1.convert($1.bounds, to: page.host).minY }
        return Array(zip(listed, found))
    }

    /// The person clicks into a shortcut's field and presses keys, the way
    /// the field takes them in the app.
    private func press(_ keyCode: UInt16, _ modifiers: NSEvent.ModifierFlags, characters: String, into shortcut: ShotnixShortcut, on page: HiddenPage) async throws {
        let field = try XCTUnwrap(fields(in: page).first { $0.shortcut == shortcut }?.field)
        stored.remember(shortcut)
        XCTAssertTrue(page.window.makeFirstResponder(field), "the field takes the keyboard")
        let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: page.window.windowNumber, context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: keyCode))
        NSApp.sendEvent(event)
        // The field registered the keys as a hot key of this test run. Not
        // wanted: it would swallow them on the whole Mac.
        KeyboardShortcuts.disable(shortcut.name)
        page.window.makeFirstResponder(nil)
        await page.settle(0.5)
    }

    /// The fields whose row carries the orange "macOS uses these keys too" sign.
    private func markedShortcuts(on page: HiddenPage) throws -> [ShotnixShortcut] {
        let marks = page.orangeMarks(in: try page.picture())
        return fields(in: page).filter { entry in
            let row = entry.field.convert(entry.field.bounds, to: page.host)
            return marks.contains { abs($0.midY - row.midY) < 8 && $0.maxX < row.minX }
        }.map(\.shortcut)
    }

    /// The notice at the top of the tab, by its sign: above every field.
    private func noticeSign(on page: HiddenPage) throws -> CGRect? {
        let firstField = fields(in: page).first.map { $0.field.convert($0.field.bounds, to: page.host).minY } ?? 0
        return page.orangeMarks(in: try page.picture()).first { $0.maxY < firstField }
    }

    // MARK: What counts as a conflict

    func testAsInstalledShotnixSharesThreeKeysWithMacOS() {
        let clashes = NativeShortcutManager.clashes
        XCTAssertEqual(clashes.map(\.shortcut), [.captureArea, .captureWindow, .captureFullscreenNative], "in the order Settings lists them")
        XCTAssertEqual(clashes.map(\.keys), ["⇧⌘4", "⇧⌘5", "⇧⌘3"])
        XCTAssertEqual(NativeShortcutManager.keyList(clashes), "⇧⌘3, ⇧⌘4, ⇧⌘5")
        XCTAssertEqual(NativeShortcutManager.sharedKeysText, "⇧⌘3, ⇧⌘4, ⇧⌘5")
        XCTAssertTrue(NativeShortcutManager.hasConflict)
    }

    func testKeepingBothSetsIsNoConflictOnceShotnixHasOtherKeys() {
        giveShotnixOtherKeys()
        XCTAssertTrue(world.apple.allSatisfy(\.enabled), "macOS's shortcuts are all still on")
        XCTAssertTrue(NativeShortcutManager.clashes.isEmpty)
        XCTAssertFalse(NativeShortcutManager.hasConflict, "it used to count macOS's shortcuts being on as a conflict by itself")
        XCTAssertNil(NativeShortcutManager.sharedKeysText)
    }

    func testOnlyTheKeysStillSharedAreNamed() {
        world.shotnix?[.captureArea] = keys(.four, [.control, .shift])
        XCTAssertEqual(NativeShortcutManager.clashes.map(\.shortcut), [.captureWindow, .captureFullscreenNative])
        XCTAssertEqual(NativeShortcutManager.sharedKeysText, "⇧⌘3, ⇧⌘5")
    }

    func testAMacOSShortcutMovedToOtherKeysNoLongerClashes() {
        // "Save picture of selected area as a file" moved to ⌥⌘4 in System Settings.
        world.apple = world.apple.map { $0.id == 30 ? AppleScreenshotShortcut(id: 30, keyCode: 21, modifiers: [.command, .option], enabled: true) : $0 }
        XCTAssertEqual(NativeShortcutManager.clashes.map(\.shortcut), [.captureWindow, .captureFullscreenNative])
        // And a Shotnix shortcut put on those keys does clash.
        world.shotnix?[.captureTimed] = keys(.four, [.command, .option])
        XCTAssertTrue(NativeShortcutManager.clashes.map(\.shortcut).contains(.captureTimed))
    }

    func testAMacOSShortcutThatIsOffDoesNotClash() {
        world.setAppleShortcuts(enabled: false)
        XCTAssertFalse(NativeShortcutManager.hasConflict)
        world.setAppleShortcuts(enabled: true, only: [30])
        XCTAssertEqual(NativeShortcutManager.clashes.map(\.shortcut), [.captureArea], "only ⌘⇧4 is on")
    }

    func testMacOSCopyToClipboardShortcutsAreNoConflictForShotnix() {
        // ⌃⌘⇧3 and ⌃⌘⇧4 left on, the three Shotnix uses switched off.
        world.setAppleShortcuts(enabled: false)
        world.setAppleShortcuts(enabled: true, only: [29, 31])
        XCTAssertTrue(world.apple.contains(where: \.enabled))
        XCTAssertFalse(NativeShortcutManager.hasConflict, "they have ⌃ as well: other keys than Shotnix's")
    }

    func testAShortcutWithoutKeysNeverClashes() {
        world.shotnix = [:]
        XCTAssertFalse(NativeShortcutManager.hasConflict)
    }

    // MARK: Reading macOS's settings

    private func entry(_ enabled: Bool, _ parameters: [Int]?) -> [String: Any] {
        var entry: [String: Any] = ["enabled": enabled]
        if let parameters { entry["value"] = ["type": "standard", "parameters": parameters] }
        return entry
    }

    func testAnUntouchedMacHasAllFiveOnWithTheirUsualKeys() {
        // macOS stores nothing for shortcuts nobody has changed.
        for stored in [[nil, nil], [[String: Any](), nil], [["64": entry(true, [32, 49, 1_048_576])], nil]] as [[[String: Any]?]] {
            XCTAssertEqual(NativeShortcutManager.appleShortcuts(stored: stored), ShortcutWorld.appleDefaults)
        }
    }

    func testSwitchedOffShortcutsAreReadAsOff() {
        // What Shotnix's own "Disable Apple Shortcuts" leaves behind.
        var hotkeys: [String: Any] = [:]
        for (id, parameters) in [(28, [51, 20, 1_179_648]), (29, [51, 20, 1_441_792]), (30, [52, 21, 1_179_648]), (31, [52, 21, 1_441_792]), (184, [53, 23, 1_179_648])] {
            hotkeys["\(id)"] = entry(false, parameters)
        }
        let read = NativeShortcutManager.appleShortcuts(stored: [hotkeys, hotkeys])
        XCTAssertEqual(read.map(\.id), [28, 29, 30, 31, 184])
        XCTAssertTrue(read.allSatisfy { !$0.enabled })
        XCTAssertEqual(read.map(\.keyCode), [20, 20, 21, 21, 23])
        XCTAssertTrue(NativeShortcutManager.clashing(apple: read, binding: { ShortcutWorld.shotnixDefaults[$0] }).isEmpty)
    }

    func testOneSwitchedOffByHandLeavesTheOthersOn() {
        // Only ⌘⇧5 was switched off in System Settings; the rest was never touched.
        let read = NativeShortcutManager.appleShortcuts(stored: [["184": entry(false, [53, 23, 1_179_648])], nil])
        XCTAssertEqual(read.filter(\.enabled).map(\.id), [28, 29, 30, 31])
        let clashing = NativeShortcutManager.clashing(apple: read, binding: { ShortcutWorld.shotnixDefaults[$0] }).map(\.shortcut)
        XCTAssertEqual(clashing, [.captureArea, .captureFullscreenNative], "⌘⇧5 is Shotnix's alone")
    }

    func testOnForThisMacCountsEvenIfOffInGeneral() {
        let read = NativeShortcutManager.appleShortcuts(stored: [["30": entry(false, [52, 21, 1_179_648])], ["30": entry(true, [52, 21, 1_179_648])]])
        XCTAssertEqual(read.first { $0.id == 30 }?.enabled, true)
    }

    func testKeysChangedInSystemSettingsAreRead() {
        // ⌘⇧4 moved to ⌥⌘A (key code 0). The extra bit macOS sets for some keys doesn't count.
        let read = NativeShortcutManager.appleShortcuts(stored: [["30": entry(true, [97, 0, 1_048_576 | 524_288 | 8_388_608])], nil])
        let moved = read.first { $0.id == 30 }
        XCTAssertEqual(moved?.keyCode, 0)
        XCTAssertEqual(moved?.modifiers, [.command, .option])
    }

    func testAnEntryWithoutUsableKeysFallsBackToTheUsualOnes() {
        let read = NativeShortcutManager.appleShortcuts(stored: [["28": entry(true, nil), "30": entry(true, [52])], nil])
        XCTAssertEqual(read.first { $0.id == 28 }, AppleScreenshotShortcut(id: 28, keyCode: 20, modifiers: [.command, .shift], enabled: true))
        XCTAssertEqual(read.first { $0.id == 30 }, AppleScreenshotShortcut(id: 30, keyCode: 21, modifiers: [.command, .shift], enabled: true))
    }

    func testTheRealMacIsReadWithoutChangingIt() {
        // Reads System Settings' stored shortcuts; writes nothing.
        let read = NativeShortcutManager.appleShortcuts
        XCTAssertEqual(read.map(\.id), [28, 29, 30, 31, 184])
        XCTAssertEqual(read.contains(where: \.enabled), NativeShortcutManager.nativeShortcutsEnabled, "the old and the new reading agree on whether any is on")
    }

    // MARK: The choice at launch

    func testTheChoiceNamesTheSharedKeysAndOffersBothWays() throws {
        launch()
        let alert = try XCTUnwrap(world.presented.first)
        XCTAssertEqual(alert.messageText, "Shotnix and macOS both use ⇧⌘3, ⇧⌘4, ⇧⌘5")
        XCTAssertEqual(alert.buttons.map(\.title), ["Disable Apple Shortcuts", "Change Shotnix Shortcuts", "Don't Ask Again"])
        XCTAssertTrue(alert.informativeText.contains("Disable Apple Shortcuts: the keys open Shotnix"))
        XCTAssertTrue(alert.informativeText.contains("Change Shotnix Shortcuts: the keys stay with macOS"))
        XCTAssertFalse(alert.buttons.contains { $0.keyEquivalent == "\r" }, "Return answers nothing")
    }

    func testTheChoiceNamesOnlyWhatIsStillShared() throws {
        world.shotnix?[.captureArea] = keys(.four, [.control, .shift])
        world.shotnix?[.captureWindow] = nil
        launch()
        XCTAssertEqual(try XCTUnwrap(world.presented.first).messageText, "Shotnix and macOS both use ⇧⌘3")
    }

    func testKeepingBothSetsIsNeverAskedAbout() {
        giveShotnixOtherKeys()
        var registered = 0
        launch(onDisabled: { registered += 1 })
        launch(onDisabled: { registered += 1 })
        XCTAssertTrue(world.presented.isEmpty, "macOS's shortcuts are on, and nothing is shared")
        XCTAssertEqual(registered, 2, "Shotnix goes on as when macOS's are off")
    }

    func testChangeShotnixShortcutsOpensItsSettingsAndLeavesMacOSAlone() {
        launch()
        world.answer(.alertSecondButtonReturn)
        XCTAssertEqual(world.shortcutSettingsOpened, 1, "Shotnix's own Shortcuts tab")
        XCTAssertEqual(world.keyboardSettingsOpened, 0, "not System Settings, as the middle button used to")
        XCTAssertEqual(world.disables, 0)
        XCTAssertTrue(world.apple.allSatisfy(\.enabled), "macOS keeps its shortcuts")

        // Not asked again while they haven't changed the keys yet...
        launch()
        XCTAssertEqual(world.presented.count, 1)
        // ...nor once they have.
        giveShotnixOtherKeys()
        launch()
        XCTAssertEqual(world.presented.count, 1)
    }

    func testANewClashAfterKeepingBothIsAskedAboutOnce() {
        launch()
        world.answer(.alertSecondButtonReturn)
        giveShotnixOtherKeys()
        launch()
        // Later, a Shotnix shortcut is put back on macOS's keys.
        world.shotnix?[.captureArea] = keys(.four, [.command, .shift])
        launch()
        XCTAssertEqual(world.presented.count, 2)
        XCTAssertEqual(world.presented.last?.messageText, "Shotnix and macOS both use ⇧⌘4")
        world.answer(.alertSecondButtonReturn)
        launch()
        XCTAssertEqual(world.presented.count, 2)
    }

    func testTheChoiceReadsRightInEveryLanguage() throws {
        for language in ["en"] + L10n.translations {
            L10n.use(language)
            for occasion in [NativeShortcutManager.ChoiceOccasion.launch, .asked] {
                let alert = NativeShortcutManager.makeConflictAlert(clashes: NativeShortcutManager.clashes, occasion: occasion)
                XCTAssertTrue(alert.messageText.contains("⇧⌘3, ⇧⌘4, ⇧⌘5"), "\(language): the keys")
                XCTAssertFalse(alert.messageText.contains("%"), language)
                XCTAssertEqual(alert.buttons.count, 3, language)
                let titles = alert.buttons.map(\.title)
                XCTAssertEqual(Set(titles).count, 3, "\(language): three different answers")
                // The text explains the two answers by the names on their buttons.
                XCTAssertTrue(alert.informativeText.contains(titles[0]), "\(language): “\(titles[0])” is explained")
                XCTAssertTrue(alert.informativeText.contains(titles[1]), "\(language): “\(titles[1])” is explained")
                if language != "en" {
                    XCTAssertFalse(alert.informativeText.contains("the keys open Shotnix"), "\(language): translated")
                    XCTAssertNotEqual(titles[1], "Change Shotnix Shortcuts", "\(language): translated")
                }
            }
        }
    }

    // MARK: "Fix" in the menu

    func testFixAsksInsteadOfSwitchingMacOSShortcutsOff() throws {
        let fix = try XCTUnwrap(AppDelegate().healthActions()[.nativeShortcuts], "the Health row's button")
        fix()
        XCTAssertEqual(world.disables, 0, "one click used to switch macOS's shortcuts off")
        XCTAssertTrue(world.apple.allSatisfy(\.enabled))
        let alert = try XCTUnwrap(world.presented.first, "it asks")
        XCTAssertEqual(alert.messageText, "Shotnix and macOS both use ⇧⌘3, ⇧⌘4, ⇧⌘5")
        XCTAssertEqual(alert.buttons.map(\.title), ["Disable Apple Shortcuts", "Change Shotnix Shortcuts", "Cancel"])
        XCTAssertEqual(alert.buttons[2].keyEquivalent, "\u{1b}", "Esc cancels")
        XCTAssertEqual(alert.buttons[0].keyEquivalent, "")
    }

    func testCancelAfterFixDecidesNothing() {
        NativeShortcutManager.askAboutConflict()
        world.answer(.alertThirdButtonReturn)
        XCTAssertEqual(world.disables, 0)
        XCTAssertEqual(world.shortcutSettingsOpened, 0)
        XCTAssertTrue(world.toasts.isEmpty)
        XCTAssertFalse(defaults.bool(forKey: "declinedNativeShortcutsPrompt"), "it is not Don't Ask Again")
        XCTAssertFalse(defaults.bool(forKey: "answeredNativeShortcutsConflict"))
        // Fix can be pressed again.
        NativeShortcutManager.askAboutConflict()
        XCTAssertEqual(world.presented.count, 2)
    }

    func testFixThenDisableGivesShotnixTheKeys() {
        NativeShortcutManager.askAboutConflict()
        world.answer(.alertFirstButtonReturn)
        XCTAssertEqual(world.disables, 1)
        XCTAssertTrue(world.apple.allSatisfy { !$0.enabled })
        XCTAssertEqual(world.registrations, 1, "Shotnix registers its shortcuts again")
        XCTAssertEqual(world.toasts, ["Apple screenshot shortcuts disabled. Shotnix shortcuts are now active."])
        XCTAssertFalse(NativeShortcutManager.hasConflict)
        let snapshot = ShotnixHealthSnapshot.live(updatesConfigured: true)
        XCTAssertEqual(ShotnixHealthModel.rows(snapshot: snapshot).first { $0.kind == .nativeShortcuts }?.state, .ok)
    }

    func testFixThenChangeOpensShotnixShortcutSettings() {
        NativeShortcutManager.askAboutConflict()
        world.answer(.alertSecondButtonReturn)
        XCTAssertEqual(world.shortcutSettingsOpened, 1)
        XCTAssertEqual(world.disables, 0)
        // That was their answer: the next start doesn't ask.
        launch()
        XCTAssertEqual(world.presented.count, 1)
    }

    func testFixWhileTheLaunchPromptStillWaitsShowsNoSecondOne() {
        launch()
        NativeShortcutManager.askAboutConflict()
        NativeShortcutManager.askAboutConflict()
        XCTAssertEqual(world.presented.count, 1)
        world.answer(.alertSecondButtonReturn)
        NativeShortcutManager.askAboutConflict()
        XCTAssertEqual(world.presented.count, 2, "once it is answered, Fix asks again")
    }

    func testFixWithNothingSharedDoesNothing() {
        giveShotnixOtherKeys()
        NativeShortcutManager.askAboutConflict()
        XCTAssertTrue(world.presented.isEmpty)
    }

    func testAFailedDisableAfterFixSaysHowToDoItByHand() {
        world.disableWorks = false
        NativeShortcutManager.askAboutConflict()
        world.answer(.alertFirstButtonReturn)
        XCTAssertEqual(world.presented.count, 2)
        XCTAssertEqual(world.presented.last?.messageText, "Could Not Disable Apple Shortcuts")
        XCTAssertEqual(world.registrations, 0)
        world.answer(.alertFirstButtonReturn)
        XCTAssertEqual(world.keyboardSettingsOpened, 1)
    }

    // MARK: The menu's Health section

    private func healthRow() -> ShotnixHealthRow? {
        ShotnixHealthModel.rows(snapshot: .live(updatesConfigured: true)).first { $0.kind == .nativeShortcuts }
    }

    func testHealthWarnsOnlyAboutKeysThatAreShared() {
        XCTAssertEqual(healthRow()?.state, .warning)
        XCTAssertEqual(healthRow()?.detail, "Conflict detected")
        XCTAssertEqual(healthRow()?.actionTitle, "Fix")

        giveShotnixOtherKeys()
        XCTAssertEqual(healthRow()?.state, .ok, "both sets on, on different keys")
        XCTAssertEqual(healthRow()?.detail, "No conflict")
        XCTAssertNil(healthRow()?.actionTitle)

        world.shotnix = ShortcutWorld.shotnixDefaults
        world.setAppleShortcuts(enabled: false)
        XCTAssertEqual(healthRow()?.state, .ok)
    }

    // MARK: The Welcome window

    private func buttons(in view: NSView, titled title: String) -> [NSButton] {
        subviews(of: view).compactMap { $0 as? NSButton }.filter { $0.title == title && !$0.isHidden }
    }

    func testWelcomeOffersBothWays() throws {
        XCTAssertEqual(WelcomeWindowController.SetupState.live.sharedKeys, "⇧⌘3, ⇧⌘4, ⇧⌘5")
        let welcome = WelcomeWindowController()
        let content = welcome.makeContent(state: .live)
        let texts = subviews(of: content).compactMap { ($0 as? NSTextField)?.stringValue }
        XCTAssertTrue(texts.contains("Shotnix and macOS both use ⇧⌘3, ⇧⌘4, ⇧⌘5."), "\(texts)")

        let change = try XCTUnwrap(buttons(in: content, titled: "Change Shotnix Shortcuts").first)
        change.performClick(nil)
        XCTAssertEqual(world.shortcutSettingsOpened, 1)
        XCTAssertEqual(world.disables, 0)

        let disable = try XCTUnwrap(buttons(in: content, titled: "Disable Apple Shortcuts").first)
        disable.performClick(nil)
        XCTAssertEqual(world.disables, 1)
        XCTAssertEqual(world.registrations, 1)
        XCTAssertEqual(world.toasts.count, 1)
        // The step is done, and both buttons are gone.
        XCTAssertTrue(buttons(in: content, titled: "Disable Apple Shortcuts").isEmpty)
        XCTAssertTrue(buttons(in: content, titled: "Change Shotnix Shortcuts").isEmpty)
        withExtendedLifetime(welcome) {}
    }

    func testWelcomeCountsTheStepDoneWhenNothingIsShared() {
        giveShotnixOtherKeys()
        XCTAssertNil(WelcomeWindowController.SetupState.live.sharedKeys)
        let content = WelcomeWindowController().makeContent(state: .live)
        XCTAssertTrue(buttons(in: content, titled: "Disable Apple Shortcuts").isEmpty, "macOS's shortcuts are on, on other keys")
    }

    func testWelcomeRowFitsBothButtonsInEveryLanguage() throws {
        for language in ["en"] + L10n.translations {
            L10n.use(language)
            let content = WelcomeWindowController().makeContent(state: .live)
            let visible = subviews(of: content).compactMap { $0 as? NSButton }.filter { !$0.isHidden }
            for button in visible {
                let frame = button.convert(button.bounds, to: content)
                XCTAssertGreaterThanOrEqual(frame.minX, 0, "\(language): “\(button.title)” inside the window")
                XCTAssertLessThanOrEqual(frame.maxX, content.bounds.width, "\(language): “\(button.title)” inside the window")
                XCTAssertGreaterThanOrEqual(frame.minY, 0, "\(language): “\(button.title)” inside the window")
                button.sizeToFit()
                XCTAssertLessThanOrEqual(button.frame.width, frame.width + 0.5, "\(language): “\(button.title)” isn't cut off")
            }
            for (left, right) in zip(visible, visible.dropFirst()) {
                let a = left.convert(left.bounds, to: content), b = right.convert(right.bounds, to: content)
                XCTAssertFalse(a.intersects(b), "\(language): “\(left.title)” and “\(right.title)” don't overlap")
            }
        }
    }

    // MARK: Settings > Shortcuts

    func testTheShortcutsTabSaysWhichKeysAreSharedAndMarksTheirFields() async throws {
        let page = await openShortcutsTab()
        XCTAssertNotNil(try noticeSign(on: page), "the notice at the top")
        XCTAssertEqual(try markedShortcuts(on: page), [.captureArea, .captureWindow, .captureFullscreenNative])
        XCTAssertEqual(fields(in: page).prefix(3).map(\.field.stringValue), ["⇧⌘4", "⇧⌘5", "⇧⌘3"], "the fields show the same keys the notice names")
    }

    func testNewKeysInAFieldTakeItsMarkAwayAtOnce() async throws {
        let page = await openShortcutsTab()
        // Capture Area gets ⌃⌥⇧4.
        try await press(21, [.control, .option, .shift], characters: "4", into: .captureArea, on: page)
        XCTAssertEqual(KeyboardShortcuts.getShortcut(for: .shotnixCaptureArea), keys(.four, [.control, .option, .shift]), "the field took the keys")
        XCTAssertEqual(try markedShortcuts(on: page), [.captureWindow, .captureFullscreenNative])
        XCTAssertNotNil(try noticeSign(on: page), "two are still shared")
        XCTAssertEqual(NativeShortcutManager.sharedKeysText, "⇧⌘3, ⇧⌘5")

        try await press(23, [.control, .option, .shift], characters: "5", into: .captureWindow, on: page)
        try await press(20, [.control, .option, .shift], characters: "3", into: .captureFullscreenNative, on: page)
        XCTAssertEqual(try markedShortcuts(on: page), [])
        XCTAssertNil(try noticeSign(on: page), "the notice goes with the last shared key")
        XCTAssertTrue(world.apple.allSatisfy(\.enabled), "and macOS's shortcuts were never touched")
        XCTAssertEqual(world.disables, 0)
    }

    func testClearingAFieldEndsItsClashToo() async throws {
        let page = await openShortcutsTab()
        // Delete in the focused field removes its keys.
        try await press(51, [], characters: "\u{7f}", into: .captureArea, on: page)
        XCTAssertNil(KeyboardShortcuts.getShortcut(for: .shotnixCaptureArea))
        XCTAssertEqual(try markedShortcuts(on: page), [.captureWindow, .captureFullscreenNative])
    }

    func testTheNoticesButtonSwitchesMacOSShortcutsOffAndTheNoticeGoes() async throws {
        let page = await openShortcutsTab()
        let sign = try XCTUnwrap(try noticeSign(on: page))
        // The button sits under the notice's two lines of text.
        var y = sign.maxY + 12
        while world.disables == 0, y < sign.maxY + 90 {
            await page.click(CGPoint(x: sign.maxX + 60, y: y))
            y += 8
        }
        XCTAssertEqual(world.disables, 1, "Disable Apple Shortcuts, pressed once")
        XCTAssertEqual(world.registrations, 1)
        XCTAssertEqual(world.toasts.count, 1)
        XCTAssertNil(try noticeSign(on: page))
        XCTAssertEqual(try markedShortcuts(on: page), [])
    }

    func testNoNoticeWhileMacOSShortcutsAreOff() async throws {
        world.setAppleShortcuts(enabled: false)
        let page = await openShortcutsTab()
        XCTAssertNil(try noticeSign(on: page))
        XCTAssertEqual(try markedShortcuts(on: page), [])
    }

    func testAChangeMadeInSystemSettingsShowsWhenShotnixComesBack() async throws {
        world.setAppleShortcuts(enabled: false)
        let page = await openShortcutsTab()
        XCTAssertNil(try noticeSign(on: page))
        // The person switches macOS's shortcuts on in System Settings and returns.
        world.setAppleShortcuts(enabled: true)
        NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: NSApp)
        await page.settle(0.4)
        XCTAssertNotNil(try noticeSign(on: page))
        XCTAssertEqual(try markedShortcuts(on: page).count, 3)
    }

    func testChangeShotnixShortcutsReallyOpensTheShortcutsTab() throws {
        // The app's own handler, not the stand-in.
        let open = NativeShortcutManager.Environment().openShortcutSettings
        let controller = PreferencesWindowController.shared
        let window = try XCTUnwrap(controller.window)
        let frame = window.frame
        window.setFrameOrigin(NSPoint(x: -9000, y: -9000))
        defer {
            window.orderOut(nil)
            window.setFrame(frame, display: false)
        }
        open()
        XCTAssertTrue(window.isVisible)
        let root = try XCTUnwrap(window.contentViewController?.view)
        root.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.4))
        XCTAssertFalse(subviews(of: root).compactMap { $0 as? KeyboardShortcuts.RecorderCocoa }.isEmpty, "the tab with the shortcut fields is the one showing")
    }
}
