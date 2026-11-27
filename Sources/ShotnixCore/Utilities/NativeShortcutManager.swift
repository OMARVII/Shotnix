import AppKit

/// Detects and disables macOS native screenshot shortcuts that conflict with Shotnix.
/// The native shortcuts (⌘⇧3, ⌘⇧4, ⌘⇧5) are stored in com.apple.symbolichotkeys.
enum NativeShortcutManager {

    // Symbolic hotkey IDs for macOS screenshot shortcuts.
    // 28 = ⌘⇧3 (fullscreen screenshot)
    // 29 = ⌘⇧⌃3 (fullscreen screenshot to clipboard)
    // 30 = ⌘⇧4 (area screenshot)
    // 31 = ⌘⇧⌃4 (area screenshot to clipboard)
    // 184 = ⌘⇧5 (screenshot/recording toolbar)
    private static let screenshotHotkeyIDs = [28, 29, 30, 31, 184]
    private static let promptKey = "didPromptNativeShortcuts"
    // Set when the user picks "Don't Ask Again" — suppresses the conflict prompt
    // until they opt back in via restoreNativeShortcuts().
    private static let declinedPromptKey = "declinedNativeShortcutsPrompt"
    // Set once the person has answered the prompt for the conflict that's
    // there now, whatever the answer. Cleared when the conflict is gone, so a
    // later one (macOS's shortcuts turned on again) is asked about once more.
    private static let answeredConflictKey = "answeredNativeShortcutsConflict"
    private static let appID = "com.apple.symbolichotkeys"
    private static let hotkeysKey = "AppleSymbolicHotKeys"
    private static let screenshotHotkeyParameters: [Int: [Int]] = [
        28: [51, 20, 1_179_648],
        29: [51, 20, 1_441_792],
        30: [52, 21, 1_179_648],
        31: [52, 21, 1_441_792],
        184: [53, 23, 1_179_648]
    ]

    /// What the prompt needs to know and do. Tests put their own answers here.
    struct Environment {
        var conflict: @MainActor () -> Bool = { NativeShortcutManager.nativeShortcutsEnabled }
        var disable: @MainActor () -> Bool = { NativeShortcutManager.disableNativeShortcuts() }
        var present: @MainActor (NSAlert, @escaping @MainActor (NSApplication.ModalResponse) -> Void) -> Void = { alert, completion in
            UnattendedAlert.show(alert, completion: completion)
        }
        var openKeyboardSettings: @MainActor () -> Void = { NativeShortcutManager.openKeyboardSettings() }
        var showToast: @MainActor (String) -> Void = { ToastWindow.show(message: $0) }
    }
    @MainActor static var environment = Environment()

    /// Returns true if any native screenshot shortcuts are still enabled.
    static var nativeShortcutsEnabled: Bool {
        let anyHostHotkeys = readHotkeys(host: kCFPreferencesAnyHost)
        let currentHostHotkeys = readHotkeys(host: kCFPreferencesCurrentHost)
        let states = screenshotShortcutStates(in: anyHostHotkeys) + screenshotShortcutStates(in: currentHostHotkeys)
        guard !states.isEmpty else { return true }
        return states.contains(true)
    }

    private static func screenshotShortcutStates(in hotkeys: [String: Any]?) -> [Bool] {
        guard let hotkeys else { return [] }
        return screenshotHotkeyIDs.compactMap { id in
            (hotkeys["\(id)"] as? [String: Any])?["enabled"] as? Bool
        }
    }

    /// Disables native macOS screenshot shortcuts (⌘⇧3, ⌘⇧4, ⌘⇧5).
    /// Requires a logout/login or cfprefsd restart to take full effect,
    /// but most apps pick up the change immediately.
    @discardableResult
    static func disableNativeShortcuts() -> Bool {
        setNativeShortcuts(enabled: false) && !nativeShortcutsEnabled
    }

    /// Re-enables Apple's native screenshot shortcuts (⌘⇧3, ⌘⇧4, ⌘⇧5) —
    /// an escape hatch for users who want the system shortcuts back.
    /// That is their answer about the conflict it brings back: the next
    /// launch doesn't ask them to turn the shortcuts off again.
    @discardableResult
    static func restoreNativeShortcuts() -> Bool {
        let restored = setNativeShortcuts(enabled: true) && nativeShortcutsEnabled
        if restored { noteRestoredByChoice() }
        return restored
    }

    /// Apple's shortcuts are back on because the person asked for it.
    static func noteRestoredByChoice() {
        Settings.defaults.removeObject(forKey: promptKey)
        Settings.defaults.set(true, forKey: answeredConflictKey)
    }

    private static func setNativeShortcuts(enabled: Bool) -> Bool {
        guard let currentDict = readHotkeys(host: kCFPreferencesAnyHost) ?? readHotkeys(host: kCFPreferencesCurrentHost) else { return false }

        var newDict = currentDict
        for id in screenshotHotkeyIDs {
            var entry = newDict["\(id)"] as? [String: Any] ?? defaultHotkeyEntry(for: id)
            entry["enabled"] = enabled
            if entry["value"] == nil {
                entry["value"] = defaultHotkeyValue(for: id)
            }
            newDict["\(id)"] = entry
        }

        let cfWrite = writeWithCFPreferences(newDict, host: kCFPreferencesAnyHost)
        let currentHostWrite = writeWithCFPreferences(newDict, host: kCFPreferencesCurrentHost)
        reloadSystemShortcutPreferences()
        return cfWrite || currentHostWrite
    }

    /// At launch: asks once about a conflict with Apple's shortcuts, as an
    /// alert that waits without blocking Shotnix (see `UnattendedAlert`).
    ///
    /// It used to ask at every launch until "Don't Ask Again", restarts after
    /// an update included, which kept turning up for people who keep Apple's
    /// shortcuts on purpose. Now any answer settles the conflict that's there;
    /// the menu's Health section goes on showing it. A conflict that goes away
    /// and comes back later is asked about once more, unless "Don't Ask Again".
    @MainActor
    static func promptIfNeeded(onDisabled: (() -> Void)? = nil) {
        let defaults = Settings.defaults
        guard environment.conflict() else {
            defaults.set(true, forKey: promptKey)
            defaults.removeObject(forKey: answeredConflictKey)
            onDisabled?()
            return
        }

        guard !defaults.bool(forKey: declinedPromptKey), !defaults.bool(forKey: answeredConflictKey) else { return }

        if defaults.bool(forKey: promptKey) {
            defaults.removeObject(forKey: promptKey)
        }

        showConflictAlert(onDisabled: onDisabled)
    }

    @MainActor
    private static func showConflictAlert(onDisabled: (() -> Void)?) {
        environment.present(makeConflictAlert()) { response in
            let defaults = Settings.defaults
            defaults.set(true, forKey: answeredConflictKey)
            if response == .alertFirstButtonReturn {
                if environment.disable() {
                    defaults.set(true, forKey: promptKey)
                    environment.showToast(L("Apple screenshot shortcuts disabled. Shotnix shortcuts are now active."))
                    onDisabled?()
                } else {
                    showManualInstructionsAlert()
                }
            } else if response == .alertSecondButtonReturn {
                environment.openKeyboardSettings()
            } else {
                defaults.set(true, forKey: declinedPromptKey)
            }
        }
    }

    @MainActor
    static func makeConflictAlert() -> NSAlert {
        let alert = NSAlert()
        alert.messageText = L("Shortcut Conflict Detected")
        alert.informativeText = L("""
        macOS screenshot shortcuts (⌘⇧3, ⌘⇧4, ⌘⇧5) conflict with Shotnix.

        Disable them so Shotnix owns the capture shortcuts and screenshots do not double-trigger.

        You can re-enable Apple's shortcuts anytime in System Settings → Keyboard → Keyboard Shortcuts → Screenshots.
        """)
        alert.alertStyle = .informational
        alert.icon = NSImage(systemSymbolName: "keyboard", accessibilityDescription: L("Keyboard"))
        alert.addButton(withTitle: L("Disable Apple Shortcuts"))
        alert.addButton(withTitle: L("Open Keyboard Settings"))
        alert.addButton(withTitle: L("Don't Ask Again"))
        // It changes a system setting and nobody asked for the question: a
        // Return meant for something else mustn't answer it.
        alert.buttons.first?.keyEquivalent = ""
        return alert
    }

    private static func reloadSystemShortcutPreferences() {
        CFPreferencesAppSynchronize(appID as CFString)
        // Run each reload tool once, off the main thread — waitUntilExit blocks.
        DispatchQueue.global(qos: .utility).async {
            runSystemTool("/usr/bin/defaults", arguments: ["read", "com.apple.symbolichotkeys.plist"])
            runSystemTool("/System/Library/PrivateFrameworks/SystemAdministration.framework/Resources/activateSettings", arguments: ["-u"])
            runSystemTool("/usr/bin/killall", arguments: ["SystemUIServer"])
            runSystemTool("/usr/bin/killall", arguments: ["cfprefsd"])
        }
    }

    private static func readHotkeys(host: CFString) -> [String: Any]? {
        CFPreferencesSynchronize(appID as CFString, kCFPreferencesCurrentUser, host)
        return CFPreferencesCopyValue(
            hotkeysKey as CFString,
            appID as CFString,
            kCFPreferencesCurrentUser,
            host
        ) as? [String: Any]
    }

    @discardableResult
    private static func writeWithCFPreferences(_ hotkeys: [String: Any], host: CFString) -> Bool {
        CFPreferencesSetValue(
            hotkeysKey as CFString,
            hotkeys as CFDictionary,
            appID as CFString,
            kCFPreferencesCurrentUser,
            host
        )
        return CFPreferencesSynchronize(appID as CFString, kCFPreferencesCurrentUser, host)
    }

    private static func defaultHotkeyEntry(for id: Int) -> [String: Any] {
        [
            "enabled": false,
            "value": defaultHotkeyValue(for: id)
        ]
    }

    private static func defaultHotkeyValue(for id: Int) -> [String: Any] {
        [
            "type": "standard",
            "parameters": screenshotHotkeyParameters[id] ?? []
        ]
    }

    @discardableResult
    private static func runSystemTool(_ path: String, arguments: [String]) -> Bool {
        guard FileManager.default.isExecutableFile(atPath: path) else { return false }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments

        do {
            try process.run()
            process.waitUntilExit()
            return process.terminationStatus == 0
        } catch {
            return false
        }
    }

    @MainActor
    static func openKeyboardSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }

    @MainActor
    private static func showManualInstructionsAlert() {
        let alert = NSAlert()
        alert.messageText = L("Could Not Disable Apple Shortcuts")
        alert.informativeText = L("Open System Settings → Keyboard → Keyboard Shortcuts → Screenshots and turn off the screenshot shortcuts manually.")
        alert.alertStyle = .warning
        alert.addButton(withTitle: L("Open Keyboard Settings"))
        alert.addButton(withTitle: L("OK"))

        environment.present(alert) { response in
            if response == .alertFirstButtonReturn {
                environment.openKeyboardSettings()
            }
        }
    }
}
