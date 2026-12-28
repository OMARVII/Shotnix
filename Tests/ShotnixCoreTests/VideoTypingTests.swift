import AppKit
import CoreImage
import SwiftUI
import XCTest
@testable import ShotnixCore

/// "Show all keys": what gets recorded, how letters become lines, and how
/// those lines follow the edit (#51).
@MainActor
final class VideoTypingTests: XCTestCase {
    private var directory: URL!
    private var suiteName: String!

    override func setUp() async throws {
        _ = NSApplication.shared
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("shotnix-typing-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        suiteName = "ShotnixCoreTests.Typing.\(UUID().uuidString)"
        Settings.defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
    }

    override func tearDown() async throws {
        Settings.defaults.removePersistentDomain(forName: suiteName)
        Settings.defaults = .standard
        try? FileManager.default.removeItem(at: directory)
    }

    // MARK: What is recorded

    private func press(_ code: UInt16, _ characters: String?, _ modifiers: NSEvent.ModifierFlags = [], ignoring: String? = nil, typing: Bool = true) -> VideoKeyPress? {
        VideoKeystrokeFormatter.press(time: 0, keyCode: code, characters: characters, charactersIgnoringModifiers: ignoring ?? characters, modifiers: modifiers, includesTyping: typing)
    }

    func testTypingIsOnlyKeptWhenAskedFor() {
        for (code, characters) in [(0, "a"), (36, "\r"), (48, "\t"), (49, " "), (51, "\u{7F}"), (123, "\u{F702}")] as [(UInt16, String)] {
            XCTAssertNil(press(code, characters, typing: false), "\(code)")
            XCTAssertNotNil(press(code, characters), "\(code)")
        }
        // Shortcuts are the same either way.
        XCTAssertEqual(press(1, "s", [.command], typing: false)?.keys, ["⌘", "S"])
        XCTAssertEqual(press(1, "s", [.command]), press(1, "s", [.command], typing: false))
        XCTAssertNil(press(1, "s", [.command])?.typed)
        XCTAssertFalse(Settings.recordingAllKeys, "off until someone turns it on")
    }

    func testKeysAreKeptAsTheyType() {
        XCTAssertEqual(press(0, "A", [.shift])?.typed, "A")
        XCTAssertEqual(press(37, "@", [.option], ignoring: "l")?.typed, "@", "⌥L on a German keyboard")
        XCTAssertEqual(press(49, "\u{A0}", [.option])?.typed, " ")
        XCTAssertNil(press(24, ""), "a dead key types nothing yet")
        XCTAssertNil(press(114, "\u{F746}"), "Help has no letter")
        XCTAssertEqual(press(126, "\u{F700}")?.keys, ["↑"])
        XCTAssertNil(press(126, "\u{F700}")?.typed)
        XCTAssertEqual(press(48, "\u{19}", [.shift])?.keys, ["⇧", "⇥"])
    }

    // MARK: Lines

    /// Types `text` from `start`; "\u{8}" is Backspace, "\r" Return.
    private func typing(_ text: String, at start: Double = 1, every step: Double = 0.1) -> [VideoKeyPress] {
        text.enumerated().map { index, character in
            let keys: [String] = switch character {
            case "\u{8}": ["⌫"]
            case "\r": ["↩"]
            case " ": ["Space"]
            default: [String(character)]
            }
            return VideoKeyPress(time: start + Double(index) * step, keys: keys, typed: String(character))
        }
    }

    private func labels(_ presses: [VideoKeyPress]) -> [String] {
        VideoTypingLines.events(from: presses).map { $0.keys.joined() }
    }

    func testLettersJoinIntoLines() {
        XCTAssertEqual(labels(typing("npm install\r")), ["npm install ↩"])
        XCTAssertEqual(labels(typing("helol\u{8}\u{8}lo")), ["hello"], "Backspace corrects it")
        XCTAssertEqual(labels(typing("one") + typing("two", at: 4)), ["one", "two"], "a pause starts a new line")
        XCTAssertEqual(labels(typing("\r\u{8} ")), ["↩", "⌫", "Space"], "on their own they're keycaps")
        XCTAssertEqual(labels(typing("jjj")), ["J", "J", "J"], "the same key again and again")
        XCTAssertEqual(labels(typing(" done\r")), ["done ↩"], "a space before a word doesn't flash as a key")
        XCTAssertEqual(labels(typing("  ") + typing(" \r", at: 4)), ["Space", "Space", "Space", "↩"])
        XCTAssertEqual(labels(typing("ß")), ["ß"])
        XCTAssertEqual(labels(typing("ab\u{8}\u{8}")), ["a", "⌫"], "nothing left to correct")
    }

    func testAShortcutEndsTheLine() {
        let events = VideoTypingLines.events(from: typing("hello") + [VideoKeyPress(time: 1.6, keys: ["⌘", "S"], typed: nil)] + typing("bye", at: 1.8))
        XCTAssertEqual(events.map(\.keys), [["hello"], ["⌘", "S"], ["bye"]])
        XCTAssertEqual(events.map(\.isTyped), [true, false, true])
        XCTAssertEqual(events[0].times.count, 5)
    }

    func testLongTextWrapsBetweenWords() {
        let text = "the quick brown fox jumps over the lazy dog and runs away"
        let lines = labels(typing(text))
        XCTAssertGreaterThan(lines.count, 1)
        XCTAssertEqual(lines.joined(), text, "nothing lost")
        XCTAssertTrue(lines.allSatisfy { $0.count <= VideoTypingLines.maximumLength })
        XCTAssertTrue(lines.dropLast().allSatisfy { $0.hasSuffix(" ") }, "\(lines)")
        // A correction right at the edge stays with its word.
        XCTAssertEqual(labels(typing("the quick brown fox jumpss\u{8} over it")).joined(), "the quick brown fox jumps over it")
        // One long word is split rather than dropped.
        XCTAssertEqual(labels(typing(String(repeating: "ab", count: 40))).joined(), String(repeating: "ab", count: 40))
    }

    func testHeldKeys() {
        func held(_ key: String, _ typed: String?, from start: Double) -> [VideoKeyPress] {
            (0..<10).map { VideoKeyPress(time: start + Double($0) * 0.05, keys: [key], typed: typed, isRepeat: $0 > 0) }
        }
        XCTAssertEqual(labels(held("j", "j", from: 1)), ["J"], "holding J is one press")
        XCTAssertEqual(labels(held("↓", nil, from: 1)), ["↓"])
        XCTAssertEqual(labels(held("⌫", "\u{8}", from: 1)), ["⌫"])
        XCTAssertEqual(labels(typing("no") + held("o", "o", from: 1.3)), ["n" + String(repeating: "o", count: 11)])
    }

    // MARK: Recorder

    private func recorder(allKeys: Bool) -> VideoDemoRecordingMetadataRecorder {
        VideoDemoRecordingMetadataRecorder(
            videoURL: directory.appendingPathComponent("r.mp4"), captureRect: CGRect(x: 0, y: 0, width: 640, height: 400),
            sourcePixelSize: CGSize(width: 640, height: 400), fps: 30, nativeCursorVisible: false, renderCursor: true, recordsAllKeys: allKeys
        )
    }

    func testTheRecordingKeepsLinesWithTheirTimes() async throws {
        let recorder = recorder(allKeys: true)
        recorder.start()
        for letter in ["h", "i"] {
            recorder.recordKeyPress(VideoKeyPress(time: 0, keys: [letter], typed: letter))
            await VideoEditorTestModel.settle(0.1)
        }
        let metadata = recorder.finish(duration: 10)
        let line = try XCTUnwrap(metadata.keystrokes?.first)
        XCTAssertEqual(line.keys, ["hi"])
        XCTAssertGreaterThan(line.times[1], line.times[0])
        let copy = try JSONDecoder().decode(VideoDemoRecordingMetadata.self, from: JSONEncoder().encode(metadata))
        XCTAssertEqual(copy.keystrokes, metadata.keystrokes)
    }

    func testOlderRecordingsAndLooksStillOpen() throws {
        let event = try JSONDecoder().decode(VideoKeystrokeEvent.self, from: Data(#"{"id":"\#(UUID().uuidString)","time":2,"keys":["⌘","S"]}"#.utf8))
        XCTAssertFalse(event.isTyped)
        XCTAssertEqual(event.times, [2])
        let style = try JSONDecoder().decode(VideoKeystrokeStyle.self, from: Data(#"{"visible":true}"#.utf8))
        XCTAssertTrue(style.showsTyping)
    }

    // MARK: In the video

    private func project(_ presses: [VideoKeyPress]) -> VideoDemoProject {
        var project = VideoDemoProject.make(sourceURL: URL(fileURLWithPath: "/tmp/typing.mp4"), duration: 20, sourceSize: CGSize(width: 1920, height: 1200))
        project.keystrokes = VideoTypingLines.events(from: presses)
        return project
    }

    private func plan(_ project: VideoDemoProject) -> VideoRenderPlan {
        VideoDemoExporter.makePlan(project: project, sourceDuration: 20, recording: nil)
    }

    func testALineStaysUpUntilItIsReadAndCanBeHidden() {
        var project = project(typing("hello world", every: 0.2) + [VideoKeyPress(time: 8, keys: ["⌘", "S"], typed: nil)] + typing("k", at: 12))
        let shown = plan(project)
        XCTAssertEqual(shown.keystrokes.map { $0.keys.joined() }, ["hello world", "⌘S", "K"])
        XCTAssertEqual(shown.keystrokes[0].end, 3 + VideoRenderPlan.keystrokeHold, accuracy: 0.001, "counted from the last letter")
        project.keystrokeStyle.showsTyping = false
        XCTAssertEqual(plan(project).keystrokes.map { $0.keys.joined() }, ["⌘S"], "single letters are typed too")
    }

    func testLettersFollowCutsAndSpeed() {
        var project = project(typing("abcdefghij", at: 2, every: 0.2))
        project.timelineClips = [VideoDemoTimelineClip(sourceStart: 0, sourceEnd: 2.5), VideoDemoTimelineClip(sourceStart: 3.1, sourceEnd: 20)]
        let cut = plan(project).keystrokes
        XCTAssertEqual(cut.map { $0.keys.joined() }, ["abcghij"], "d, e and f were cut")
        XCTAssertEqual(cut[0].typing.last?.time ?? 0, 3.2, accuracy: 0.01)
        // The first letters cut away: the rest still shows.
        project.timelineClips = [VideoDemoTimelineClip(sourceStart: 2.5, sourceEnd: 20)]
        XCTAssertEqual(plan(project).keystrokes.map { $0.keys.joined() }, ["defghij"])
        project.timelineClips = [VideoDemoTimelineClip(sourceStart: 5, sourceEnd: 20)]
        XCTAssertTrue(plan(project).keystrokes.isEmpty)
    }

    func testTheLineFillsInWhileItsTrayStaysStillAndZoomsDontHideIt() throws {
        var project = project(typing("Open the setings\u{8}\u{8}\u{8}\u{8}tings\r", at: 2, every: 0.15))
        project.zoomRegions = [VideoZoomRegion(start: 1, end: 9, scale: 2.5, followsCursor: false)]
        let renderer = VideoFrameRenderer()
        let screen = CIImage(cgImage: VideoTestSupport.fakeScreen(size: CGSize(width: 1920, height: 1200), progress: 0.4, typed: "Hello"))
        var pictures: [Double: [UInt8]] = [:]
        let context = VideoRenderContext.makeContext()
        for size in [CGSize(width: 1920, height: 1080), CGSize(width: 1080, height: 1920)] {
            for time in [2.4, 3.6, 6.6] {
                project.keystrokeStyle.size = size.width < size.height ? .large : .medium
                let image = renderer.render(source: screen, timelineTime: time, plan: plan(project), outputSize: size)
                let url = directory.deletingLastPathComponent().appendingPathComponent("shotnix-typing-\(Int(size.width))-\(time).png")
                try VideoTestSupport.writePNG(image, size: size, to: url)
                print("SNAPSHOT: \(url.path)")
                guard size.width > size.height else { continue }
                // A strip through the tray's middle.
                var pixels = [UInt8](repeating: 0, count: 1920 * 4)
                context.render(image, toBitmap: &pixels, rowBytes: 1920 * 4, bounds: CGRect(x: 0, y: 72, width: 1920, height: 1), format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
                pictures[time] = pixels
            }
        }
        func dark(_ pixels: [UInt8]) -> [Int] { (0..<1920).filter { pixels[$0 * 4] < 120 && pixels[$0 * 4 + 1] < 120 && pixels[$0 * 4 + 2] < 120 } }
        let edges = try [2.4, 3.6, 6.6].map { time in let strip = dark(try XCTUnwrap(pictures[time])); return [strip.first ?? -1, strip.last ?? -1] }
        XCTAssertGreaterThan(edges[0][1] - edges[0][0], 300, "\(edges)")
        XCTAssertEqual(edges[0], edges[1])
        XCTAssertEqual(edges[1], edges[2], "the tray doesn't move while typing")
    }

    // MARK: In the editor

    func testEditorShowsSelectsAndHidesTypedLines() async throws {
        let presses = typing("git status\r", at: 0.6) + [VideoKeyPress(time: 3.6, keys: ["⌘", "S"], typed: nil)] + typing("ok go", at: 4.4)
        let model = try await VideoEditorTestModel.make(in: directory, .init(seconds: 8, keystrokes: VideoTypingLines.events(from: presses)))
        let line = try XCTUnwrap(model.project.keystrokes.first)
        model.selectKeystroke(line.id)
        XCTAssertEqual(model.clock.time, 1.6 + 0.2, accuracy: 0.05, "shown complete")
        XCTAssertEqual(model.spokenName(of: line), "Typed “git status ↩”")
        let size = CGSize(width: 1512, height: 944)
        try await EditorPicture.render(VideoEditorRootView(model: model), size: size, name: "typing-selected")
        model.deleteKeystroke(line.id)
        XCTAssertEqual(model.project.keystrokes.map { $0.keys.joined() }, ["⌘S", "ok go"])
        model.undo()
        XCTAssertEqual(model.project.keystrokes.count, 3)

        try await EditorPicture.render(VideoKeyboardSection(model: model).padding(16).background(VideoEditorTheme.panel), size: CGSize(width: 320, height: 260), name: "typing-section")
    }

    func testRecordingSettingsPicture() async throws {
        UserDefaults.standard.set(true, forKey: "recordingKeystrokes")
        defer { UserDefaults.standard.removeObject(forKey: "recordingKeystrokes") }
        try await EditorPicture.render(RecordingSettingsView().background(Color(nsColor: .windowBackgroundColor)), size: CGSize(width: 640, height: 1100), name: "typing-settings")
    }

    func testBarAndPillSayWhenTypingIsRecorded() throws {
        func keysButton() throws -> NSButton {
            let screen = try XCTUnwrap(NSScreen.main)
            let bar = RecordingControlsWindow(rect: CGRect(x: 100, y: 100, width: 800, height: 450), screen: screen, target: .area, selectedWindow: nil, startHandler: { _, _, _ in }, closeHandler: {})
            defer { bar.closeControls() }
            return try XCTUnwrap(RecordingUITestSupport.allSubviews(of: try XCTUnwrap(bar.contentView)).compactMap { $0 as? NSButton }.first { $0.menu?.items.count == 2 && $0.accessibilityRole() == .checkBox })
        }
        let shortcuts = try keysButton()
        XCTAssertEqual(shortcuts.accessibilityLabel(), "Show keyboard shortcuts")
        XCTAssertEqual(shortcuts.menu?.items.map(\.state), [.on, .off])
        Settings.recordingAllKeys = true
        let all = try keysButton()
        XCTAssertEqual(all.accessibilityLabel(), "Show all keys, typing included")
        XCTAssertEqual(all.toolTip, "Show all keys, typing included")
        XCTAssertEqual(all.menu?.items.map(\.state), [.off, .on])

        let hud = RecordingHUDWindow()
        hud.configure(systemAudio: false, microphone: false, camera: false, keystrokes: true, allKeys: true, fps: 60, quality: "High")
        let labels = RecordingUITestSupport.allSubviews(of: try XCTUnwrap(hud.contentView)).compactMap { ($0 as? NSImageView)?.toolTip }
        XCTAssertTrue(labels.contains("Recording every key you press, typing included"), "\(labels)")
    }
}
