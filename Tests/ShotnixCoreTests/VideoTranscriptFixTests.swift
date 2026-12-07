import AppKit
import SwiftUI
import XCTest
@testable import ShotnixCore

/// Fixing how words are written, right in Edit by text (#48: "donogram"
/// should read "odontogram"). Typing there used to fire the editor's
/// one-key shortcuts instead: T added a text, A an arrow, M muted.
@MainActor
final class VideoTranscriptFixTests: XCTestCase {
    override class func setUp() {
        super.setUp()
        VideoTestStorage.isolate()
    }

    private typealias T = VideoEditorTestModel
    private var directory: URL!
    private var window: NSWindow?

    override func setUp() async throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("shotnix-transcript-fix-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        window?.orderOut(nil)
        window = nil
        if let directory {
            VideoDemoDraftStore.delete(for: directory.appendingPathComponent("rec.mp4"))
            try? FileManager.default.removeItem(at: directory)
        }
    }

    /// Hidden, but key: typing reaches it as in the editor.
    private final class KeyWindow: NSWindow {
        override var canBecomeKey: Bool { true }
        override var isKeyWindow: Bool { true }
    }

    // MARK: The words

    private static func line(_ words: [(String, Double, Double)], text: String? = nil) -> VideoCaptionLine {
        let timed = words.map { VideoCaptionWord(text: $0.0, start: $0.1, end: $0.2) }
        return VideoCaptionLine(start: timed.first?.start ?? 0, end: timed.last?.end ?? 0, text: text ?? VideoEditorModel.joinedWords(timed.map(\.text)), words: timed)
    }

    private static func span(_ captions: [VideoCaptionLine], _ texts: [String]) -> [VideoTranscriptWord] {
        let all = VideoTranscript.words(from: captions)
        let start = all.indices.first { index in
            index + texts.count <= all.count && all[index..<(index + texts.count)].map(\.text) == texts
        }!
        return Array(all[start..<(start + texts.count)])
    }

    private static func fixed(_ captions: [VideoCaptionLine], _ texts: [String], to typed: String) -> [VideoCaptionLine]? {
        VideoEditorModel.fixingWords(span(captions, texts), to: typed, in: captions)
    }

    func testAWordTypedOverAnotherTakesItsTime() throws {
        let captions = [Self.line([("look", 1.1, 1.3), ("at", 1.3, 1.4), ("a", 1.4, 1.5), ("donogram", 1.5, 2.1), ("in", 2.1, 2.25), ("charting.", 2.25, 2.9)])]
        let result = try XCTUnwrap(Self.fixed(captions, ["donogram"], to: "odontogram"))
        XCTAssertEqual(result[0].text, "look at a odontogram in charting.")
        XCTAssertEqual(result[0].words.map(\.text), ["look", "at", "a", "odontogram", "in", "charting."])
        XCTAssertEqual(result[0].words[3].start, 1.5)
        XCTAssertEqual(result[0].words[3].end, 2.1)
        XCTAssertEqual(Array(result[0].words[0...2]), Array(captions[0].words[0...2]), "the other words keep their times")

        // Several words at once: unchanged ones stay put, only "a" and the
        // fixed word change.
        let two = try XCTUnwrap(Self.fixed(captions, ["a", "donogram", "in"], to: "an odontogram in"))
        XCTAssertEqual(two[0].text, "look at an odontogram in charting.")
        XCTAssertEqual(two[0].words[2].start, 1.4, "\"an\" in the time of \"a\"")
        XCTAssertEqual(two[0].words[3].start, 1.5)
        XCTAssertEqual(two[0].words[4], captions[0].words[4], "\"in\" untouched")

        // Case and punctuation are changes too.
        let cased = try XCTUnwrap(Self.fixed(captions, ["charting."], to: "Charting!"))
        XCTAssertEqual(cased[0].text, "look at a donogram in Charting!")
        XCTAssertEqual(cased[0].words[5].start, 2.25)
    }

    func testNothingChangedOrGoneChangesNothing() {
        let captions = [Self.line([("open", 1.4, 1.7), ("the", 1.7, 1.85), ("settings.", 1.85, 2.4)])]
        XCTAssertNil(Self.fixed(captions, ["the"], to: "the"))
        XCTAssertNil(Self.fixed(captions, ["open", "the"], to: "  open   the "), "spaces alone aren't a change")
        XCTAssertNil(Self.fixed(captions, ["the"], to: "   "), "an empty field leaves the words")
        // The word was changed some other way since the field opened.
        var edited = captions
        edited[0].words[1].text = "a"
        XCTAssertNil(VideoEditorModel.fixingWords(Self.span(captions, ["the"]), to: "these", in: edited))
    }

    func testAddedLetterChangesTheWordAndAddedWordFitsBeside() throws {
        let captions = [Self.line([("open", 1.4, 1.7), ("the", 1.7, 1.85), ("settings.", 2.3, 2.8)])]
        // "open" isn't kept inside "opens": the word becomes "opens".
        let plural = try XCTUnwrap(Self.fixed(captions, ["open"], to: "opens"))
        XCTAssertEqual(plural[0].words.map(\.text), ["opens", "the", "settings."])
        XCTAssertEqual(plural[0].words[0].start, 1.4)

        // A word the recognizer missed goes in the silence after "the".
        let added = try XCTUnwrap(Self.fixed(captions, ["the", "settings."], to: "the app settings."))
        XCTAssertEqual(added[0].text, "open the app settings.")
        XCTAssertEqual(added[0].words.map(\.text), ["open", "the", "app", "settings."])
        XCTAssertEqual(added[0].words[2].start, 1.85, accuracy: 0.001)
        XCTAssertLessThanOrEqual(added[0].words[2].end, 2.3)
        XCTAssertEqual(added[0].words[3], captions[0].words[2])
    }

    func testOneWordForTwoAndARepeatedWordDropped() throws {
        let captions = [Self.line([("set", 1.0, 1.2), ("up", 1.2, 1.4), ("the", 1.5, 1.6), ("the", 1.6, 1.7), ("app.", 1.7, 2.0)])]
        let joined = try XCTUnwrap(Self.fixed(captions, ["set", "up"], to: "setup"))
        XCTAssertEqual(joined[0].text, "setup the the app.")
        XCTAssertEqual(joined[0].words.first?.start, 1.0)
        XCTAssertEqual(joined[0].words.first?.end ?? 0, 1.4, accuracy: 0.001, "over both words' time")

        let once = try XCTUnwrap(Self.fixed(captions, ["the", "the"], to: "the"))
        XCTAssertEqual(once[0].text, "set up the app.")
        XCTAssertEqual(once[0].words.map(\.text), ["set", "up", "the", "app."])
        XCTAssertEqual(once[0].words[2].start, 1.5, "the one left keeps its real time")
    }

    func testTheRestOfAnEditedLineStaysAsWritten() throws {
        // Typed in the Captions tab before: a line break and a double space.
        let captions = [Self.line([("Hi,", 0.2, 0.5), ("this", 0.5, 0.7), ("is", 0.7, 0.8), ("Shotnx.", 0.8, 1.4)], text: "Hi,\nthis is  Shotnx.")]
        let result = try XCTUnwrap(Self.fixed(captions, ["Shotnx."], to: "Shotnix."))
        XCTAssertEqual(result[0].text, "Hi,\nthis is  Shotnix.")
    }

    func testWordsAcrossTwoLines() throws {
        let captions = [
            Self.line([("We", 0.5, 0.7), ("use", 0.7, 0.9), ("Odonto", 0.9, 1.3)]),
            Self.line([("gram", 1.3, 1.6), ("daily.", 1.6, 2.0)]),
        ]
        let result = try XCTUnwrap(Self.fixed(captions, ["Odonto", "gram"], to: "odontogram"))
        XCTAssertEqual(result.map(\.text), ["We use odontogram", "daily."])
        XCTAssertEqual(result[0].words.last?.start, 0.9)
        XCTAssertEqual(result[1].words.map(\.text), ["daily."])

        // A line left with no words goes.
        let short = [captions[0], Self.line([("gram", 1.3, 1.6)])]
        let merged = try XCTUnwrap(Self.fixed(short, ["Odonto", "gram"], to: "odontogram"))
        XCTAssertEqual(merged.map(\.text), ["We use odontogram"])
    }

    func testJapaneseFixesOnlyTheChangedWord() throws {
        let captions = [Self.line([("東京", 0.5, 1.0), ("に", 1.0, 1.1), ("行き", 1.1, 1.5), ("ます。", 1.5, 2.0)])]
        XCTAssertEqual(captions[0].text, "東京に行きます。", "written without spaces")
        let result = try XCTUnwrap(Self.fixed(captions, ["東京", "に"], to: "東京へ"))
        XCTAssertEqual(result[0].text, "東京へ行きます。")
        XCTAssertEqual(result[0].words.map(\.text), ["東京", "へ", "行き", "ます。"])
        XCTAssertEqual(result[0].words[0], captions[0].words[0], "東京 untouched")
        XCTAssertEqual(result[0].words[1].start, 1.0)
    }

    // MARK: Typing in Edit by text

    /// "We're going to look at a donogram in the charting module. [pause]
    /// Choose charting."
    private static let spoken: [(String, Double, Double)] = [
        ("We're", 0.5, 0.8), ("going", 0.8, 1.0), ("to", 1.0, 1.1), ("look", 1.1, 1.3), ("at", 1.3, 1.4), ("a", 1.4, 1.5),
        ("donogram", 1.5, 2.1), ("in", 2.1, 2.25), ("the", 2.25, 2.4), ("charting", 2.4, 2.9), ("module.", 2.9, 3.4),
        ("Choose", 5.0, 5.3), ("charting.", 5.3, 5.8),
    ]

    @MainActor
    private struct Panel {
        let model: VideoEditorModel
        let window: NSWindow
        let host: NSView
        let textView: TranscriptTextView
        var coordinator: VideoTranscriptEditor.Coordinator { textView.coordinator! }
        var field: NSTextField? { coordinator.fixer?.field }
    }

    private func makePanel() async throws -> Panel {
        let model = try await T.make(in: directory, T.Options(seconds: 6, audio: true))
        model.mutate { $0.captions = VideoCaptionBuilder.lines(from: Self.spoken.map { VideoCaptionWord(text: $0.0, start: $0.1, end: $0.2) }) }
        model.endGesture()
        let size = CGSize(width: 320, height: 520)
        let host = NSHostingView(rootView: ZStack {
            // The editor's keys, as in the editor: Esc goes through them.
            VideoKeyboardBridge(model: model)
            VideoTranscriptPanel(model: model, timeline: model.timelineState)
        }.frame(width: size.width, height: size.height).background(VideoEditorTheme.panel).environment(\.colorScheme, TestAppearance.colorScheme))
        host.frame = NSRect(origin: .zero, size: size)
        let window = KeyWindow(contentRect: NSRect(x: -9000, y: -9000, width: size.width, height: size.height), styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = TestAppearance.appearance
        window.contentView = host
        window.orderFrontRegardless()
        self.window = window
        await T.settle(0.5)
        func find(_ view: NSView) -> TranscriptTextView? {
            if let text = view as? TranscriptTextView { return text }
            return view.subviews.lazy.compactMap(find).first
        }
        let textView = try XCTUnwrap(find(host))
        window.makeFirstResponder(textView)
        return Panel(model: model, window: window, host: host, textView: textView)
    }

    /// Keys as they arrive from the keyboard: Esc through the app (the
    /// editor's key watcher takes it), the rest to whatever has the keyboard.
    private func press(_ characters: String, code: UInt16 = 0, modifiers: NSEvent.ModifierFlags = [], in window: NSWindow) {
        let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code)!
        if code == 53 { NSApp.sendEvent(event) } else { window.sendEvent(event) }
        // The key that opens the field comes again, queued first in line,
        // as the app's event loop would deliver it next.
        while let queued = NSApp.nextEvent(matching: .keyDown, until: Date(), inMode: .default, dequeue: true) {
            (queued.window ?? window).sendEvent(queued)
        }
    }

    private func type(_ text: String, in window: NSWindow) async {
        for character in text {
            switch character {
            case "\r": press("\r", code: 36, in: window)
            case "\u{1b}": press("\u{1b}", code: 53, in: window)
            case " ": press(" ", code: 49, in: window)
            case "\u{7f}": press("\u{7f}", code: 51, in: window)
            default: press(String(character), code: 0, in: window)
            }
        }
        await T.settle(0.25)
    }

    private func select(_ text: String, in panel: Panel) {
        panel.textView.setSelectedRange((panel.textView.string as NSString).range(of: text))
    }

    private func snapshot(_ panel: Panel, _ name: String) throws {
        let rep = try XCTUnwrap(panel.host.bitmapImageRepForCachingDisplay(in: panel.host.bounds))
        panel.host.cacheDisplay(in: panel.host.bounds, to: rep)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("shotnix-\(name)-\(TestAppearance.isLight ? "light" : "dark").png")
        try XCTUnwrap(rep.representation(using: .png, properties: [:])).write(to: url)
        print("SNAPSHOT: \(url.path)")
    }

    func testTypingOverAWordFixesItAndNeverTouchesTheVideo() async throws {
        let panel = try await makePanel()
        let model = panel.model
        let clips = model.project.timelineClips
        let overlays = model.project.overlayEffects

        select("donogram", in: panel)
        await type("odontogram", in: panel.window)
        let field = try XCTUnwrap(panel.field, "typing opened the field over the word")
        XCTAssertEqual(field.stringValue, "odontogram", "the first key replaced the selected word, the rest followed")
        XCTAssertTrue((panel.window.firstResponder as? NSText)?.delegate === field, "the field has the keyboard")
        try snapshot(panel, "transcript-fix-field")

        await type("\r", in: panel.window)
        XCTAssertNil(panel.field, "Return closes it")
        XCTAssertTrue(panel.window.firstResponder === panel.textView, "and the transcript has the keyboard again")
        let word = try XCTUnwrap(model.transcriptWords.first { $0.text == "odontogram" })
        XCTAssertEqual(word.start, 1.5)
        XCTAssertEqual(word.end, 2.1)
        XCTAssertFalse(model.project.captions.contains { $0.text.contains("donogram") && !$0.text.contains("odontogram") })
        XCTAssertTrue(model.project.captions.map(\.text).joined(separator: " ").contains("a odontogram in"))
        XCTAssertEqual(model.project.timelineClips, clips, "nothing cut")
        XCTAssertEqual(model.project.overlayEffects, overlays, "T and A typed no text or arrow")
        XCTAssertFalse(model.project.audio.muted)
        XCTAssertFalse(model.previewMuted, "M didn't mute")
        await T.settle(0.3)
        XCTAssertTrue(panel.textView.string.contains("a odontogram in"), "the transcript shows it")

        model.undo()
        XCTAssertNotNil(model.transcriptWords.first { $0.text == "donogram" }, "one ⌘Z puts it back")
        XCTAssertEqual(model.project.timelineClips, clips)
        model.stop()
    }

    func testATypoFixedLetterByLetter() async throws {
        let panel = try await makePanel()
        let model = panel.model
        let clips = model.project.timelineClips
        // A click puts the cursor before the d of "donogram".
        let start = (panel.textView.string as NSString).range(of: "donogram").location
        panel.textView.setSelectedRange(NSRange(location: start, length: 0))
        await type("o", in: panel.window)
        let field = try XCTUnwrap(panel.field)
        XCTAssertEqual(field.stringValue, "odonogram", "the letter goes where the cursor was")
        // On to after "odon" and a t; a wrong letter and ⌫ on the way: ⌫
        // takes a letter here, not the word from the video.
        for _ in 0..<3 { press("\u{F703}", code: 124, in: panel.window) }
        await type("x\u{7f}t", in: panel.window)
        XCTAssertEqual(field.stringValue, "odontogram")
        XCTAssertEqual(model.project.timelineClips, clips, "⌫ in the field cut nothing")
        await type("\r", in: panel.window)
        XCTAssertNotNil(model.transcriptWords.first { $0.text == "odontogram" })
        XCTAssertEqual(model.project.timelineClips, clips)
        model.stop()
    }

    func testEscLeavesTheWordsAndClickingAwayKeepsThem() async throws {
        let panel = try await makePanel()
        let model = panel.model
        let captions = model.project.captions

        select("donogram", in: panel)
        await type("xyz", in: panel.window)
        XCTAssertNotNil(panel.field)
        await type("\u{1b}", in: panel.window)
        XCTAssertNil(panel.field, "Esc closes it")
        XCTAssertEqual(model.project.captions, captions, "and leaves the words as they were")
        XCTAssertTrue(panel.window.firstResponder === panel.textView, "the transcript has the keyboard again")

        // Typed, then a click somewhere else: what's typed is kept.
        select("charting module.", in: panel)
        await type("charting screen.", in: panel.window)
        panel.window.makeFirstResponder(nil)
        await T.settle(0.25)
        XCTAssertNil(panel.field)
        XCTAssertTrue(model.project.captions.map(\.text).joined(separator: " ").contains("charting screen."))
        XCTAssertEqual(model.transcriptWords.first { $0.text == "screen." }?.start, 2.9, "in the time of the word it replaced")
        model.stop()
    }

    func testSpaceStillPlaysAndLettersNeverReachTheShortcuts() async throws {
        let panel = try await makePanel()
        let model = panel.model
        let overlays = model.project.overlayEffects
        let clips = model.project.timelineClips
        let zooms = model.project.zoomRegions

        // Space plays and pauses, as everywhere in the editor.
        let start = (panel.textView.string as NSString).range(of: "look").location
        panel.textView.setSelectedRange(NSRange(location: start, length: 0))
        press(" ", code: 49, in: panel.window)
        await T.settle(0.3)
        XCTAssertTrue(model.isPlaying)
        XCTAssertNil(panel.field, "Space doesn't start a fix")
        press(" ", code: 49, in: panel.window)
        await T.settle(0.3)
        XCTAssertFalse(model.isPlaying)

        // Only the pause selected: no word to fix, and still no shortcuts,
        // just the beep of text you can't type in.
        var refused = 0
        let beep = TranscriptTextView.refuse
        TranscriptTextView.refuse = { refused += 1 }
        defer { TranscriptTextView.refuse = beep }
        select("⏸", in: panel)
        await type("tamsz", in: panel.window)
        XCTAssertEqual(refused, 5)
        XCTAssertNil(panel.field)
        XCTAssertEqual(model.project.overlayEffects, overlays, "no text, arrow…")
        XCTAssertEqual(model.project.timelineClips, clips, "no split")
        XCTAssertEqual(model.project.zoomRegions, zooms, "no zoom")
        XCTAssertFalse(model.previewMuted)

        // ⌘Z still undoes from the transcript.
        select("donogram", in: panel)
        await type("odontogram\r", in: panel.window)
        press("z", code: 6, modifiers: [.command], in: panel.window)
        XCTAssertNotNil(model.transcriptWords.first { $0.text == "donogram" })
        model.stop()
    }

    func testReturnAndTheMenuOpenTheFieldWithTheWordSelected() async throws {
        let panel = try await makePanel()
        let model = panel.model
        // Return with the cursor in a word: the whole word, selected.
        let inWord = (panel.textView.string as NSString).range(of: "donogram").location + 3
        panel.textView.setSelectedRange(NSRange(location: inWord, length: 0))
        await type("\r", in: panel.window)
        let field = try XCTUnwrap(panel.field)
        XCTAssertEqual(field.stringValue, "donogram")
        let editor = try XCTUnwrap(panel.window.firstResponder as? NSTextView)
        XCTAssertEqual(editor.selectedRange(), NSRange(location: 0, length: 8))
        await type("odontogram\r", in: panel.window)
        XCTAssertNotNil(model.transcriptWords.first { $0.text == "odontogram" })

        // The right-click menu offers it for words, not for a pause alone.
        select("charting module.", in: panel)
        let event = NSEvent.mouseEvent(with: .rightMouseDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: panel.window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        let menu = try XCTUnwrap(panel.textView.menu(for: event))
        let fix = try XCTUnwrap(menu.items.first { $0.title == L("Fix Spelling…") })
        XCTAssertTrue(fix.isEnabled)
        select("⏸", in: panel)
        XCTAssertEqual(panel.textView.menu(for: event)?.items.first { $0.title == L("Fix Spelling…") }?.isEnabled, false)

        // Two words, chosen from the menu: both in the field, selected.
        select("charting module.", in: panel)
        _ = NSApp.sendAction(fix.action!, to: fix.target, from: fix)
        await T.settle(0.2)
        XCTAssertEqual(panel.field?.stringValue, "charting module.")
        XCTAssertEqual((panel.window.firstResponder as? NSTextView)?.selectedRange(), NSRange(location: 0, length: 16))
        await type("\u{1b}", in: panel.window)
        model.stop()
    }

    /// The words wrap at the panel's edge: none run off to the right where
    /// they can't be seen. Opening the editor on macOS 27 left the text 570
    /// wide in a 270-wide panel (measured in the app), every line cut off;
    /// the panel's layout now puts it back to what's visible.
    func testTheTranscriptWrapsAtThePanelsEdge() {
        // As VideoTranscriptEditor.makeNSView sets them up.
        let scroll = TranscriptScrollView()
        let text = TranscriptTextView(frame: NSRect(x: 0, y: 0, width: 300, height: 400))
        text.isVerticallyResizable = true
        text.isHorizontallyResizable = false
        text.autoresizingMask = [.width]
        text.textContainer?.widthTracksTextView = true
        scroll.hasVerticalScroller = true
        scroll.documentView = text
        text.string = Self.spoken.map(\.0).joined(separator: " ")
        scroll.frame = NSRect(x: 0, y: 0, width: 270, height: 500)
        // How it was found in the editor.
        text.setFrameSize(NSSize(width: 570, height: 400))
        scroll.tile()
        XCTAssertEqual(text.frame.width, scroll.contentSize.width, accuracy: 0.5, "as wide as what's visible")
        text.layoutManager!.ensureLayout(for: text.textContainer!)
        let used = text.layoutManager!.usedRect(for: text.textContainer!)
        XCTAssertLessThanOrEqual(used.maxX, scroll.contentSize.width + 0.5, "no line runs past the edge")
        XCTAssertGreaterThan(used.height, 20, "so the words wrap onto more lines")
        // And it follows the panel when that changes.
        scroll.frame.size.width = 200
        XCTAssertEqual(text.frame.width, scroll.contentSize.width, accuracy: 0.5)
    }
}
