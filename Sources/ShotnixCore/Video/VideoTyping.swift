import Foundation

// "Show all keys": besides shortcuts, a recording can keep what was typed.
// Off by default, chosen before recording, and never while macOS protects
// the keyboard (password fields).

/// One letter of a typed line, or a Backspace that takes one away.
struct VideoTypedKey: Codable, Equatable {
    /// Source seconds.
    var time: Double
    var text: String

    static let backspace = "\u{8}"

    /// What the keys spell, with Backspace taking letters away and without
    /// the space that sets a word apart from the one before.
    static func text(of keys: some Sequence<VideoTypedKey>) -> String {
        var result = ""
        for key in keys {
            if key.text == backspace { _ = result.popLast() } else { result += key.text }
        }
        return String(result.drop { $0 == " " })
    }

    /// Written in Hebrew, Arabic or a script next to them.
    static func isRightToLeft(_ text: String) -> Bool {
        text.unicodeScalars.first { $0.properties.isAlphabetic }.map { (0x0590...0x08FF).contains($0.value) } ?? false
    }
}

extension VideoKeystrokeEvent {
    /// Typed rather than a shortcut: "Show typed text" hides these.
    var isTyped: Bool { typing?.isEmpty == false }
    /// A typed line that fills in letter by letter (a lone letter is a keycap).
    var isTypedLine: Bool { (typing?.count ?? 0) > 1 }
    /// Source seconds of every key in it.
    var times: [Double] { typing.map { $0.map(\.time) } ?? [time] }

    /// Moved to other source times (recordings reordered, a late start).
    func retimed(_ map: (Double) -> Double) -> VideoKeystrokeEvent {
        VideoKeystrokeEvent(id: id, time: map(time), keys: keys, typing: typing?.map { VideoTypedKey(time: map($0.time), text: $0.text) })
    }

    /// Only the keys pressed at times that stay; nil when none do.
    func keeping(_ stays: (Double) -> Bool) -> VideoKeystrokeEvent? {
        guard isTypedLine, let typing else { return stays(time) ? self : nil }
        let kept = typing.filter { stays($0.time) }
        if kept.count == typing.count { return self }
        let text = VideoTypedKey.text(of: kept)
        guard let first = kept.first, !text.isEmpty else { return nil }
        return VideoKeystrokeEvent(id: id, time: first.time, keys: [text], typing: kept)
    }
}

/// A key press as the recorder hears it.
struct VideoKeyPress: Equatable {
    var time: Double
    var keys: [String]
    /// What it types: a letter, a space, "\r", "\t", or a Backspace. nil
    /// for shortcuts and keys that type nothing (arrows, esc, F-keys).
    var typed: String?
    /// The key is being held down.
    var isRepeat = false
}

/// Joins typed letters into lines, so a video shows "npm install ↩"
/// instead of eleven single letters.
enum VideoTypingLines {
    /// A longer pause starts a new line.
    static let pause = 1.2
    static let maximumLength = 28

    static func events(from presses: [VideoKeyPress]) -> [VideoKeystrokeEvent] {
        var events: [VideoKeystrokeEvent] = []
        var line: [VideoTypedKey] = []

        func flush() {
            defer { line = [] }
            guard let first = line.first else { return }
            if line.allSatisfy({ $0.text == first.text }) {
                // One key, or the same one again (J J J): keycaps.
                let upper = first.text.uppercased()
                let label = first.text == " " ? "Space" : (upper.count == first.text.count ? upper : first.text)
                events += line.map { VideoKeystrokeEvent(time: $0.time, keys: [label], typing: [$0]) }
            } else {
                events.append(VideoKeystrokeEvent(time: first.time, keys: [VideoTypedKey.text(of: line)], typing: line))
            }
        }
        func keycap(_ press: VideoKeyPress) {
            flush()
            guard !press.isRepeat else { return }
            events.append(VideoKeystrokeEvent(time: press.time, keys: press.keys))
        }

        for press in presses {
            if let last = line.last, press.time - last.time > pause { flush() }
            guard let typed = press.typed else {
                if !press.isRepeat { keycap(press) }
                continue
            }
            switch typed {
            case VideoTypedKey.backspace:
                if VideoTypedKey.text(of: line).count > 1 {
                    line.append(VideoTypedKey(time: press.time, text: typed))
                } else {
                    keycap(press)
                }
            case "\r", "\t":
                if VideoTypedKey.text(of: line).isEmpty {
                    keycap(press)
                } else {
                    let space = VideoTypedKey.text(of: line).hasSuffix(" ") ? "" : " "
                    line.append(VideoTypedKey(time: press.time, text: space + (press.keys.last ?? "")))
                    flush()
                }
            default:
                // Holding J to scroll is one press; "nooo" is typing.
                if press.isRepeat, line.allSatisfy({ $0.text == typed }) { continue }
                line.append(VideoTypedKey(time: press.time, text: typed))
                if VideoTypedKey.text(of: line).count > maximumLength {
                    let rest = Array(line[wrapIndex(line)...])
                    line.removeLast(rest.count)
                    flush()
                    line = rest
                }
            }
        }
        flush()
        return events
    }

    /// Where the word being typed starts (a word longer than a line is
    /// split at its last letter).
    private static func wrapIndex(_ line: [VideoTypedKey]) -> Int {
        var erased = 0
        for index in line.indices.dropLast().reversed() {
            if line[index].text == VideoTypedKey.backspace {
                erased += 1
            } else if erased > 0 {
                erased -= 1
            } else if line[index].text == " " {
                return index + 1
            }
        }
        return line.count - 1
    }
}
