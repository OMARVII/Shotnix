import AppKit
import KeyboardShortcuts
import SwiftUI
import XCTest
@testable import ShotnixCore

/// A Mac's shortcuts for tests: macOS's screenshot shortcuts, and what the
/// prompt, the menu and Settings do about them. None of it reaches the real
/// Mac: nothing here reads or writes System Settings.
///
/// Shotnix's own shortcuts are a table unless a test wants the stored ones
/// (the fields on the Shortcuts tab show those).
@MainActor
final class ShortcutWorld {
    /// macOS's five as a Mac has them out of the box: on, with their usual keys.
    var apple = ShortcutWorld.appleDefaults
    /// Shotnix's as installed. nil: the stored ones.
    var shotnix: [ShotnixShortcut: KeyboardShortcuts.Shortcut]? = ShortcutWorld.shotnixDefaults
    var disableWorks = true

    private(set) var presented: [NSAlert] = []
    var answers: [@MainActor (NSApplication.ModalResponse) -> Void] = []
    private(set) var disables = 0
    private(set) var restores = 0
    private(set) var shortcutSettingsOpened = 0
    private(set) var keyboardSettingsOpened = 0
    private(set) var registrations = 0
    private(set) var toasts: [String] = []

    static let appleDefaults: [AppleScreenshotShortcut] = [
        AppleScreenshotShortcut(id: 28, keyCode: 20, modifiers: [.command, .shift], enabled: true),
        AppleScreenshotShortcut(id: 29, keyCode: 20, modifiers: [.command, .shift, .control], enabled: true),
        AppleScreenshotShortcut(id: 30, keyCode: 21, modifiers: [.command, .shift], enabled: true),
        AppleScreenshotShortcut(id: 31, keyCode: 21, modifiers: [.command, .shift, .control], enabled: true),
        AppleScreenshotShortcut(id: 184, keyCode: 23, modifiers: [.command, .shift], enabled: true),
    ]

    static var shotnixDefaults: [ShotnixShortcut: KeyboardShortcuts.Shortcut] {
        var table: [ShotnixShortcut: KeyboardShortcuts.Shortcut] = [:]
        for shortcut in ShotnixShortcut.allCases {
            table[shortcut] = shortcut.name.defaultShortcut
        }
        return table
    }

    /// Switches all five of macOS's off or on, or only the ones named.
    func setAppleShortcuts(enabled: Bool, only ids: Set<Int>? = nil) {
        apple = apple.map { shortcut in
            guard ids?.contains(shortcut.id) ?? true else { return shortcut }
            return AppleScreenshotShortcut(id: shortcut.id, keyCode: shortcut.keyCode, modifiers: shortcut.modifiers, enabled: enabled)
        }
    }

    /// Shotnix takes these from now on, in place of the real ones.
    func install() {
        NativeShortcutManager.environment = .init(
            appleShortcuts: { [unowned self] in self.apple },
            shotnixShortcut: { [unowned self] shortcut in
                if let table = self.shotnix { return table[shortcut] }
                return KeyboardShortcuts.getShortcut(for: shortcut.name)
            },
            disable: { [unowned self] in
                self.disables += 1
                if self.disableWorks { self.setAppleShortcuts(enabled: false) }
                return self.disableWorks
            },
            restore: { [unowned self] in
                self.restores += 1
                self.setAppleShortcuts(enabled: true)
                NativeShortcutManager.noteRestoredByChoice()
                return true
            },
            present: { [unowned self] alert, completion in
                self.presented.append(alert)
                self.answers.append(completion)
            },
            openShortcutSettings: { [unowned self] in self.shortcutSettingsOpened += 1 },
            openKeyboardSettings: { [unowned self] in self.keyboardSettingsOpened += 1 },
            showToast: { [unowned self] in self.toasts.append($0) }
        )
        NativeShortcutManager.choiceIsShowing = false
        NativeShortcutManager.afterDisabling = { [unowned self] in self.registrations += 1 }
    }

    static func uninstall() {
        NativeShortcutManager.environment = .init()
        NativeShortcutManager.choiceIsShowing = false
        NativeShortcutManager.afterDisabling = nil
    }

    /// The person presses a button of the alert that has waited longest.
    func answer(_ response: NSApplication.ModalResponse, file: StaticString = #filePath, line: UInt = #line) {
        guard !answers.isEmpty else { return XCTFail("no prompt is waiting", file: file, line: line) }
        answers.removeFirst()(response)
    }
}

/// The stored keys of Shotnix's shortcuts, as the fields in Settings read
/// them, changed the way a field changes them and put back afterwards.
///
/// The package would also register each new shortcut as a global hot key of
/// the test run, which would then swallow that key press on the whole Mac.
/// Storing the value and posting the package's own notice does everything a
/// field does except that.
@MainActor
final class StoredShotnixShortcuts {
    private var before: [String: Any?] = [:]

    private func key(_ shortcut: ShotnixShortcut) -> String { "KeyboardShortcuts_\(shortcut.name.rawValue)" }

    /// Call before a field changes a shortcut by itself, so `restore` can put it back.
    func remember(_ shortcut: ShotnixShortcut) {
        let key = key(shortcut)
        if before[key] == nil { before[key] = .some(UserDefaults.standard.object(forKey: key)) }
    }

    func set(_ binding: KeyboardShortcuts.Shortcut?, for shortcut: ShotnixShortcut) {
        let key = key(shortcut)
        remember(shortcut)
        if let binding, let data = try? JSONEncoder().encode(binding), let text = String(data: data, encoding: .utf8) {
            UserDefaults.standard.set(text, forKey: key)
        } else {
            // What the package stores for a shortcut somebody cleared.
            UserDefaults.standard.set(false, forKey: key)
        }
        NotificationCenter.default.post(name: NativeShortcutManager.shotnixShortcutDidChange, object: nil, userInfo: ["name": shortcut.name])
    }

    /// As installed: every shortcut on the keys it ships with.
    func resetToDefaults() {
        for shortcut in ShotnixShortcut.allCases {
            set(shortcut.name.defaultShortcut, for: shortcut)
        }
    }

    func restore() {
        for (key, value) in before {
            if let value { UserDefaults.standard.set(value, forKey: key) } else { UserDefaults.standard.removeObject(forKey: key) }
        }
        before.removeAll()
        for shortcut in ShotnixShortcut.allCases {
            NotificationCenter.default.post(name: NativeShortcutManager.shotnixShortcutDidChange, object: nil, userInfo: ["name": shortcut.name])
        }
    }
}

/// A SwiftUI view in a window of its own, far off the screen but in the
/// window list, where SwiftUI answers clicks as it does in a visible window.
@MainActor
final class HiddenPage {
    private final class Host: NSHostingView<AnyView> {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    }

    let host: NSView
    let window: NSWindow
    let size: CGSize

    init<V: View>(_ view: V, size: CGSize, defaults: UserDefaults) {
        self.size = size
        let page = ZStack(alignment: .top) {
            ShotnixTheme.stageBottom
            view
        }
        .frame(width: size.width, height: size.height)
        .defaultAppStorage(defaults)
        .environment(\.colorScheme, TestAppearance.colorScheme)
        let host = Host(rootView: AnyView(page))
        host.frame = NSRect(origin: .zero, size: size)
        window = NSWindow(contentRect: NSRect(origin: NSPoint(x: -9000, y: -9000), size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = TestAppearance.appearance
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.orderFrontRegardless()
        self.host = host
    }

    func close() {
        window.orderOut(nil)
        window.contentView = nil
    }

    func settle(_ seconds: TimeInterval = 0.35) async {
        host.layoutSubtreeIfNeeded()
        try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
        host.layoutSubtreeIfNeeded()
    }

    func picture() throws -> NSBitmapImageRep {
        let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        return rep
    }

    /// A click in top-left view coordinates.
    func click(_ point: CGPoint) async {
        let location = NSPoint(x: point.x, y: host.bounds.height - point.y)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            if let event = NSEvent.mouseEvent(with: type, location: location, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0) {
                window.sendEvent(event)
            }
            try? await Task.sleep(nanoseconds: 60_000_000)
        }
        await settle()
    }

    /// Where two pictures of this page differ: how many points, and the box
    /// around them in top-left view coordinates.
    func difference(_ a: NSBitmapImageRep, _ b: NSBitmapImageRep) -> (count: Int, box: CGRect) {
        guard a.pixelsWide == b.pixelsWide, a.pixelsHigh == b.pixelsHigh, let pa = a.bitmapData, let pb = b.bitmapData else {
            return (.max, .zero)
        }
        let samples = a.samplesPerPixel
        var count = 0
        var minX = Int.max, minY = Int.max, maxX = -1, maxY = -1
        for y in 0..<a.pixelsHigh {
            for x in 0..<a.pixelsWide {
                let offset = y * a.bytesPerRow + x * samples
                var most = 0
                for channel in 0..<min(3, samples) {
                    most = max(most, abs(Int(pa[offset + channel]) - Int(pb[offset + channel])))
                }
                if most > 24 {
                    count += 1
                    minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
                }
            }
        }
        let scale = CGFloat(a.pixelsWide) / size.width
        let box = count == 0 ? CGRect.zero : CGRect(x: CGFloat(minX) / scale, y: CGFloat(minY) / scale, width: CGFloat(maxX - minX + 1) / scale, height: CGFloat(maxY - minY + 1) / scale)
        return (count, box)
    }

    /// The boxes of the page's orange marks (the notice's and the rows'
    /// warning signs), top to bottom, in top-left view coordinates.
    func orangeMarks(in picture: NSBitmapImageRep) -> [CGRect] {
        guard let data = picture.bitmapData else { return [] }
        let samples = picture.samplesPerPixel
        let scale = CGFloat(picture.pixelsWide) / size.width
        var rows: [Int: (minX: Int, maxX: Int)] = [:]
        for y in 0..<picture.pixelsHigh {
            for x in 0..<picture.pixelsWide {
                let offset = y * picture.bytesPerRow + x * samples
                let r = Int(data[offset]), g = Int(data[offset + 1]), b = Int(data[offset + 2])
                // The system orange of the sign itself, not the notice's pale wash of it.
                if r > 215, g > 110, g < 190, b < 90 {
                    let current = rows[y] ?? (x, x)
                    rows[y] = (min(current.minX, x), max(current.maxX, x))
                }
            }
        }
        var boxes: [CGRect] = []
        var start: Int?
        var minX = Int.max, maxX = -1
        let ys = rows.keys.sorted()
        var previous: Int?
        func close(at end: Int) {
            guard let from = start else { return }
            boxes.append(CGRect(x: CGFloat(minX) / scale, y: CGFloat(from) / scale, width: CGFloat(maxX - minX + 1) / scale, height: CGFloat(end - from + 1) / scale))
            start = nil; minX = .max; maxX = -1
        }
        for y in ys {
            if let last = previous, y - last > 2 { close(at: last) }
            if start == nil { start = y }
            minX = min(minX, rows[y]!.minX); maxX = max(maxX, rows[y]!.maxX)
            previous = y
        }
        if let last = previous { close(at: last) }
        return boxes
    }
}
