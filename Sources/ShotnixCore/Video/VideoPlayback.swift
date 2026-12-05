import AVFoundation
import CoreImage
import CoreVideo
import QuartzCore

/// Carries the playhead separately from the editor model so only views
/// that draw the playhead re-render on every tick.
@MainActor
final class VideoDemoPlaybackClock: ObservableObject {
    @Published var time: Double = 0
}

/// Plays the EDITED composition (cuts and speed changes are real edits, so
/// playback flows across them) and hands decoded frames to the preview
/// renderer. Seeks are chained — one in flight, latest request wins — so
/// scrubbing stays fluid on long recordings.
@MainActor
final class VideoPlaybackController: NSObject {
    /// What the player item is built from. Sound settings (volume, mutes,
    /// fades) are NOT part of it — those only swap the audio mix.
    struct EditStructure: Equatable {
        struct Timing: Equatable {
            let start: Double
            let end: Double
            let speed: Double
        }
        let timings: [Timing]
        let audioSources: [String]
        let hasCamera: Bool
        /// Intro/outro holds, other recordings, music, and click sounds.
        var leadIn: Double = 0
        var extras: VideoEditExtras.StructureKey? = nil
    }

    let player = AVPlayer()
    private(set) var source: VideoSourceTracks?
    /// The camera recorded with the screen, if any.
    private(set) var camera: VideoCameraSource?
    let cameraStore = VideoCameraFrameStore()
    /// Video annotations' clip frames for the current player item (a new
    /// store each rebuild, so the old item's frames never mix in).
    private(set) var clipFrames: VideoOverlayClipFrames?
    private(set) var edit: VideoEditComposition?
    private var structure: EditStructure?
    /// The sound sources (kinds, enhanced voice) the edit is built from.
    private(set) var audioSources: [VideoAudioSource]?
    /// Counts full player rebuilds (tests check that volume changes don't).
    private(set) var itemRebuilds = 0
    /// Sound inputs of the current mix, so unrelated edits leave it alone.
    private var mixKey: MixKey?

    private struct MixKey: Equatable {
        struct ClipSound: Equatable {
            let muted: Bool
            let fadeIn: Double
            let fadeOut: Double
            let volume: Double
            let voiceVolume: Double
            let systemVolume: Double
        }
        let audio: VideoAudioSettings
        let clips: [ClipSound]
        var extras: VideoEditExtras.MixKey? = nil
    }
    private var output: AVPlayerItemVideoOutput?
    private var timeObserver: Any?
    private var endObserver: NSObjectProtocol?
    private var statusObservation: NSKeyValueObservation?
    private var seekInFlight = false
    private var pendingSeek: (time: Double, fast: Bool)?
    /// Set after seeks so the preview pulls the new frame even when the
    /// output doesn't flag it as new (paused player).
    private(set) var frameRequested = true

    private(set) var timelineDuration: Double = 0
    private(set) var isPlaying = false
    /// Big recordings (4K and up) play and scrub from smaller frames — the
    /// preview can't show more pixels than that anyway while moving. Paused,
    /// the frame is full size again; the export always reads full frames.
    private(set) var usesSmallFrames = false
    static let smallFrameWidth: CGFloat = 2560

    var onTick: ((Double) -> Void)?
    var onPlayingChanged: ((Bool) -> Void)?

    override init() {
        super.init()
        player.automaticallyWaitsToMinimizeStalling = false
        player.actionAtItemEnd = .pause
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 60), queue: .main) { [weak self] time in
            MainActor.assumeIsolated {
                guard let self, time.seconds.isFinite else { return }
                self.onTick?(time.seconds)
            }
        }
        statusObservation = player.observe(\.timeControlStatus, options: [.new]) { [weak self] player, _ in
            let playing = player.timeControlStatus != .paused
            DispatchQueue.main.async {
                guard let self, self.isPlaying != playing else { return }
                self.isPlaying = playing
                self.onPlayingChanged?(playing)
            }
        }
    }

    deinit {
        if let timeObserver { player.removeTimeObserver(timeObserver) }
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
    }

    func load(url: URL) async throws -> VideoSourceTracks {
        let tracks = try await VideoSourceTracks.load(url: url)
        source = tracks
        return tracks
    }

    /// Adds the camera footage; the next `apply` builds it into the edit.
    func setCamera(_ camera: VideoCameraSource?) {
        self.camera = camera
        structure = nil
    }

    /// Replaces the sound sources; the next `apply` rebuilds the edit.
    func setAudioSources(_ sources: [VideoAudioSource]) {
        audioSources = sources
        structure = nil
    }

    /// The camera frame composed for timeline `time`.
    func cameraFrame(at time: Double) -> CIImage? {
        hasCameraTrack ? cameraStore.frame(at: time) : nil
    }

    /// The camera frame and person mask composed for timeline `time`.
    func cameraPicture(at time: Double) -> VideoCameraFrame? {
        hasCameraTrack ? cameraStore.camera(at: time) : nil
    }

    /// This recording's camera, or an added recording's.
    private var hasCameraTrack: Bool { camera != nil || edit?.cameraTrack != nil }

    /// Each video annotation's clip frame composed for timeline `time`
    /// (one missing there keeps its frame from `previous`).
    func overlayClipPictures(at time: Double, keeping previous: [UUID: CIImage] = [:]) -> [UUID: CIImage] {
        clipFrames?.pictures(at: time, keeping: previous) ?? [:]
    }

    /// Re-composes the frame under the playhead (e.g. once person masks
    /// are wanted, so the paused preview updates).
    func refreshCurrentFrame() {
        seek(to: currentTime, fast: false)
    }

    /// Rebuilds the player item when the cut list or sound sources changed
    /// (keeping the playhead on the same moment of the recording); volume,
    /// mute, and fade changes just swap the mix on the playing item.
    /// Returns the timeline time it moved the player to (nil: the edit
    /// didn't need a new player item, so nothing moved).
    private func structure(segments: [VideoDemoTimelineSegment], extras: VideoEditExtras) -> EditStructure {
        var next = EditStructure(
            timings: segments.filter { $0.clip.sourceDuration > 0.001 }.map {
                EditStructure.Timing(start: $0.clip.sourceStart, end: $0.clip.sourceEnd, speed: $0.clip.normalizedSpeed)
            },
            audioSources: audioSources?.map(\.identity) ?? [],
            hasCamera: camera != nil
        )
        next.leadIn = segments.first?.timelineStart ?? 0
        next.extras = extras.structureKey
        return next
    }

    /// Whether the edit would rebuild the player only because a video
    /// annotation's clip moved (its bar being dragged: rebuilt once it
    /// settles, not on every step).
    func changesOnlyOverlayClips(segments: [VideoDemoTimelineSegment], extras: VideoEditExtras) -> Bool {
        guard let structure, player.currentItem != nil else { return false }
        var next = self.structure(segments: segments, extras: extras)
        guard next != structure else { return false }
        next.extras?.overlayClips = structure.extras?.overlayClips
        return next == structure
    }

    @discardableResult
    func apply(segments: [VideoDemoTimelineSegment], audio: VideoAudioSettings, keepSourceTime: Double?, extras: VideoEditExtras = .none) -> Double? {
        guard let source else { return nil }
        let next = structure(segments: segments, extras: extras)
        var nextMix = MixKey(audio: audio, clips: segments.map { MixKey.ClipSound(muted: $0.clip.muted, fadeIn: $0.clip.fadeIn, fadeOut: $0.clip.fadeOut, volume: $0.clip.volume, voiceVolume: $0.clip.voiceVolume, systemVolume: $0.clip.systemVolume) })
        nextMix.extras = extras.mixKey
        if next == structure, let edit, let item = player.currentItem {
            if nextMix != mixKey {
                mixKey = nextMix
                item.audioMix = VideoCompositionBuilder.audioMix(for: edit, segments: segments, audio: audio, extras: extras, limitsPeaks: true)
            }
            return nil
        }
        structure = next
        mixKey = nextMix

        guard let built = try? VideoCompositionBuilder.build(source: source, segments: segments, audio: audio, camera: camera, audioSources: audioSources, extras: extras, limitsPeaks: true) else { return nil }
        edit = built
        timelineDuration = built.duration.seconds
        itemRebuilds += 1

        let wasPlaying = isPlaying
        let item = AVPlayerItem(asset: built.composition)
        item.audioMix = built.audioMix
        // Clip frames are kept no bigger than a large preview shows them.
        clipFrames = built.overlayClips.map { VideoOverlayClipFrames(tracks: $0, maxSide: 1280, capacity: 24) }
        if let videoComposition = VideoCameraComposition.videoComposition(for: built, frameRate: max(source.frameRate, 30), store: cameraStore, clips: clipFrames) {
            cameraStore.removeAll()
            item.videoComposition = videoComposition
        } else if !source.orientation.isIdentity || !built.pieceTransforms.isEmpty {
            // A rotated video (a portrait phone clip), or recordings of
            // other shapes: hand the preview the same upright, fitted frames
            // the export gets.
            item.videoComposition = VideoCompositionBuilder.readerVideoComposition(for: built, frameRate: max(source.frameRate, 30))
        }
        item.audioTimePitchAlgorithm = .spectral
        let output = makeOutput()
        item.add(output)
        self.output = output

        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        endObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.player.pause()
            }
        }
        player.replaceCurrentItem(with: item)

        // The same moment of the recording — or, if it was cut, where the
        // cut is now.
        let target = keepSourceTime.map { source in
            VideoDemoProject.timelineTimeIfIncluded(sourceTime: source, segments: segments)
                ?? segments.first(where: { $0.clip.sourceStart >= source })?.timelineStart
                ?? segments.last?.timelineEnd ?? 0
        } ?? 0
        seek(to: target, fast: false)
        if wasPlaying { player.play() }
        return target
    }

    private func makeOutput() -> AVPlayerItemVideoOutput {
        var attributes: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferMetalCompatibilityKey as String: true,
            kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any],
        ]
        if usesSmallFrames, let size = source?.size, size.width > Self.smallFrameWidth {
            let scale = Self.smallFrameWidth / size.width
            attributes[kCVPixelBufferWidthKey as String] = Int((size.width * scale / 2).rounded()) * 2
            attributes[kCVPixelBufferHeightKey as String] = Int((size.height * scale / 2).rounded()) * 2
        }
        let output = AVPlayerItemVideoOutput(pixelBufferAttributes: attributes)
        output.suppressesPlayerRendering = true
        return output
    }

    /// Switches between small (moving) and full-size (paused) frames.
    func setUsesSmallFrames(_ small: Bool) {
        guard small != usesSmallFrames else { return }
        usesSmallFrames = small
        guard let item = player.currentItem, let old = output else { return }
        let replacement = makeOutput()
        item.remove(old)
        item.add(replacement)
        output = replacement
        frameRequested = true
        // Paused again: the full-size frame under the playhead.
        if !small, !isPlaying { refreshCurrentFrame() }
    }

    var currentTime: Double {
        let seconds = player.currentTime().seconds
        return seconds.isFinite ? seconds : 0
    }

    func play() {
        guard player.currentItem != nil else { return }
        if currentTime >= timelineDuration - 0.03 {
            seek(to: 0, fast: false)
        }
        player.play()
    }

    func pause() {
        player.pause()
    }

    func togglePlay() {
        isPlaying ? pause() : play()
    }

    func setRate(_ rate: Float) {
        guard player.currentItem != nil else { return }
        player.rate = rate
    }

    /// A seek is still on its way (another may be queued behind it).
    var isSeeking: Bool { seekInFlight || pendingSeek != nil }

    /// `fast` = scrubbing: land near the target quickly; exact on release.
    func seek(to time: Double, fast: Bool) {
        let target = min(max(time, 0), max(timelineDuration, 0))
        guard !seekInFlight else {
            pendingSeek = (target, fast)
            return
        }
        seekInFlight = true
        let tolerance = fast ? CMTime(value: 1, timescale: 30) : .zero
        player.seek(to: VideoCompositionBuilder.time(target), toleranceBefore: tolerance, toleranceAfter: tolerance) { [weak self] _ in
            DispatchQueue.main.async {
                guard let self else { return }
                self.seekInFlight = false
                self.frameRequested = true
                if let pending = self.pendingSeek {
                    self.pendingSeek = nil
                    self.seek(to: pending.time, fast: pending.fast)
                }
            }
        }
    }

    /// Timeline time that will be on screen at `hostTime` (smooth between
    /// decoded frames while playing).
    func itemTime(forHostTime hostTime: CFTimeInterval) -> Double? {
        guard let output else { return nil }
        let time = isPlaying ? output.itemTime(forHostTime: hostTime) : player.currentTime()
        guard time.isValid, time.seconds.isFinite else { return nil }
        return time.seconds
    }

    /// The newest decoded frame for display at `hostTime`, with its timeline
    /// time — nil when nothing new is ready.
    func frame(forHostTime hostTime: CFTimeInterval) -> (buffer: CVPixelBuffer, time: Double)? {
        guard let output else { return nil }
        var itemTime = output.itemTime(forHostTime: hostTime)
        if !isPlaying {
            itemTime = player.currentTime()
        }
        guard itemTime.isValid else { return nil }
        if output.hasNewPixelBuffer(forItemTime: itemTime) || frameRequested {
            var display = CMTime.invalid
            if let buffer = output.copyPixelBuffer(forItemTime: itemTime, itemTimeForDisplay: &display) {
                frameRequested = false
                let time = display.isValid ? display.seconds : itemTime.seconds
                return (buffer, time.isFinite ? time : 0)
            }
        }
        return nil
    }
}
