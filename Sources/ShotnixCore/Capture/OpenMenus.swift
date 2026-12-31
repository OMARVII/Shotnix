import AppKit
import SwiftUI

/// What's open right now that closes once Shotnix takes the
/// foreground: a menu (from the menu bar, a context menu, a pop-up button's
/// list) or a panel (a menu bar app's popover, a launcher like Raycast,
/// Shotnix's own Command Center). A
/// selection started then freezes the screen even with the setting off, so
/// it's still there to capture, as with macOS's own screenshot.
enum OpenMenus {
    struct Window: Equatable {
        let layer: Int
        let ownerPID: pid_t
        let bounds: CGRect
        let alpha: Double
        /// 0 when its number doesn't fit (macOS 26's menu bar windows).
        var id: CGWindowID = 0
    }

    /// The windows on screen now (tests stand in). Only numbers, levels,
    /// owners and sizes are read: no names, no pictures.
    static var onScreenWindows: () -> [Window] = {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        return list.compactMap { info in
            guard let layer = info[kCGWindowLayer as String] as? Int,
                  let pid = info[kCGWindowOwnerPID as String] as? Int,
                  let boundsInfo = info[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: boundsInfo) else { return nil }
            let alpha = (info[kCGWindowAlpha as String] as? Double) ?? 1
            let id = (info[kCGWindowNumber as String] as? Int).flatMap { CGWindowID(exactly: $0) } ?? 0
            return Window(layer: layer, ownerPID: pid_t(pid), bounds: bounds, alpha: alpha, id: id)
        }
    }

    /// The level macOS puts open menus at.
    static var menuLevel: Int { Int(CGWindowLevelForKey(.popUpMenuWindow)) }

    /// The levels panels that come and go sit at: from modal panels
    /// (Raycast) up to the menu bar's own (popovers). Floating windows,
    /// below them, mostly stay open when their app loses the foreground.
    private static var panelLevels: ClosedRange<Int> {
        Int(CGWindowLevelForKey(.modalPanelWindow))...Int(CGWindowLevelForKey(.statusWindow))
    }

    /// Taller than any menu bar: menu bar items share the popovers' level.
    private static let tallestMenuBar: CGFloat = 50

    @MainActor static func isCommandCenter(_ window: NSWindow) -> Bool {
        window.contentViewController is NSHostingController<ShotnixCommandCenterView>
    }

    /// Shotnix's Command Center, when it's open.
    @MainActor static var ownPanels: Set<CGWindowID> {
        Set(NSApp.windows.filter { isCommandCenter($0) && $0.isVisible }.compactMap { CGWindowID(exactly: $0.windowNumber) })
    }

    @MainActor static func anyOpen() -> Bool {
        !openOnes(in: onScreenWindows()).isEmpty
    }

    /// Whether the app in front draws web pages (tests stand in): a browser
    /// or an Electron app. A page's own menus are drawn in the page, not in
    /// windows, so nothing tells whether one is open. It closes as the overlays
    /// take the pointer and the foreground.
    static var isWebAppInFront: () -> Bool = {
        guard let app = NSWorkspace.shared.frontmostApplication, let bundle = app.bundleURL.flatMap(Bundle.init(url:)) else { return false }
        let urlTypes = bundle.object(forInfoDictionaryKey: "CFBundleURLTypes") as? [[String: Any]] ?? []
        let isBrowser = urlTypes.contains { ($0["CFBundleURLSchemes"] as? [String])?.contains("https") == true }
        let electron = bundle.privateFrameworksURL?.appendingPathComponent("Electron Framework.framework").path
        return isBrowser || electron.map(FileManager.default.fileExists) == true
    }

    /// Those of `windows`, front to back, that a click can reach.
    static func uncovered(_ windows: [Window]) -> [Window] {
        windows.enumerated().filter { index, window in
            !windows[..<index].contains { $0.bounds.contains(window.bounds) }
        }.map(\.element)
    }

    /// Those of `windows`, front to back, that change as a selection starts:
    /// the one in front and the one under the pointer (AppKit space). A menu
    /// an app draws in its own window closes then.
    @MainActor static func changing(among windows: [Window], pointer: CGPoint) -> [Window] {
        // Chrome shows a link's address in a small window over its own.
        let front = windows.first { $0.alpha > 0.01 && $0.bounds.height > tallestMenuBar }
        let pointedAt = windows.first { ScreenCoordinates.appKitRect(fromCG: $0.bounds).contains(pointer) }
        return windows.filter { $0 == front || $0 == pointedAt }
    }

    /// The visible menus and panels among `windows`, front to back. Of
    /// Shotnix's own only the Command Center: its menus close as their item
    /// starts the capture, and the rest is chrome no capture shows.
    @MainActor static func openOnes(
        in windows: [Window],
        ownPID: pid_t = ProcessInfo.processInfo.processIdentifier,
        ownPanels: Set<CGWindowID>? = nil,
        displays: [CGSize] = NSScreen.screens.map(\.frame.size)
    ) -> [Window] {
        let ownPanels = ownPanels ?? self.ownPanels
        let open = windows.filter { window in
            if window.ownerPID == ownPID { return ownPanels.contains(window.id) }
            guard window.alpha > 0.01,
                  window.bounds.width >= 8, window.bounds.height >= 8 else { return false }
            if window.layer == menuLevel { return true }
            // The Dock always has a clear window over a whole display, and
            // Notification Center has one while it shows a notification.
            return panelLevels.contains(window.layer) && window.bounds.height > tallestMenuBar
                && !displays.contains { window.bounds.width >= $0.width && window.bounds.height >= $0.height }
        }
        return open.filter { window in !open.contains { isPart(window, of: $0) } }
    }

    /// What's captured as one when `target` is picked: `parts`, back to front.
    struct Group {
        let target: Window
        let parts: [Window]
    }

    /// A menu bar icon goes with the menu or panel open right under it, and a
    /// window with its app's menus open over it (a pop-up button's list, a
    /// context menu). Submenus come along. Picking the menu or panel takes only
    /// that. macOS 26 gives every icon to Control Center, so an app's icon
    /// isn't found there.
    static func groups(of panels: [Window], in windows: [Window]) -> [Group] {
        var menus = panels.filter { $0.layer == menuLevel }
        // `opened` and the menus over it, then the submenus beside those.
        func parts(from opened: [Window]) -> [Window] {
            var group = opened
            while let index = menus.firstIndex(where: { menu in
                menu.ownerPID == opened[0].ownerPID && group.contains { $0.bounds.insetBy(dx: -2, dy: -2).intersects(menu.bounds) }
            }) {
                group.append(menus.remove(at: index))
            }
            let ids = Set(group.map(\.id))
            return windows.filter { ids.contains($0.id) }.reversed()
        }
        let icons = windows.filter { $0.layer == RecordingMenuBar.itemLayer && $0.bounds.height <= tallestMenuBar && $0.alpha > 0.01 && $0.id != 0 }
        // Control Center's icons are side by side: a panel hangs from one,
        // centered under it or lined up with its left edge.
        func distance(_ icon: Window, _ panel: Window) -> CGFloat {
            min(abs(icon.bounds.midX - panel.bounds.midX), abs(icon.bounds.minX - panel.bounds.minX))
        }
        let underIcons = panels.compactMap { panel -> Group? in
            guard let icon = icons.filter({ icon in
                panel.id != icon.id && panel.ownerPID == icon.ownerPID
                    && panel.bounds.minX < icon.bounds.maxX && panel.bounds.maxX > icon.bounds.minX
                    && (icon.bounds.minY...icon.bounds.maxY + 12).contains(panel.bounds.minY)
            }).min(by: { distance($0, panel) < distance($1, panel) }) else { return nil }
            menus.removeAll { $0.id == panel.id }
            return Group(target: icon, parts: parts(from: [icon, panel]))
        }
        return underIcons + windows.filter { $0.layer == 0 }.compactMap { window in
            let parts = parts(from: [window])
            return parts.count > 1 ? Group(target: window, parts: parts) : nil
        }
    }

    /// Raycast draws parts of its panel in windows of their own.
    static func isPart(_ window: Window, of panel: Window) -> Bool {
        window.id != panel.id && window.ownerPID == panel.ownerPID && window.layer == panel.layer
            && window.bounds != panel.bounds && panel.bounds.contains(window.bounds)
    }
}
