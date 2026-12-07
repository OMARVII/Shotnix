import AppKit

// MARK: - Fixing words in the transcript

extension VideoEditorModel {
    /// Fixes how words are written, right in the transcript ("donogram" to
    /// "odontogram"): only the captions change, never the video. Words that
    /// stay keep their times and a word typed over another takes its time,
    /// so cutting by text still lands on the voice.
    func fixTranscriptWords(_ span: [VideoTranscriptWord], to text: String) {
        guard let captions = Self.fixingWords(span, to: text, in: project.captions) else { return }
        mutate { $0.captions = captions }
    }

    /// The captions with `span` (words next to each other in the transcript,
    /// shown joined the way the transcript joins them) written as `text`.
    /// Nil when nothing changes, or the words aren't there any more.
    nonisolated static func fixingWords(_ span: [VideoTranscriptWord], to text: String, in captions: [VideoCaptionLine]) -> [VideoCaptionLine]? {
        let typed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !span.isEmpty, !typed.isEmpty else { return nil }
        for word in span {
            guard let line = captions.first(where: { $0.id == word.lineID }),
                  line.words.indices.contains(word.index),
                  line.words[word.index].text == word.text else { return nil }
        }
        let texts = span.map(\.text)
        let count = texts.count
        let gaps = (0..<count).map { index in
            index + 1 < count && VideoCaptionBuilder.needsSpace(between: texts[index], and: texts[index + 1]) ? " " : ""
        }
        let characters = Array(typed)
        // A word stays as it was only where it still ends (or starts) a word
        // in what was typed: "cat" isn't kept in "cats".
        func isBoundary(_ before: Character?, _ after: Character?) -> Bool {
            guard let before, let after else { return true }
            return before.isWhitespace || after.isWhitespace
                || (VideoCaptionBuilder.isUnspaced(before) && VideoCaptionBuilder.isUnspaced(after))
        }
        // The words at either end that weren't changed.
        var head = 0
        var prefix = ""
        while head < count {
            let next = prefix + texts[head] + gaps[head]
            guard typed.hasPrefix(next), next.count <= characters.count,
                  isBoundary(next.last, next.count < characters.count ? characters[next.count] : nil) else { break }
            prefix = next
            head += 1
        }
        var tail = 0
        var suffix = ""
        while head + tail < count {
            let index = count - 1 - tail
            let next = (index > head ? gaps[index - 1] : "") + texts[index] + suffix
            let start = characters.count - next.count
            guard typed.hasSuffix(next), start >= prefix.count,
                  isBoundary(start > 0 ? characters[start - 1] : nil, next.first) else { break }
            suffix = next
            tail += 1
        }
        let middle = Array(span[head..<(count - tail)])
        let middleText = String(characters[prefix.count..<(characters.count - suffix.count)]).trimmingCharacters(in: .whitespacesAndNewlines)
        let tokens = middleText.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !middle.isEmpty || !tokens.isEmpty else { return nil }

        var result = captions
        var touched: Set<UUID> = []
        func replace(_ lineID: UUID, _ indices: [Int], with tokens: [String]) {
            guard let lineIndex = result.firstIndex(where: { $0.id == lineID }), let first = indices.first, let last = indices.last else { return }
            var line = result[lineIndex]
            let old = line.words
            let new = tokens.isEmpty ? [] : retimedWords(for: tokens.joined(separator: " "), previous: indices.map { old[$0] }, start: line.start, end: line.end)
            var words = old.enumerated().filter { !indices.contains($0.offset) }.map(\.element)
            words.insert(contentsOf: new, at: min(first, words.count))
            // Only the changed words' part of the text: the rest of the line
            // stays exactly as it was written.
            if let ranges = wordRanges(old.map(\.text), in: line.text) {
                let range = ranges[first].lowerBound..<ranges[last].upperBound
                if tokens.isEmpty {
                    removeWithSpace(range, from: &line.text)
                } else {
                    line.text.replaceSubrange(range, with: tokens.joined(separator: " "))
                }
            } else {
                line.text = joinedWords(words.map(\.text))
            }
            line.words = words
            result[lineIndex] = line
            touched.insert(lineID)
        }

        func insert(_ tokens: [String], after: Bool, anchor: VideoTranscriptWord) {
            guard let lineIndex = result.firstIndex(where: { $0.id == anchor.lineID }) else { return }
            var line = result[lineIndex]
            let old = line.words
            let index = anchor.index
            // In the silence beside the word, about a word's length each.
            let all = captions.flatMap(\.words)
            let room = 0.3 * Double(tokens.count)
            let lower: Double
            let upper: Double
            if after {
                lower = old[index].end
                upper = min(max(lower, all.map(\.start).filter { $0 >= lower }.min() ?? lower), lower + room)
            } else {
                upper = old[index].start
                lower = max(min(upper, all.map(\.end).filter { $0 <= upper }.max() ?? upper), upper - room)
            }
            var words = old
            words.insert(contentsOf: spread(tokens, from: lower, to: upper), at: after ? index + 1 : index)
            if let ranges = wordRanges(old.map(\.text), in: line.text) {
                let typed = tokens.joined(separator: " ")
                if after {
                    let space = VideoCaptionBuilder.needsSpace(between: old[index].text, and: tokens[0]) ? " " : ""
                    line.text.insert(contentsOf: space + typed, at: ranges[index].upperBound)
                } else {
                    let space = VideoCaptionBuilder.needsSpace(between: tokens[tokens.count - 1], and: old[index].text) ? " " : ""
                    line.text.insert(contentsOf: typed + space, at: ranges[index].lowerBound)
                }
            } else {
                line.text = joinedWords(words.map(\.text))
            }
            line.words = words
            result[lineIndex] = line
            touched.insert(anchor.lineID)
        }

        if middle.isEmpty {
            // Only words added: beside the word before them (or after).
            if head > 0 {
                insert(tokens, after: true, anchor: span[head - 1])
            } else {
                insert(tokens, after: false, anchor: span[head])
            }
        } else {
            // The typed words go where the first changed word was; changed
            // words in later lines leave the captions.
            var lines: [UUID] = []
            for word in middle where !lines.contains(word.lineID) { lines.append(word.lineID) }
            for (order, lineID) in lines.enumerated() {
                let indices = middle.filter { $0.lineID == lineID }.map(\.index).sorted()
                replace(lineID, indices, with: order == 0 ? tokens : [])
            }
        }
        result.removeAll { touched.contains($0.id) && $0.words.isEmpty && $0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        return result == captions ? nil : result
    }

    /// Where each word is in a caption line's text, in order. Nil when the
    /// text doesn't read as those words (only spaces and punctuation may sit
    /// between them).
    nonisolated static func wordRanges(_ words: [String], in text: String) -> [Range<String.Index>]? {
        var ranges: [Range<String.Index>] = []
        var cursor = text.startIndex
        for word in words {
            guard !word.isEmpty, let range = text.range(of: word, range: cursor..<text.endIndex) else { return nil }
            let between = text[cursor..<range.lowerBound]
            guard between.allSatisfy({ $0.isWhitespace || $0.isPunctuation }) else { return nil }
            ranges.append(range)
            cursor = range.upperBound
        }
        return ranges
    }

    /// Words written out the way the transcript shows them.
    nonisolated static func joinedWords(_ words: [String]) -> String {
        var text = ""
        var previous: String?
        for word in words {
            if let previous, VideoCaptionBuilder.needsSpace(between: previous, and: word) { text += " " }
            text += word
            previous = word
        }
        return text
    }

    private nonisolated static func removeWithSpace(_ range: Range<String.Index>, from text: inout String) {
        var lower = range.lowerBound
        var upper = range.upperBound
        if upper < text.endIndex, text[upper].isWhitespace {
            upper = text.index(after: upper)
        } else if lower > text.startIndex, text[text.index(before: lower)].isWhitespace {
            lower = text.index(before: lower)
        }
        text.removeSubrange(lower..<upper)
    }
}

// MARK: - The field

/// The small field over words being fixed in the transcript: Return (or
/// clicking elsewhere) keeps what's typed, Esc leaves the words as they
/// were. Only the text changes, never the video.
@MainActor
final class TranscriptWordFixer: NSObject, NSTextFieldDelegate {
    /// What goes over the words: a solid box with the field in it, so the
    /// words under it never show through.
    let box: TranscriptFixBox
    let field: NSTextField
    /// The box's right edge stays left of this (the text's width).
    var maxX: CGFloat = .greatestFiniteMagnitude
    private let font: NSFont
    private let minWidth: CGFloat
    private static let inset: CGFloat = 6
    /// The text, or nil to leave the words; whether the transcript should
    /// take the keyboard back (not when a click sent it elsewhere).
    private let done: (String?, Bool) -> Void
    private var finished = false
    private var cancelled = false
    private nonisolated(unsafe) var cancelObserver: NSObjectProtocol?

    init(text: String, font: NSFont, frame: NSRect, done: @escaping (String?, Bool) -> Void) {
        box = TranscriptFixBox(frame: frame)
        field = NSTextField(frame: .zero)
        self.font = font
        minWidth = frame.width
        self.done = done
        super.init()
        field.stringValue = text
        field.font = font
        field.isBezeled = false
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.cell?.wraps = false
        field.lineBreakMode = .byClipping
        field.delegate = self
        field.toolTip = L("Return saves, Esc leaves the words as they were. Only the text changes, not the video.")
        field.setAccessibilityLabel(L("Fix Spelling…"))
        let height = field.intrinsicContentSize.height
        field.frame = NSRect(x: Self.inset, y: ((frame.height - height) / 2).rounded(), width: frame.width - 2 * Self.inset, height: height)
        field.autoresizingMask = [.width]
        box.addSubview(field)
        // The editor's key watcher takes Esc before the field sees it, and
        // says so first.
        cancelObserver = NotificationCenter.default.addObserver(forName: .videoEditorTypingWillCancel, object: nil, queue: nil) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.field.currentEditor() != nil else { return }
                self.cancelled = true
            }
        }
    }

    deinit {
        if let cancelObserver { NotificationCenter.default.removeObserver(cancelObserver) }
    }

    /// As wide as its text (at least the words it covers), kept inside
    /// the transcript.
    func fit() {
        let text = (field.stringValue as NSString).size(withAttributes: [.font: font]).width + 2 * Self.inset + 8
        var frame = box.frame
        frame.size.width = min(max(text, minWidth), max(maxX - 2, 40))
        frame.origin.x = max(2, min(frame.origin.x, maxX - frame.width))
        box.frame = frame
    }

    func controlTextDidChange(_ notification: Notification) {
        fit()
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.insertNewline(_:)), #selector(NSResponder.insertTab(_:)), #selector(NSResponder.insertBacktab(_:)):
            finish(field.stringValue, refocus: true)
            return true
        case #selector(NSResponder.cancelOperation(_:)):
            finish(nil, refocus: true)
            return true
        default:
            return false
        }
    }

    func controlTextDidEndEditing(_ notification: Notification) {
        // A click elsewhere keeps what's typed, and the click goes where it
        // was meant; Esc leaves the words.
        finish(cancelled ? nil : field.stringValue, refocus: cancelled)
    }

    private func finish(_ text: String?, refocus: Bool) {
        guard !finished else { return }
        finished = true
        done(text, refocus)
    }
}

/// Rounded, solid, with an accent-colored edge: plainly where you type.
final class TranscriptFixBox: NSView {
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = 6
        layer?.borderWidth = 1.5
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        // In the view's own appearance (light or dark).
        layer?.backgroundColor = NSColor.textBackgroundColor.cgColor
        layer?.borderColor = NSColor.controlAccentColor.cgColor
    }
}
