import AppKit

/// Whether another app has a menu open right now: a menu pulled down from
/// the menu bar, a context menu, or a pop-up button's list. An area
/// selection started then freezes the screen even with the setting off, so
/// the menu is still there to capture, as with macOS's own screenshot:
/// Shotnix taking the foreground would close it.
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

    /// A visible menu of another app (Shotnix's own menus close as their
    /// item starts the capture).
    static func anotherAppHasOneOpen(ownPID: pid_t = ProcessInfo.processInfo.processIdentifier) -> Bool {
        onScreenWindows().contains { window in
            window.layer == menuLevel && window.ownerPID != ownPID && window.alpha > 0.01
                && window.bounds.width >= 8 && window.bounds.height >= 8
        }
    }
}
