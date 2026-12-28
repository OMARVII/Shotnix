import AppKit
import Carbon.HIToolbox
import Foundation

struct VideoDemoCursorSample: Codable, Equatable {
    var time: Double
    /// Video-normalized, y pointing DOWN. Values outside 0...1 mean the
    /// pointer was outside the captured area (the renderer fades it out).
    var x: Double
    var y: Double
}

struct VideoDemoClickEvent: Codable, Equatable, Identifiable {
    enum Button: String, Codable {
        case left
        case right
        case other
    }

    var id: UUID
    var time: Double
    var x: Double
    var y: Double
    var button: Button
    /// When the button was released (nil for recordings made before
    /// press tracking existed — the renderer assumes a quick tap).
    var endTime: Double?

    init(id: UUID = UUID(), time: Double, x: Double, y: Double, button: Button, endTime: Double? = nil) {
        self.id = id
        self.time = time
        self.x = x
        self.y = y
        self.button = button
        self.endTime = endTime
    }

    /// How long the button stayed down, clamped to something drawable.
    var pressDuration: Double {
        guard let endTime, endTime > time else { return 0.12 }
        return min(endTime - time, 30)
    }
}

/// One distinct pointer appearance captured during a recording (arrow,
/// I-beam, pointing hand, resize…) — stored as the system's own high-res
/// bitmap so the editor can redraw the real macOS cursor crisply at any
/// size and zoom.
struct VideoCursorShape: Codable, Equatable, Identifiable {
    var id: String
    /// Hot spot in points, top-left origin (NSCursor convention).
    var hotSpotX: Double
    var hotSpotY: Double
    /// Size in points.
    var width: Double
    var height: Double
    var pngData: Data
}

struct VideoCursorShapeEvent: Codable, Equatable {
    var time: Double
    var shapeID: String
}

struct VideoDemoRecordingMetadata: Codable, Equatable {
    var videoURLPath: String
    var createdAt: Date
    var duration: Double
    var sourceWidth: Double
    var sourceHeight: Double
    var fps: Int
    var nativeCursorVisible: Bool
    var cursorSamples: [VideoDemoCursorSample]
    var clickEvents: [VideoDemoClickEvent]
    /// Source pixels per screen point (2 on Retina) — sizes the rendered
    /// cursor exactly like the real one.
    var pointPixelScale: Double? = nil
    /// Source seconds when the screen changed (ScreenCaptureKit's dirty rects),
    /// at most one sample per 0.1 s — lets idle detection see typing and
    /// animations that the pointer data misses. nil for older recordings.
    var screenActivity: [Double]? = nil
    var cursorShapes: [VideoCursorShape]? = nil
    var cursorShapeEvents: [VideoCursorShapeEvent]? = nil
    /// Whether the editor should draw the pointer. nil (older sidecars)
    /// means "draw it only when it isn't already in the video pixels".
    var renderCursor: Bool? = nil
    /// Camera footage recorded alongside the screen.
    var webcam: VideoWebcamRecording? = nil
    /// Keyboard shortcuts pressed during the recording, and what was typed
    /// when "Show all keys" was on (never otherwise).
    var keystrokes: [VideoKeystrokeEvent]? = nil
    /// What each audio track carries, in file order.
    var audioTracks: [VideoAudioKind]? = nil
    /// Finds the recording again after a rename or a move on the same
    /// drive (the leftover-data cleanup looks it up).
    var bookmark: Data? = nil

    var shouldRenderCursor: Bool { renderCursor ?? !nativeCursorVisible }
}

/// The recording's own data (pointer path, clicks, shortcuts, camera):
/// found by the ID stamped on the video, so renaming or moving the file
/// keeps it; the path is the fallback.
enum VideoDemoSidecarStore {
    static func legacySidecarURL(for videoURL: URL) -> URL {
        videoURL
            .deletingPathExtension()
            .appendingPathExtension("shotnixvideo.json")
    }

    /// Tests watch where recordings' data is read (whether on the main thread).
    nonisolated(unsafe) static var loadObserver: ((_ videoURL: URL, _ onMainThread: Bool) -> Void)?

    static func load(for videoURL: URL, baseDirectory: URL? = nil) -> VideoDemoRecordingMetadata? {
        loadObserver?(videoURL, Thread.isMainThread)
        let folder = directory(baseDirectory: baseDirectory)
        let canonical = VideoFileIdentity.canonicalURL(videoURL)
        if let id = VideoFileIdentity.id(of: canonical),
           let metadata = load(from: folder.appendingPathComponent(VideoFileIdentity.idKey(id)).appendingPathExtension("json")) {
            return metadata
        }
        // Older names (by path) and the old file next to the video: move
        // them to the ID so a later rename keeps them.
        let pathURL = folder.appendingPathComponent(VideoFileIdentity.pathKey(canonical)).appendingPathExtension("json")
        let candidates = [
            pathURL,
            folder.appendingPathComponent(VideoFileIdentity.legacyKey(videoURL)).appendingPathExtension("json"),
            folder.appendingPathComponent(VideoFileIdentity.legacyKey(canonical)).appendingPathExtension("json"),
            legacySidecarURL(for: videoURL),
        ]
        for url in candidates {
            guard let metadata = load(from: url) else { continue }
            if VideoFileIdentity.ensureID(of: canonical) != nil || url != pathURL,
               save(metadata, for: videoURL, baseDirectory: baseDirectory) {
                // Written under its new name: the old one goes (a file that
                // can't take an ID keeps its path name, untouched).
                let newURL = VideoFileIdentity.id(of: canonical).map { folder.appendingPathComponent(VideoFileIdentity.idKey($0)).appendingPathExtension("json") } ?? pathURL
                if newURL != url { try? FileManager.default.removeItem(at: url) }
            }
            return metadata
        }
        return nil
    }

    /// A copy got its own ID: it keeps the recording's data.
    static func copyData(fromID old: String, toID new: String, baseDirectory: URL? = nil) {
        let folder = directory(baseDirectory: baseDirectory)
        let source = folder.appendingPathComponent(VideoFileIdentity.idKey(old)).appendingPathExtension("json")
        let destination = folder.appendingPathComponent(VideoFileIdentity.idKey(new)).appendingPathExtension("json")
        guard FileManager.default.fileExists(atPath: source.path), !FileManager.default.fileExists(atPath: destination.path) else { return }
        try? FileManager.default.copyItem(at: source, to: destination)
    }

    /// The recording was opened or added from where it is now: its data
    /// points there (a rename or move since recording included), so nothing
    /// mistakes it for gone. Returns the data as saved.
    static func recordLocation(of metadata: VideoDemoRecordingMetadata, for videoURL: URL, baseDirectory: URL? = nil) -> VideoDemoRecordingMetadata {
        let canonical = VideoFileIdentity.canonicalURL(videoURL)
        guard FileManager.default.fileExists(atPath: canonical.path),
              metadata.videoURLPath != canonical.path || metadata.bookmark == nil else { return metadata }
        var moved = metadata
        moved.videoURLPath = canonical.path
        moved.bookmark = try? canonical.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
        return save(moved, for: canonical, baseDirectory: baseDirectory) ? moved : metadata
    }

    @discardableResult
    static func save(_ metadata: VideoDemoRecordingMetadata, for videoURL: URL, baseDirectory: URL? = nil) -> Bool {
        let folder = directory(baseDirectory: baseDirectory)
        let canonical = VideoFileIdentity.canonicalURL(videoURL)
        let key = VideoFileIdentity.ensureID(of: canonical).map(VideoFileIdentity.idKey) ?? VideoFileIdentity.pathKey(canonical)
        let url = folder.appendingPathComponent(key).appendingPathExtension("json")
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(metadata)
            try data.write(to: url, options: .atomic)
            return true
        } catch {
            print("[Shotnix] Video metadata save failed: \(error)")
            return false
        }
    }

    private static func load(from url: URL) -> VideoDemoRecordingMetadata? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        do {
            let data = try Data(contentsOf: url)
            return try JSONDecoder().decode(VideoDemoRecordingMetadata.self, from: data)
        } catch {
            print("[Shotnix] Video metadata load failed: \(error)")
            return nil
        }
    }

    private static func directory(baseDirectory: URL?) -> URL {
        let root = baseDirectory ?? VideoStorageLocation.root
        return root
            .appendingPathComponent("Shotnix", isDirectory: true)
            .appendingPathComponent("VideoMetadata", isDirectory: true)
    }
}

@MainActor
final class VideoDemoRecordingMetadataRecorder {
    /// Cursor position sampling rate. 60Hz keeps fast flicks faithful; the
    /// editor's smoothing turns the samples into a fluid path.
    static let sampleRate = 60.0

    private let videoURL: URL
    private let pointPixelScale: Double?
    /// The screen area being recorded (AppKit space) and where it shows up
    /// in the video, normalized with y down — all of the frame, until a
    /// followed window moves or is resized and letterboxed.
    private var captureRect: CGRect
    private var videoRect = CGRect(x: 0, y: 0, width: 1, height: 1)
    private let sourcePixelSize: CGSize
    private let fps: Int
    private let nativeCursorVisible: Bool
    private let renderCursor: Bool
    private let recordsKeystrokes: Bool
    private let recordsAllKeys: Bool
    /// Host clock → video time: t=0 at the first frame, pauses cut out.
    private var timeline = RecordingTimeline()
    private var timer: Timer?
    private var buttonMonitor: Any?
    private var keyMonitor: Any?
    private var keyPresses: [VideoKeyPress] = []
    private var cursorSamples: [VideoDemoCursorSample] = []
    private var clickEvents: [VideoDemoClickEvent] = []
    private var openPresses: [VideoDemoClickEvent.Button: Int] = [:]
    private var cursorShapes: [String: VideoCursorShape] = [:]
    private var cursorShapeEvents: [VideoCursorShapeEvent] = []
    private var lastShapeProbe: CFTimeInterval = 0
    private var lastSampledPoint: CGPoint?
    private var shapeFingerprintCache: [ObjectIdentifier: String] = [:]

    init(videoURL: URL, captureRect: CGRect, sourcePixelSize: CGSize, fps: Int, nativeCursorVisible: Bool, renderCursor: Bool, recordsKeystrokes: Bool = false, recordsAllKeys: Bool = false) {
        self.videoURL = videoURL
        self.captureRect = captureRect
        self.pointPixelScale = captureRect.width > 0 ? Double(sourcePixelSize.width / captureRect.width) : nil
        self.sourcePixelSize = sourcePixelSize
        self.fps = fps
        self.nativeCursorVisible = nativeCursorVisible
        self.renderCursor = renderCursor
        self.recordsKeystrokes = recordsKeystrokes
        self.recordsAllKeys = recordsAllKeys
    }

    func start() {
        timeline.start(at: CACurrentMediaTime())
        sampleCursor(force: true)
        // .common so sampling keeps running while menus track or the user
        // drags — exactly the moments a demo needs the cursor most.
        let timer = Timer(timeInterval: 1.0 / Self.sampleRate, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.sampleCursor(force: false)
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer

        buttonMonitor = NSEvent.addGlobalMonitorForEvents(matching: [
            .leftMouseDown, .rightMouseDown, .otherMouseDown,
            .leftMouseUp, .rightMouseUp, .otherMouseUp,
        ]) { [weak self] event in
            let type = event.type
            MainActor.assumeIsolated {
                self?.recordButton(type)
            }
        }

        // Shortcuts only, unless "Show all keys" is on: the formatter drops
        // anything without ⌘/⌃/⌥ (plus Esc and F-keys), so typed text never
        // reaches the file. In password fields (secure input) it never does.
        if recordsKeystrokes, VideoKeystrokeFormatter.isAllowed {
            let allKeys = recordsAllKeys
            keyMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
                guard let press = VideoKeystrokeFormatter.press(
                    time: 0,
                    keyCode: event.keyCode,
                    characters: event.characters,
                    charactersIgnoringModifiers: event.charactersIgnoringModifiers,
                    modifiers: event.modifierFlags,
                    isRepeat: event.isARepeat,
                    includesTyping: allKeys && !IsSecureEventInputEnabled()
                ) else { return }
                MainActor.assumeIsolated {
                    self?.recordKeyPress(press)
                }
            }
        }
    }

    func recordKeyPress(_ press: VideoKeyPress) {
        guard let time = elapsedTime else { return }
        var press = press
        press.time = time
        keyPresses.append(press)
    }

    /// Pausing the recording pauses the data: nothing is sampled until
    /// `resume`, and later timestamps skip the gap like the video does.
    func pause(at host: CFTimeInterval) {
        guard !timeline.isPaused else { return }
        sampleCursor(force: true)
        timeline.pause(at: host)
    }

    func resume(at host: CFTimeInterval) {
        guard timeline.isPaused else { return }
        timeline.resume(at: host)
        sampleCursor(force: true)
    }

    /// A followed window moved or was resized: new positions map into its
    /// new place in the video.
    func updateCapture(screenRect: CGRect, videoRect: CGRect) {
        guard screenRect != captureRect || videoRect != self.videoRect else { return }
        captureRect = screenRect
        self.videoRect = videoRect
        sampleCursor(force: true)
    }

    /// Re-anchors t=0 to the host time of the first video frame so
    /// cursor/click timestamps align with the video timeline. Samples taken
    /// before the first frame are shifted back; the newest pre-frame cursor
    /// sample is clamped to t=0 so the cursor has a known starting position.
    func alignStart(to wallClockTime: CFTimeInterval) {
        guard let startedAt = timeline.origin else { return }
        let offset = wallClockTime - startedAt
        guard offset > 0 else { return }
        timeline.reanchor(to: wallClockTime)

        var shiftedSamples: [VideoDemoCursorSample] = []
        for sample in cursorSamples {
            let time = sample.time - offset
            if time < 0 {
                // Samples are chronological, so this keeps only the newest pre-frame one.
                shiftedSamples = [VideoDemoCursorSample(time: 0, x: sample.x, y: sample.y)]
            } else {
                shiftedSamples.append(VideoDemoCursorSample(time: time, x: sample.x, y: sample.y))
            }
        }
        cursorSamples = shiftedSamples

        clickEvents = clickEvents.compactMap { event in
            let time = event.time - offset
            guard time >= 0 else { return nil }
            return VideoDemoClickEvent(
                id: event.id,
                time: time,
                x: event.x,
                y: event.y,
                button: event.button,
                endTime: event.endTime.map { max($0 - offset, time) }
            )
        }

        var shiftedShapes: [VideoCursorShapeEvent] = []
        for event in cursorShapeEvents {
            let time = event.time - offset
            if time < 0 {
                shiftedShapes = [VideoCursorShapeEvent(time: 0, shapeID: event.shapeID)]
            } else {
                shiftedShapes.append(VideoCursorShapeEvent(time: time, shapeID: event.shapeID))
            }
        }
        cursorShapeEvents = shiftedShapes

        keyPresses = keyPresses.compactMap { press in
            var moved = press
            moved.time -= offset
            return moved.time >= 0 ? moved : nil
        }
    }

    func finish(duration: Double) -> VideoDemoRecordingMetadata {
        timer?.invalidate()
        timer = nil
        if let buttonMonitor {
            NSEvent.removeMonitor(buttonMonitor)
            self.buttonMonitor = nil
        }
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
        sampleCursor(force: true)

        // Presses still held at stop end with the recording.
        let end = max(duration, 0)
        for index in openPresses.values where clickEvents.indices.contains(index) {
            clickEvents[index].endTime = max(end, clickEvents[index].time)
        }
        openPresses.removeAll()

        let usedShapeIDs = Set(cursorShapeEvents.map(\.shapeID))
        let shapes = cursorShapes.values
            .filter { usedShapeIDs.contains($0.id) }
            .sorted { $0.id < $1.id }

        return VideoDemoRecordingMetadata(
            videoURLPath: videoURL.path,
            createdAt: Date(),
            duration: end,
            sourceWidth: Double(max(sourcePixelSize.width, 1)),
            sourceHeight: Double(max(sourcePixelSize.height, 1)),
            fps: fps,
            nativeCursorVisible: nativeCursorVisible,
            cursorSamples: cursorSamples,
            clickEvents: clickEvents,
            pointPixelScale: pointPixelScale,
            cursorShapes: shapes.isEmpty ? nil : shapes,
            cursorShapeEvents: cursorShapeEvents.isEmpty ? nil : cursorShapeEvents,
            renderCursor: renderCursor,
            // The stop shortcut itself isn't part of the demo.
            keystrokes: VideoTypingLines.events(from: keyPresses.filter { $0.time < end - 0.05 }),
            // Renamed or moved later, it can still be found.
            bookmark: try? videoURL.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
        )
    }

    private func sampleCursor(force: Bool) {
        guard let time = elapsedTime else { return }
        let point = normalizedPoint(for: NSEvent.mouseLocation)
        let moved = lastSampledPoint.map { abs($0.x - point.x) > 0.00005 || abs($0.y - point.y) > 0.00005 } ?? true
        // Stationary stretches collapse to one sample every ~0.25s — the
        // path stays exact while long idle recordings stay small.
        if force || moved || (cursorSamples.last.map { time - $0.time >= 0.25 } ?? true) {
            cursorSamples.append(VideoDemoCursorSample(time: time, x: point.x, y: point.y))
            lastSampledPoint = point
        }
        probeCursorShape(force: force, moved: moved)
    }

    /// Reads the system pointer appearance (~8x/s while moving, ~2x/s
    /// otherwise; each probe costs a few ms) and records changes.
    private func probeCursorShape(force: Bool, moved: Bool) {
        let now = CACurrentMediaTime()
        let interval = moved ? 0.12 : 0.5
        guard force || now - lastShapeProbe >= interval else { return }
        lastShapeProbe = now
        guard let time = elapsedTime,
              let cursor = NSCursor.currentSystem,
              let shapeID = registerShape(cursor) else { return }
        if cursorShapeEvents.last?.shapeID != shapeID {
            cursorShapeEvents.append(VideoCursorShapeEvent(time: time, shapeID: shapeID))
        }
    }

    private func registerShape(_ cursor: NSCursor) -> String? {
        let image = cursor.image
        let size = image.size
        guard size.width > 0, size.height > 0 else { return nil }
        // The smallest bitmap is enough to tell cursors apart cheaply.
        let reps = image.representations.compactMap { $0 as? NSBitmapImageRep }
        guard let smallest = reps.min(by: { $0.pixelsWide < $1.pixelsWide }),
              let largest = reps.max(by: { $0.pixelsWide < $1.pixelsWide }) else { return nil }
        var hasher = Hasher()
        hasher.combine(Int(size.width * 10))
        hasher.combine(Int(size.height * 10))
        hasher.combine(Int(cursor.hotSpot.x * 10))
        hasher.combine(Int(cursor.hotSpot.y * 10))
        if let data = smallest.bitmapData {
            let count = smallest.bytesPerRow * smallest.pixelsHigh
            hasher.combine(bytes: UnsafeRawBufferPointer(start: data, count: count))
        }
        let id = String(format: "c%016llx", UInt64(bitPattern: Int64(hasher.finalize())))
        if cursorShapes[id] == nil,
           let png = largest.representation(using: .png, properties: [:]) {
            cursorShapes[id] = VideoCursorShape(
                id: id,
                hotSpotX: cursor.hotSpot.x,
                hotSpotY: cursor.hotSpot.y,
                width: size.width,
                height: size.height,
                pngData: png
            )
        }
        return cursorShapes[id] == nil ? nil : id
    }

    private func recordButton(_ type: NSEvent.EventType) {
        let button: VideoDemoClickEvent.Button
        let isDown: Bool
        switch type {
        case .leftMouseDown: (button, isDown) = (.left, true)
        case .rightMouseDown: (button, isDown) = (.right, true)
        case .otherMouseDown: (button, isDown) = (.other, true)
        case .leftMouseUp: (button, isDown) = (.left, false)
        case .rightMouseUp: (button, isDown) = (.right, false)
        case .otherMouseUp: (button, isDown) = (.other, false)
        default: return
        }

        let point = normalizedPoint(for: NSEvent.mouseLocation)
        if isDown {
            // Presses outside the captured area (or while paused) are not part of the demo.
            guard let time = elapsedTime, (0...1).contains(point.x), (0...1).contains(point.y) else { return }
            clickEvents.append(VideoDemoClickEvent(time: time, x: point.x, y: point.y, button: button))
            openPresses[button] = clickEvents.count - 1
            // A press often changes the pointer (closed hand, I-beam) — look now.
            probeCursorShape(force: true, moved: true)
        } else if let index = openPresses.removeValue(forKey: button), clickEvents.indices.contains(index) {
            // Released during a pause: the press ends where the pause began.
            let time = elapsedTime ?? timeline.duration(at: CACurrentMediaTime())
            clickEvents[index].endTime = max(time, clickEvents[index].time)
        }
    }

    /// Video seconds now; nil while paused.
    private var elapsedTime: Double? {
        timeline.time(at: CACurrentMediaTime()).map { max($0, 0) }
    }

    /// Video-normalized point, y down. NOT clamped: positions outside the
    /// captured area are kept (within a margin) so the rendered cursor can
    /// leave the frame naturally instead of sticking to its edge.
    private func normalizedPoint(for screenPoint: NSPoint) -> CGPoint {
        guard captureRect.width > 0, captureRect.height > 0 else { return CGPoint(x: -1, y: -1) }
        let point = Self.videoPoint(for: screenPoint, captureRect: captureRect, videoRect: videoRect)
        return CGPoint(x: min(max(point.x, -0.5), 1.5), y: min(max(point.y, -0.5), 1.5))
    }

    /// A screen point (AppKit space) → video-normalized, y down, given where
    /// the captured area appears in the video.
    nonisolated static func videoPoint(for screenPoint: CGPoint, captureRect: CGRect, videoRect: CGRect) -> CGPoint {
        let u = (screenPoint.x - captureRect.minX) / captureRect.width
        let v = 1 - ((screenPoint.y - captureRect.minY) / captureRect.height)
        return CGPoint(x: videoRect.minX + u * videoRect.width, y: videoRect.minY + v * videoRect.height)
    }
}
