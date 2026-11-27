import AppKit
import KeyboardShortcuts

/// One of macOS's own screenshot shortcuts, with the keys and the state it
/// has now. People can move them to other keys in System Settings.
struct AppleScreenshotShortcut: Equatable {
    let id: Int
    let keyCode: Int
    let modifiers: NSEvent.ModifierFlags
    let enabled: Bool
}

/// A Shotnix shortcut that sits on the keys of a macOS screenshot shortcut
/// which is switched on.
struct ShortcutClash: Equatable, Identifiable {
    let shortcut: ShotnixShortcut
    /// The keys as Shotnix shows them ("⇧⌘4").
    let keys: String

    var id: String { shortcut.id }
}

/// Finds the macOS screenshot shortcuts that share their keys with Shotnix's,
/// and switches them off or on. They are stored in com.apple.symbolichotkeys.
///
/// A conflict is a real one only: a Shotnix shortcut and a macOS screenshot
/// shortcut, both on, with the same keys. macOS's shortcuts being on is no
/// conflict by itself, so someone who gives Shotnix other keys can keep both
/// sets without a prompt or a warning.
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
    /// Posted when one of Shotnix's shortcuts gets other keys, or none
    /// (the shortcut fields in Settings, Reset Defaults).
    static let shotnixShortcutDidChange = Notification.Name("KeyboardShortcuts_shortcutByNameDidChange")
    /// The modifier keys that tell two shortcuts apart.
    private static let comparedModifiers: NSEvent.ModifierFlags = [.command, .shift, .control, .option]

    /// What the prompt, the menu and Settings need to know and do. Tests put
    /// their own answers here, so nothing in them touches the Mac's settings.
    struct Environment {
        var appleShortcuts: @MainActor () -> [AppleScreenshotShortcut] = { NativeShortcutManager.appleShortcuts }
        var shotnixShortcut: @MainActor (ShotnixShortcut) -> KeyboardShortcuts.Shortcut? = { KeyboardShortcuts.getShortcut(for: $0.name) }
        var disable: @MainActor () -> Bool = { NativeShortcutManager.disableNativeShortcuts() }
        var restore: @MainActor () -> Bool = { NativeShortcutManager.restoreNativeShortcuts() }
        var present: @MainActor (NSAlert, @escaping @MainActor (NSApplication.ModalResponse) -> Void) -> Void = { alert, completion in
            UnattendedAlert.show(alert, completion: completion)
        }
        var openShortcutSettings: @MainActor () -> Void = { PreferencesWindowController.shared.show(tab: .shortcuts) }
        var openKeyboardSettings: @MainActor () -> Void = { NativeShortcutManager.openKeyboardSettings() }
        var showToast: @MainActor (String) -> Void = { ToastWindow.show(message: $0) }
    }
    @MainActor static var environment = Environment()

    // MARK: – What clashes

    /// Shotnix's shortcuts that share their keys with a macOS screenshot
    /// shortcut that is on, in the order Settings lists them.
    @MainActor
    static var clashes: [ShortcutClash] {
        clashing(apple: environment.appleShortcuts(), binding: environment.shotnixShortcut).map {
            ShortcutClash(shortcut: $0.shortcut, keys: $0.binding.description)
        }
    }

    @MainActor
    static var hasConflict: Bool {
        !clashing(apple: environment.appleShortcuts(), binding: environment.shotnixShortcut).isEmpty
    }

    /// Whether "Restore Apple Shortcuts" has anything to bring back.
    @MainActor
    static var someAppleShortcutsAreOff: Bool {
        environment.appleShortcuts().contains { !$0.enabled }
    }

    /// The keys Shotnix shares with macOS right now as one line, nil when
    /// there are none.
    @MainActor
    static var sharedKeysText: String? {
        let clashes = clashes
        return clashes.isEmpty ? nil : keyList(clashes)
    }

    /// The shared keys as one line: "⇧⌘3, ⇧⌘4, ⇧⌘5".
    static func keyList(_ clashes: [ShortcutClash]) -> String {
        var seen = Set<String>()
        return clashes.map(\.keys).filter { seen.insert($0).inserted }.sorted().joined(separator: ", ")
    }

    /// The pairs with the same key and the same modifier keys, counting only
    /// macOS shortcuts that are on and Shotnix shortcuts that have keys.
    static func clashing(
        apple: [AppleScreenshotShortcut],
        binding: (ShotnixShortcut) -> KeyboardShortcuts.Shortcut?
    ) -> [(shortcut: ShotnixShortcut, binding: KeyboardShortcuts.Shortcut)] {
        let taken = apple.filter(\.enabled)
        guard !taken.isEmpty else { return [] }
        return ShotnixShortcut.allCases.compactMap { shortcut in
            guard let binding = binding(shortcut) else { return nil }
            let modifiers = binding.modifiers.intersection(comparedModifiers)
            let shared = taken.contains { $0.keyCode == binding.carbonKeyCode && $0.modifiers == modifiers }
            return shared ? (shortcut, binding) : nil
        }
    }

    /// macOS's five screenshot shortcuts as the Mac has them now.
    static var appleShortcuts: [AppleScreenshotShortcut] {
        appleShortcuts(stored: [readHotkeys(host: kCFPreferencesAnyHost), readHotkeys(host: kCFPreferencesCurrentHost)])
    }

    /// Reads them from the `AppleSymbolicHotKeys` dictionaries macOS keeps
    /// (one for any host, one for this Mac).
    ///
    /// macOS stores nothing for a shortcut nobody has changed: it is on, with
    /// its usual keys. A shortcut moved to other keys in System Settings
    /// carries them in its `parameters` (character, key code, modifiers).
    static func appleShortcuts(stored: [[String: Any]?]) -> [AppleScreenshotShortcut] {
        screenshotHotkeyIDs.map { id in
            let entries = stored.compactMap { $0?["\(id)"] as? [String: Any] }
            let states = entries.compactMap { $0["enabled"] as? Bool }
            let current = entries.first { $0["enabled"] as? Bool == true } ?? entries.first
            let storedParameters = ((current?["value"] as? [String: Any])?["parameters"] as? [Any])?
                .compactMap { ($0 as? NSNumber)?.intValue }
            let parameters = storedParameters.flatMap { $0.count >= 3 ? $0 : nil } ?? screenshotHotkeyParameters[id] ?? [0, 0, 0]
            return AppleScreenshotShortcut(
                id: id,
                keyCode: parameters[1],
                modifiers: NSEvent.ModifierFlags(rawValue: UInt(max(0, parameters[2]))).intersection(comparedModifiers),
                enabled: states.isEmpty ? true : states.contains(true)
            )
        }
    }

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

    // MARK: – Switching macOS's shortcuts off and on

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

    /// Runs after the person had macOS's shortcuts switched off: Shotnix
    /// registers its own again, on keys that are now free.
    @MainActor static var afterDisabling: (() -> Void)?

    /// The person chose to give the shared keys to Shotnix: in the choice, on
    /// the Shortcuts tab or in the Welcome window. False when macOS's
    /// shortcuts couldn't be switched off; they are then told how to do it.
    @MainActor
    @discardableResult
    static func disableByChoice() -> Bool {
        let defaults = Settings.defaults
        defaults.set(true, forKey: answeredConflictKey)
        guard environment.disable() else {
            showManualInstructionsAlert()
            return false
        }
        defaults.set(true, forKey: promptKey)
        environment.showToast(L("Apple screenshot shortcuts disabled. Shotnix shortcuts are now active."))
        afterDisabling?()
        return true
    }

    // MARK: – The choice

    /// Why the choice is on screen: Shotnix brought it up when it started, or
    /// the person asked for it with "Fix" in the menu's Health section.
    enum ChoiceOccasion {
        case launch
        case asked
    }

    /// One choice at a time: "Fix" while the launch prompt still waits
    /// doesn't put a second one over it.
    @MainActor static var choiceIsShowing = false

    /// At launch: asks once about keys Shotnix shares with macOS, as an alert
    /// that waits without blocking Shotnix (see `UnattendedAlert`).
    ///
    /// It used to ask at every launch until "Don't Ask Again", restarts after
    /// an update included, and whenever macOS's shortcuts were on at all. Now
    /// it takes shared keys, and any answer settles the conflict that's there;
    /// the menu's Health section goes on showing it. A conflict that goes away
    /// and comes back later is asked about once more, unless "Don't Ask Again".
    @MainActor
    static func promptIfNeeded(onDisabled: (() -> Void)? = nil) {
        let defaults = Settings.defaults
        let clashes = clashes
        guard !clashes.isEmpty else {
            defaults.set(true, forKey: promptKey)
            defaults.removeObject(forKey: answeredConflictKey)
            onDisabled?()
            return
        }

        guard !defaults.bool(forKey: declinedPromptKey), !defaults.bool(forKey: answeredConflictKey) else { return }

        if defaults.bool(forKey: promptKey) {
            defaults.removeObject(forKey: promptKey)
        }

        showChoice(clashes, occasion: .launch, onDisabled: onDisabled)
    }

    /// "Fix" in the menu's Health section: the same choice as at launch.
    /// It used to switch macOS's shortcuts off at once, without a word.
    @MainActor
    static func askAboutConflict(onDisabled: (() -> Void)? = nil) {
        let clashes = clashes
        guard !clashes.isEmpty else { return }
        showChoice(clashes, occasion: .asked, onDisabled: onDisabled)
    }

    @MainActor
    private static func showChoice(_ clashes: [ShortcutClash], occasion: ChoiceOccasion, onDisabled: (() -> Void)?) {
        guard !choiceIsShowing else { return }
        choiceIsShowing = true
        environment.present(makeConflictAlert(clashes: clashes, occasion: occasion)) { response in
            choiceIsShowing = false
            let defaults = Settings.defaults
            switch response {
            case .alertFirstButtonReturn:
                if disableByChoice() {
                    onDisabled?()
                }
            case .alertSecondButtonReturn:
                defaults.set(true, forKey: answeredConflictKey)
                environment.openShortcutSettings()
            default:
                // At launch this is "Don't Ask Again". After "Fix" it is
                // Cancel, which decides nothing.
                guard occasion == .launch else { return }
                defaults.set(true, forKey: answeredConflictKey)
                defaults.set(true, forKey: declinedPromptKey)
            }
        }
    }

    /// The choice, put as one: both use these keys, which should they open?
    /// Either answer is fine, and the second keeps macOS's shortcuts.
    @MainActor
    static func makeConflictAlert(clashes: [ShortcutClash], occasion: ChoiceOccasion = .launch) -> NSAlert {
        let alert = NSAlert()
        alert.messageText = L("Shotnix and macOS both use \(keyList(clashes))")
        alert.informativeText = L("""
        macOS takes its own screenshots with these keys. Choose which one they should open.

        Disable Apple Shortcuts: the keys open Shotnix. You can bring Apple's shortcuts back in Shotnix Settings → Shortcuts.

        Change Shotnix Shortcuts: the keys stay with macOS, and you choose others for Shotnix.
        """)
        alert.alertStyle = .informational
        alert.icon = NSImage(systemSymbolName: "keyboard", accessibilityDescription: L("Keyboard"))
        alert.addButton(withTitle: L("Disable Apple Shortcuts"))
        alert.addButton(withTitle: L("Change Shotnix Shortcuts"))
        switch occasion {
        case .launch:
            alert.addButton(withTitle: L("Don't Ask Again"))
        case .asked:
            alert.addButton(withTitle: L("Cancel")).keyEquivalent = "\u{1b}"
        }
        // It changes a system setting: a Return meant for something else
        // mustn't answer it.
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
