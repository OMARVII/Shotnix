import AppKit
import AVFoundation
import CoreImage
import CoreVideo

// MARK: - Model

/// A video annotation's clip: how long one play takes, and its sound.
/// The picture's place, size and opacity live in `VideoOverlayImage`, like
/// any picture's.
struct VideoOverlayVideo: Codable, Equatable {
    /// Seconds one play takes.
    var duration: Double
    var hasSound: Bool
    /// "Play its sound" (off: the clip plays silent).
    var soundOn: Bool = true
    /// 0–1.
    var volume: Double = 1

    init(duration: Double, hasSound: Bool, soundOn: Bool = true, volume: Double = 1) {
        self.duration = duration
        self.hasSound = hasSound
        self.soundOn = soundOn
        self.volume = volume
    }

    private enum CodingKeys: String, CodingKey { case duration, hasSound, soundOn, volume }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        duration = try c.decodeIfPresent(Double.self, forKey: .duration) ?? 0
        hasSound = try c.decodeIfPresent(Bool.self, forKey: .hasSound) ?? false
        soundOn = try c.decodeIfPresent(Bool.self, forKey: .soundOn) ?? true
        volume = try c.decodeIfPresent(Double.self, forKey: .volume) ?? 1
    }

    /// How loud it plays in the mix (0: silent).
    var level: Double { hasSound && soundOn ? min(max(volume, 0), 1) : 0 }
}

// MARK: - The file

/// A clip file, opened: its picture and its sound.
struct VideoOverlayClipFile {
    let asset: AVURLAsset
    let video: AVAssetTrack
    let audio: AVAssetTrack?
    /// Where the picture has media, in the file's own time.
    let videoRange: CMTimeRange
    let audioRange: CMTimeRange?
    /// Upright pixel size.
    let size: CGSize
    /// Turns a stored frame upright with its origin at zero (top-down, like
    /// AVFoundation's transforms).
    let orientation: CGAffineTransform
    /// Seconds one frame shows.
    let frameDuration: Double

    /// Seconds one play takes.
    var duration: Double { videoRange.duration.seconds }

    static func load(_ url: URL) async -> VideoOverlayClipFile? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        guard let video = try? await asset.loadTracks(withMediaType: .video).first,
              let range = try? await video.load(.timeRange), range.duration.isNumeric, range.duration.seconds > 0.01,
              let natural = try? await video.load(.naturalSize), natural.width > 0, natural.height > 0 else { return nil }
        let preferred = (try? await video.load(.preferredTransform)) ?? .identity
        let rect = CGRect(origin: .zero, size: natural).applying(preferred)
        let orientation = preferred.concatenating(CGAffineTransform(translationX: -rect.minX, y: -rect.minY))
        let minimum = (try? await video.load(.minFrameDuration))?.seconds ?? 0
        let nominal = Double((try? await video.load(.nominalFrameRate)) ?? 0)
        let frame = minimum.isFinite && minimum > 0.002 && minimum < 1 ? minimum : (nominal > 1 ? 1 / nominal : 1.0 / 30)
        var audio: AVAssetTrack?
        var audioRange: CMTimeRange?
        if let track = try? await asset.loadTracks(withMediaType: .audio).first,
           let available = try? await track.load(.timeRange), available.duration.isNumeric, available.duration.seconds > 0.01 {
            audio = track
            audioRange = available
        }
        return VideoOverlayClipFile(
            asset: asset,
            video: video,
            audio: audio,
            videoRange: range,
            audioRange: audioRange,
            size: CGSize(width: abs(rect.width), height: abs(rect.height)),
            orientation: orientation,
            frameDuration: frame
        )
    }
}

// MARK: - Where the clips play

/// Lays each video annotation's clip along the edit: it plays at its own
/// speed (a sped-up part of the recording doesn't speed it up), from where
/// it left off when a part of the timeline was moved away, and starts over
/// (Loop) or holds its last frame when its bar is longer than the clip.
enum VideoOverlayClipLayout {
    /// The most clips that play at one moment.
    static let maxLanes = 4

    /// One stretch of an annotation on the timeline.
    struct Placement: Equatable {
        let effectID: UUID
        let path: String
        /// Seconds on the built edit's timeline.
        let start: Double
        let end: Double
        /// Clip seconds already played when it starts.
        let entry: Double
        let loops: Bool
        let clipDuration: Double
        let frameDuration: Double
        /// Which composition track it plays on.
        var lane = 0
    }

    /// A stretch of the clip on a lane.
    struct Piece: Equatable {
        let effectID: UUID
        /// Timeline seconds.
        let start: Double
        /// Seconds into the clip.
        let clipStart: Double
        let length: Double
        /// The clip's last frame, held (silent).
        let holds: Bool
        /// The bar ends here before the clip does (its sound fades out).
        var cutShort = false

        var end: Double { start + length }
    }

    /// Where every video annotation plays. `ranges` gives an annotation's
    /// stretches on the whole timeline; `origin` is where this edit starts on
    /// it (a part exported on its own) and `duration` how long the edit is.
    /// Annotations past `maxLanes` at one moment are `dropped` there.
    static func placements(
        effects: [VideoDemoOverlayEffect],
        ranges: (VideoDemoOverlayEffect) -> [ClosedRange<Double>],
        clips: [String: (duration: Double, frame: Double)],
        origin: Double = 0,
        duration: Double
    ) -> (placements: [Placement], dropped: [UUID]) {
        var all: [Placement] = []
        for effect in effects where effect.kind == .video {
            guard let image = effect.image, let clip = clips[image.path], clip.duration > 0.01 else { continue }
            // Moved-apart stretches play on from where the last one stopped.
            var played = 0.0
            for range in ranges(effect) {
                defer { played += range.upperBound - range.lowerBound }
                let start = max(range.lowerBound - origin, 0)
                let end = min(range.upperBound - origin, duration)
                guard end - start > 0.001 else { continue }
                all.append(Placement(
                    effectID: effect.id,
                    path: image.path,
                    start: start,
                    end: end,
                    entry: played + (start + origin - range.lowerBound),
                    loops: image.loops,
                    clipDuration: clip.duration,
                    frameDuration: clip.frame
                ))
            }
        }
        all.sort { $0.start != $1.start ? $0.start < $1.start : $0.effectID.uuidString < $1.effectID.uuidString }
        var laneEnds: [Double] = []
        var placed: [Placement] = []
        var dropped: [UUID] = []
        for var placement in all {
            if let lane = laneEnds.firstIndex(where: { $0 <= placement.start + 0.0005 }) {
                placement.lane = lane
                laneEnds[lane] = placement.end
            } else if laneEnds.count < maxLanes {
                placement.lane = laneEnds.count
                laneEnds.append(placement.end)
            } else {
                if !dropped.contains(placement.effectID) { dropped.append(placement.effectID) }
                continue
            }
            placed.append(placement)
        }
        return (placed, dropped)
    }

    /// The clip lap by lap along a placement, then its last frame held when
    /// it doesn't loop.
    static func pieces(of placement: Placement) -> [Piece] {
        let clip = placement.clipDuration
        guard clip > 0.01, placement.end > placement.start else { return [] }
        var pieces: [Piece] = []
        var time = placement.start
        var at = placement.loops ? placement.entry.truncatingRemainder(dividingBy: clip) : placement.entry
        while placement.end - time > 0.0005 {
            if at >= clip - 0.0005 {
                // A tiny clip looping for minutes holds instead of
                // inserting thousands of laps.
                guard placement.loops, pieces.count < 2000 else {
                    pieces.append(Piece(effectID: placement.effectID, start: time, clipStart: max(clip - placement.frameDuration, 0), length: placement.end - time, holds: true))
                    break
                }
                at = 0
                continue
            }
            let length = min(clip - at, placement.end - time)
            var piece = Piece(effectID: placement.effectID, start: time, clipStart: at, length: length, holds: false)
            piece.cutShort = time + length >= placement.end - 0.0005 && at + length < clip - 0.0005
            pieces.append(piece)
            time += length
            at += length
        }
        return pieces
    }
}

/// The project's video annotations, ready to go into an edit.
struct VideoOverlayClipsInput {
    let files: [String: VideoOverlayClipFile]
    let placements: [VideoOverlayClipLayout.Placement]
    /// Annotations that didn't fit (more than four at one moment somewhere).
    let dropped: [UUID]
    /// Each annotation's sound level (0: silent).
    let levels: [UUID: Double]

    struct StructureKey: Equatable {
        let placements: [VideoOverlayClipLayout.Placement]
    }

    var structureKey: StructureKey { StructureKey(placements: placements) }
    var mixKey: [UUID: Double] { levels }

    /// `files`: the clips opened so far (one not open yet is left out until
    /// it is). `ranges` (default: from `segments`) and `origin`: see
    /// `VideoOverlayClipLayout.placements`.
    static func make(
        effects: [VideoDemoOverlayEffect],
        segments: [VideoDemoTimelineSegment],
        files: [String: VideoOverlayClipFile],
        ranges: ((VideoDemoOverlayEffect) -> [ClosedRange<Double>])? = nil,
        origin: Double = 0
    ) -> VideoOverlayClipsInput? {
        let videos = effects.filter { $0.kind == .video }
        guard !videos.isEmpty else { return nil }
        let clips = files.mapValues { (duration: $0.duration, frame: $0.frameDuration) }
        let layout = VideoOverlayClipLayout.placements(
            effects: videos,
            ranges: ranges ?? { $0.timelineRanges(segments: segments) },
            clips: clips,
            origin: origin,
            duration: segments.last?.timelineEnd ?? 0
        )
        guard !layout.placements.isEmpty else { return nil }
        let levels = Dictionary(videos.map { ($0.id, $0.image?.video?.level ?? 0) }, uniquingKeysWith: { first, _ in first })
        return VideoOverlayClipsInput(files: files, placements: layout.placements, dropped: layout.dropped, levels: levels)
    }

    /// Puts each lane's clips into the composition: a video track, and a
    /// sound track when a clip there has sound. Nil when nothing went in.
    func insert(into composition: AVMutableComposition) -> VideoOverlayClipTracks? {
        let laneCount = (placements.map(\.lane).max() ?? -1) + 1
        var lanes: [VideoOverlayClipTracks.Lane] = []
        func time(_ seconds: Double) -> CMTime { VideoCompositionBuilder.time(seconds) }
        /// Where the next piece goes: its own start, or the track's end if
        /// rounding put that a hair later (inserting never overwrites, so an
        /// earlier point would push what's there along).
        func insertionPoint(_ start: Double, after track: AVMutableCompositionTrack) -> CMTime {
            let end = track.timeRange.end
            return end.isNumeric && end > time(start) ? end : time(start)
        }
        for lane in 0..<laneCount {
            let mine = placements.filter { $0.lane == lane }.sorted { $0.start < $1.start }
            guard !mine.isEmpty, let video = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else { continue }
            var audio: AVMutableCompositionTrack?
            var shown: [VideoOverlayClipTracks.Shown] = []
            var inserted: [VideoOverlayClipLayout.Piece] = []
            for placement in mine {
                guard let file = files[placement.path] else { continue }
                for piece in VideoOverlayClipLayout.pieces(of: placement) {
                    let at = insertionPoint(piece.start, after: video)
                    let clipStart = file.videoRange.start + time(piece.clipStart)
                    do {
                        if piece.holds {
                            let frame = time(file.frameDuration)
                            let range = CMTimeRange(start: CMTimeMinimum(clipStart, file.videoRange.end - frame), duration: frame)
                            try video.insertTimeRange(range, of: file.video, at: at)
                            video.scaleTimeRange(CMTimeRange(start: at, duration: range.duration), toDuration: time(piece.length))
                        } else {
                            try video.insertTimeRange(CMTimeRange(start: clipStart, duration: time(piece.length)), of: file.video, at: at)
                        }
                    } catch {
                        continue
                    }
                    shown.append(VideoOverlayClipTracks.Shown(effectID: piece.effectID, start: at.seconds, end: at.seconds + piece.length, orientation: file.orientation))
                    inserted.append(piece)
                    // Sound: only what the file's sound track covers (asking
                    // for more fails the whole insert).
                    guard !piece.holds, let source = file.audio, let available = file.audioRange else { continue }
                    let wanted = CMTimeRange(start: clipStart, duration: time(piece.length))
                    let range = wanted.intersection(available)
                    guard range.duration.seconds > 0.005 else { continue }
                    if audio == nil {
                        audio = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)
                    }
                    guard let audio else { continue }
                    let soundAt = CMTimeMaximum(at + (range.start - wanted.start), insertionPoint(0, after: audio))
                    try? audio.insertTimeRange(range, of: source, at: soundAt)
                }
            }
            guard !shown.isEmpty else {
                composition.removeTrack(video)
                if let audio { composition.removeTrack(audio) }
                continue
            }
            if let empty = audio, !empty.timeRange.duration.isNumeric || empty.timeRange.duration.seconds <= 0 {
                composition.removeTrack(empty)
                audio = nil
            }
            lanes.append(VideoOverlayClipTracks.Lane(video: video, audio: audio, pieces: inserted, shown: shown))
        }
        return lanes.isEmpty ? nil : VideoOverlayClipTracks(lanes: lanes)
    }
}

/// The clips inside a built edit.
struct VideoOverlayClipTracks {
    /// What a lane's track shows over a stretch of the timeline.
    struct Shown {
        let effectID: UUID
        /// Composition seconds.
        let start: Double
        let end: Double
        let orientation: CGAffineTransform
    }

    struct Lane {
        let video: AVMutableCompositionTrack
        let audio: AVMutableCompositionTrack?
        let pieces: [VideoOverlayClipLayout.Piece]
        let shown: [Shown]

        /// The stretch playing at `time` (composition seconds).
        func shown(at time: Double) -> Shown? {
            shown.first { time >= $0.start - 0.0005 && time < $0.end - 0.0005 }
        }
    }

    let lanes: [Lane]

    var videoTracks: [AVMutableCompositionTrack] { lanes.map(\.video) }
    var audioTracks: [AVMutableCompositionTrack] { lanes.compactMap(\.audio) }
}

// MARK: - Sound

/// Each lane's sound level: the annotation's volume while its clip plays,
/// with 20 ms ramps at every edge and loop seam (no clicks) and a short
/// fade where its bar ends before the clip does.
enum VideoOverlayClipMix {
    static let declick = 0.02
    static let cutFade = 0.18

    static func keyframes(pieces: [VideoOverlayClipLayout.Piece], levels: [UUID: Double]) -> [VideoMusicMix.Keyframe] {
        var line = [VideoMusicMix.Keyframe(time: 0, volume: 0)]
        for piece in pieces where !piece.holds {
            let level = min(max(levels[piece.effectID] ?? 0, 0), 1)
            guard level > 0.0005, piece.length > 0.002 else { continue }
            let rise = min(declick, piece.length / 4)
            let fall = min(piece.cutShort ? cutFade : declick, piece.length / 2)
            line += [
                VideoMusicMix.Keyframe(time: piece.start, volume: 0),
                VideoMusicMix.Keyframe(time: piece.start + rise, volume: level),
                VideoMusicMix.Keyframe(time: piece.end - fall, volume: level),
                VideoMusicMix.Keyframe(time: piece.end, volume: 0),
            ]
        }
        return line
    }
}

// MARK: - Frames

/// Clip frames handed over by the compositor, by composition time and
/// annotation: copied upright (the decoder's buffers are never held),
/// capped in size, sRGB, alpha kept.
final class VideoOverlayClipFrames: @unchecked Sendable {
    private let lock = NSLock()
    private let copyLock = NSLock()
    private var frames: [(time: Double, effect: UUID, image: CIImage)] = []
    /// Where each annotation's clip plays (composition seconds).
    private let stretches: [(effect: UUID, start: Double, end: Double)]
    private let maxSide: CGFloat
    private let capacity: Int
    private var pools: [String: CVPixelBufferPool] = [:]
    private let context = CIContext(options: [.cacheIntermediates: false, .name: "shotnix.clip-store"])
    private let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
    private var held = 0
    /// The most frames held at once (tests watch memory with it).
    var maxHeld: Int {
        lock.lock()
        defer { lock.unlock() }
        return held
    }

    /// `maxSide`: the longest side a frame is kept at; `capacity`: frames
    /// kept per lane.
    init(tracks: VideoOverlayClipTracks, maxSide: CGFloat, capacity: Int) {
        stretches = tracks.lanes.flatMap { $0.shown.map { ($0.effectID, $0.start, $0.end) } }
        self.maxSide = maxSide
        self.capacity = capacity * max(tracks.lanes.count, 1)
    }

    func put(_ buffer: CVPixelBuffer, effect: UUID, orientation: CGAffineTransform, at time: Double) {
        copyLock.lock()
        let copy = copyFrame(buffer, orientation: orientation)
        copyLock.unlock()
        guard let copy else { return }
        lock.lock()
        defer { lock.unlock() }
        // A seek backwards starts a new run.
        if let last = frames.last, time < last.time - 1 { frames.removeAll() }
        frames.removeAll { $0.effect == effect && abs($0.time - time) < 0.0001 }
        frames.append((time, effect, copy))
        if frames.count > capacity { frames.removeFirst(frames.count - capacity) }
        held = max(held, frames.count)
    }

    /// Whether `effect`'s clip plays at `time`.
    func plays(_ effect: UUID, at time: Double) -> Bool {
        stretches.contains { $0.effect == effect && time >= $0.start - 0.02 && time <= $0.end + 0.02 }
    }

    /// The frame of every clip playing at `time`: the one composed nearest
    /// to it (within `tolerance`), else the one in `previous` (so a missed
    /// lookup never blinks it).
    func pictures(at time: Double, tolerance: Double = 0.08, keeping previous: [UUID: CIImage] = [:]) -> [UUID: CIImage] {
        lock.lock()
        defer { lock.unlock() }
        var result: [UUID: CIImage] = [:]
        var best: [UUID: (distance: Double, image: CIImage)] = [:]
        for frame in frames {
            let distance = abs(frame.time - time)
            guard distance <= tolerance, distance < (best[frame.effect]?.distance ?? .infinity) else { continue }
            best[frame.effect] = (distance, frame.image)
        }
        for stretch in stretches where time >= stretch.start - 0.02 && time <= stretch.end + 0.02 {
            if let image = best[stretch.effect]?.image ?? previous[stretch.effect] {
                result[stretch.effect] = image
            }
        }
        return result
    }

    /// Lets go of frames composed before `time` (the export moves on).
    func discard(before time: Double) {
        lock.lock()
        frames.removeAll { $0.time < time }
        lock.unlock()
    }

    private func copyFrame(_ buffer: CVPixelBuffer, orientation: CGAffineTransform) -> CIImage? {
        let width = CGFloat(CVPixelBufferGetWidth(buffer))
        let height = CGFloat(CVPixelBufferGetHeight(buffer))
        guard width > 0, height > 0 else { return nil }
        let turned = CGRect(x: 0, y: 0, width: width, height: height).applying(orientation)
        let upright = CGSize(width: abs(turned.width), height: abs(turned.height))
        let scale = min(1, maxSide / max(upright.width, upright.height))
        let size = CGSize(width: max((upright.width * scale).rounded(), 1), height: max((upright.height * scale).rounded(), 1))
        let key = "\(Int(size.width))x\(Int(size.height))"
        if pools[key] == nil {
            var created: CVPixelBufferPool?
            CVPixelBufferPoolCreate(nil, [kCVPixelBufferPoolMinimumBufferCountKey: 4] as CFDictionary, [
                kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey: Int(size.width),
                kCVPixelBufferHeightKey: Int(size.height),
                kCVPixelBufferIOSurfacePropertiesKey: [:] as [String: Any],
                kCVPixelBufferMetalCompatibilityKey: true,
            ] as CFDictionary, &created)
            pools[key] = created
        }
        guard let pool = pools[key] else { return nil }
        var output: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &output)
        guard let output else { return nil }
        var image = CIImage(cvPixelBuffer: buffer)
        if !orientation.isIdentity {
            // The transform works top-down (like AVFoundation); Core Image
            // works bottom-up, so flip in and back out.
            let flipIn = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: height)
            let flipOut = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: upright.height)
            image = image.transformed(by: flipIn.concatenating(orientation).concatenating(flipOut))
            image = image.transformed(by: CGAffineTransform(translationX: -image.extent.minX, y: -image.extent.minY))
        }
        if size.width != upright.width || size.height != upright.height {
            image = image.transformed(by: CGAffineTransform(scaleX: size.width / upright.width, y: size.height / upright.height))
        }
        CVBufferSetAttachment(output, kCVImageBufferCGColorSpaceKey, colorSpace, .shouldPropagate)
        context.render(image, to: output, bounds: CGRect(origin: .zero, size: size), colorSpace: colorSpace)
        return CIImage(cvPixelBuffer: output)
    }
}

// MARK: - Stills

enum VideoOverlayClipStill {
    private static let posters = NSCache<NSString, NSImage>()

    /// A small picture of the clip's first moment (the inspector's thumbnail).
    static func poster(path: String) -> NSImage? {
        if let cached = posters.object(forKey: path as NSString) { return cached }
        guard let image = image(path: path, at: 0.1, maxSide: 120),
              let cgImage = VideoRenderContext.shared.createCGImage(image, from: image.extent) else { return nil }
        let poster = NSImage(cgImage: cgImage, size: NSSize(width: image.extent.width, height: image.extent.height))
        posters.setObject(poster, forKey: path as NSString)
        return poster
    }

    /// A clip's frame at `time` seconds into it, upright, decoded directly
    /// (offscreen snapshots, the inspector's thumbnail).
    static func image(path: String, at time: Double, maxSide: CGFloat = 1280) -> CIImage? {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: URL(fileURLWithPath: path)))
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = CMTime(value: 1, timescale: 30)
        generator.maximumSize = CGSize(width: maxSide, height: maxSide)
        guard let cgImage = try? generator.copyCGImage(at: CMTime(seconds: max(time, 0), preferredTimescale: 600), actualTime: nil) else { return nil }
        return CIImage(cgImage: cgImage)
    }

    /// Seconds into an annotation's clip at timeline `time`, worked out
    /// from the project alone (the clip's length as saved) — for a still
    /// before the player has the clip (nil: it doesn't play then).
    static func clipTime(of effect: VideoDemoOverlayEffect, at time: Double, segments: [VideoDemoTimelineSegment]) -> Double? {
        guard effect.kind == .video, let image = effect.image, let duration = image.video?.duration, duration > 0.01 else { return nil }
        let layout = VideoOverlayClipLayout.placements(effects: [effect], ranges: { $0.timelineRanges(segments: segments) }, clips: [image.path: (duration, 1.0 / 30)], duration: segments.last?.timelineEnd ?? 0)
        for placement in layout.placements where time >= placement.start - 0.0005 && time <= placement.end {
            guard let piece = VideoOverlayClipLayout.pieces(of: placement).first(where: { time >= $0.start - 0.0005 && time <= $0.end }) else { continue }
            return piece.holds ? piece.clipStart : min(piece.clipStart + (time - piece.start), max(duration - 1.0 / 30, 0))
        }
        return nil
    }

    /// Seconds into an annotation's clip at timeline `time` (nil: it
    /// doesn't play then).
    static func clipTime(of effect: UUID, at time: Double, in tracks: VideoOverlayClipTracks?) -> Double? {
        guard let tracks else { return nil }
        for lane in tracks.lanes {
            if let piece = lane.pieces.first(where: { $0.effectID == effect && time >= $0.start - 0.0005 && time < $0.end }) {
                return piece.holds ? piece.clipStart : piece.clipStart + (time - piece.start)
            }
        }
        return nil
    }
}

// MARK: - Editing

extension VideoEditorModel {
    /// Copies the clip in and plays it at the playhead (or `time`), for one
    /// play, with its sound. Small clips (a subscribe animation) go to a
    /// corner; big ones sit in the middle. Dropped on the preview: centred
    /// where it landed.
    @discardableResult
    func addVideoOverlay(from url: URL, at time: Double? = nil, center dropPoint: CGPoint? = nil) async -> UUID? {
        let at = time ?? clock.time
        guard let stored = await importClip(url) else { return nil }
        let (path, file) = stored
        let aspect = Double(file.size.width / max(file.size.height, 1))
        let window = sourceWindow(timelineStart: at, timelineEnd: min(at + max(file.duration, 0.5), timelineDuration))
        let canvas = project.canvasSize()
        let isSmall = file.size.width <= 900 && file.size.height <= 900
        let width = isSmall ? 0.28 : 0.5
        let center = dropPoint.map { CGPoint(x: min(max($0.x, 0.02), 0.98), y: min(max($0.y, 0.02), 0.98)) }
            ?? (isSmall ? VideoImagePlacement.bottomRight : .center).center(width: width, aspect: aspect, canvas: canvas)
        var effect = VideoDemoOverlayEffect(
            kind: .video,
            time: window.lowerBound,
            duration: max(window.upperBound - window.lowerBound, 0.5),
            x: Double(center.x),
            y: Double(center.y),
            width: width,
            height: width * Double(canvas.width) / aspect / Double(max(canvas.height, 1)),
            text: url.deletingPathExtension().lastPathComponent
        )
        // Plays once, like a sting or a meme; Loop is a switch away.
        effect.image = VideoOverlayImage(path: path, name: url.lastPathComponent, aspect: aspect, loops: false, video: VideoOverlayVideo(duration: file.duration, hasSound: file.audio != nil))
        let overlapping = project.overlayEffects.filter { $0.time < effect.time + effect.duration && $0.time + $0.duration > effect.time }
        effect.layer = (overlapping.map(\.layer).max() ?? -1) + 1
        mutate { project in
            project.overlayEffects.append(effect)
            project.overlayEffects = VideoDemoProject.normalizedEffectLayers(project.overlayEffects)
        }
        selection = .overlay(effect.id)
        if file.audio != nil {
            showNotice(L("Video added — its sound plays too"), symbol: "speaker.wave.2.fill")
        }
        return effect.id
    }

    /// Swaps an annotation's picture or clip for the clip at `url`, keeping
    /// its place, size, opacity, timing and sound settings.
    func replaceWithVideo(_ id: UUID, from url: URL) async {
        guard let (path, file) = await importClip(url) else { return }
        updateOverlay(id) { effect in
            let previous = effect.image
            effect.kind = .video
            var video = VideoOverlayVideo(duration: file.duration, hasSound: file.audio != nil)
            if let old = previous?.video {
                video.soundOn = old.soundOn
                video.volume = old.volume
            }
            effect.image = VideoOverlayImage(path: path, name: url.lastPathComponent, aspect: Double(file.size.width / max(file.size.height, 1)), opacity: previous?.opacity ?? 1, loops: previous?.video == nil ? false : previous?.loops ?? false, video: video)
            effect.text = url.deletingPathExtension().lastPathComponent
        }
    }

    /// Opens the clip, copies it in (so the draft keeps working when the
    /// original moves), and opens the copy for the player.
    private func importClip(_ url: URL) async -> (path: String, file: VideoOverlayClipFile)? {
        guard await VideoOverlayClipFile.load(url) != nil else {
            showNotice(L("Couldn't open that video"), symbol: "exclamationmark.triangle.fill")
            return nil
        }
        let stored: URL
        do {
            stored = try await Task.detached(priority: .userInitiated) { try VideoAssetStore.importFile(url) }.value
        } catch {
            showNotice(L("Couldn't open that video"), symbol: "exclamationmark.triangle.fill")
            return nil
        }
        guard let file = await VideoOverlayClipFile.load(stored) else {
            showNotice(L("Couldn't open that video"), symbol: "exclamationmark.triangle.fill")
            return nil
        }
        media.overlayClips[stored.path] = file
        return (stored.path, file)
    }

    func setClipSound(_ id: UUID, on: Bool) {
        updateOverlay(id) { effect in
            effect.image?.video?.soundOn = on
        }
    }

    func setClipVolume(_ id: UUID, _ volume: Double) {
        updateOverlay(id, coalesce: "clip-volume-\(id)") { effect in
            effect.image?.video?.volume = min(max(volume, 0), 1)
        }
    }

    /// Whether a video annotation is left out somewhere because more than
    /// four play at once there.
    func isClipCrowdedOut(_ id: UUID) -> Bool {
        VideoOverlayClipsInput.make(effects: project.overlayEffects, segments: segments, files: media.overlayClips)?.dropped.contains(id) ?? false
    }
}

