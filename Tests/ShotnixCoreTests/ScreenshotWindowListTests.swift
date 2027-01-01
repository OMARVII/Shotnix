import AppKit
import QuartzCore
import ScreenCaptureKit
import XCTest
@testable import ShotnixCore

/// The window list screenshots and recordings ask ScreenCaptureKit for:
/// the on-screen one, asked once and shared, kept until the displays change.
/// Asking for every window took ~3.5–5 s on a Mac holding ~9,700 hidden
/// windows, and the first shot after a display change waited for several.
@MainActor
final class ScreenshotWindowListTests: XCTestCase {

    private var windows: [NSWindow] = []

    override func setUp() async throws {
        _ = NSApplication.shared
    }

    override func tearDown() async throws {
        windows.forEach { $0.orderOut(nil) }
        windows.removeAll()
    }

    /// A request that takes a moment and counts how often it ran.
    private final class Counter {
        var runs = 0
        var fails = false
    }

    private func slowFetch(_ counter: Counter) -> SharedFetch<Int> {
        SharedFetch {
            counter.runs += 1
            let run = counter.runs
            try await Task.sleep(nanoseconds: 80_000_000)
            if counter.fails { throw CancellationError() }
            return run
        }
    }

    // MARK: One request, shared and kept

    func testEveryoneWaitingTogetherSharesOneRequest() async throws {
        let counter = Counter()
        let fetch = slowFetch(counter)
        // Both displays' loupe snapshots and the shot, at once.
        async let first = fetch.value()
        async let second = fetch.value()
        async let third = fetch.value()
        let results = try await [first, second, third]
        XCTAssertEqual(counter.runs, 1, "one request for all three")
        XCTAssertEqual(Set(results.map(\.value)), [1])
        XCTAssertEqual(results.filter { $0.source == .fetched }.count, 1)
        XCTAssertEqual(results.filter { $0.source == .joined }.count, 2)

        let again = try await fetch.value()
        XCTAssertEqual(again.source, .cache, "kept: the next shot asks nothing")
        XCTAssertEqual(counter.runs, 1)
    }

    func testFreshAsksAgainAndThoseAfterItWaitOnIt() async throws {
        let counter = Counter()
        let fetch = slowFetch(counter)
        _ = try await fetch.value()
        // A content window just opened: the kept list may not have it.
        let fresh = Task { try await fetch.value(fresh: true) }
        try await Task.sleep(nanoseconds: 10_000_000)
        let kept = try await fetch.value()
        XCTAssertEqual(kept.source, .cache, "a caller that needs nothing new keeps using the kept list")
        let freshResult = try await fresh.value
        XCTAssertEqual(freshResult.source, .fetched)
        XCTAssertEqual(freshResult.value, 2)
        let keptFresh = try await fetch.value()
        XCTAssertEqual(keptFresh.value, 2, "the fresh list is kept")

        fetch.invalidate()
        let starter = Task { try await fetch.value(fresh: true) }
        try await Task.sleep(nanoseconds: 10_000_000)
        let joiner = try await fetch.value()
        XCTAssertEqual(joiner.source, .joined, "with nothing kept, later callers wait on the fresh request")
        let started = try await starter.value
        XCTAssertEqual(started.value, 3)
        XCTAssertEqual(counter.runs, 3)
    }

    func testADisplayChangeDuringARequestDoesntKeepItsAnswer() async throws {
        let counter = Counter()
        let fetch = slowFetch(counter)
        let early = Task { try await fetch.value() }
        try await Task.sleep(nanoseconds: 20_000_000)
        // A display plugged in while the list was being made.
        fetch.invalidate()
        let afterChange = try await fetch.value()
        XCTAssertEqual(afterChange.source, .fetched, "a new request, not the one begun before the change")
        XCTAssertEqual(afterChange.value, 2)
        let earlyResult = try await early.value
        XCTAssertEqual(earlyResult.value, 1, "whoever waited on the old one still gets an answer")
        let kept = try await fetch.value()
        XCTAssertEqual(kept.value, 2, "the old answer never replaces the new one")
    }

    func testAFailedRequestIsntKeptAndTheNextOneTriesAgain() async throws {
        let counter = Counter()
        counter.fails = true
        let fetch = slowFetch(counter)
        do {
            _ = try await fetch.value()
            XCTFail("the request failed")
        } catch {}
        XCTAssertNil(fetch.cached)
        counter.fails = false
        let retry = try await fetch.value()
        XCTAssertEqual(retry.source, .fetched)
        XCTAssertEqual(counter.runs, 2)
    }

    // MARK: Live: the first shot with nothing kept

    private func showWindow(color: NSColor, frame: NSRect, chrome: Bool) -> NSWindow {
        let window = NSWindow(contentRect: frame, styleMask: chrome ? [.borderless] : [.titled], backing: .buffered, defer: false)
        window.level = chrome ? .floating : .normal
        window.backgroundColor = color
        window.isOpaque = true
        window.hasShadow = false
        window.isReleasedWhenClosed = false
        // Fully shown at once: a titled window fades in, and a capture
        // mid-fade sees what's under it.
        window.animationBehavior = .none
        window.orderFrontRegardless()
        // Drawn now, not on the next display cycle: a window not drawn yet
        // shows what's under it.
        window.display()
        windows.append(window)
        return window
    }

    func testTheRecordWindowListOpensAtItsFirstWindow() async throws {
        let screen = try XCTUnwrap(NSScreen.screens.last)
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        let window = try XCTUnwrap(content.windows.first)
        // More than the list shows at once.
        let choices = (1...9).map { RecordingWindowChoice(window: window, appName: "App \($0)", title: "Window \($0)", frame: window.frame, screen: screen, previewRect: window.frame, previewImage: nil, appIcon: nil) }
        let list = RecordingWindowChooserWindow(choices: choices, selectHandler: { _ in }, closeHandler: {})
        defer { list.closeChooser() }
        list.show()

        func scrollView(in view: NSView) -> NSScrollView? {
            view as? NSScrollView ?? view.subviews.lazy.compactMap(scrollView).first
        }
        func texts(in view: NSView) -> [String] {
            ((view as? NSTextField).map { [$0.stringValue] } ?? []) + view.subviews.flatMap(texts)
        }
        let scroll = try XCTUnwrap(list.contentView.flatMap(scrollView))
        let document = try XCTUnwrap(scroll.documentView)
        let visible = scroll.documentVisibleRect
        XCTAssertGreaterThan(document.frame.height, visible.height, "the list scrolls")
        let first = try XCTUnwrap(document.subviews.first { texts(in: $0).contains("Window 1") })
        let last = try XCTUnwrap(document.subviews.first { texts(in: $0).contains("Window 9") })
        XCTAssertTrue(visible.contains(first.frame), "the first window is in view, all of it: \(first.frame) in \(visible)")
        XCTAssertFalse(visible.intersects(last.frame), "the last one is further down")

        // In a row the name comes first, above the app and the size.
        func middle(of text: String) throws -> CGFloat {
            let field = try XCTUnwrap(first.subviews.first { texts(in: $0).contains(text) })
            return field.convert(field.bounds, to: nil).midY
        }
        XCTAssertGreaterThan(try middle(of: "Window 1"), try middle(of: L("Preview the target, then continue to recording controls.")))
    }

    /// Until ScreenCaptureKit lists `windows` on screen (a few dozen ms).
    private func waitUntilListed(_ windows: [NSWindow]) async throws {
        let ids = Set(windows.compactMap { CGWindowID(exactly: $0.windowNumber) })
        for _ in 0..<40 {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            if ids.isSubset(of: Set(content.windows.map(\.windowID))) { return }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        XCTFail("the test windows never came on screen")
    }

    /// The center pixel as the capture holds it, and the color space it's in:
    /// the display's own, where a color has other numbers than in sRGB.
    private func centerColor(of image: NSImage) throws -> (r: Double, g: Double, b: Double, space: NSColorSpace) {
        var rect = NSRect(origin: .zero, size: image.size)
        let cgImage = try XCTUnwrap(image.cgImage(forProposedRect: &rect, context: nil, hints: nil))
        let rep = NSBitmapImageRep(cgImage: cgImage)
        let color = try XCTUnwrap(rep.colorAt(x: rep.pixelsWide / 2, y: rep.pixelsHigh / 2))
        return (Double(color.redComponent), Double(color.greenComponent), Double(color.blueComponent), rep.colorSpace)
    }

    /// The windows at the middle of `rect`, front to back, as the window
    /// server stacks them (owner name and window number).
    private func windowsAtCenter(of rect: NSRect) -> [(owner: String, number: Int)] {
        let primaryHeight = NSScreen.screens.first?.frame.maxY ?? 0
        let center = CGPoint(x: rect.midX, y: primaryHeight - rect.midY)
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
        return list.compactMap { info in
            guard let boundsInfo = info[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: boundsInfo), bounds.contains(center),
                  (info[kCGWindowAlpha as String] as? Double ?? 1) > 0 else { return nil }
            return (info[kCGWindowOwnerName as String] as? String ?? "?", info[kCGWindowNumber as String] as? Int ?? 0)
        }
    }

    /// Whether `window` is the front window at the middle of `rect`, `except`
    /// aside. Someone using the Mac while the test runs can click another
    /// app's window over it.
    private func isInFront(_ window: NSWindow, at rect: NSRect, except: NSWindow) -> Bool {
        windowsAtCenter(of: rect).first { $0.number != except.windowNumber }?.number == window.windowNumber
    }

    /// The report's check, on a cold list: Shotnix's floating chrome (a pin,
    /// the preview) stays out of the very first shot, and its content
    /// windows (an editor) stay in.
    func testTheFirstShotLeavesChromeOutAndKeepsContentWindows() async throws {
        guard CGPreflightScreenCaptureAccess(), #available(macOS 14.0, *) else { throw XCTSkip("needs Screen Recording permission") }
        guard let screen = NSScreen.main else { throw XCTSkip("no screen") }
        let engine = CaptureEngine()
        let origin = NSPoint(x: screen.frame.midX - 150, y: screen.frame.midY - 100)
        let editor = showWindow(color: .systemGreen, frame: NSRect(origin: origin, size: CGSize(width: 300, height: 200)), chrome: false)
        let pin = showWindow(color: .systemRed, frame: NSRect(origin: NSPoint(x: origin.x + 100, y: origin.y + 50), size: CGSize(width: 100, height: 100)), chrome: true)
        CATransaction.flush()
        try await waitUntilListed([editor, pin])
        try await Task.sleep(nanoseconds: 200_000_000)
        // A locked screen or a sleeping display is what any capture shows then.
        let session = CGSessionCopyCurrentDictionary() as? [String: Any] ?? [:]
        guard session["CGSSessionScreenIsLocked"] as? Bool != true, CGDisplayIsAsleep(CGMainDisplayID()) == 0 else {
            throw XCTSkip("the screen is locked or asleep")
        }

        guard isInFront(editor, at: pin.frame, except: pin) else {
            throw XCTSkip("another window is over the test window: \(windowsAtCenter(of: pin.frame).prefix(3))")
        }

        ShareableContentStore.invalidate() // as after a display change
        let started = CFAbsoluteTimeGetCurrent()
        let shot = await engine.captureRectToImage(pin.frame, on: screen, purpose: "test shot")
        let image = try XCTUnwrap(shot)
        let elapsed = CFAbsoluteTimeGetCurrent() - started
        guard isInFront(editor, at: pin.frame, except: pin) else {
            throw XCTSkip("another window came over the test window during the shot: \(windowsAtCenter(of: pin.frame).prefix(3))")
        }
        let color = try centerColor(of: image)
        // The editor's green in the capture's color space. Compared as sRGB,
        // it only matched on a display close to sRGB, not on a wide-gamut one.
        let green = try XCTUnwrap(NSColor.systemGreen.usingColorSpace(color.space))
        print("FIRST SHOT: \(Int(elapsed * 1000)) ms, center \(color.r) \(color.g) \(color.b) in \(color.space.localizedName ?? "?")")
        // The editor's own green, give or take the display's color matching
        // (about 0.1): not the red pin, and not whatever is behind the editor.
        let matchesEditor = abs(color.r - Double(green.redComponent)) < 0.15
            && abs(color.g - Double(green.greenComponent)) < 0.15
            && abs(color.b - Double(green.blueComponent)) < 0.15
        XCTAssertTrue(matchesEditor, "the shot shows the green editor, with the red pin left out: got \(color.r) \(color.g) \(color.b), editor green \(green.redComponent) \(green.greenComponent) \(green.blueComponent)")
        XCTAssertLessThan(elapsed, 2, "no every-window list on the way")
        if #available(macOS 14.4, *) {
            let own = await ShareableContentStore.ownApplication()
            XCTAssertEqual(own?.processID, pid_t(ProcessInfo.processInfo.processIdentifier))
        }
        withExtendedLifetime(editor) {}
    }
}
