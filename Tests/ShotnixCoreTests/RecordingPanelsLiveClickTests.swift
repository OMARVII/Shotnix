import AppKit
import XCTest
@testable import ShotnixCore

/// The recording bar and the "Recording saved" panel on the screen, each
/// waiting for one real click, as on macOS 27.2.1 their in-process click
/// tests fail. Opt-in: SHOTNIX_LIVE_CLICKS=<folder>. Writes where each
/// button is (`<step>-ready.txt`) and what the click did (`<step>-result.txt`).
@MainActor
final class RecordingPanelsLiveClickTests: XCTestCase {
    private var folder: URL!

    override func setUp() async throws {
        guard let path = ProcessInfo.processInfo.environment["SHOTNIX_LIVE_CLICKS"], !path.isEmpty else {
            throw XCTSkip("set SHOTNIX_LIVE_CLICKS to a folder to put the panels on the screen")
        }
        folder = URL(fileURLWithPath: path, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
    }

    private func pump(until done: () -> Bool, seconds: TimeInterval) {
        let end = Date().addingTimeInterval(seconds)
        while !done(), Date() < end {
            if let event = NSApp.nextEvent(matching: .any, until: Date().addingTimeInterval(0.05), inMode: .default, dequeue: true) {
                NSApp.sendEvent(event)
            }
        }
    }

    private func allButtons(in view: NSView) -> [NSButton] {
        view.subviews.compactMap { $0 as? NSButton } + view.subviews.flatMap(allButtons(in:))
    }

    /// Where a button's middle is on the screen, top-left origin.
    private func center(of button: NSButton) -> String {
        let window = button.window!
        let rect = window.convertToScreen(button.convert(button.bounds, to: nil))
        let top = NSScreen.screens.first!.frame.maxY
        return "\(Int(rect.midX)),\(Int(top - rect.midY))"
    }

    private func write(_ text: String, _ name: String) throws {
        try text.write(to: folder.appendingPathComponent(name), atomically: true, encoding: .utf8)
    }

    func testThePostRecordingPanelClosesOnOneRealClick() throws {
        Settings.overlayTimeout = -1
        let screen = try XCTUnwrap(NSScreen.screens.first { $0.frame.origin == .zero } ?? NSScreen.main)
        VideoDemoPostRecordingPanel.show(videoURL: URL(fileURLWithPath: "/tmp/Shotnix Demo.mp4"), on: screen, openHandler: {})
        let panel = try XCTUnwrap(VideoDemoPostRecordingPanel.visiblePanel)
        pump(until: { false }, seconds: 0.8)
        let close = try XCTUnwrap(allButtons(in: panel.contentView!).first { $0.image?.accessibilityDescription == L("Close") || $0.toolTip == L("Close (Esc)") })
        try write("pid \(ProcessInfo.processInfo.processIdentifier)\nkey: \(panel.isKeyWindow) app active: \(NSApp.isActive)\nbutton \"Close\" center (top-left origin): \(center(of: close))\n", "panel-ready.txt")
        pump(until: { !panel.isVisible }, seconds: 120)
        try write("closed by the click: \(!panel.isVisible)\n", "panel-result.txt")
        if panel.isVisible { panel.close() }
    }

    func testTheRecordingBarsKeepButtonTakesOneRealClick() throws {
        let hud = RecordingHUDWindow()
        hud.elapsedProvider = { 83 }
        hud.configure(systemAudio: true, microphone: true, camera: true, keystrokes: true, fps: 60, quality: "High")
        let visible = (NSScreen.screens.first { $0.frame.origin == .zero } ?? NSScreen.main!).visibleFrame
        hud.setFrameOrigin(NSPoint(x: visible.midX - hud.frame.width / 2, y: visible.midY))
        hud.orderFrontRegardless()
        var discarded = 0
        hud.discardHandler = { discarded += 1 }
        defer { hud.closeHUD() }
        pump(until: { false }, seconds: 0.8)
        let discard = try XCTUnwrap(allButtons(in: hud.contentView!).first { $0.accessibilityLabel() == L("Discard recording") && !$0.isHidden })
        try write("pid \(ProcessInfo.processInfo.processIdentifier)\nbutton \"Discard recording\" center (top-left origin): \(center(of: discard))\n", "hud-discard-ready.txt")
        pump(until: { hud.state == .confirmingDiscard }, seconds: 120)
        try write("asks to confirm after the click: \(hud.state == .confirmingDiscard)\n", "hud-discard-result.txt")
        guard hud.state == .confirmingDiscard else { return }
        pump(until: { false }, seconds: 0.5)
        let keep = try XCTUnwrap(allButtons(in: hud.contentView!).first { $0.accessibilityLabel() == L("Keep") && !$0.isHidden })
        try write("pid \(ProcessInfo.processInfo.processIdentifier)\nbutton \"Keep\" center (top-left origin): \(center(of: keep))\n", "hud-keep-ready.txt")
        pump(until: { hud.state != .confirmingDiscard }, seconds: 4)
        try write("back to recording after the click: \(hud.state == .recording)\nnothing discarded: \(discarded == 0)\n", "hud-keep-result.txt")
    }
}
