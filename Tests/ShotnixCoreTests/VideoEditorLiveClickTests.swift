import AppKit
import SwiftUI
import XCTest
@testable import ShotnixCore

/// The editor's side panel on the screen, for one real click on the clip's
/// speed field: since macOS 27 a test's own click no longer starts editing
/// in it. Opt-in: SHOTNIX_LIVE_CLICKS=<folder>. Writes where the field is
/// (`speed-ready.txt`) and what the click did (`speed-result.txt`).
@MainActor
final class VideoEditorLiveClickTests: XCTestCase {
    override class func setUp() {
        super.setUp()
        VideoTestStorage.isolate()
    }

    private var folder: URL!
    private var directory: URL!
    private var window: NSWindow?

    override func setUp() async throws {
        guard let path = ProcessInfo.processInfo.environment["SHOTNIX_LIVE_CLICKS"], !path.isEmpty else {
            throw XCTSkip("set SHOTNIX_LIVE_CLICKS to a folder to put the panel on the screen")
        }
        folder = URL(fileURLWithPath: path, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("shotnix-live-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
    }

    override func tearDown() async throws {
        window?.orderOut(nil)
        window = nil
        if let directory { try? FileManager.default.removeItem(at: directory) }
    }

    private func textFields(in view: NSView) -> [NSTextField] {
        ((view as? NSTextField).map { [$0] } ?? []) + view.subviews.flatMap(textFields(in:))
    }

    private func pump(until done: () -> Bool, seconds: TimeInterval) {
        let end = Date().addingTimeInterval(seconds)
        while !done(), Date() < end {
            if let event = NSApp.nextEvent(matching: .any, until: Date().addingTimeInterval(0.05), inMode: .default, dequeue: true) {
                NSApp.sendEvent(event)
            }
        }
    }

    /// The clip's Volume slider, dragged for real to its end and back to
    /// 100% (macOS 27's SwiftUI slider has no NSSlider a test can drive).
    /// Writes `volume-ready.txt` and, once the slider has gone to 300% and
    /// back, `volume-result.txt`.
    func testARealDragOnTheVolumeSliderBoostsAndUndoesInOneStep() async throws {
        let model = try await VideoEditorTestModel.make(in: directory, VideoEditorTestModel.Options(audio: true))
        let id = try XCTUnwrap(model.project.timelineClips.first?.id)
        model.selectClip(id)
        let size = CGSize(width: 318, height: 900)
        let host = NSHostingView(rootView: VideoInspectorView(model: model).frame(width: size.width, height: size.height))
        host.frame = NSRect(origin: .zero, size: size)
        let screen = NSScreen.screens.first { $0.frame.origin == .zero } ?? NSScreen.main!
        let origin = NSPoint(x: screen.visibleFrame.midX - size.width / 2, y: screen.visibleFrame.midY - size.height / 2)
        let window = NSWindow(contentRect: NSRect(origin: origin, size: size), styleMask: [.titled], backing: .buffered, defer: false)
        window.title = "Shotnix test panel"
        window.level = .floating
        window.contentView = host
        window.orderFrontRegardless()
        self.window = window
        pump(until: { false }, seconds: 1.0)
        let frame = window.frame
        let top = NSScreen.screens.first!.frame.maxY
        try "pid \(ProcessInfo.processInfo.processIdentifier)\nwindow (top-left origin): \(Int(frame.minX)),\(Int(top - frame.maxY)) \(Int(frame.width))x\(Int(frame.height))\nvolume: \(model.project.timelineClips[0].volume)\n"
            .write(to: folder.appendingPathComponent("volume-ready.txt"), atomically: true, encoding: .utf8)
        var peak = 1.0
        var steps: [Double] = []
        // Up to 3 minutes for two drags: to the end, then back.
        let end = Date().addingTimeInterval(180)
        var reachedEnd = false
        while Date() < end {
            pump(until: { false }, seconds: 0.1)
            let volume = model.project.timelineClips[0].volume
            if steps.last != volume { steps.append(volume) }
            peak = max(peak, volume)
            if peak > 2.9 { reachedEnd = true }
            if reachedEnd, abs(volume - 1) < 0.001, NSEvent.pressedMouseButtons == 0 { break }
        }
        pump(until: { false }, seconds: 0.5)
        var undone: [Double] = []
        while model.canUndo {
            model.undo()
            undone.append(model.project.timelineClips[0].volume)
        }
        let result = """
        highest level reached: \(peak)
        back at: \(steps.last ?? 0)
        caught at 100% on the way back: \(steps.last.map { abs($0 - 1) < 0.001 } ?? false)
        undo steps: \(undone.count), levels after each: \(undone)
        levels seen: \(steps.count) distinct
        """
        try result.write(to: folder.appendingPathComponent("volume-result.txt"), atomically: true, encoding: .utf8)
        model.stop()
    }

    func testOneRealClickInTheSpeedFieldSelectsItsNumber() async throws {
        let model = try await VideoEditorTestModel.make(in: directory, VideoEditorTestModel.Options(seconds: 6))
        model.seek(to: 3)
        model.splitAtPlayhead()
        model.endGesture()
        let clip = try XCTUnwrap(model.segments.first?.id)
        model.selectClip(clip)
        let size = CGSize(width: 318, height: 700)
        let host = NSHostingView(rootView: ZStack {
            VideoKeyboardBridge(model: model)
            VideoInspectorView(model: model)
        }.frame(width: size.width, height: size.height))
        host.frame = NSRect(origin: .zero, size: size)
        let screen = NSScreen.screens.first { $0.frame.origin == .zero } ?? NSScreen.main!
        let origin = NSPoint(x: screen.visibleFrame.midX - size.width / 2, y: screen.visibleFrame.midY - size.height / 2)
        let window = NSWindow(contentRect: NSRect(origin: origin, size: size), styleMask: [.titled], backing: .buffered, defer: false)
        window.title = "Shotnix test panel"
        window.level = .floating
        window.contentView = host
        window.orderFrontRegardless()
        self.window = window
        pump(until: { false }, seconds: 1.0)

        // The speed field: the text field showing the clip's speed.
        let field = try XCTUnwrap(textFields(in: host).first { $0.isEditable && !$0.isHiddenOrHasHiddenAncestor }, "the speed field")
        let rect = window.convertToScreen(field.convert(field.bounds, to: nil))
        let top = NSScreen.screens.first!.frame.maxY
        // Near its right end, past the number, where a person clicks.
        try "pid \(ProcessInfo.processInfo.processIdentifier)\nbutton \"speed field\" center (top-left origin): \(Int(rect.maxX - 4)),\(Int(top - rect.midY))\n"
            .write(to: folder.appendingPathComponent("speed-ready.txt"), atomically: true, encoding: .utf8)
        pump(until: { window.firstResponder is NSTextView }, seconds: 120)
        pump(until: { false }, seconds: 0.4)
        let editor = window.firstResponder as? NSTextView
        var result = "editing after the click: \(editor != nil)\nselected: \(editor.map { NSStringFromRange($0.selectedRange()) } ?? "-") of \"\(editor?.string ?? "")\"\n"
        if let editor {
            // Typing goes in-process from here: a real key press would go to
            // whatever app is in front if this one weren't.
            for character in "1.3\r" {
                let key = String(character)
                let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, characters: key, charactersIgnoringModifiers: key, isARepeat: false, keyCode: key == "\r" ? 36 : 0)!
                window.sendEvent(event)
            }
            pump(until: { false }, seconds: 0.4)
            _ = editor
            let speed = model.project.timelineClips.first { $0.id == clip }?.normalizedSpeed ?? 0
            result += "speed after typing 1.3 and Return: \(speed)\n"
        }
        try result.write(to: folder.appendingPathComponent("speed-result.txt"), atomically: true, encoding: .utf8)
        model.stop()
    }
}
