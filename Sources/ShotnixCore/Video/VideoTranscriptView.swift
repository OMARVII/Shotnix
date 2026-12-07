import AppKit
import SwiftUI

extension NSAttributedString.Key {
    /// Index into the transcript's words.
    static let shotnixWord = NSAttributedString.Key("ShotnixTranscriptWord")
    /// A silence before the word at this index.
    static let shotnixPause = NSAttributedString.Key("ShotnixTranscriptPause")
}

/// The recording's words as text: select words and press ⌫ to cut them
/// from the video (⌫ on struck-through words puts them back), type over a
/// word to fix how it's written, click a word to jump there, ⌘F to find.
/// Pauses show as small tokens you can delete.
struct VideoTranscriptEditor: NSViewRepresentable {
    let model: VideoEditorModel
    @ObservedObject var timeline: VideoTimelineState
    @ObservedObject var clock: VideoDemoPlaybackClock
    /// ⌘F from elsewhere in the editor: take focus, open the find bar.
    var wantsFind = false

    func makeCoordinator() -> Coordinator { Coordinator(model: model) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = TranscriptScrollView()
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.autohidesScrollers = true
        let textView = TranscriptTextView(frame: NSRect(x: 0, y: 0, width: 300, height: 400))
        textView.coordinator = context.coordinator
        textView.isEditable = false
        textView.isSelectable = true
        textView.drawsBackground = false
        textView.isRichText = true
        textView.textContainerInset = NSSize(width: 2, height: 6)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.lineFragmentPadding = 2
        textView.usesFindBar = true
        textView.isIncrementalSearchingEnabled = true
        textView.selectedTextAttributes = [.backgroundColor: NSColor.controlAccentColor.withAlphaComponent(0.45)]
        textView.setAccessibilityLabel(L("Transcript"))
        scroll.documentView = textView
        context.coordinator.textView = textView
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        let coordinator = context.coordinator
        coordinator.refresh(revision: timeline.revision)
        coordinator.highlight(sourceTime: model.sourceTime(forTimeline: clock.time), playing: model.isPlaying)
        if wantsFind {
            // After this update (the view may have just been created).
            DispatchQueue.main.async { [model, weak coordinator] in
                model.wantsTranscriptFind = false
                coordinator?.showFind()
            }
        }
    }

    @MainActor
    final class Coordinator {
        let model: VideoEditorModel
        weak var textView: TranscriptTextView?
        private var words: [VideoTranscriptWord] = []
        private var wordRanges: [NSRange] = []
        private var highlighted: Int?
        /// What the text shows was built from: the words and which of them
        /// are still in the video. Timeline changes that touch neither (a
        /// zoom step, thumbnails arriving, a selection) leave it alone.
        private var shownWords: [VideoTranscriptWord]?
        private var shownIncluded: [Bool] = []
        private var revision = -1
        /// Tests: how many times the text was rebuilt.
        private(set) var rebuilds = 0
        private static let font = NSFont.systemFont(ofSize: 13)
        private static let pauseFont = NSFont.systemFont(ofSize: 10, weight: .semibold)

        init(model: VideoEditorModel) {
            self.model = model
        }

        func refresh(revision: Int) {
            // Playhead ticks update the view too: only a timeline change can
            // change the words.
            guard revision != self.revision, let textView else { return }
            self.revision = revision
            let words = model.transcriptWords
            // In reading order: each pause (a gap over a second), then the
            // word after it.
            var included: [Bool] = []
            included.reserveCapacity(words.count * 2)
            for (index, word) in words.enumerated() {
                if index > 0, word.start - words[index - 1].end > 1.0 {
                    included.append(model.isIncluded(sourceTime: (words[index - 1].end + word.start) / 2))
                }
                included.append(model.isIncluded(word))
            }
            guard words != shownWords || included != shownIncluded else { return }
            let keptSelection = textView.selectedRange().length > 0 ? indices(in: textView.selectedRange()).words : IndexSet()
            let caret = textView.selectedRange().length == 0 ? textView.selectedRange().location : nil
            shownWords = words
            shownIncluded = included
            self.words = words
            rebuilds += 1
            let visible = textView.visibleRect
            let text = NSMutableAttributedString()
            wordRanges = []
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineSpacing = 4
            paragraph.paragraphSpacing = 10
            var slot = 0
            for (index, word) in words.enumerated() {
                if index > 0 {
                    let previous = words[index - 1]
                    let gap = word.start - previous.end
                    let sentenceEnd = previous.text.last.map { ".?!".contains($0) } ?? false
                    if gap > 1.0 {
                        text.append(NSAttributedString(string: " "))
                        let pauseIncluded = included[slot]
                        slot += 1
                        text.append(NSAttributedString(string: " ⏸ \(VideoEditorModel.format(gap)) ", attributes: [
                            .font: Self.pauseFont,
                            .foregroundColor: ShotnixTheme.inkColor(pauseIncluded ? 0.55 : 0.25),
                            .backgroundColor: ShotnixTheme.inkColor(pauseIncluded ? 0.1 : 0.04),
                            .shotnixPause: index,
                            .strikethroughStyle: pauseIncluded ? 0 : NSUnderlineStyle.single.rawValue,
                        ]))
                        text.append(NSAttributedString(string: sentenceEnd || gap > 2 ? "\n" : " "))
                    } else if sentenceEnd && gap > 0.6 {
                        text.append(NSAttributedString(string: "\n"))
                    } else if VideoCaptionBuilder.needsSpace(between: previous.text, and: word.text) {
                        text.append(NSAttributedString(string: " "))
                    }
                }
                let isIncluded = included[slot]
                slot += 1
                var attributes: [NSAttributedString.Key: Any] = [
                    .font: Self.font,
                    .foregroundColor: ShotnixTheme.inkColor(isIncluded ? 0.9 : 0.3),
                    .shotnixWord: index,
                ]
                if !isIncluded {
                    attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
                    attributes[.strikethroughColor] = ShotnixTheme.inkColor(0.45)
                } else if word.isFiller {
                    attributes[.underlineStyle] = NSUnderlineStyle.single.rawValue | NSUnderlineStyle.patternDot.rawValue
                    attributes[.underlineColor] = NSColor.systemOrange
                    attributes[.foregroundColor] = NSColor.systemOrange.withAlphaComponent(0.95)
                }
                let start = text.length
                text.append(NSAttributedString(string: word.text, attributes: attributes))
                wordRanges.append(NSRange(location: start, length: text.length - start))
            }
            text.addAttribute(.paragraphStyle, value: paragraph, range: NSRange(location: 0, length: text.length))
            textView.textStorage?.setAttributedString(text)
            // The same words stay selected (a cut, then ⌫ again, restores
            // them); a caret stays where it was.
            if let first = keptSelection.first, let last = keptSelection.last,
               wordRanges.indices.contains(first), wordRanges.indices.contains(last) {
                textView.setSelectedRange(NSRange(location: wordRanges[first].location, length: NSMaxRange(wordRanges[last]) - wordRanges[first].location))
            } else {
                textView.setSelectedRange(NSRange(location: min(caret ?? 0, text.length), length: 0))
            }
            highlighted = nil
            textView.scrollToVisible(visible)
        }

        /// Marks the word being spoken.
        func highlight(sourceTime: Double, playing: Bool) {
            guard let textView, let storage = textView.textStorage else { return }
            let index = lastWord(startingBy: sourceTime + 0.02).flatMap { words[$0].end + 0.25 >= sourceTime ? $0 : nil }
            guard index != highlighted else { return }
            if let old = highlighted, wordRanges.indices.contains(old), NSMaxRange(wordRanges[old]) <= storage.length {
                storage.removeAttribute(.backgroundColor, range: wordRanges[old])
            }
            highlighted = index
            if let index, wordRanges.indices.contains(index), NSMaxRange(wordRanges[index]) <= storage.length {
                storage.addAttribute(.backgroundColor, value: VideoEditorTheme.captionNS.withAlphaComponent(0.45), range: wordRanges[index])
                if playing {
                    textView.scrollRangeToVisible(wordRanges[index])
                }
            }
        }

        /// The last word that starts at or before `time` (words are in time
        /// order: a binary search, 60 times a second while playing).
        private func lastWord(startingBy time: Double) -> Int? {
            var low = 0
            var high = words.count
            while low < high {
                let mid = (low + high) / 2
                if words[mid].start <= time { low = mid + 1 } else { high = mid }
            }
            return low > 0 ? low - 1 : nil
        }

        private func indices(in range: NSRange) -> (words: IndexSet, pauses: [Int]) {
            guard let storage = textView?.textStorage, range.length > 0 else { return ([], []) }
            var found = IndexSet()
            var pauses: [Int] = []
            storage.enumerateAttributes(in: range) { attributes, _, _ in
                if let index = attributes[.shotnixWord] as? Int { found.insert(index) }
                if let pause = attributes[.shotnixPause] as? Int { pauses.append(pause) }
            }
            return (found, Array(Set(pauses)).sorted())
        }

        func deleteSelection() {
            guard let textView else { return }
            let selection = indices(in: textView.selectedRange())
            if !selection.words.isEmpty {
                let cut = selection.words.filter { words.indices.contains($0) && !model.isIncluded(words[$0]) }
                if cut.count == selection.words.count {
                    model.restoreWords(selection.words)
                } else {
                    model.cutWords(selection.words)
                }
            } else if let pause = selection.pauses.first {
                model.shortenPause(before: pause)
            }
        }

        /// ⌫ (or ⌦) with only a cursor in the text: the word (or pause)
        /// just before (after) it is cut — or put back if it already was.
        func deleteWord(before: Bool) {
            guard let textView, let storage = textView.textStorage, storage.length > 0 else { return }
            let caret = textView.selectedRange().location
            var index = before ? caret - 1 : caret
            while index >= 0, index < storage.length {
                let attributes = storage.attributes(at: index, effectiveRange: nil)
                if let word = attributes[.shotnixWord] as? Int, words.indices.contains(word) {
                    if model.isIncluded(words[word]) {
                        model.cutWords(IndexSet(integer: word))
                    } else {
                        model.restoreWords(IndexSet(integer: word))
                    }
                    return
                }
                if let pause = attributes[.shotnixPause] as? Int {
                    model.shortenPause(before: pause)
                    return
                }
                index += before ? -1 : 1
            }
        }

        func restoreSelection() {
            guard let textView else { return }
            let selection = indices(in: textView.selectedRange())
            model.restoreWords(selection.words)
        }

        func click(at characterIndex: Int) {
            guard let storage = textView?.textStorage, characterIndex >= 0, characterIndex < storage.length else { return }
            if let index = storage.attribute(.shotnixWord, at: characterIndex, effectiveRange: nil) as? Int, words.indices.contains(index) {
                model.seek(toWord: words[index])
            }
        }

        var hasCutWordsInSelection: Bool {
            guard let textView else { return false }
            return indices(in: textView.selectedRange()).words.contains { words.indices.contains($0) && !model.isIncluded(words[$0]) }
        }

        // MARK: Fixing words

        /// The field over words being fixed (VideoTranscriptFix.swift).
        private(set) var fixer: TranscriptWordFixer?

        /// Whether there are words to fix at the selection, or the cursor.
        var canFix: Bool {
            guard let textView else { return false }
            return fixTarget(for: textView.selectedRange()) != nil
        }

        /// Opens a small field over the selected words (or the word the
        /// cursor is in) to fix how they're written. `typing`: the key that
        /// opened it, typed over the selection as in any text; `pasting`:
        /// the clipboard goes there instead. False when there's no word.
        @discardableResult
        func beginFix(typing event: NSEvent? = nil, pasting: Bool = false) -> Bool {
            guard fixer == nil, let textView, let window = textView.window,
                  let target = fixTarget(for: textView.selectedRange()),
                  let frame = fieldFrame(for: target.words) else { return false }
            let span = Array(words[target.words])
            let original = VideoEditorModel.joinedWords(span.map(\.text))
            let caret = wordRanges[target.words.lowerBound].location
            let fixer = TranscriptWordFixer(text: original, font: Self.font, frame: frame) { [weak self] text, refocus in
                self?.endFix(span: span, original: original, text: text, refocus: refocus, caret: caret)
            }
            fixer.maxX = textView.bounds.maxX - 4
            self.fixer = fixer
            textView.addSubview(fixer.box)
            fixer.fit()
            guard window.makeFirstResponder(fixer.field), let editor = fixer.field.currentEditor() as? NSTextView else {
                fixer.box.removeFromSuperview()
                self.fixer = nil
                return false
            }
            if event == nil, !pasting, target.selection.length == 0 {
                editor.selectAll(nil)
            } else {
                editor.setSelectedRange(target.selection)
            }
            if let event {
                // The key comes again, first in line, now to the field: as a
                // key typed there, so accents and input methods (Japanese,
                // Chinese) compose as they do in any text field.
                NSApp.postEvent(event, atStart: true)
            } else if pasting {
                editor.paste(nil)
            }
            return true
        }

        private func endFix(span: [VideoTranscriptWord], original: String, text: String?, refocus: Bool, caret: Int) {
            guard let fixer else { return }
            self.fixer = nil
            if refocus, let textView, let window = textView.window {
                window.makeFirstResponder(textView)
                textView.setSelectedRange(NSRange(location: min(caret, textView.string.utf16.count), length: 0))
                // Esc arrives while the editor's key watcher is taking the
                // keyboard away from the field: take it back once that's
                // done, unless something else has it by then.
                DispatchQueue.main.async { [weak textView, weak window] in
                    guard let textView, let window, window.firstResponder === window || window.firstResponder == nil else { return }
                    window.makeFirstResponder(textView)
                }
            }
            fixer.box.removeFromSuperview()
            guard let text, text != original else { return }
            model.fixTranscriptWords(span, to: text)
        }

        /// The words a fix covers (those touched by the selection, or the
        /// word the cursor is in or beside) and where the selection falls in
        /// their text.
        private func fixTarget(for selection: NSRange) -> (words: ClosedRange<Int>, selection: NSRange)? {
            guard let storage = textView?.textStorage, storage.length > 0 else { return nil }
            func word(at location: Int) -> Int? {
                guard location >= 0, location < storage.length,
                      let index = storage.attribute(.shotnixWord, at: location, effectiveRange: nil) as? Int,
                      words.indices.contains(index), wordRanges.indices.contains(index) else { return nil }
                return index
            }
            let span: ClosedRange<Int>
            if selection.length > 0 {
                let found = indices(in: selection).words.filter { words.indices.contains($0) && wordRanges.indices.contains($0) }
                guard let first = found.first, let last = found.last else { return nil }
                span = first...last
            } else if let index = word(at: selection.location - 1) ?? word(at: selection.location) {
                span = index...index
            } else {
                return nil
            }
            // Where each word starts in the field's text.
            var starts: [Int] = []
            var length = 0
            for index in span {
                if index > span.lowerBound, VideoCaptionBuilder.needsSpace(between: words[index - 1].text, and: words[index].text) { length += 1 }
                starts.append(length)
                length += (words[index].text as NSString).length
            }
            // A selection edge between words goes to the nearer word's edge.
            func position(_ location: Int, isStart: Bool) -> Int {
                for (offset, index) in span.enumerated() {
                    let range = wordRanges[index]
                    if location < range.location {
                        guard !isStart, offset > 0 else { return starts[offset] }
                        return starts[offset - 1] + (words[index - 1].text as NSString).length
                    }
                    if location <= NSMaxRange(range) { return starts[offset] + location - range.location }
                }
                return length
            }
            let lower = position(selection.location, isStart: true)
            let upper = selection.length > 0 ? max(lower, position(NSMaxRange(selection), isStart: false)) : lower
            return (span, NSRange(location: lower, length: upper - lower))
        }

        /// Over the first line of the words, a little bigger than them.
        private func fieldFrame(for span: ClosedRange<Int>) -> NSRect? {
            guard let textView, let layoutManager = textView.layoutManager, let container = textView.textContainer,
                  wordRanges.indices.contains(span.lowerBound), wordRanges.indices.contains(span.upperBound) else { return nil }
            let first = wordRanges[span.lowerBound]
            let characters = NSRange(location: first.location, length: NSMaxRange(wordRanges[span.upperBound]) - first.location)
            let glyphs = layoutManager.glyphRange(forCharacterRange: characters, actualCharacterRange: nil)
            var line = NSRect.null
            layoutManager.enumerateEnclosingRects(forGlyphRange: glyphs, withinSelectedGlyphRange: NSRange(location: NSNotFound, length: 0), in: container) { rect, stop in
                line = rect
                stop.pointee = true
            }
            guard !line.isNull else { return nil }
            let origin = textView.textContainerOrigin
            let height: CGFloat = 22
            return NSRect(x: max(line.minX + origin.x - 6, 0), y: line.midY + origin.y - height / 2, width: line.width + 12, height: height)
        }

        func showFind() {
            guard let textView, let window = textView.window else { return }
            window.makeFirstResponder(textView)
            let sender = NSMenuItem()
            sender.tag = NSTextFinder.Action.showFindInterface.rawValue
            textView.performTextFinderAction(sender)
        }

        func playFromSelection() {
            guard let textView else { return }
            if let first = indices(in: textView.selectedRange()).words.first, words.indices.contains(first) {
                model.seek(toWord: words[first])
            }
            if !model.isPlaying { model.togglePlay() }
        }
    }
}

/// Read-only text view whose Delete key edits the VIDEO, and where typing
/// fixes the words (only their text) in a small field over them.
final class TranscriptTextView: NSTextView {
    weak var coordinator: VideoTranscriptEditor.Coordinator?
    /// A key with nothing to do here (typing where there's no word): the
    /// beep of any text you can't type in. Tests count them instead.
    static var refuse: () -> Void = { NSSound.beep() }

    override func keyDown(with event: NSEvent) {
        let modifiers = event.modifierFlags.intersection([.command, .shift, .option, .control])
        let key = event.charactersIgnoringModifiers?.lowercased() ?? ""
        switch (event.keyCode, modifiers) {
        case (51, []), (117, []):
            // Words (or a pause) are selected: ⌫ cuts them from the video.
            // With just a cursor, ⌫ takes the word before it (⌦ the one
            // after) — never a clip selected on the timeline.
            if selectedRange().length > 0 {
                coordinator?.deleteSelection()
            } else {
                coordinator?.deleteWord(before: event.keyCode == 51)
            }
        case (123, _), (124, _), (125, _), (126, _):
            // Arrows move through the text (⇧ extends the selection).
            super.keyDown(with: event)
        case (36, []), (76, []):
            // Return: fix the selected words (or the cursor's word).
            if coordinator?.beginFix() != true { Self.refuse() }
        default:
            if modifiers == [.command], key == "z" {
                coordinator?.model.undo()
            } else if modifiers == [.command, .shift], key == "z" {
                coordinator?.model.redo()
            } else if Self.types(event) {
                // Typing goes into the words, as in any text: a small field
                // opens over them with the key typed in. Letters never reach
                // the editor's one-key shortcuts from here (typing a word
                // used to add a text, an arrow, mute the sound…).
                if coordinator?.beginFix(typing: event) != true { Self.refuse() }
            } else if let model = coordinator?.model, MainActor.assumeIsolated({ model.handleKey(event) }) {
                // Space plays, and the rest works as anywhere in the editor.
            } else {
                super.keyDown(with: event)
            }
        }
    }

    /// A key that types a character. Space isn't one here: it plays, as
    /// everywhere in the editor.
    static func types(_ event: NSEvent) -> Bool {
        guard event.modifierFlags.intersection([.command, .control]).isEmpty,
              ![49, 36, 76, 48, 53, 51, 117].contains(event.keyCode),
              let scalar = event.charactersIgnoringModifiers?.unicodeScalars.first, scalar != " " else { return false }
        // Arrows, function keys, Home and End sit in the private-use range.
        if (0xF700...0xF8FF).contains(scalar.value) { return false }
        return !CharacterSet.controlCharacters.contains(scalar)
    }

    /// ⌘F / ⌘G search the transcript (the app menu has no Find item).
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command, .shift, .option, .control])
        guard window?.firstResponder === self else { return super.performKeyEquivalent(with: event) }
        if modifiers == [.command], event.charactersIgnoringModifiers?.lowercased() == "v" {
            // Pasting over words fixes them; the video stays as it is.
            if coordinator?.beginFix(pasting: true) != true { Self.refuse() }
            return true
        }
        let action: NSTextFinder.Action?
        switch (modifiers, event.charactersIgnoringModifiers?.lowercased() ?? "") {
        case ([.command], "f"): action = .showFindInterface
        case ([.command], "g"): action = .nextMatch
        case ([.command, .shift], "g"): action = .previousMatch
        default: action = nil
        }
        guard let action else { return super.performKeyEquivalent(with: event) }
        let sender = NSMenuItem()
        sender.tag = action.rawValue
        performTextFinderAction(sender)
        return true
    }

    override func mouseDown(with event: NSEvent) {
        super.mouseDown(with: event)
        // A plain click (no selection) jumps to the word under the pointer —
        // only when it's really on a word, not beside or after it.
        guard selectedRange().length == 0,
              let layoutManager, let textContainer else { return }
        let point = convert(event.locationInWindow, from: nil)
        let inContainer = CGPoint(x: point.x - textContainerOrigin.x, y: point.y - textContainerOrigin.y)
        var fraction: CGFloat = 0
        let glyph = layoutManager.glyphIndex(for: inContainer, in: textContainer, fractionOfDistanceThroughGlyph: &fraction)
        let glyphRect = layoutManager.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: textContainer)
        guard glyphRect.insetBy(dx: -1, dy: -2).contains(inContainer) else { return }
        coordinator?.click(at: layoutManager.characterIndexForGlyph(at: glyph))
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = NSMenu()
        // The items say themselves whether they can be used.
        menu.autoenablesItems = false
        let hasSelection = selectedRange().length > 0
        let fix = NSMenuItem(title: L("Fix Spelling…"), action: #selector(fixSpelling), keyEquivalent: "")
        fix.target = self
        fix.isEnabled = coordinator?.canFix == true
        menu.addItem(fix)
        let cut = NSMenuItem(title: L("Cut from Video"), action: #selector(cutFromVideo), keyEquivalent: "")
        cut.target = self
        cut.isEnabled = hasSelection
        menu.addItem(cut)
        if coordinator?.hasCutWordsInSelection == true {
            let restore = NSMenuItem(title: L("Restore"), action: #selector(restoreWords), keyEquivalent: "")
            restore.target = self
            menu.addItem(restore)
        }
        let play = NSMenuItem(title: L("Play from Here"), action: #selector(playFromHere), keyEquivalent: "")
        play.target = self
        menu.addItem(play)
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: L("Copy"), action: #selector(copy(_:)), keyEquivalent: ""))
        return menu
    }

    @objc private func fixSpelling() { coordinator?.beginFix() }
    @objc private func cutFromVideo() { coordinator?.deleteSelection() }
    @objc private func restoreWords() { coordinator?.restoreSelection() }
    @objc private func playFromHere() { coordinator?.playFromSelection() }
}

/// Keeps the text exactly as wide as what's visible, so every line wraps
/// at the panel's edge. Left to autoresizing, the text (made 300 wide)
/// grew by the panel's whole width when the panel first got one: 570 in a
/// 270-wide panel, every line cut off on the right.
final class TranscriptScrollView: NSScrollView {
    override func tile() {
        super.tile()
        guard let text = documentView else { return }
        let width = contentSize.width
        if abs(text.frame.width - width) > 0.5 {
            text.setFrameSize(NSSize(width: width, height: text.frame.height))
        }
    }
}

extension VideoEditorTheme {
    static let captionNS = NSColor(red: 0.2, green: 0.74, blue: 0.68, alpha: 1)
}
