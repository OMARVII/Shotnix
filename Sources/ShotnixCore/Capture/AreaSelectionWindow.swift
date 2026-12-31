import AppKit
import Carbon.HIToolbox

enum SelectionMode { case area, window }

/// Full-screen translucent overlay that lets the user drag-select a region.
/// In `.window` mode it highlights the window under the cursor instead.
/// With `freezesScreen`, an area is selected on a still of the screen taken
/// the moment the selection begins (FrozenScreen). So is a window, from
/// `openWindows`. F lets the screen run and freezes it again on another moment.
@MainActor
final class AreaSelectionWindow: NSObject {

    // Completion: selected rect in screen coordinates (AppKit, bottom-left), or nil if cancelled
    typealias Completion = (CGRect?, NSScreen) -> Void

    private let mode: SelectionMode
    private var freezesScreen: Bool
    /// Whether F freezes and unfreezes. Not when what's captured comes later
    /// (a countdown, a recording), nor on macOS 13, where a still taken now
    /// would show the overlays.
    private let canFreeze: Bool
    /// Counts the changes between frozen and live: a picture asked for before
    /// the last one is of another moment.
    private var moment = 0
    /// F while it's held to let the screen run, and since when.
    private var heldKey: (code: UInt16, since: TimeInterval)? {
        didSet { if !isOver { showFreezeState() } }
    }
    /// F held longer than this freezes again as it's let go.
    static let longPress: TimeInterval = 0.3
    private weak var engine: CaptureEngine?
    private let completion: Completion
    private var overlays: [SelectionOverlayWindow] = []
    /// The displays the selection is on.
    private var screens: [NSScreen] = []
    /// Each display as it was when it froze, in `screens`' order.
    private var stills: [FrozenScreen?] = []
    private var isOver = false

    /// In `.window` mode: the CGWindowID of the clicked window, set just
    /// before the completion fires. Enables isolated single-window capture.
    private(set) var selectedWindowID: CGWindowID?

    /// With the screen frozen: the still of the display the selection was
    /// made on, set just before the completion fires. The shot is cut from it.
    private(set) var selectedFrozenScreen: FrozenScreen?

    /// In `.window` mode with the screen frozen: the windows to pick from,
    /// front to back, as they were at the shortcut. Nil picks live ones.
    private var openWindows: [OpenMenus.Window]?
    /// The menus and panels among them. Found once: they close as the
    /// overlays show.
    private var openPanels: [OpenMenus.Window]
    /// The icons and windows they opened from. Clicking one takes both.
    private var openGroups: [OpenMenus.Group]
    /// The open menus and panels, and the icons and windows they opened from, each on its own, taken before Shotnix's
    /// foreground closes them.
    /// The engine puts the notifications' in, already taken.
    var panelShots: [CGWindowID: NSImage] = [:]
    /// The other windows' pictures, without a shadow: only the clicked one gets it.
    private var windowShots: [CGWindowID: NSImage] = [:]
    /// The windows that change once the overlays show, so a live shot is too late.
    private var changingWindows: [OpenMenus.Window] = []
    /// The clicked window, menu or panel as it was at the shortcut, set just before the completion fires.
    private(set) var selectedPanelShot: NSImage?
    /// Takes a window's, menu's or panel's picture. Tests put their own here.
    var panelShotProvider: ((OpenMenus.Window) async -> NSImage?)?

    /// How long the overlays wait for the stills when the screen freezes. A
    /// display whose still takes longer (ScreenCaptureKit busy elsewhere)
    /// freezes when it arrives.
    static var freezeDeadline: TimeInterval = 0.6
    /// Longer for a window, menu or panel: its picture can't be taken later. Only
    /// the first capture after launch comes near it.
    private static let panelDeadline: TimeInterval = 1.5

    /// Takes a display's still. Tests put their own pictures here.
    var stillProvider: ((NSScreen) async -> FrozenScreen?)?

    /// Whether a window of Shotnix's follows a finished selection and
    /// needs the keyboard (a countdown, the recording controls, a result).
    /// Otherwise the app the user was in gets it back as the overlay closes.
    private let leadsToAnotherWindow: Bool

    /// `freezesScreen`: how the selection starts. Nil when the screen never freezes.
    init(mode: SelectionMode, freezesScreen: Bool? = nil, openWindows: [OpenMenus.Window]? = nil, leadsToAnotherWindow: Bool = false, completion: @escaping Completion) {
        self.mode = mode
        self.freezesScreen = freezesScreen == true && (mode == .area || openWindows != nil)
        if #available(macOS 14.0, *) { canFreeze = freezesScreen != nil } else { canFreeze = false }
        self.openWindows = self.freezesScreen && mode == .window ? openWindows : nil
        openPanels = OpenMenus.openOnes(in: self.openWindows ?? [])
        openGroups = OpenMenus.groups(of: openPanels, in: self.openWindows ?? [])
        self.leadsToAnotherWindow = leadsToAnotherWindow
        self.completion = completion
    }

    private var keyMonitor: Any?
    private var escapeHotKey: TemporaryHotKey?
    private var liveObservers: [(NotificationCenter, NSObjectProtocol)] = []

    /// Whether the displays are shown as stills (for tests).
    var showsFrozenScreens: [Bool] { overlays.map(\.showsFrozenScreen) }
    var isShowingOverlays: Bool { !overlays.isEmpty }

    func prepareAndShow(engine: CaptureEngine) async {
        // Before anything of Shotnix's shows: whose keyboard this borrows.
        CaptureFocus.begin()
        self.engine = engine
        screens = NSScreen.screens

        guard freezesScreen else {
            // Show the overlays IMMEDIATELY — the crosshair must never wait on a
            // screenshot. The per-screen stills only feed the loupe and hex
            // readout, so they load in the background and the loupe appears a beat
            // later; everything else (crosshair, drag, dimension label) is instant.
            showOverlays(on: screens)
            // Window mode never uses the stills — skip the captures entirely.
            if mode == .area { takeStills() }
            return
        }

        // Frozen: the stills come first, before Shotnix takes the foreground
        // or puts anything of its own on screen. They show the screen as it
        // was at the shortcut: the front window still active, its menu
        // still open, the video on the frame that was playing.
        let lone = loneWindows
        // Each picture holds the selection back. Shotnix's foreground and
        // overlays change only the window in front and the one pointed at.
        changingWindows = OpenMenus.changing(among: lone, pointer: NSEvent.mouseLocation)
        let first = (openPanels + openGroups.map(\.target) + changingWindows).filter { panelShots[$0.id] == nil }
        let arrivals = StillArrivals(expected: screens.count + first.count)
        for window in first {
            Task { @MainActor [weak self] in
                let shot = await self?.picture(of: window, isLone: lone.contains(window))
                // One taken after the overlays showed may be of a closing panel.
                if let self, !self.isOver, self.overlays.isEmpty { self.keep(shot, of: window, isLone: lone.contains(window)) }
                arrivals.oneArrived()
            }
        }
        takeStills { arrivals.oneArrived() }
        await arrivals.wait(atMost: first.isEmpty ? Self.freezeDeadline : max(Self.freezeDeadline, Self.panelDeadline))
        // Cancelled while the stills were taken.
        guard !isOver else { return }
        showOverlays(on: screens)
        photograph(lone.filter { !changingWindows.contains($0) }, lone: lone)
    }

    /// Asks for every display's still. Those of a moment that has passed are dropped.
    private func takeStills(onEach: @escaping @MainActor () -> Void = {}) {
        guard let engine else { return }
        let provider = stillProvider ?? { screen in await Self.still(of: screen, engine: engine) }
        let moment = moment
        stills = Array(repeating: nil, count: screens.count)
        for (index, screen) in screens.enumerated() {
            Task { @MainActor [weak self] in
                let still = await provider(screen)
                if let self, self.moment == moment { self.stillArrived(still, at: index) }
                onEach()
            }
        }
    }

    /// The windows on the still that are captured by themselves. In a group,
    /// its parts are photographed one by one.
    private var loneWindows: [OpenMenus.Window] {
        let targets = openGroups.map(\.target)
        return OpenMenus.uncovered(pickableWindows ?? []).filter { $0.layer == 0 && $0.id != 0 && !targets.contains($0) && !openPanels.contains($0) }
    }

    private func picture(of window: OpenMenus.Window, isLone: Bool) async -> NSImage? {
        if let panelShotProvider { return await panelShotProvider(window) }
        guard #available(macOS 14.0, *), let engine else { return nil }
        if isLone {
            return await engine.captureIsolatedWindowImage(windowID: window.id, expectedSize: window.bounds.size, shadow: false)
        }
        // A menu bar icon.
        if window.layer != 0, !openPanels.contains(window) {
            return await engine.captureIsolatedWindowImage(windowID: window.id, expectedSize: window.bounds.size, withAttached: false, shadow: false)
                .flatMap(CaptureEngine.visibleOnAnyBackground)
        }
        let hasParts = window.layer != 0 && openWindows?.contains { OpenMenus.isPart($0, of: window) } == true
        return await engine.captureIsolatedWindowImage(windowID: window.id, expectedSize: window.bounds.size, withAttached: hasParts)
    }

    private func keep(_ shot: NSImage?, of window: OpenMenus.Window, isLone: Bool) {
        if isLone { windowShots[window.id] = shot } else { panelShots[window.id] = shot }
    }

    /// One at a time, so a click on one not taken yet isn't kept waiting.
    private func photograph(_ windows: [OpenMenus.Window], lone: [OpenMenus.Window]) {
        let moment = moment
        Task { @MainActor [weak self] in
            for window in windows {
                guard let self, !self.isOver, self.moment == moment else { return }
                let shot = await self.picture(of: window, isLone: lone.contains(window))
                guard !self.isOver, self.moment == moment else { return }
                self.keep(shot, of: window, isLone: lone.contains(window))
            }
        }
    }

    // MARK: – Frozen and live

    /// F still held as the selection ends would go on typing in the app that
    /// gets the keyboard back.
    private static func swallow(_ key: UInt16) {
        func isDown() -> Bool { CGEventSource.keyState(.combinedSessionState, key: key) }
        guard isDown(), let hotKey = TemporaryHotKey(keyCode: UInt32(key), action: {}) else { return }
        Task { @MainActor in
            let deadline = Date().addingTimeInterval(5)
            while isDown(), Date() < deadline { try? await Task.sleep(nanoseconds: 50_000_000) }
            hotKey.unregister()
        }
    }

    /// The screen runs again, and a click takes what's there then.
    private func unfreeze() {
        guard !isOver, freezesScreen else { return }
        moment += 1
        freezesScreen = false
        openWindows = nil
        openPanels = []
        openGroups = []
        changingWindows = []
        panelShots = [:]
        windowShots = [:]
        stills = []
        overlays.forEach { $0.showLiveScreen() }
        showFreezeState()
        // For the loupe, as in a selection that starts live.
        if mode == .area { takeStills() }
    }

    /// Holds the screen as it is now, with the overlays up: they're in no still.
    private func freeze() {
        guard !isOver, !freezesScreen else { return }
        moment += 1
        freezesScreen = true
        takeStills()
        showFreezeState()
        guard mode == .window, let engine else { return }
        let moment = moment
        Task { @MainActor [weak self] in
            let (windows, notificationShots) = await engine.withNotificationsApart(OpenMenus.onScreenWindows())
            guard let self, !self.isOver, self.moment == moment else { return }
            self.openWindows = windows
            self.openPanels = OpenMenus.openOnes(in: windows)
            self.openGroups = OpenMenus.groups(of: self.openPanels, in: windows)
            self.panelShots = notificationShots
            self.overlays.forEach { $0.overlayView.pick(from: self.pickableWindows, self.openGroups) }
            // What's pointed at first: the click may come right away.
            let lone = self.loneWindows, opened = self.openPanels + self.openGroups.map(\.target)
            self.changingWindows = OpenMenus.changing(among: lone, pointer: NSEvent.mouseLocation)
            let later = lone.filter { !self.changingWindows.contains($0) }
            self.photograph(self.changingWindows + opened.filter { notificationShots[$0.id] == nil } + later, lone: lone)
        }
    }

    private func showFreezeState() {
        let state: SelectionOverlayView.FreezeState? = !canFreeze ? nil : freezesScreen ? .frozen : heldKey == nil ? .live : .liveWhileHeld
        for overlay in overlays where overlay.overlayView.freezeState != state {
            overlay.overlayView.freezeState = state
            if overlay.frame.contains(NSEvent.mouseLocation) { overlay.overlayView.showHint() }
        }
    }

    /// F: a tap switches between frozen and live. Held, the screen runs until
    /// it's let go, and freezes on that moment.
    private func freezeKey(_ event: NSEvent) -> Bool {
        guard canFreeze, ShortcutKeyMatching.latinLetter(for: event) == "f" else { return false }
        if event.type == .keyUp {
            if let heldKey, event.timestamp - heldKey.since > Self.longPress { freeze() }
            heldKey = nil
            return true
        }
        guard event.modifierFlags.isDisjoint(with: [.command, .control, .option]) else { return false }
        guard !event.isARepeat else { return true }
        if freezesScreen {
            heldKey = (event.keyCode, event.timestamp)
            unfreeze()
        } else {
            freeze()
        }
        return true
    }

    /// What a click can take on the still, front to back.
    private var pickableWindows: [OpenMenus.Window]? {
        // Icons first: some panels reach up over their icon's edge.
        let icons = openGroups.map(\.target).filter { $0.layer != 0 }
        return openWindows.map { windows in icons + windows.filter { $0.layer == 0 || openPanels.contains($0) } }
    }

    /// A display's still, at its pixel size.
    private static func still(of screen: NSScreen, engine: CaptureEngine) async -> FrozenScreen? {
        let frame = screen.frame
        guard let image = await engine.captureRectToImage(frame, on: screen, purpose: "selection still") else { return nil }
        var rect = NSRect(origin: .zero, size: frame.size)
        guard let cgImage = image.cgImage(forProposedRect: &rect, context: nil, hints: nil) else { return nil }
        return FrozenScreen(image: cgImage, screenFrame: frame)
    }

    /// The loupe's pixels, and with the screen frozen what the display
    /// shows from now on. Before the overlays are up it waits for them.
    private func stillArrived(_ still: FrozenScreen?, at index: Int) {
        guard !isOver, stills.indices.contains(index) else { return }
        stills[index] = still
        guard overlays.indices.contains(index) else { return }
        overlays[index].updateFrozenImage(still?.image, freezes: freezesScreen)
    }

    private func showOverlays(on screens: [NSScreen]) {
        let pickable = pickableWindows
        for (index, screen) in screens.enumerated() {
            let still = stills.indices.contains(index) ? stills[index] : nil
            let overlay = SelectionOverlayWindow(screen: screen, mode: mode, frozenImage: still?.image, freezes: freezesScreen, openWindows: pickable, openGroups: openGroups)
            overlay.selectionHandler = { [weak self] rect, windowID in
                guard let self else { return }
                let group = self.openGroups.first { $0.target.id == windowID }
                self.selectedPanelShot = group.map { self.shot(of: $0, on: index) } ?? windowID.flatMap { self.panelShots[$0] ?? self.windowShots[$0].flatMap(CaptureEngine.withWindowShadow) }
                // With no picture of its own, what has closed or changed by now
                // is cut from the still, not captured by its ID.
                let isGone = group != nil || (self.openPanels + self.changingWindows).contains { $0.id == windowID }
                self.selectedWindowID = isGone && self.selectedPanelShot == nil ? nil : windowID
                self.finish(rect: rect, screen: screen, index: index)
            }
            overlay.cancelHandler = { [weak self] in self?.cancel() }
            // A plain click cancels, unless a selection is being adjusted on
            // another display: that one stays, like a click beside it would.
            overlay.clickHandler = { [weak self, weak overlay] in
                guard let self else { return }
                guard let adjusting = self.overlays.first(where: { $0 !== overlay && $0.hasAdjustableSelection }) else {
                    return self.cancel()
                }
                adjusting.makeKeyAndOrderFront(nil)
                adjusting.makeFirstResponder(adjusting.selectionView)
            }
            // One selection at a time: starting one on this display drops an
            // adjustable selection left on another.
            overlay.selectionBeganHandler = { [weak self, weak overlay] in
                self?.overlays.filter { $0 !== overlay }.forEach { $0.resetSelection() }
            }
            overlay.show()
            if freezesScreen { overlay.displayIfNeeded() }
            overlays.append(overlay)
        }
        // The stills are on screen before Shotnix takes the foreground, which
        // closes an open menu or panel: it would blink out and back otherwise.
        // Live, there's nothing to hide, and it holds the crosshair back.
        if freezesScreen { CATransaction.flush() }

        NSApp.ensureForegroundCapable()
        focusFirstOverlay()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
            self?.focusFirstOverlay()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            self?.focusFirstOverlay()
        }

        // Mission Control, a Space switch or ⌘Tab hands the keyboard to another
        // app with the overlays still up: only a hot key hears Esc then.
        escapeHotKey = TemporaryHotKey(keyCode: UInt32(kVK_Escape)) { [weak self] in self?.cancel() }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { [weak self] event in
            // A monitor that outlives its selection must never eat Esc.
            guard let self else { return event }
            if self.freezeKey(event) { return nil }
            if event.type == .keyDown, event.keyCode == 53 { self.cancel(); return nil }
            return event
        }

        showFreezeState()

        // The user can still go to a window the still doesn't show.
        if mode == .window {
            liveObservers = [
                (NSWorkspace.shared.notificationCenter, NSWorkspace.activeSpaceDidChangeNotification),
                (NotificationCenter.default, NSApplication.didResignActiveNotification),
            ].map { center, name in
                (center, center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.unfreeze() }
                })
            }
        }
        // Whoever has the keyboard now hears F let go.
        liveObservers.append((NotificationCenter.default, NotificationCenter.default.addObserver(
            forName: NSApplication.didResignActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.heldKey = nil }
        }))

        NSCursor.crosshair.push()
        // push() alone can be overridden by the cursor rect that was active
        // under the mouse when the overlay appeared; set() applies it NOW.
        NSCursor.crosshair.set()
    }

    /// The pictures of a group's parts put together as they were on screen,
    /// clear around them. Nil when one is missing.
    private func shot(of group: OpenMenus.Group, on index: Int) -> NSImage? {
        var pictures: [(image: CGImage, frame: CGRect)] = []
        for part in group.parts {
            let bounds = ScreenCoordinates.appKitRect(fromCG: part.bounds)
            if let shot = panelShots[part.id] {
                guard let image = shot.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
                // Larger than the window when its shadow is around it.
                pictures.append((image, bounds.insetBy(dx: (bounds.width - shot.size.width) / 2, dy: (bounds.height - shot.size.height) / 2)))
            } else {
                // An icon without a picture of its own comes with the menu bar
                // behind it.
                guard part.layer != 0, !openPanels.contains(part), let image = stills[index]?.cut(bounds)?.image else { return nil }
                pictures.append((image, bounds))
            }
        }
        return CaptureEngine.composite(pictures)
    }

    private func focusFirstOverlay() {
        guard !overlays.isEmpty, let first = overlays.first else { return }
        guard first.isVisible else { return }
        // A selection being adjusted on another display keeps the keyboard.
        guard !overlays.contains(where: { $0.isKeyWindow && $0 !== first }) else { return }
        NSApp.activate(ignoringOtherApps: true)
        first.makeKeyAndOrderFront(nil)
        first.makeMain()
        first.makeFirstResponder(first.selectionView)
    }

    private func finish(rect: CGRect, screen: NSScreen, index: Int) {
        // Only a display that is showing its still is captured from it.
        if freezesScreen, overlays.indices.contains(index), overlays[index].showsFrozenScreen, stills.indices.contains(index) {
            selectedFrozenScreen = stills[index]
        }
        NSCursor.pop()
        tearDown(more: leadsToAnotherWindow)
        if #available(macOS 14.0, *) {
            // SCK captures exclude Shotnix's own windows, so there's no need
            // to wait for the dimming overlay to leave the compositor —
            // fire on the next runloop tick and shave ~80ms off the shutter.
            // Local copy: the completion releases self (engine drops its ref).
            let completion = completion
            DispatchQueue.main.async { completion(rect, screen) }
        } else {
            // The CGWindowList fallback would catch the overlay — give the
            // orderOut a beat to land before capturing.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak self] in
                self?.completion(rect, screen)
            }
        }
    }

    func cancel() {
        // Only a selection that got as far as its overlays pushed a cursor.
        if !overlays.isEmpty { NSCursor.pop() }
        tearDown(more: false)
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        completion(nil, screen)
    }

    private func tearDown(more: Bool) {
        isOver = true
        if let heldKey { Self.swallow(heldKey.code) }
        heldKey = nil
        escapeHotKey?.unregister()
        escapeHotKey = nil
        if let m = keyMonitor { NSEvent.removeMonitor(m); keyMonitor = nil }
        liveObservers.forEach { $0.removeObserver($1) }
        liveObservers = []
        // Before the overlays go: with them gone and Shotnix still the
        // active app, macOS would bring an editor left open in the
        // background in front of what's being captured.
        CaptureFocus.windowWillClose(more: more)
        overlays.forEach { $0.orderOut(nil) }
        overlays.removeAll()
        stills.removeAll()
        panelShots.removeAll()
        windowShots.removeAll()
        // Restore background-only policy
        NSApp.restoreBackgroundOnlyActivationPolicyIfNeeded()
    }
}

/// Waits for every display's still, or for a deadline.
@MainActor
final class StillArrivals {
    private var outstanding: Int
    private var continuation: CheckedContinuation<Void, Never>?

    init(expected: Int) {
        outstanding = expected
    }

    func oneArrived() {
        outstanding -= 1
        if outstanding <= 0 { resume() }
    }

    func wait(atMost seconds: TimeInterval) async {
        guard outstanding > 0 else { return }
        await withCheckedContinuation { continuation in
            self.continuation = continuation
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: UInt64(max(0, seconds) * 1_000_000_000))
                self.resume()
            }
        }
    }

    private func resume() {
        continuation?.resume()
        continuation = nil
    }
}

// MARK: – Overlay NSWindow

@MainActor
final class SelectionOverlayWindow: NSWindow {

    var selectionHandler: ((CGRect, CGWindowID?) -> Void)?
    var cancelHandler: (() -> Void)?
    var clickHandler: (() -> Void)?
    var selectionBeganHandler: (() -> Void)?

    var hasAdjustableSelection: Bool { overlayView.stage == .adjusting }

    /// Draws the selection and takes its keys.
    var selectionView: NSView { overlayView }
    /// Whether this display is showing its still instead of the live screen.
    var showsFrozenScreen: Bool { !backdrop.isHidden }

    let overlayView: SelectionOverlayView
    /// The display's still, under the selection, when the screen is frozen.
    private let backdrop = NSView()
    private let targetScreen: NSScreen
    private let mode: SelectionMode

    init(screen: NSScreen, mode: SelectionMode, frozenImage: CGImage?, freezes: Bool, openWindows: [OpenMenus.Window]?, openGroups: [OpenMenus.Group]) {
        self.targetScreen = screen
        self.mode = mode
        self.overlayView = SelectionOverlayView(mode: mode, frozenImage: frozenImage, openWindows: openWindows, openGroups: openGroups)
        super.init(
            contentRect: screen.frame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        staysDark()
        isOpaque = false
        backgroundColor = .clear
        level = .screenSaver
        ignoresMouseEvents = false
        acceptsMouseMovedEvents = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let container = NSView(frame: NSRect(origin: .zero, size: screen.frame.size))
        container.wantsLayer = true
        backdrop.frame = container.bounds
        backdrop.autoresizingMask = [.width, .height]
        backdrop.wantsLayer = true
        // The still is the display's own pixels: it fills the display one for one.
        backdrop.layer?.contentsGravity = .resize
        backdrop.isHidden = true
        container.addSubview(backdrop)
        overlayView.frame = container.bounds
        overlayView.autoresizingMask = [.width, .height]
        container.addSubview(overlayView)
        contentView = container
        showBackdrop(frozenImage, freezes: freezes)
        overlayView.selectionHandler = { [weak self] rect, windowID in self?.selectionHandler?(rect, windowID) }
        overlayView.cancelHandler   = { [weak self] in self?.cancelHandler?() }
        overlayView.clickHandler    = { [weak self] in self?.clickHandler?() }
        overlayView.selectionBeganHandler = { [weak self] in self?.selectionBeganHandler?() }
    }
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    func show() {
        orderFrontRegardless()
        // Feedback must not wait for the first mouse move: draw the crosshair
        // (or window highlight) at the CURRENT cursor position right away, and
        // register a cursor rect so the pointer becomes a crosshair while the
        // mouse is still stationary.
        overlayView.primeInitialMouseState()
        invalidateCursorRects(for: overlayView)
    }

    /// The loupe's pixel source arrives asynchronously after the overlay is
    /// already on screen — swap it in and repaint if the loupe is visible.
    /// With `freezes`, the display shows the still from now on.
    func updateFrozenImage(_ image: CGImage?, freezes: Bool) {
        overlayView.updateFrozenImage(image)
        showBackdrop(image, freezes: freezes)
    }

    private func showBackdrop(_ image: CGImage?, freezes: Bool) {
        guard freezes, let image else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        backdrop.layer?.contents = image
        backdrop.isHidden = false
        CATransaction.commit()
    }

    func showLiveScreen() {
        backdrop.isHidden = true
        backdrop.layer?.contents = nil
        overlayView.updateFrozenImage(nil)
        overlayView.pick(from: nil, [])
    }

    func resetSelection() {
        overlayView.resetSelection()
    }
}

// MARK: – Overlay NSView

/// Drag to select. By default the capture happens on release; with
/// "Capture immediately after selecting" off — or ⇧ held as the mouse is
/// released, which flips the setting for one capture — the selection stays
/// on screen to adjust: drag edges and corners, drag inside to move, arrow
/// keys nudge (⇧ ×10), Return or the Capture button captures, Esc cancels.
@MainActor
final class SelectionOverlayView: NSView {

    enum Handle: CaseIterable {
        case topLeft, top, topRight, right, bottomRight, bottom, bottomLeft, left
    }

    enum Stage: Equatable {
        case idle
        case drawing
        case adjusting
        case resizing(Handle)
        case moving
    }

    var selectionHandler: ((CGRect, CGWindowID?) -> Void)?
    var cancelHandler:    (() -> Void)?
    /// A plain click (no drag) with no selection here to keep.
    var clickHandler:     (() -> Void)?
    /// A new selection is being drawn — once it's more than a click.
    var selectionBeganHandler: (() -> Void)?
    private var announcedSelection = false

    /// Capture on release, or keep the selection adjustable (see type docs).
    var captureImmediately = Settings.captureImmediatelyAfterSelecting

    private let mode: SelectionMode
    private(set) var stage: Stage = .idle
    private var startPoint: NSPoint?
    private(set) var currentRect: NSRect = .zero

    // For area mode: track mouse position for crosshair before drag starts
    private var mousePosition: NSPoint?

    // For window mode
    private var highlightedWindowRect: NSRect?
    private var highlightedWindowID: CGWindowID?
    private var trackingArea: NSTrackingArea?
    private var cachedWindows: [(rect: NSRect, windowID: CGWindowID)] = []
    private var lastWindowListRefresh: TimeInterval = 0
    /// The windows to pick from on the still, when the screen is frozen (window mode).
    private var openWindows: [OpenMenus.Window]?
    private var openGroups: [OpenMenus.Group]

    // Space-drag: holding space while dragging moves the selection instead of
    // resizing it (matches the native macOS screenshot behavior).
    private var isSpaceDown = false
    private var lastDragPoint: NSPoint?

    // Adjusting: the rect when a handle/move drag began, and where the
    // pointer grabbed it.
    private var dragStartRect: NSRect = .zero
    private var dragStartPoint: NSPoint = .zero
    /// The selection a click outside it was about to replace — restored when
    /// that click turns out to be a plain click, not a new drag.
    private var replacedSelection: NSRect?

    /// ⇧ still held from the capture shortcut (⌘⇧4…) doesn't count as the
    /// adjust modifier until it has been released once.
    var shiftHeldSinceStart = false

    /// Only the display with the pointer shows the hint line.
    private var showsHint = false
    enum FreezeState { case frozen, live, liveWhileHeld }

    /// Shown over the hint. Nil when F does nothing.
    var freezeState: FreezeState? {
        willSet { setNeedsDisplay(hintArea()) }
        didSet {
            updateAccessibilityHelp()
            setNeedsDisplay(hintArea())
        }
    }
    private var isPointingAtCancel = false

    private var frozenImage: CGImage?

    static let minimumSize: CGFloat = 5
    private static let handleSize: CGFloat = 9
    private static let handleHitRadius: CGFloat = 10

    init(mode: SelectionMode, frozenImage: CGImage?, openWindows: [OpenMenus.Window]? = nil, openGroups: [OpenMenus.Group] = []) {
        self.mode = mode
        self.openWindows = openWindows
        self.openGroups = openGroups
        self.frozenImage = frozenImage
        super.init(frame: .zero)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        updateTrackingArea()
        setAccessibilityElement(true)
        setAccessibilityRole(.layoutArea)
        setAccessibilityLabel(mode == .window ? L("Window capture") : L("Screenshot selection"))
        updateAccessibilityHelp()
    }
    required init?(coder: NSCoder) { fatalError() }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        updateTrackingArea()
    }

    func updateFrozenImage(_ image: CGImage?) {
        frozenImage = image
        // Loupe pixels just became available — paint it at the current cursor.
        if let position = mousePosition {
            invalidateCursorArtifacts(at: position)
        }
    }

    /// Drops any selection on this display (another display started one).
    func resetSelection() {
        guard stage != .idle || !currentRect.isEmpty else { return }
        stage = .idle
        currentRect = .zero
        startPoint = nil
        replacedSelection = nil
        window?.invalidateCursorRects(for: self)
        setNeedsDisplay(bounds)
    }

    /// AppKit keeps the pointer a crosshair over the overlay even while the
    /// mouse hasn't moved yet — a pushed NSCursor alone gets overridden by
    /// whatever cursor rect was active when the overlay appeared.
    override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(bounds, cursor: .crosshair)
        if mode == .window { addCursorRect(cancelButtonRect(), cursor: .pointingHand) }
        guard stage == .adjusting else { return }
        addCursorRect(currentRect, cursor: .openHand)
        for handle in Handle.allCases {
            addCursorRect(handleHitRect(handle, in: currentRect), cursor: Self.cursor(for: handle))
        }
        addCursorRect(confirmButtonRect(for: currentRect), cursor: .pointingHand)
    }

    /// Renders feedback for the mouse's CURRENT position the moment the
    /// overlay appears. Testers pressed the hotkey, saw nothing change, and
    /// assumed capture hadn't started — the crosshair and window highlight
    /// only initialized from mouse-MOVE events.
    func primeInitialMouseState() {
        shiftHeldSinceStart = NSEvent.modifierFlags.contains(.shift)
        guard let window else { return }
        let screenPoint = NSEvent.mouseLocation
        // Overlays exist per display; only the one under the mouse paints.
        guard window.frame.contains(screenPoint) else { return }
        let viewPoint = window.convertPoint(fromScreen: screenPoint)
        showsHint = true
        setNeedsDisplay(hintArea())

        if mode == .area {
            mousePosition = viewPoint
            invalidateCursorArtifacts(at: viewPoint)
        } else {
            pointAtWindow(under: viewPoint)
        }
    }

    private func updateTrackingArea() {
        if let old = trackingArea { removeTrackingArea(old) }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.activeAlways, .mouseMoved, .mouseEnteredAndExited],
            owner: self
        )
        addTrackingArea(area)
        trackingArea = area
    }

    // MARK: – Drawing

    override func draw(_ dirtyRect: NSRect) {
        if mode == .window {
            // Window mode: dimmed background with cut-out for highlighted window
            NSColor.black.withAlphaComponent(0.4).setFill()
            NSBezierPath.fill(bounds)
            if let winRect = highlightedWindowRect {
                NSColor.clear.setFill()
                let path = NSBezierPath(rect: winRect)
                path.fill()
                NSColor.systemBlue.setStroke()
                if let group = openGroups.first(where: { $0.target.id == highlightedWindowID }), let context = NSGraphicsContext.current?.cgContext {
                    // Around the parts, not what's beside them.
                    let outline = group.parts.map { CGPath(rect: viewRect(of: $0), transform: nil) }
                    context.addPath(outline.dropFirst().reduce(outline[0]) { $0.union($1) })
                    context.setLineWidth(2)
                    context.strokePath()
                } else {
                    path.lineWidth = 2
                    path.stroke()
                }
            }
        } else if stage != .idle && !currentRect.isEmpty {
            // Area mode, selecting: dim outside selection, clear inside
            let outer = NSBezierPath(rect: bounds)
            let inner = NSBezierPath(rect: currentRect)
            outer.append(inner)
            outer.windingRule = .evenOdd
            NSColor.black.withAlphaComponent(0.3).setFill()
            outer.fill()

            // Blue selection border
            NSColor.systemBlue.setStroke()
            let border = NSBezierPath(rect: currentRect)
            border.lineWidth = 1.5
            border.stroke()

            // Subtle rule-of-thirds grid for premium framing
            if currentRect.width > 50 && currentRect.height > 50 {
                NSColor.white.withAlphaComponent(0.25).setStroke()
                let grid = NSBezierPath()
                let w3 = currentRect.width / 3
                let h3 = currentRect.height / 3
                grid.move(to: NSPoint(x: currentRect.minX + w3, y: currentRect.minY))
                grid.line(to: NSPoint(x: currentRect.minX + w3, y: currentRect.maxY))
                grid.move(to: NSPoint(x: currentRect.minX + w3 * 2, y: currentRect.minY))
                grid.line(to: NSPoint(x: currentRect.minX + w3 * 2, y: currentRect.maxY))
                grid.move(to: NSPoint(x: currentRect.minX, y: currentRect.minY + h3))
                grid.line(to: NSPoint(x: currentRect.maxX, y: currentRect.minY + h3))
                grid.move(to: NSPoint(x: currentRect.minX, y: currentRect.minY + h3 * 2))
                grid.line(to: NSPoint(x: currentRect.maxX, y: currentRect.minY + h3 * 2))
                grid.lineWidth = 1.0
                grid.stroke()
            }

            if stage == .drawing {
                drawCornerHandles(for: currentRect)
            } else {
                drawResizeHandles(for: currentRect)
                drawConfirmButton(for: currentRect)
            }
            drawDimensionLabel(near: currentRect)
            // No loupe while drawing: dimension label + corner handles are
            // the more useful feedback while the rect is being sized. While
            // an edge is dragged, the loupe helps land it on the right pixel.
            if case .resizing = stage, let position = mousePosition {
                drawMagnifierLoupe(at: position)
            }
        } else if mode == .area {
            // Area mode, pre-drag: near-invisible tint so macOS hit-tests this
            // region and delivers mouseDown. Fully clear windows pass clicks through.
            NSColor.black.withAlphaComponent(0.001).setFill()
            NSBezierPath.fill(bounds)
            if let pos = mousePosition {
                drawCrosshair(at: pos)
                drawCoordinateLabel(at: pos)
                drawMagnifierLoupe(at: pos)
            }
        }
        if showsHint {
            drawHint()
        }
    }

    // MARK: – Hint line

    /// Says what a release will do — and how to get the other behavior.
    var hintText: String {
        if mode == .window {
            return L("Click a window to capture it  ·  Esc cancels")
        }
        switch stage {
        case .adjusting, .resizing, .moving:
            return L("Drag edges or corners to resize  ·  Arrow keys nudge (⇧ ×10)  ·  Return captures  ·  Esc cancels")
        case .idle, .drawing:
            return captureImmediately
                ? L("Drag to capture  ·  Hold ⇧ as you let go to adjust first  ·  Space moves  ·  Esc cancels")
                : L("Drag to select, then adjust  ·  Hold ⇧ as you let go to capture right away  ·  Esc cancels")
        }
    }

    /// Hidden since the pointer left this display.
    func showHint() {
        guard !showsHint else { return }
        showsHint = true
        setNeedsDisplay(hintArea())
    }

    private func updateAccessibilityHelp() {
        setAccessibilityHelp([hintText, freezeText].compactMap { $0 }.joined(separator: ". "))
    }

    var freezeText: String? {
        switch freezeState {
        case .frozen: L("Screen frozen  ·  Tap or hold F to let it run")
        case .live: L("Screen live  ·  Press F to freeze it again")
        case .liveWhileHeld: L("Screen live  ·  Let go of F to freeze it")
        case nil: nil
        }
    }

    private static let hintFill = NSColor.black.withAlphaComponent(0.72)
    private static let hintAttributes: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: 12, weight: .medium),
        .foregroundColor: NSColor.white.withAlphaComponent(0.92),
    ]

    /// Bottom center, or top center when the pointer or selection is near it.
    private func hintRect() -> NSRect {
        let size = (hintText as NSString).size(withAttributes: Self.hintAttributes)
        let height = ceil(size.height) + 14
        let width = ceil(size.width) + 28 + (mode == .window ? height - 8 : 0)
        let bottom = NSRect(x: (bounds.midX - width / 2).rounded(), y: bounds.minY + 36, width: width, height: height)
        let avoid = bottom.insetBy(dx: -24, dy: -60)
        let crowded = (mousePosition.map { avoid.contains($0) } ?? false)
            || (stage != .idle && currentRect.intersects(avoid))
        guard crowded else { return bottom }
        return NSRect(x: bottom.minX, y: bounds.maxY - 64 - height, width: width, height: height)
    }

    /// Beside the hint, away from the screen's edge.
    private func freezeRect() -> NSRect? {
        guard let freezeText else { return nil }
        let hint = hintRect(), width = ceil((freezeText as NSString).size(withAttributes: Self.hintAttributes).width) + 28
        let y = hint.midY < bounds.midY ? hint.maxY + 8 : hint.minY - 8 - hint.height
        return NSRect(x: (bounds.midX - width / 2).rounded(), y: y, width: width, height: hint.height)
    }

    private func hintArea() -> NSRect {
        hintRect().union(freezeRect() ?? .null)
    }

    /// The X at the end of the hint in window mode, where any other click
    /// captures. An area selection already cancels with a plain click.
    func cancelButtonRect() -> NSRect {
        let hint = hintRect()
        return NSRect(x: hint.maxX - hint.height, y: hint.minY, width: hint.height, height: hint.height)
    }

    private func drawCancelButton() {
        let circle = cancelButtonRect().insetBy(dx: 5, dy: 5)
        NSColor.white.withAlphaComponent(isPointingAtCancel ? 0.38 : 0.18).setFill()
        NSBezierPath(ovalIn: circle).fill()
        let mark = circle.insetBy(dx: circle.width * 0.33, dy: circle.height * 0.33)
        let cross = NSBezierPath()
        cross.move(to: NSPoint(x: mark.minX, y: mark.minY))
        cross.line(to: NSPoint(x: mark.maxX, y: mark.maxY))
        cross.move(to: NSPoint(x: mark.minX, y: mark.maxY))
        cross.line(to: NSPoint(x: mark.maxX, y: mark.minY))
        cross.lineWidth = 1.5
        cross.lineCapStyle = .round
        NSColor.white.withAlphaComponent(0.92).setStroke()
        cross.stroke()
    }

    private func drawHint() {
        drawPill(hintText, in: hintRect(), textX: mode == .window ? hintRect().minX + 14 : nil)
        if mode == .window { drawCancelButton() }
        // Live, nothing else on screen says Shotnix is still waiting.
        if let freezeText, let rect = freezeRect() { drawPill(freezeText, in: rect, fill: freezeState == .frozen ? Self.hintFill : .systemBlue) }
    }

    /// The text is centered without `textX`.
    private func drawPill(_ text: String, in rect: NSRect, textX: CGFloat? = nil, fill: NSColor = hintFill) {
        fill.setFill()
        NSBezierPath(roundedRect: rect, xRadius: rect.height / 2, yRadius: rect.height / 2).fill()
        let size = (text as NSString).size(withAttributes: Self.hintAttributes)
        (text as NSString).draw(at: NSPoint(x: textX ?? rect.midX - size.width / 2, y: rect.midY - size.height / 2), withAttributes: Self.hintAttributes)
    }

    // MARK: – Magnifier Loupe

    private func drawMagnifierLoupe(at point: NSPoint) {
        guard let window = window, let frozenImage = frozenImage else { return }

        // Convert cursor point to the AppKit screen coordinate space
        let screenPoint = window.convertToScreen(NSRect(origin: point, size: .zero)).origin

        // The frozen image covers only THIS screen, so sample in screen-local
        // coordinates — subtract the screen's global origin (nonzero on
        // secondary displays).
        let screenFrame = window.screen?.frame ?? NSRect(origin: .zero, size: bounds.size)
        guard screenFrame.width > 0, screenFrame.height > 0 else { return }
        let localX = screenPoint.x - screenFrame.origin.x
        let localY = screenPoint.y - screenFrame.origin.y

        // The frozen image is at the display's pixel resolution (2x on Retina,
        // 1x on non-Retina panels). Derive the true pixel-per-point scale from
        // the image itself instead of assuming a backing factor.
        let scaleX = CGFloat(frozenImage.width) / screenFrame.width
        let scaleY = CGFloat(frozenImage.height) / screenFrame.height

        // Capture region: 24x24 device pixels around cursor, so the loupe's
        // per-pixel magnification (and the pixel grid) is identical on Retina
        // and non-Retina displays.
        let captureSize: CGFloat = 24

        // Use the frozen screen image to get pixels instantly!
        // The frozenImage is top-left origin (CoreGraphics standard); localY is
        // AppKit bottom-left, so invert within the screen, then scale to pixels.
        let pixelX = localX * scaleX
        let pixelY = (screenFrame.height - localY) * scaleY

        let captureRect = CGRect(
            x: pixelX - captureSize / 2,
            y: pixelY - captureSize / 2,
            width: captureSize,
            height: captureSize
        )

        guard let cgImage = frozenImage.cropping(to: captureRect) else { return }
        let loupeSize: CGFloat = 120
        let offset: CGFloat = 20

        // Position: offset from cursor, flip to other side near edges
        var loupeX = point.x + offset
        var loupeY = point.y + offset
        if loupeX + loupeSize > bounds.maxX - 10 {
            loupeX = point.x - offset - loupeSize
        }
        if loupeY + loupeSize > bounds.maxY - 10 {
            loupeY = point.y - offset - loupeSize
        }

        let loupeRect = NSRect(x: loupeX, y: loupeY, width: loupeSize, height: loupeSize)

        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.saveGState()

        // Clip to circle
        let clipPath = CGPath(ellipseIn: loupeRect, transform: nil)
        ctx.addPath(clipPath)
        ctx.clip()

        // Dark background behind the magnified pixels
        ctx.setFillColor(NSColor.black.withAlphaComponent(0.85).cgColor)
        ctx.fill(loupeRect)

        // Draw magnified image with nearest-neighbor interpolation for crisp pixels
        ctx.interpolationQuality = .none
        ctx.draw(cgImage, in: loupeRect)

        // Pixel grid overlay — one cell per device pixel in the crop
        let pixelColumns = max(cgImage.width, 1)
        let pixelSize = loupeSize / CGFloat(pixelColumns)
        if pixelSize > 4 {
            ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.1).cgColor)
            ctx.setLineWidth(0.5)
            for i in 0...pixelColumns {
                let x = loupeRect.minX + CGFloat(i) * pixelSize
                ctx.move(to: CGPoint(x: x, y: loupeRect.minY))
                ctx.addLine(to: CGPoint(x: x, y: loupeRect.maxY))
                let y = loupeRect.minY + CGFloat(i) * pixelSize
                ctx.move(to: CGPoint(x: loupeRect.minX, y: y))
                ctx.addLine(to: CGPoint(x: loupeRect.maxX, y: y))
            }
            ctx.strokePath()
        }

        // Center crosshair
        let cx = loupeRect.midX, cy = loupeRect.midY
        ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.8).cgColor)
        ctx.setLineWidth(1.0)
        ctx.move(to: CGPoint(x: cx - 6, y: cy))
        ctx.addLine(to: CGPoint(x: cx + 6, y: cy))
        ctx.move(to: CGPoint(x: cx, y: cy - 6))
        ctx.addLine(to: CGPoint(x: cx, y: cy + 6))
        ctx.strokePath()

        ctx.restoreGState()

        // Circular border (drawn outside the clip)
        let borderPath = NSBezierPath(ovalIn: loupeRect.insetBy(dx: 0.75, dy: 0.75))
        NSColor.white.withAlphaComponent(0.4).setStroke()
        borderPath.lineWidth = 1.5
        borderPath.stroke()

        // Shadow ring for depth
        let shadowPath = NSBezierPath(ovalIn: loupeRect.insetBy(dx: -1, dy: -1))
        NSColor.black.withAlphaComponent(0.3).setStroke()
        shadowPath.lineWidth = 2.0
        shadowPath.stroke()

        // Pixel color hex label below the loupe
        drawColorLabel(for: cgImage, below: loupeRect)
    }

    private func drawColorLabel(for image: CGImage, below loupeRect: NSRect) {
        // Sample the center pixel of the captured image
        let w = image.width, h = image.height
        guard w > 0, h > 0 else { return }
        let centerX = w / 2, centerY = h / 2

        guard let dataProvider = image.dataProvider,
              let data = dataProvider.data,
              let ptr = CFDataGetBytePtr(data) else { return }

        let bytesPerRow = image.bytesPerRow
        let bytesPerPixel = image.bitsPerPixel / 8
        guard bytesPerPixel >= 3 else { return }

        let offset = centerY * bytesPerRow + centerX * bytesPerPixel
        guard offset + bytesPerPixel <= CFDataGetLength(data) else { return }

        // Component order depends on BOTH alpha placement and byte order:
        // SCK frames are typically BGRA (alpha-first, 32-bit little-endian),
        // CGWindowList captures can be ARGB (alpha-first, big-endian).
        let alphaInfo = image.alphaInfo
        let byteOrder = image.bitmapInfo.intersection(.byteOrderMask)
        let alphaFirst = alphaInfo == .premultipliedFirst || alphaInfo == .first
            || alphaInfo == .noneSkipFirst
        let r: UInt8, g: UInt8, b: UInt8
        if bytesPerPixel >= 4 {
            if byteOrder == .byteOrder32Little {
                if alphaFirst {
                    // ARGB read little-endian → BGRA in memory
                    b = ptr[offset]
                    g = ptr[offset + 1]
                    r = ptr[offset + 2]
                } else {
                    // RGBA read little-endian → ABGR in memory
                    b = ptr[offset + 1]
                    g = ptr[offset + 2]
                    r = ptr[offset + 3]
                }
            } else {
                if alphaFirst {
                    // ARGB in memory (big-endian / host default)
                    r = ptr[offset + 1]
                    g = ptr[offset + 2]
                    b = ptr[offset + 3]
                } else {
                    // RGBA in memory
                    r = ptr[offset]
                    g = ptr[offset + 1]
                    b = ptr[offset + 2]
                }
            }
        } else {
            // 24-bit RGB, no alpha channel
            r = ptr[offset]
            g = ptr[offset + 1]
            b = ptr[offset + 2]
        }

        let hex = String(format: "#%02X%02X%02X", r, g, b)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedSystemFont(ofSize: 10, weight: .medium),
            .foregroundColor: NSColor.white
        ]
        let str = NSAttributedString(string: hex, attributes: attrs)
        let size = str.size()
        let pillX = loupeRect.midX - (size.width + 12) / 2
        let pillY = loupeRect.minY - size.height - 10
        let pillRect = NSRect(x: pillX, y: pillY, width: size.width + 12, height: size.height + 6)

        NSColor.black.withAlphaComponent(0.75).setFill()
        NSBezierPath(roundedRect: pillRect, xRadius: 4, yRadius: 4).fill()
        str.draw(at: NSPoint(x: pillX + 6, y: pillY + 3))
    }

    // MARK: – Corner Handles

    private func drawCornerHandles(for rect: NSRect) {
        let handleLen: CGFloat = 8
        let handleWidth: CGFloat = 2.5
        NSColor.white.setStroke()

        let corners: [(NSPoint, [(CGFloat, CGFloat)])] = [
            (NSPoint(x: rect.minX, y: rect.minY), [(0, handleLen), (handleLen, 0)]),
            (NSPoint(x: rect.maxX, y: rect.minY), [(0, handleLen), (-handleLen, 0)]),
            (NSPoint(x: rect.minX, y: rect.maxY), [(0, -handleLen), (handleLen, 0)]),
            (NSPoint(x: rect.maxX, y: rect.maxY), [(0, -handleLen), (-handleLen, 0)]),
        ]

        for (origin, offsets) in corners {
            let path = NSBezierPath()
            path.lineWidth = handleWidth
            path.lineCapStyle = .round
            for (dx, dy) in offsets {
                path.move(to: origin)
                path.line(to: NSPoint(x: origin.x + dx, y: origin.y + dy))
            }
            path.stroke()
        }
    }

    /// Adjust stage: eight grabbable square handles.
    private func drawResizeHandles(for rect: NSRect) {
        for handle in Handle.allCases {
            let center = handleCenter(handle, in: rect)
            let size = Self.handleSize
            let square = NSRect(x: center.x - size / 2, y: center.y - size / 2, width: size, height: size)
            NSColor.black.withAlphaComponent(0.35).setFill()
            NSBezierPath(roundedRect: square.insetBy(dx: -1, dy: -1), xRadius: 2.5, yRadius: 2.5).fill()
            NSColor.white.setFill()
            NSBezierPath(roundedRect: square, xRadius: 2, yRadius: 2).fill()
            NSColor.systemBlue.setStroke()
            let outline = NSBezierPath(roundedRect: square, xRadius: 2, yRadius: 2)
            outline.lineWidth = 1
            outline.stroke()
        }
    }

    private static let confirmAttributes: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: 12.5, weight: .semibold),
        .foregroundColor: NSColor.white,
    ]
    /// Read each time: the language can change between selections (tests).
    private static var confirmTitle: String { L("Capture  ⏎") }

    /// Under the selection, or inside its bottom edge when there's no room.
    func confirmButtonRect(for rect: NSRect) -> NSRect {
        let size = (Self.confirmTitle as NSString).size(withAttributes: Self.confirmAttributes)
        let width = ceil(size.width) + 26
        let height: CGFloat = 28
        let x = min(max(rect.midX - width / 2, bounds.minX + 8), bounds.maxX - width - 8)
        var y = rect.minY - height - 10
        if y < bounds.minY + 8 {
            y = rect.minY + 10
        }
        return NSRect(x: x.rounded(), y: y.rounded(), width: width, height: height)
    }

    private func drawConfirmButton(for rect: NSRect) {
        let button = confirmButtonRect(for: rect)
        NSColor.controlAccentColor.setFill()
        NSBezierPath(roundedRect: button, xRadius: button.height / 2, yRadius: button.height / 2).fill()
        let size = (Self.confirmTitle as NSString).size(withAttributes: Self.confirmAttributes)
        (Self.confirmTitle as NSString).draw(
            at: NSPoint(x: button.midX - size.width / 2, y: button.midY - size.height / 2),
            withAttributes: Self.confirmAttributes
        )
    }

    // MARK: – Dimension Label

    private func drawDimensionLabel(near rect: NSRect) {
        let label = String(format: "%.0f \u{00D7} %.0f", rect.width, rect.height)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedSystemFont(ofSize: 11, weight: .medium),
            .foregroundColor: NSColor.white
        ]
        let str = NSAttributedString(string: label, attributes: attrs)
        let size = str.size()
        var origin = NSPoint(x: rect.midX - size.width / 2, y: rect.maxY + 6)
        // At the top of the screen the label moves inside the selection.
        if origin.y + size.height + 3 > bounds.maxY {
            origin.y = rect.maxY - size.height - 9
        }
        let bg = NSRect(x: origin.x - 6, y: origin.y - 3, width: size.width + 12, height: size.height + 6)
        NSColor.black.withAlphaComponent(0.75).setFill()
        NSBezierPath(roundedRect: bg, xRadius: 4, yRadius: 4).fill()
        str.draw(at: origin)
    }

    private func drawCrosshair(at point: NSPoint) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }

        // Shadow line (dark, underneath) for contrast on light backgrounds
        ctx.setStrokeColor(NSColor.black.withAlphaComponent(0.4).cgColor)
        ctx.setLineWidth(1.5)
        ctx.beginPath()
        ctx.move(to: CGPoint(x: point.x, y: bounds.minY))
        ctx.addLine(to: CGPoint(x: point.x, y: bounds.maxY))
        ctx.move(to: CGPoint(x: bounds.minX, y: point.y))
        ctx.addLine(to: CGPoint(x: bounds.maxX, y: point.y))
        ctx.strokePath()

        // Primary line (white, on top)
        ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.7).cgColor)
        ctx.setLineWidth(0.5)
        ctx.beginPath()
        ctx.move(to: CGPoint(x: point.x, y: bounds.minY))
        ctx.addLine(to: CGPoint(x: point.x, y: bounds.maxY))
        ctx.move(to: CGPoint(x: bounds.minX, y: point.y))
        ctx.addLine(to: CGPoint(x: bounds.maxX, y: point.y))
        ctx.strokePath()
    }

    private func drawCoordinateLabel(at point: NSPoint) {
        guard let win = window else { return }
        // Convert view coordinates to screen coordinates for display
        let screenPoint = win.convertToScreen(NSRect(origin: point, size: .zero)).origin
        // Convert to top-left origin (Core Graphics) for user-facing display.
        // CG global coords are anchored to the primary display — use screens[0].
        let screenHeight = NSScreen.screens.first?.frame.height ?? 0
        let displayX = Int(screenPoint.x)
        let displayY = Int(screenHeight - screenPoint.y)

        let label = "\(displayX)\n\(displayY)"
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedSystemFont(ofSize: 11, weight: .medium),
            .foregroundColor: NSColor.white
        ]
        let str = NSAttributedString(string: label, attributes: attrs)
        let size = str.size()
        let padding: CGFloat = 6
        let offset: CGFloat = 15

        // Position label to bottom-right of cursor, clamped to view bounds
        var labelX = point.x + offset
        var labelY = point.y - offset - size.height - padding
        if labelX + size.width + padding * 2 > bounds.maxX {
            labelX = point.x - offset - size.width - padding * 2
        }
        if labelY < bounds.minY {
            labelY = point.y + offset
        }

        let bgRect = NSRect(x: labelX, y: labelY, width: size.width + padding * 2, height: size.height + padding)
        NSColor.black.withAlphaComponent(0.75).setFill()
        NSBezierPath(roundedRect: bgRect, xRadius: 4, yRadius: 4).fill()
        str.draw(at: NSPoint(x: labelX + padding, y: labelY + padding * 0.5))
    }

    // MARK: – Mouse Events

    override func mouseDown(with event: NSEvent) {
        // Only the key overlay hears ⇧ come up; on another display the first
        // click is where we learn the shortcut's ⇧ was let go.
        if !event.modifierFlags.contains(.shift) {
            shiftHeldSinceStart = false
        }
        if mode == .window, showsHint, cancelButtonRect().contains(event.locationInWindow) {
            cancelHandler?()
            return
        }
        // Safety net: if window isn't key (activation race on first capture),
        // force it now so the subsequent drag events are delivered here.
        if let win = window, !win.isKeyWindow {
            NSApp.activate(ignoringOtherApps: true)
            win.makeKeyAndOrderFront(nil)
            win.makeFirstResponder(self)
        }

        if mode == .window {
            // The windows changed and the pointer hasn't moved since.
            if highlightedWindowRect == nil { pointAtWindow(under: event.locationInWindow) }
            if let r = highlightedWindowRect {
                // Convert to global AppKit coordinates — view-local rects are
                // only correct on the primary display (screen origin 0,0).
                selectionHandler?(convertToScreen(r), highlightedWindowID)
            }
            return
        }

        let point = clamped(event.locationInWindow)
        showsHint = true
        if stage == .adjusting {
            if confirmButtonRect(for: currentRect).contains(point)
                || (event.clickCount == 2 && currentRect.contains(point)) {
                commitSelection()
                return
            }
            if let handle = handle(at: point) {
                beginAdjustDrag(.resizing(handle), at: point)
                return
            }
            if currentRect.contains(point) {
                beginAdjustDrag(.moving, at: point)
                return
            }
            // Outside: start over — unless this turns out to be a plain click.
            replacedSelection = currentRect
        } else {
            replacedSelection = nil
        }

        startPoint = point
        lastDragPoint = point
        stage = .drawing
        currentRect = .zero
        announcedSelection = false
        mousePosition = nil  // Hide crosshair once drag starts
        window?.invalidateCursorRects(for: self)
        setNeedsDisplay(bounds)
    }

    private func beginAdjustDrag(_ newStage: Stage, at point: NSPoint) {
        stage = newStage
        dragStartRect = currentRect
        dragStartPoint = point
        mousePosition = point
        if newStage == .moving { NSCursor.closedHand.set() }
    }

    override func mouseDragged(with event: NSEvent) {
        guard mode == .area else { return }
        // A drag never leaves this display: the other screen's pixels aren't
        // in this capture, and would come back black.
        let current = clamped(event.locationInWindow)
        let previousRect = currentRect
        switch stage {
        case .drawing:
            guard let start = startPoint else { return }
            if isSpaceDown, !currentRect.isEmpty, let last = lastDragPoint {
                // Space held: translate the whole selection by the cursor delta,
                // and shift the anchor with it so releasing space resumes resizing
                // from the moved rect.
                let moved = keptInBounds(currentRect.offsetBy(dx: current.x - last.x, dy: current.y - last.y))
                startPoint = NSPoint(x: start.x + moved.minX - currentRect.minX, y: start.y + moved.minY - currentRect.minY)
                currentRect = moved
            } else {
                currentRect = NSRect(
                    x: min(start.x, current.x),
                    y: min(start.y, current.y),
                    width: abs(current.x - start.x),
                    height: abs(current.y - start.y)
                )
            }
            lastDragPoint = current
            // Other displays drop their selections only for a real drag, not a click.
            if !announcedSelection, currentRect.width > 4, currentRect.height > 4 {
                announcedSelection = true
                selectionBeganHandler?()
            }
        case .resizing(let handle):
            // The edge moves with the pointer from where it was grabbed, so
            // grabbing a handle off-center doesn't make the edge jump.
            let grabbed = handleCenter(handle, in: dragStartRect)
            let target = NSPoint(x: grabbed.x + current.x - dragStartPoint.x, y: grabbed.y + current.y - dragStartPoint.y)
            currentRect = resized(dragStartRect, handle: handle, to: target)
            mousePosition = current
        case .moving:
            currentRect = keptInBounds(dragStartRect.offsetBy(dx: current.x - dragStartPoint.x, dy: current.y - dragStartPoint.y))
        case .idle, .adjusting:
            return
        }
        invalidateSelectionChange(from: previousRect, to: currentRect)
    }

    override func mouseUp(with event: NSEvent) {
        guard mode == .area else { return }
        switch stage {
        case .drawing:
            if currentRect.width > 4 && currentRect.height > 4 {
                if wantsAdjustStage(releasedWith: event.modifierFlags) {
                    enterAdjustStage()
                } else {
                    NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
                    selectionHandler?(convertToScreen(currentRect), nil)
                }
            } else if let previous = replacedSelection {
                // A plain click beside an adjustable selection keeps it.
                currentRect = previous
                enterAdjustStage()
            } else {
                // Tiny click / accidental tap — cancel cleanly; never leave overlay stuck
                clickHandler?()
            }
            replacedSelection = nil
        case .resizing, .moving:
            stage = .adjusting
            mousePosition = nil
            window?.invalidateCursorRects(for: self)
            updateAccessibilityValue(announce: false)
        case .idle, .adjusting:
            return
        }
        setNeedsDisplay(bounds)
    }

    /// Release with ⇧ flips "Capture immediately after selecting" for this one
    /// capture. ⇧ still held from the shortcut doesn't count.
    func wantsAdjustStage(releasedWith flags: NSEvent.ModifierFlags) -> Bool {
        let shiftFlip = flags.contains(.shift) && !shiftHeldSinceStart
        return captureImmediately == shiftFlip
    }

    private func enterAdjustStage() {
        stage = .adjusting
        currentRect = currentRect.integral.intersection(bounds)
        window?.invalidateCursorRects(for: self)
        updateAccessibilityHelp()
        updateAccessibilityValue(announce: true)
        setNeedsDisplay(bounds)
    }

    /// Captures the adjusted selection (Return, the Capture button, or a
    /// double-click inside it).
    func commitSelection() {
        guard stage == .adjusting, currentRect.width >= Self.minimumSize, currentRect.height >= Self.minimumSize else { return }
        NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
        selectionHandler?(convertToScreen(currentRect), nil)
    }

    override func mouseMoved(with event: NSEvent) {
        showHint()
        if mode == .window {
            pointAtWindow(under: event.locationInWindow)
        } else if mode == .area && stage == .idle {
            // Invalidate every artifact we paint around the cursor at both
            // the previous and new positions: crosshair strips (full-screen
            // lines), the loupe (120px + shadow/border, flips left or right
            // and up or down near screen edges), the hex color pill below
            // the loupe, and the coordinate label offset from the cursor.
            let hintBefore = hintArea()
            if let old = mousePosition {
                invalidateCursorArtifacts(at: old)
            }
            mousePosition = event.locationInWindow
            invalidateCursorArtifacts(at: event.locationInWindow)
            let hintAfter = hintArea()
            if hintAfter != hintBefore {
                setNeedsDisplay(hintBefore.insetBy(dx: -2, dy: -2))
                setNeedsDisplay(hintAfter.insetBy(dx: -2, dy: -2))
            }
        } else if stage != .adjusting {
            setNeedsDisplay(bounds)
        }
    }

    /// Highlights the window under `point`, or none while the hint's X is.
    private func pointAtWindow(under point: NSPoint) {
        let onCancel = cancelButtonRect().contains(point)
        if onCancel != isPointingAtCancel {
            isPointingAtCancel = onCancel
            setNeedsDisplay(hintArea())
        }
        let previous = highlightedWindowRect
        let hit = onCancel ? nil : windowUnder(point)
        highlightedWindowRect = hit?.rect
        highlightedWindowID = hit?.windowID
        if previous != highlightedWindowRect {
            invalidateWindowHighlight(from: previous, to: highlightedWindowRect)
        }
    }

    override func mouseExited(with event: NSEvent) {
        guard showsHint || mousePosition != nil else { return }
        showsHint = false
        isPointingAtCancel = false
        if stage == .idle, let old = mousePosition {
            mousePosition = nil
            invalidateCursorArtifacts(at: old)
        }
        setNeedsDisplay(bounds)
    }

    private func invalidateWindowHighlight(from oldRect: NSRect?, to newRect: NSRect?) {
        let padding: CGFloat = 8
        if let oldRect {
            setNeedsDisplay(oldRect.insetBy(dx: -padding, dy: -padding).intersection(bounds))
        }
        if let newRect {
            setNeedsDisplay(newRect.insetBy(dx: -padding, dy: -padding).intersection(bounds))
        }
    }

    /// The first drawing frame repaints everything (the pre-drag tint is
    /// near-clear, so the 0.3 dim must be established once); after that only
    /// the old and new rects — plus room for the border, handles, labels, the
    /// Capture button and the loupe — changed.
    private func invalidateSelectionChange(from previousRect: NSRect, to newRect: NSRect) {
        guard !previousRect.isEmpty else {
            setNeedsDisplay(bounds)
            return
        }
        let margin: CGFloat = stage == .drawing ? 32 : 200
        setNeedsDisplay(previousRect.insetBy(dx: -margin, dy: -margin).intersection(bounds))
        setNeedsDisplay(newRect.insetBy(dx: -margin, dy: -margin).intersection(bounds))
        setNeedsDisplay(hintArea().insetBy(dx: -2, dy: -2))
    }

    /// Repaints the narrow crosshair strips plus a generous box around the
    /// cursor that fully contains the loupe (on either side), the hex color
    /// pill, and the coordinate label. Tuned so no leftover pixels trail the
    /// pointer when the mouse moves fast.
    private func invalidateCursorArtifacts(at point: NSPoint) {
        // Crosshair lines span the whole view; invalidate a thin strip on each axis.
        let strip: CGFloat = 4
        setNeedsDisplay(NSRect(x: 0, y: point.y - strip / 2, width: bounds.width, height: strip))
        setNeedsDisplay(NSRect(x: point.x - strip / 2, y: 0, width: strip, height: bounds.height))

        // Loupe (120) + 20 offset + margin for shadow/border/pill/coord label in any quadrant.
        let halo: CGFloat = 190
        let haloRect = NSRect(
            x: point.x - halo,
            y: point.y - halo,
            width: halo * 2,
            height: halo * 2
        ).intersection(bounds)
        setNeedsDisplay(haloRect)
    }

    // MARK: – Keyboard

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { // Escape
            cancelHandler?()
            return
        }
        if event.keyCode == 49, !event.isARepeat { // Space — move selection while dragging
            isSpaceDown = true
            return
        }
        guard stage == .adjusting else { return }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let step: CGFloat = flags.contains(.shift) ? 10 : 1
        let resize = flags.contains(.option)
        let previousRect = currentRect
        switch event.keyCode {
        case 36, 76: // Return, Enter
            commitSelection()
            return
        case 123: nudge(dx: -step, dy: 0, resize: resize)
        case 124: nudge(dx: step, dy: 0, resize: resize)
        case 125: nudge(dx: 0, dy: -step, resize: resize)
        case 126: nudge(dx: 0, dy: step, resize: resize)
        default: return
        }
        invalidateSelectionChange(from: previousRect, to: currentRect)
        window?.invalidateCursorRects(for: self)
        updateAccessibilityValue(announce: false)
    }

    /// Arrows move the selection; with ⌥ they grow or shrink it from its
    /// right and top edges.
    private func nudge(dx: CGFloat, dy: CGFloat, resize: Bool) {
        if resize {
            let width = min(max(currentRect.width + dx, Self.minimumSize), bounds.maxX - currentRect.minX)
            let height = min(max(currentRect.height + dy, Self.minimumSize), bounds.maxY - currentRect.minY)
            currentRect.size = NSSize(width: width, height: height)
        } else {
            currentRect = keptInBounds(currentRect.offsetBy(dx: dx, dy: dy))
        }
    }

    override func keyUp(with event: NSEvent) {
        if event.keyCode == 49 {
            isSpaceDown = false
        }
    }

    override func flagsChanged(with event: NSEvent) {
        if !event.modifierFlags.contains(.shift) {
            shiftHeldSinceStart = false
        }
        super.flagsChanged(with: event)
    }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // MARK: – Geometry

    private func clamped(_ point: NSPoint) -> NSPoint {
        NSPoint(x: min(max(point.x, bounds.minX), bounds.maxX), y: min(max(point.y, bounds.minY), bounds.maxY))
    }

    /// The rect moved back inside this display, size unchanged.
    private func keptInBounds(_ rect: NSRect) -> NSRect {
        var moved = rect
        moved.origin.x = min(max(rect.minX, bounds.minX), bounds.maxX - rect.width)
        moved.origin.y = min(max(rect.minY, bounds.minY), bounds.maxY - rect.height)
        return moved
    }

    /// `rect` with the grabbed edge(s) following `point`; the opposite edges
    /// stay put and the selection never collapses below the minimum size.
    private func resized(_ rect: NSRect, handle: Handle, to point: NSPoint) -> NSRect {
        var minX = rect.minX, maxX = rect.maxX, minY = rect.minY, maxY = rect.maxY
        let minimum = Self.minimumSize
        switch handle {
        case .left, .topLeft, .bottomLeft: minX = min(point.x, maxX - minimum)
        case .right, .topRight, .bottomRight: maxX = max(point.x, minX + minimum)
        default: break
        }
        switch handle {
        case .bottom, .bottomLeft, .bottomRight: minY = min(point.y, maxY - minimum)
        case .top, .topLeft, .topRight: maxY = max(point.y, minY + minimum)
        default: break
        }
        return NSRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY).intersection(bounds)
    }

    func handleCenter(_ handle: Handle, in rect: NSRect) -> NSPoint {
        switch handle {
        case .topLeft: return NSPoint(x: rect.minX, y: rect.maxY)
        case .top: return NSPoint(x: rect.midX, y: rect.maxY)
        case .topRight: return NSPoint(x: rect.maxX, y: rect.maxY)
        case .right: return NSPoint(x: rect.maxX, y: rect.midY)
        case .bottomRight: return NSPoint(x: rect.maxX, y: rect.minY)
        case .bottom: return NSPoint(x: rect.midX, y: rect.minY)
        case .bottomLeft: return NSPoint(x: rect.minX, y: rect.minY)
        case .left: return NSPoint(x: rect.minX, y: rect.midY)
        }
    }

    private func handleHitRect(_ handle: Handle, in rect: NSRect) -> NSRect {
        let center = handleCenter(handle, in: rect)
        let radius = Self.handleHitRadius
        return NSRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
    }

    /// Corners win over edges where they overlap on small selections.
    private func handle(at point: NSPoint) -> Handle? {
        let order: [Handle] = [.topLeft, .topRight, .bottomRight, .bottomLeft, .top, .right, .bottom, .left]
        if let corner = order.first(where: { handleHitRect($0, in: currentRect).contains(point) }) {
            return corner
        }
        // Anywhere along an edge grabs it, not only the midpoint square.
        let tolerance: CGFloat = 5
        let inX = point.x > currentRect.minX && point.x < currentRect.maxX
        let inY = point.y > currentRect.minY && point.y < currentRect.maxY
        if inX, abs(point.y - currentRect.maxY) <= tolerance { return .top }
        if inX, abs(point.y - currentRect.minY) <= tolerance { return .bottom }
        if inY, abs(point.x - currentRect.minX) <= tolerance { return .left }
        if inY, abs(point.x - currentRect.maxX) <= tolerance { return .right }
        return nil
    }

    private static func cursor(for handle: Handle) -> NSCursor {
        switch handle {
        case .left, .right: return .resizeLeftRight
        case .top, .bottom: return .resizeUpDown
        case .topLeft, .bottomRight, .topRight, .bottomLeft:
            if #available(macOS 15.0, *) {
                let position: NSCursor.FrameResizePosition
                switch handle {
                case .topLeft: position = .topLeft
                case .topRight: position = .topRight
                case .bottomLeft: position = .bottomLeft
                default: position = .bottomRight
                }
                return .frameResize(position: position, directions: .all)
            }
            return .crosshair
        }
    }

    // MARK: – Accessibility

    private func updateAccessibilityValue(announce: Bool) {
        // Sizes as plain digits, like the dimension label.
        let width = String(format: "%.0f", currentRect.width)
        let height = String(format: "%.0f", currentRect.height)
        setAccessibilityValue(L("Selection \(width) by \(height) points"))
        NSAccessibility.post(element: self, notification: .valueChanged)
        guard announce else { return }
        NSAccessibility.post(
            element: self,
            notification: .announcementRequested,
            userInfo: [
                .announcement: L("Selection \(width) by \(height) points. Arrow keys move it, Return captures, Escape cancels."),
                .priority: NSAccessibilityPriorityLevel.high.rawValue,
            ]
        )
    }

    // MARK: – Helpers

    private func convertToScreen(_ rect: NSRect) -> CGRect {
        guard let win = window else { return rect }
        // Convert from view to window to screen
        let winRect = convert(rect, to: nil)
        let screenRect = win.convertToScreen(winRect)
        return screenRect
    }

    private func windowUnder(_ point: NSPoint) -> (rect: NSRect, windowID: CGWindowID)? {
        guard let win = window else { return nil }
        let screenPoint = win.convertToScreen(NSRect(origin: point, size: .zero)).origin
        refreshWindowRectsIfNeeded()
        for cached in cachedWindows where cached.rect.contains(screenPoint) {
            if let group = openGroups.first(where: { $0.target.id == cached.windowID }) {
                return (group.parts.map(viewRect).reduce(.null) { $0.union($1) }, cached.windowID)
            }
            let viewOrigin = win.convertFromScreen(NSRect(origin: cached.rect.origin, size: .zero)).origin
            return (NSRect(origin: viewOrigin, size: cached.rect.size), cached.windowID)
        }
        return nil
    }

    private func viewRect(of opened: OpenMenus.Window) -> NSRect {
        let rect = ScreenCoordinates.appKitRect(fromCG: opened.bounds)
        return window?.convertFromScreen(rect) ?? rect
    }

    /// The windows to point at from now on. Nil for those on screen.
    func pick(from windows: [OpenMenus.Window]?, _ groups: [OpenMenus.Group]) {
        openWindows = windows
        openGroups = groups
        lastWindowListRefresh = 0
        guard mode == .window else { return }
        // What was highlighted may be gone.
        highlightedWindowRect = nil
        highlightedWindowID = nil
        needsDisplay = true
        primeInitialMouseState()
    }

    private func refreshWindowRectsIfNeeded() {
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastWindowListRefresh > 0.15 else { return }
        lastWindowListRefresh = now
        let windows = openWindows ?? OpenMenus.onScreenWindows().filter { $0.layer == 0 }
        cachedWindows = windows.map { (rect: ScreenCoordinates.appKitRect(fromCG: $0.bounds), windowID: $0.id) }
    }

}
