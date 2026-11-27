import AppKit

/// An alert Shotnix opens by itself: when it starts, after an update has
/// restarted it, a moment after a crash. Nobody clicked for it, so nobody may
/// be looking, and it can come up on a desktop the user isn't on.
///
/// Such an alert must never run an app-wide modal session (`runModal`). While
/// one waits for its answer, AppKit drops every click meant for the app's
/// other windows: the menu still opens from the menu bar, and none of its
/// buttons does anything until Shotnix is restarted.
///
/// Here the alert is a sheet on an invisible window instead. It waits in the
/// middle of the screen without taking the keyboard, and the rest of Shotnix
/// keeps working. The invisible window joins every desktop, so the alert is
/// meant to follow the user from one to the next.
@MainActor
enum UnattendedAlert {
    private static var hosts: [NSWindow] = []

    /// Whether one of these alerts is waiting for its answer.
    static var isWaiting: Bool { !hosts.isEmpty }

    /// The alerts' sheets, for tests.
    static var sheets: [NSWindow] { hosts.compactMap(\.attachedSheet) }

    /// Tests keep the alert off the screen.
    static var hostOrigin: NSPoint?

    static func show(_ alert: NSAlert, on screen: NSScreen? = nil, completion: @escaping @MainActor (NSApplication.ModalResponse) -> Void) {
        NSApp.ensureForegroundCapable()
        alert.layout()
        let host = makeHost(for: alert.window.frame.size, on: screen ?? screenInUse())
        hosts.append(host)
        host.orderFrontRegardless()
        alert.beginSheetModal(for: host) { response in
            MainActor.assumeIsolated {
                hosts.removeAll { $0 === host }
                host.orderOut(nil)
                completion(response)
                NSApp.restoreBackgroundOnlyActivationPolicyIfNeeded()
            }
        }
    }

    /// Where the user is looking: the screen the pointer is on.
    private static func screenInUse() -> NSScreen? {
        let pointer = NSEvent.mouseLocation
        return NSScreen.screens.first { NSMouseInRect(pointer, $0.frame, false) } ?? NSScreen.main ?? NSScreen.screens.first
    }

    /// A clear point. The sheet hangs from its top edge, centered on it, so
    /// the point sits where the alert's top belongs: the alert ends up
    /// centered across the screen and a little above the middle, like any
    /// alert.
    ///
    /// The point must not ignore the mouse (`ignoresMouseEvents`): the alert
    /// on it would ignore it too, and a click on one of its buttons would go
    /// to whatever window lies under the alert. The point itself is hidden
    /// behind the alert's top edge.
    private static func makeHost(for alertSize: NSSize, on screen: NSScreen?) -> NSWindow {
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1200, height: 800)
        let center = NSPoint(x: visible.midX, y: visible.midY + visible.height * 0.1)
        var frame = NSRect(x: center.x - 1, y: center.y + alertSize.height / 2 - 2, width: 2, height: 2)
        if let hostOrigin { frame.origin = hostOrigin }
        let host = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        host.isOpaque = false
        host.backgroundColor = .clear
        host.hasShadow = false
        host.isReleasedWhenClosed = false
        host.level = .modalPanel
        host.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        return host
    }
}

/// A dialog the user opened and left unanswered (a folder picker, a
/// confirmation), now on another desktop or behind other windows. While it
/// waits, AppKit ignores clicks in every other window of Shotnix's.
@MainActor
enum WaitingDialog {
    /// Brings the waiting dialog to the user. False when there is none.
    @discardableResult
    static func bringForward(_ dialog: NSWindow? = NSApp.modalWindow) -> Bool {
        guard let dialog else { return false }
        NSApp.ensureForegroundCapable()
        ShotnixEditorActivation.activateApp()
        dialog.collectionBehavior.insert(.moveToActiveSpace)
        dialog.makeKeyAndOrderFront(nil)
        return true
    }
}
