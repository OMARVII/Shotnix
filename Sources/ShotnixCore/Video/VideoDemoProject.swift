import AppKit
import CoreGraphics
import Foundation

// MARK: - Timeline clips

struct VideoDemoTimelineClip: Codable, Equatable, Identifiable {
    static let speedRange: ClosedRange<Double> = 0.25...16
    /// The speeds with a button of their own (any other can be typed).
    static let speedPresets: [Double] = [0.5, 1, 1.5, 2, 3, 4, 8, 16]

    var id: UUID
    var sourceStart: Double
    var sourceEnd: Double
    var speed: Double
    var muted: Bool
    var fadeIn: Double
    var fadeOut: Double
    /// This clip's own level, on top of the whole video's (VideoAudioSettings).
    var volume: Double
    /// Your microphone in this clip, when it has its own track.
    var voiceVolume: Double
    /// Sound from the Mac in this clip, when it has its own track.
    var systemVolume: Double

    init(
        id: UUID = UUID(),
        sourceStart: Double,
        sourceEnd: Double,
        speed: Double = 1,
        muted: Bool = false,
        fadeIn: Double = 0,
        fadeOut: Double = 0,
        volume: Double = 1,
        voiceVolume: Double = 1,
        systemVolume: Double = 1
    ) {
        self.id = id
        self.sourceStart = sourceStart
        self.sourceEnd = sourceEnd
        self.speed = speed
        self.muted = muted
        self.fadeIn = fadeIn
        self.fadeOut = fadeOut
        self.volume = volume
        self.voiceVolume = voiceVolume
        self.systemVolume = systemVolume
    }

    var sourceDuration: Double {
        max(sourceEnd - sourceStart, 0)
    }

    var normalizedSpeed: Double {
        min(max(speed, Self.speedRange.lowerBound), Self.speedRange.upperBound)
    }

    var outputDuration: Double {
        sourceDuration / normalizedSpeed
    }

    /// This clip's level for one kind of sound (1 plays it as recorded).
    func volume(for kind: VideoAudioKind) -> Double {
        let level: Double
        switch kind {
        case .microphone: level = voiceVolume
        case .system: level = systemVolume
        case .mixed: level = 1
        }
        return Self.clampVolume(volume) * Self.clampVolume(level)
    }

    /// Plays quieter than recorded, without being muted.
    var isQuieter: Bool {
        !muted && [volume, voiceVolume, systemVolume].contains { Self.clampVolume($0) < 0.995 }
    }

    /// Plays louder than recorded (a level past 100%).
    var isLouder: Bool {
        !muted && [volume, voiceVolume, systemVolume].contains { Self.clampVolume($0) > 1.005 }
    }

    /// Mute and levels match, so the two clips sound alike.
    func soundsLike(_ other: VideoDemoTimelineClip) -> Bool {
        muted == other.muted && volume == other.volume && voiceVolume == other.voiceVolume && systemVolume == other.systemVolume
    }

    private static func clampVolume(_ value: Double) -> Double {
        min(max(value, VideoAudioSettings.volumeRange.lowerBound), VideoAudioSettings.volumeRange.upperBound)
    }

    private enum CodingKeys: String, CodingKey {
        case id, sourceStart, sourceEnd, speed, muted, fadeIn, fadeOut, volume, voiceVolume, systemVolume
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        sourceStart = try container.decode(Double.self, forKey: .sourceStart)
        sourceEnd = try container.decode(Double.self, forKey: .sourceEnd)
        speed = try container.decodeIfPresent(Double.self, forKey: .speed) ?? 1
        muted = try container.decodeIfPresent(Bool.self, forKey: .muted) ?? false
        fadeIn = try container.decodeIfPresent(Double.self, forKey: .fadeIn) ?? 0
        fadeOut = try container.decodeIfPresent(Double.self, forKey: .fadeOut) ?? 0
        volume = try container.decodeIfPresent(Double.self, forKey: .volume) ?? 1
        voiceVolume = try container.decodeIfPresent(Double.self, forKey: .voiceVolume) ?? 1
        systemVolume = try container.decodeIfPresent(Double.self, forKey: .systemVolume) ?? 1
    }
}

struct VideoDemoTimelineSegment: Equatable, Identifiable {
    var id: UUID { clip.id }
    let clip: VideoDemoTimelineClip
    let timelineStart: Double

    var timelineEnd: Double {
        timelineStart + duration
    }

    var duration: Double {
        clip.outputDuration
    }

    func contains(sourceTime: Double) -> Bool {
        sourceTime >= clip.sourceStart && sourceTime <= clip.sourceEnd
    }

    func contains(timelineTime: Double) -> Bool {
        timelineTime >= timelineStart && timelineTime <= timelineEnd
    }

    func sourceTime(forTimelineTime timelineTime: Double) -> Double {
        let timelineOffset = min(max(timelineTime - timelineStart, 0), duration)
        return clip.sourceStart + timelineOffset * clip.normalizedSpeed
    }

    func timelineTime(forSourceTime sourceTime: Double) -> Double {
        timelineStart + min(max(sourceTime - clip.sourceStart, 0), clip.sourceDuration) / clip.normalizedSpeed
    }
}

// MARK: - Overlays (text, arrows, highlights, blur)

enum VideoDemoOverlayEffectKind: String, Codable, CaseIterable, Identifiable {
    case text
    case arrow
    case highlight
    // rawValue stays "blur" so saved drafts keep decoding.
    case blur
    /// Dims the picture around a rectangle or an ellipse.
    case spotlight
    /// A logo, watermark, or screenshot (see VideoImageOverlays.swift).
    case image
    /// A clip played on top, with its sound (see VideoOverlayClips.swift).
    /// Added with the image tool, so it has no button of its own.
    case video

    var id: String { rawValue }

    /// Pictures pinned to the frame: images, GIFs, and video clips.
    var isPicture: Bool { self == .image || self == .video }

    /// The annotation tools in the dock (a video comes in through Image).
    static var tools: [VideoDemoOverlayEffectKind] { allCases.filter { $0 != .video } }

    var title: String {
        switch self {
        case .text: return L("Text")
        case .arrow: return L("Arrow")
        case .highlight: return L("Highlight")
        case .blur: return L("Blur")
        case .spotlight: return L("Spotlight")
        case .image: return L("Image")
        case .video: return L("Video")
        }
    }

    /// The English name undo steps are labeled with ("Add Arrow"): an
    /// identifier, never shown as is (VideoEditHistory.swift words it).
    var undoName: String {
        switch self {
        case .text: return "Text"
        case .arrow: return "Arrow"
        case .highlight: return "Highlight"
        case .blur: return "Blur"
        case .spotlight: return "Spotlight"
        case .image: return "Image"
        case .video: return "Video"
        }
    }

    var icon: String {
        switch self {
        case .text: return "textformat"
        case .arrow: return "arrow.up.right"
        case .highlight: return "rectangle.dashed"
        case .blur: return "eye.slash"
        case .spotlight: return "circle.dashed.inset.filled"
        case .image: return "photo"
        case .video: return "film"
        }
    }
}

/// Where an arrow starts and points (video-normalized, y down).
struct VideoArrowEnds: Codable, Equatable {
    var tailX: Double
    var tailY: Double
    var headX: Double
    var headY: Double
}

/// The shape a spotlight keeps bright.
enum VideoOverlayShape: String, Codable, CaseIterable, Identifiable {
    case rectangle
    case ellipse

    var id: String { rawValue }
    var title: String { self == .rectangle ? L("Rectangle") : L("Ellipse") }
}

/// A text annotation's typeface (the system font's own designs).
enum VideoTextFont: String, Codable, CaseIterable, Identifiable {
    case system
    case rounded
    case serif
    case mono

    var id: String { rawValue }
    var title: String {
        switch self {
        case .system: return L("System font")
        case .rounded: return L("Rounded font")
        case .serif: return L("Serif font")
        case .mono: return L("Monospaced font")
        }
    }

    var design: NSFontDescriptor.SystemDesign {
        switch self {
        case .system: return .default
        case .rounded: return .rounded
        case .serif: return .serif
        case .mono: return .monospaced
        }
    }
}

/// How heavy a text annotation's letters are.
enum VideoTextWeight: String, Codable, CaseIterable, Identifiable {
    case regular
    case semibold
    case bold
    case heavy

    var id: String { rawValue }
    var title: String {
        switch self {
        case .regular: return L("Regular")
        case .semibold: return L("Semibold")
        case .bold: return L("Bold")
        case .heavy: return L("Heavy")
        }
    }

    var weight: NSFont.Weight {
        switch self {
        case .regular: return .regular
        case .semibold: return .semibold
        case .bold: return .bold
        case .heavy: return .heavy
        }
    }
}

struct VideoDemoOverlayEffect: Codable, Equatable, Identifiable {
    var id: UUID
    var kind: VideoDemoOverlayEffectKind
    /// Source seconds.
    var time: Double
    /// Source seconds.
    var duration: Double
    /// Center, video-normalized, y down.
    var x: Double
    var y: Double
    var width: Double
    var height: Double
    var text: String
    /// Timeline lane. Stored explicitly so horizontal drags never re-layer
    /// the pill under the cursor; vertical drags change it deliberately.
    var layer: Int
    /// Arrow / highlight color, or the text tag's background (nil = the
    /// kind's default). A clear text tag means text only, with a shadow.
    var color: VideoRGBA?
    var thickness: VideoOverlayThickness
    /// Arrows point any way: nil for arrows made before ends were saved
    /// (those run from the box's lower left to its upper right).
    var arrowEnds: VideoArrowEnds?
    /// A spotlight's shape (nil: rectangle).
    var shape: VideoOverlayShape?
    /// The picture an image annotation shows.
    var image: VideoOverlayImage?
    /// How strongly a blur hides what's under it, 0.1–1 (nil: fully), or
    /// how far a spotlight dims around the spot (nil: 58%).
    var strength: Double?
    /// A text annotation's typeface and weight (nil: the system font,
    /// semibold) and its letters' color (nil: dark on a light tag, white
    /// otherwise). A spotlight's `color` is what it dims toward (nil: black).
    var font: VideoTextFont?
    var weight: VideoTextWeight?
    var textColor: VideoRGBA?

    init(
        id: UUID = UUID(),
        kind: VideoDemoOverlayEffectKind,
        time: Double,
        duration: Double = 2,
        x: Double = 0.5,
        y: Double = 0.5,
        width: Double = 0.28,
        height: Double = 0.14,
        text: String = "Callout",
        layer: Int = 0,
        color: VideoRGBA? = nil,
        thickness: VideoOverlayThickness = .regular
    ) {
        self.id = id
        self.kind = kind
        self.time = time
        self.duration = duration
        self.x = x
        self.y = y
        self.width = width
        self.height = height
        self.text = text
        self.layer = layer
        self.color = color
        self.thickness = thickness
    }

    /// The color actually drawn.
    var resolvedColor: VideoRGBA { color ?? kind.defaultColor }

    /// Where it shows on the edited timeline: one stretch per clip it's in
    /// (cuts close up, so a cut under it joins the two sides).
    func timelineRanges(segments: [VideoDemoTimelineSegment]) -> [ClosedRange<Double>] {
        VideoDemoProject.timelineRanges(sourceStart: time, sourceEnd: time + max(duration, 0.1), segments: segments).sorted { $0.lowerBound < $1.lowerBound }
    }

    /// A blur's strength as drawn (blurs from before it could be set hide fully).
    var blurStrength: Double { min(max(strength ?? 1, Self.blurStrengthRange.lowerBound), Self.blurStrengthRange.upperBound) }
    static let blurStrengthRange: ClosedRange<Double> = 0.1...1

    /// How far a spotlight dims the picture around the spot.
    var spotlightDim: Double { min(max(strength ?? Self.spotlightDimDefault, Self.spotlightDimRange.lowerBound), Self.spotlightDimRange.upperBound) }
    static let spotlightDimRange: ClosedRange<Double> = 0.2...1
    static let spotlightDimDefault = 0.58

    var textFont: VideoTextFont { font ?? .system }
    var textWeight: VideoTextWeight { weight ?? .semibold }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        kind = try container.decode(VideoDemoOverlayEffectKind.self, forKey: .kind)
        time = try container.decode(Double.self, forKey: .time)
        duration = try container.decode(Double.self, forKey: .duration)
        x = try container.decode(Double.self, forKey: .x)
        y = try container.decode(Double.self, forKey: .y)
        width = try container.decode(Double.self, forKey: .width)
        height = try container.decode(Double.self, forKey: .height)
        text = try container.decode(String.self, forKey: .text)
        layer = try container.decodeIfPresent(Int.self, forKey: .layer) ?? 0
        color = try container.decodeIfPresent(VideoRGBA.self, forKey: .color)
        thickness = (try? container.decode(VideoOverlayThickness.self, forKey: .thickness)) ?? .regular
        arrowEnds = try? container.decodeIfPresent(VideoArrowEnds.self, forKey: .arrowEnds)
        shape = try? container.decodeIfPresent(VideoOverlayShape.self, forKey: .shape)
        image = try? container.decodeIfPresent(VideoOverlayImage.self, forKey: .image)
        strength = try? container.decodeIfPresent(Double.self, forKey: .strength)
        font = try? container.decodeIfPresent(VideoTextFont.self, forKey: .font)
        weight = try? container.decodeIfPresent(VideoTextWeight.self, forKey: .weight)
        textColor = try? container.decodeIfPresent(VideoRGBA.self, forKey: .textColor)
    }
}

enum VideoOverlayThickness: String, Codable, CaseIterable, Identifiable {
    case thin, regular, bold

    var id: String { rawValue }
    var title: String {
        switch self {
        case .thin: return L("Thin")
        case .regular: return L("Regular")
        case .bold: return L("Bold")
        }
    }
    var scale: CGFloat {
        switch self {
        case .thin: return 0.6
        case .regular: return 1
        case .bold: return 1.6
        }
    }
}

extension VideoDemoOverlayEffectKind {
    var defaultColor: VideoRGBA {
        switch self {
        case .arrow, .highlight: return VideoRGBA(hex: 0xFFD60A)
        case .text: return VideoRGBA(0.06, 0.06, 0.06, 0.84)
        case .spotlight: return VideoRGBA(0, 0, 0)
        case .blur, .image, .video: return VideoRGBA(0.5, 0.5, 0.5)
        }
    }

    /// Whether a color can be chosen (blur, spotlight, and images have none).
    var hasColor: Bool { self != .blur && self != .spotlight && !isPicture }

    /// Swatches offered for this kind.
    var palette: [VideoRGBA] {
        let bright: [VideoRGBA] = [
            VideoRGBA(hex: 0xFFD60A), VideoRGBA(hex: 0xFF9F0A), VideoRGBA(hex: 0xFF453A), VideoRGBA(hex: 0xFF375F),
            VideoRGBA(hex: 0xBF5AF2), VideoRGBA(hex: 0x0A84FF), VideoRGBA(hex: 0x30D158), VideoRGBA(hex: 0xFFFFFF),
        ]
        switch self {
        case .text:
            return [defaultColor] + bright + [VideoRGBA(0, 0, 0, 0)]
        case .arrow, .highlight:
            return bright + [VideoRGBA(hex: 0x1C1C1E)]
        case .spotlight:
            // What it dims toward.
            return [VideoRGBA(0, 0, 0), VideoRGBA(hex: 0xFFFFFF)]
        case .blur, .image, .video:
            return []
        }
    }
}

/// The last color and thickness picked for each kind — new annotations
/// start with them.
enum VideoOverlayStyleMemory {
    static func color(for kind: VideoDemoOverlayEffectKind) -> VideoRGBA? {
        guard let data = UserDefaults.standard.data(forKey: "videoOverlayColor.\(kind.rawValue)") else { return nil }
        return try? JSONDecoder().decode(VideoRGBA.self, from: data)
    }

    static func setColor(_ color: VideoRGBA?, for kind: VideoDemoOverlayEffectKind) {
        let key = "videoOverlayColor.\(kind.rawValue)"
        if let color, let data = try? JSONEncoder().encode(color) {
            UserDefaults.standard.set(data, forKey: key)
        } else {
            UserDefaults.standard.removeObject(forKey: key)
        }
    }

    static func thickness(for kind: VideoDemoOverlayEffectKind) -> VideoOverlayThickness {
        UserDefaults.standard.string(forKey: "videoOverlayThickness.\(kind.rawValue)").flatMap(VideoOverlayThickness.init(rawValue:)) ?? .regular
    }

    static func setThickness(_ thickness: VideoOverlayThickness, for kind: VideoDemoOverlayEffectKind) {
        UserDefaults.standard.set(thickness.rawValue, forKey: "videoOverlayThickness.\(kind.rawValue)")
    }
}

// MARK: - Camera (zoom regions)

/// A span of the recording where the camera is zoomed in. The camera eases
/// in at the start and back out at the end — outside a region the full
/// frame is always visible. Regions close together chain into one pan.
struct VideoZoomRegion: Codable, Equatable, Identifiable {
    static let scaleRange: ClosedRange<Double> = 1.1...4
    static let minimumDuration = 0.4

    var id: UUID
    /// Source seconds.
    var start: Double
    /// Source seconds.
    var end: Double
    var scale: Double
    /// true: the camera glides after the pointer. false: it holds `focus`.
    var followsCursor: Bool
    /// Manual focus, video-normalized, y down.
    var focusX: Double
    var focusY: Double
    /// Created by Auto Zoom — re-running it replaces only these.
    var isAuto: Bool

    init(
        id: UUID = UUID(),
        start: Double,
        end: Double,
        scale: Double = 2,
        followsCursor: Bool = true,
        focusX: Double = 0.5,
        focusY: Double = 0.5,
        isAuto: Bool = false
    ) {
        self.id = id
        self.start = max(start, 0)
        self.end = max(end, start + Self.minimumDuration)
        self.scale = min(max(scale, Self.scaleRange.lowerBound), Self.scaleRange.upperBound)
        self.followsCursor = followsCursor
        self.focusX = min(max(focusX, 0), 1)
        self.focusY = min(max(focusY, 0), 1)
        self.isAuto = isAuto
    }

    var duration: Double { max(end - start, 0) }
}

enum VideoZoomSpeed: String, Codable, CaseIterable, Identifiable {
    case slow
    case smooth
    case quick
    case instant

    var id: String { rawValue }

    var title: String {
        switch self {
        case .slow: return L("Slow")
        case .smooth: return L("Smooth")
        case .quick: return L("Quick")
        case .instant: return L("Instant")
        }
    }

    /// Seconds for a full zoom in or out.
    var transitionDuration: Double {
        switch self {
        case .slow: return 1.7
        case .smooth: return 1.2
        case .quick: return 0.75
        case .instant: return 0.0001
        }
    }

    /// Angular frequency of the spring that glides the camera after the
    /// pointer while zoomed.
    var followStiffness: Double {
        switch self {
        case .slow: return 4
        case .smooth: return 5.5
        case .quick: return 7.5
        case .instant: return 12
        }
    }
}

/// Legacy (pre-regions) camera keyframe. Still decoded so old drafts
/// migrate into regions.
struct VideoDemoZoomKeyframe: Codable, Equatable, Identifiable {
    var id: UUID
    var time: Double
    var scale: Double
    var focusX: Double
    var focusY: Double

    init(id: UUID = UUID(), time: Double, scale: Double = 1.65, focusX: Double = 0.5, focusY: Double = 0.5) {
        self.id = id
        self.time = max(time, 0)
        self.scale = min(max(scale, 1), 3)
        self.focusX = min(max(focusX, 0), 1)
        self.focusY = min(max(focusY, 0), 1)
    }
}

// MARK: - Cursor

struct VideoCursorSettings: Codable, Equatable {
    enum Smoothing: String, Codable, CaseIterable, Identifiable {
        case off
        case light
        case smooth
        case silky

        var id: String { rawValue }

        var title: String {
            switch self {
            case .off: return L("Off")
            case .light: return L("Light")
            case .smooth: return L("Smooth")
            case .silky: return L("Silky")
            }
        }

        /// Critically-damped spring frequency (rad/s); nil = raw path.
        var stiffness: Double? {
            switch self {
            case .off: return nil
            case .light: return 26
            case .smooth: return 15
            case .silky: return 9.5
            }
        }
    }

    enum ClickEffect: String, Codable, CaseIterable, Identifiable {
        case none
        case press
        case ripple

        var id: String { rawValue }

        var title: String {
            switch self {
            case .none: return L("None")
            case .press: return L("Press")
            case .ripple: return L("Ripple")
            }
        }
    }

    static let sizeRange: ClosedRange<Double> = 0.6...4

    var visible: Bool = true
    /// Multiplier on the real pointer size.
    var size: Double = 1.6
    var smoothing: Smoothing = .smooth
    var clickEffect: ClickEffect = .ripple
    var hideWhenIdle: Bool = true
    var motionBlur: Bool = true
    /// Draw the arrow even when the recording captured I-beams, hands…
    var alwaysArrow: Bool = false
    /// Hide the pointer's last dash to the Stop button.
    var tidyEnding: Bool = true

    init() {}

    private enum CodingKeys: String, CodingKey {
        case visible, size, smoothing, clickEffect, hideWhenIdle, motionBlur, alwaysArrow, tidyEnding
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = VideoCursorSettings()
        visible = try container.decodeIfPresent(Bool.self, forKey: .visible) ?? defaults.visible
        size = try container.decodeIfPresent(Double.self, forKey: .size) ?? defaults.size
        smoothing = try container.decodeIfPresent(Smoothing.self, forKey: .smoothing) ?? defaults.smoothing
        clickEffect = try container.decodeIfPresent(ClickEffect.self, forKey: .clickEffect) ?? defaults.clickEffect
        hideWhenIdle = try container.decodeIfPresent(Bool.self, forKey: .hideWhenIdle) ?? defaults.hideWhenIdle
        motionBlur = try container.decodeIfPresent(Bool.self, forKey: .motionBlur) ?? defaults.motionBlur
        alwaysArrow = try container.decodeIfPresent(Bool.self, forKey: .alwaysArrow) ?? defaults.alwaysArrow
        tidyEnding = try container.decodeIfPresent(Bool.self, forKey: .tidyEnding) ?? defaults.tidyEnding
    }
}

// MARK: - Audio

struct VideoAudioSettings: Codable, Equatable {
    /// A level: off, as recorded (1), up to three times as loud.
    static let volumeRange: ClosedRange<Double> = 0...3
    /// The most any sound plays above its recording, with the video's and
    /// the clip's levels together (+12 dB); past full scale, the limiter
    /// turns peaks down instead of letting them crackle.
    static let loudest = 4.0

    /// One track's level through a clip: the video's level times the clip's.
    static func combinedLevel(_ video: Float, _ clip: Double) -> Float {
        min(video * Float(clip), Float(loudest))
    }

    var volume: Double = 1
    var muted: Bool = false
    /// Your microphone, when the recording has it on its own track.
    var voiceVolume: Double = 1
    /// Sound from the Mac, when the recording has it on its own track.
    var systemVolume: Double = 1
    /// Voice isolation + rumble filter + gentle compression on the mic.
    var enhanceVoice = false
    /// Enhance voice's low cut (Hz) and presence (dB at 3 kHz).
    var voiceLowCut = VideoVoiceTone.standard.lowCut
    var voicePresence = VideoVoiceTone.standard.presence
    /// Exports at a steady −16 LUFS (peaks kept under −1 dBFS).
    var normalizeLoudness = true
    /// Lowers the computer sound while you talk (when your voice has a
    /// track of its own). New projects start with it on; older drafts
    /// play as they did.
    var duckSystem = false
    /// The computer sound's level while you talk, as a fraction of its own.
    var systemDuckLevel = 0.3
    /// Places you talk whose dip was changed by hand.
    var systemDuckSpots: [VideoDuckSpot] = []

    init() {}

    var effectiveVolume: Float { muted ? 0 : Float(min(max(volume, Self.volumeRange.lowerBound), Self.volumeRange.upperBound)) }

    func effectiveVolume(for kind: VideoAudioKind) -> Float {
        let level: Double
        switch kind {
        case .microphone: level = voiceVolume
        case .system: level = systemVolume
        case .mixed: level = 1
        }
        return Self.combinedLevel(effectiveVolume, min(max(level, Self.volumeRange.lowerBound), Self.volumeRange.upperBound))
    }

    /// Nothing audible would come out.
    func isSilent(kinds: [VideoAudioKind]) -> Bool {
        kinds.isEmpty || kinds.allSatisfy { effectiveVolume(for: $0) < 0.0005 }
    }

    var voiceTone: VideoVoiceTone { VideoVoiceTone(lowCut: voiceLowCut, presence: voicePresence).stepped }

    /// The cleaned-up voice to play, in its tone (nil: the voice as recorded).
    var enhancedVoice: VideoVoiceTone? { enhanceVoice ? voiceTone : nil }

    private enum CodingKeys: String, CodingKey {
        case volume, muted, voiceVolume, systemVolume, enhanceVoice, voiceLowCut, voicePresence, normalizeLoudness, duckSystem, systemDuckLevel, systemDuckSpots
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = VideoAudioSettings()
        volume = try c.decodeIfPresent(Double.self, forKey: .volume) ?? d.volume
        muted = try c.decodeIfPresent(Bool.self, forKey: .muted) ?? d.muted
        voiceVolume = try c.decodeIfPresent(Double.self, forKey: .voiceVolume) ?? d.voiceVolume
        systemVolume = try c.decodeIfPresent(Double.self, forKey: .systemVolume) ?? d.systemVolume
        enhanceVoice = try c.decodeIfPresent(Bool.self, forKey: .enhanceVoice) ?? d.enhanceVoice
        voiceLowCut = try c.decodeIfPresent(Double.self, forKey: .voiceLowCut) ?? d.voiceLowCut
        voicePresence = try c.decodeIfPresent(Double.self, forKey: .voicePresence) ?? d.voicePresence
        normalizeLoudness = try c.decodeIfPresent(Bool.self, forKey: .normalizeLoudness) ?? d.normalizeLoudness
        duckSystem = try c.decodeIfPresent(Bool.self, forKey: .duckSystem) ?? d.duckSystem
        systemDuckLevel = try c.decodeIfPresent(Double.self, forKey: .systemDuckLevel) ?? d.systemDuckLevel
        systemDuckSpots = try c.decodeIfPresent([VideoDuckSpot].self, forKey: .systemDuckSpots) ?? d.systemDuckSpots
    }
}

/// A place you talk whose dip under your voice was set by hand, in
/// recording seconds (the source axis): it keeps its level through cuts.
struct VideoDuckSpot: Codable, Equatable {
    var start: Double
    var end: Double
    /// The computer sound's level there (1: not lowered at all).
    var level: Double

    /// The spot belongs to this stretch of talking: they share most of it.
    func matches(_ talk: ClosedRange<Double>) -> Bool {
        let shared = min(end, talk.upperBound) - max(start, talk.lowerBound)
        return shared > 0.5 * min(end - start, talk.upperBound - talk.lowerBound)
    }
}

// MARK: - Project

struct VideoDemoProject: Codable, Equatable, Identifiable {
    static let currentVersion = 2

    enum AspectPreset: String, Codable, CaseIterable, Identifiable {
        case source
        case widescreen
        case classic
        case square
        case portrait
        case vertical

        var id: String { rawValue }

        var title: String {
            switch self {
            case .source: return L("Auto")
            case .widescreen: return "16:9"
            case .classic: return "4:3"
            case .square: return "1:1"
            case .portrait: return "4:5"
            case .vertical: return "9:16"
            }
        }

        var detail: String {
            switch self {
            case .source: return L("Match the recording")
            case .widescreen: return L("YouTube, presentations")
            case .classic: return L("Docs, slides")
            case .square: return L("Social feeds")
            case .portrait: return L("Instagram, LinkedIn")
            case .vertical: return L("Reels, TikTok, Shorts")
            }
        }

        var symbol: String {
            switch self {
            case .source: return "rectangle.dashed"
            case .widescreen: return "rectangle.ratio.16.to.9"
            case .classic: return "rectangle.ratio.4.to.3"
            case .square: return "square"
            case .portrait: return "rectangle.portrait"
            case .vertical: return "rectangle.ratio.9.to.16"
            }
        }

        /// Width / height, nil for "match the recording".
        var ratio: CGFloat? {
            switch self {
            case .source: return nil
            case .widescreen: return 16 / 9
            case .classic: return 4 / 3
            case .square: return 1
            case .portrait: return 4 / 5
            case .vertical: return 9 / 16
            }
        }

        /// Logical canvas: the short side is always 1080 so padding, corner
        /// radius, and type sizes mean the same thing in every aspect. The
        /// export picks the real pixel size independently.
        func canvasSize(sourceSize: CGSize) -> CGSize {
            let size = sourceSize.width > 0 && sourceSize.height > 0 ? sourceSize : CGSize(width: 1920, height: 1080)
            let ratio = self.ratio ?? (size.width / size.height)
            if ratio >= 1 {
                return CGSize(width: Self.even(1080 * ratio), height: 1080)
            }
            return CGSize(width: 1080, height: Self.even(1080 / ratio))
        }

        func previewAspectRatio(sourceSize: CGSize) -> CGFloat {
            let size = canvasSize(sourceSize: sourceSize)
            guard size.height > 0 else { return 16 / 9 }
            return size.width / size.height
        }

        static func even(_ value: CGFloat) -> CGFloat {
            let rounded = max(2, Int(value.rounded()))
            return CGFloat(rounded.isMultiple(of: 2) ? rounded : rounded + 1)
        }
    }

    static let minimumClipDuration = 0.1
    static let paddingRange: ClosedRange<Double> = 0...0.3
    static let cornerRadiusRange: ClosedRange<Double> = 0...80

    var version: Int
    var id: UUID
    var sourcePath: String
    var createdAt: Date
    var sourceWidth: Double
    var sourceHeight: Double
    var trimStart: Double
    var trimEnd: Double
    var timelineClips: [VideoDemoTimelineClip]

    // Frame
    var aspectPreset: AspectPreset
    var background: VideoBackground
    /// 0...1 — softens image and wallpaper backgrounds.
    var backgroundBlur: Double
    /// Margin around the video, as a fraction of the canvas's short side.
    var padding: Double
    /// Canvas pixels on the 1080 reference.
    var cornerRadius: Double
    /// 0...1
    var shadow: Double
    /// Hairline highlight around the video edge.
    var outline: Bool

    // Camera
    var zoomRegions: [VideoZoomRegion]
    var zoomSpeed: VideoZoomSpeed
    var defaultZoomScale: Double
    /// 0...1 — blur along fast camera moves.
    var motionBlur: Double

    var overlayEffects: [VideoDemoOverlayEffect]

    // Pointer
    var cursorSamples: [VideoDemoCursorSample]
    var clickEvents: [VideoDemoClickEvent]
    /// The recording already contains the system cursor in its pixels.
    var nativeCursorVisible: Bool
    var cursor: VideoCursorSettings

    var audio: VideoAudioSettings

    // Webcam, captions, keyboard shortcuts, crop
    var webcam: VideoWebcamSettings
    /// Where the camera switches to full screen, side by side, or hides.
    var cameraLayouts: [VideoCameraLayoutRegion] = []
    /// Narrow outputs (9:16, 4:5, 1:1) fill the frame and pan with the
    /// pointer instead of letterboxing the recording.
    var reframe = false
    var captions: [VideoCaptionLine]
    /// The language the captions were transcribed in (BCP-47), for
    /// language-aware cleanup like "Remove ums".
    var transcriptLanguage: String?
    var captionStyle: VideoCaptionStyle
    var keystrokes: [VideoKeystrokeEvent]
    var keystrokeStyle: VideoKeystrokeStyle
    var crop: VideoCropRect

    // Title cards, music, click sounds, transitions, translated captions,
    // and appended recordings — each lives in its own file.
    var cards = VideoTitleCards()
    var music: VideoMusicTrack?
    var clickSounds = VideoClickSoundSettings()
    var transitions = VideoTransitionSettings()
    var captionTracks = VideoCaptionTracks()
    /// Every recording on the source axis, in order (empty: just this one).
    var sources: [VideoProjectSource] = []

    var sourceURL: URL { URL(fileURLWithPath: sourcePath) }
    var sourceSize: CGSize { CGSize(width: sourceWidth, height: sourceHeight) }
    /// The recording's pixel size after cropping.
    var croppedSourceSize: CGSize {
        let crop = self.crop.normalized
        return CGSize(width: sourceWidth * crop.width, height: sourceHeight * crop.height)
    }

    /// True when the frame is just the recording: no margin, so background,
    /// corners, and shadow can't show.
    var usesRawSourceFrame: Bool { padding <= 0.0005 }
    var effectiveCornerRadius: Double { usesRawSourceFrame ? 0 : cornerRadius }
    var effectiveShadow: Double { usesRawSourceFrame ? 0 : shadow }

    /// Whether a drawn pointer can appear at all (the recording captured the
    /// path, and the pixels don't already contain the system cursor).
    var canRenderCursor: Bool { !cursorSamples.isEmpty && (!nativeCursorVisible || appendedSourceHasPointer) }
    var rendersCursor: Bool { canRenderCursor && cursor.visible }

    static func make(sourceURL: URL, duration: Double = 0, sourceSize: CGSize = .zero) -> VideoDemoProject {
        var project = VideoDemoProject(
            version: currentVersion,
            id: UUID(),
            sourcePath: sourceURL.path,
            createdAt: Date(),
            sourceWidth: Double(sourceSize.width),
            sourceHeight: Double(sourceSize.height),
            trimStart: 0,
            trimEnd: max(duration, 0),
            timelineClips: duration > 0 ? [VideoDemoTimelineClip(sourceStart: 0, sourceEnd: max(duration, 0))] : [],
            aspectPreset: .widescreen,
            background: VideoBackgroundCatalog.defaultBackground,
            backgroundBlur: 0,
            padding: 0.085,
            cornerRadius: 18,
            shadow: 0.55,
            outline: true,
            zoomRegions: [],
            zoomSpeed: .smooth,
            defaultZoomScale: 2,
            motionBlur: 0.5,
            overlayEffects: [],
            cursorSamples: [],
            clickEvents: [],
            nativeCursorVisible: true,
            cursor: VideoCursorSettings(),
            audio: VideoAudioSettings(),
            webcam: VideoWebcamSettings(),
            captions: [],
            captionStyle: VideoCaptionStyle(),
            keystrokes: [],
            keystrokeStyle: VideoKeystrokeStyle(),
            crop: .full
        )
        // A new video lowers the computer sound under your voice.
        project.audio.duckSystem = true
        if let style = VideoStylePreset.savedDefault {
            project.apply(style: style)
        }
        return project
    }

    mutating func apply(metadata: VideoDemoRecordingMetadata) {
        sourceWidth = metadata.sourceWidth
        sourceHeight = metadata.sourceHeight
        nativeCursorVisible = metadata.nativeCursorVisible
        cursorSamples = metadata.cursorSamples
        clickEvents = metadata.clickEvents
        keystrokes = metadata.keystrokes ?? []
        cursor.visible = metadata.shouldRenderCursor
        if trimEnd <= 0 {
            trimEnd = metadata.duration
        }
        ensureTimeline(totalDuration: metadata.duration)
    }

    mutating func apply(aspectPreset preset: AspectPreset) {
        aspectPreset = preset
    }

    // MARK: Trim + timeline math

    func normalizedTrim(totalDuration: Double) -> (start: Double, end: Double) {
        let total = max(totalDuration, 0)
        guard total > 0 else { return (0, 0) }
        let start = min(max(trimStart, 0), max(total - 0.1, 0))
        let end = min(max(trimEnd, start + 0.1), total)
        return (start, end)
    }

    mutating func ensureTimeline(totalDuration: Double) {
        let clips = normalizedTimelineClips(totalDuration: totalDuration)
        if clips.isEmpty, totalDuration > 0 {
            timelineClips = [VideoDemoTimelineClip(sourceStart: 0, sourceEnd: totalDuration)]
        } else {
            timelineClips = clips
        }
        syncTrimToTimeline(totalDuration: totalDuration)
    }

    func normalizedTimelineClips(totalDuration: Double) -> [VideoDemoTimelineClip] {
        let total = max(totalDuration, 0)
        guard total > 0 else { return [] }

        let fallbackTrim = normalizedTrim(totalDuration: total)
        let sourceClips = timelineClips.isEmpty
            ? [VideoDemoTimelineClip(sourceStart: fallbackTrim.start, sourceEnd: fallbackTrim.end)]
            : timelineClips

        return sourceClips.compactMap { clip in
            let start = min(max(clip.sourceStart, 0), max(total - Self.minimumClipDuration, 0))
            let end = min(max(clip.sourceEnd, start + Self.minimumClipDuration), total)
            guard end - start >= Self.minimumClipDuration else { return nil }
            var normalized = clip
            normalized.sourceStart = start
            normalized.sourceEnd = end
            return normalized
        }
    }

    func timelineSegments(totalDuration: Double) -> [VideoDemoTimelineSegment] {
        // An intro card plays first; the clips follow it.
        var timelineStart = timelineLeadIn
        return normalizedTimelineClips(totalDuration: totalDuration).map { clip in
            let segment = VideoDemoTimelineSegment(clip: clip, timelineStart: timelineStart)
            timelineStart += clip.outputDuration
            return segment
        }
    }

    func timelineDuration(totalDuration: Double) -> Double {
        outputDuration(segments: timelineSegments(totalDuration: totalDuration))
    }

    func sourceTime(forTimelineTime timelineTime: Double, totalDuration: Double) -> Double {
        Self.sourceTime(forTimelineTime: timelineTime, segments: timelineSegments(totalDuration: totalDuration))
    }

    static func sourceTime(forTimelineTime timelineTime: Double, segments: [VideoDemoTimelineSegment]) -> Double {
        guard let first = segments.first else { return 0 }
        let safeTimeline = min(max(timelineTime, 0), max(segments.last?.timelineEnd ?? 0, 0))
        for segment in segments where safeTimeline <= segment.timelineEnd {
            return segment.sourceTime(forTimelineTime: safeTimeline)
        }
        return segments.last?.clip.sourceEnd ?? first.clip.sourceStart
    }

    func timelineTime(forSourceTime sourceTime: Double, totalDuration: Double) -> Double {
        let segments = timelineSegments(totalDuration: totalDuration)
        guard let first = segments.first else { return 0 }

        if let included = timelineTimeIfIncluded(sourceTime: sourceTime, segments: segments) {
            return included
        }

        var nearest = (distance: abs(sourceTime - first.clip.sourceStart), timelineTime: first.timelineStart)
        for segment in segments {
            let startDistance = abs(sourceTime - segment.clip.sourceStart)
            if startDistance < nearest.distance {
                nearest = (startDistance, segment.timelineStart)
            }
            let endDistance = abs(sourceTime - segment.clip.sourceEnd)
            if endDistance < nearest.distance {
                nearest = (endDistance, segment.timelineEnd)
            }
        }
        return nearest.timelineTime
    }

    func timelineTimeIfIncluded(sourceTime: Double, totalDuration: Double) -> Double? {
        timelineTimeIfIncluded(sourceTime: sourceTime, segments: timelineSegments(totalDuration: totalDuration))
    }

    func timelineTimeIfIncluded(sourceTime: Double, segments: [VideoDemoTimelineSegment]) -> Double? {
        Self.timelineTimeIfIncluded(sourceTime: sourceTime, segments: segments)
    }

    static func timelineTimeIfIncluded(sourceTime: Double, segments: [VideoDemoTimelineSegment]) -> Double? {
        for segment in segments where segment.contains(sourceTime: sourceTime) {
            return segment.timelineTime(forSourceTime: sourceTime)
        }
        return nil
    }

    /// Maps a source-time span onto the edited timeline: one piece per clip
    /// it survives in (cuts split it, speed changes stretch it).
    static func timelineRanges(sourceStart: Double, sourceEnd: Double, segments: [VideoDemoTimelineSegment]) -> [ClosedRange<Double>] {
        guard sourceEnd > sourceStart else { return [] }
        var ranges: [ClosedRange<Double>] = []
        for segment in segments {
            let start = max(sourceStart, segment.clip.sourceStart)
            let end = min(sourceEnd, segment.clip.sourceEnd)
            guard end > start else { continue }
            let a = segment.timelineTime(forSourceTime: start)
            let b = segment.timelineTime(forSourceTime: end)
            if let last = ranges.last, abs(last.upperBound - a) < 0.0005 {
                ranges[ranges.count - 1] = last.lowerBound...b
            } else {
                ranges.append(a...b)
            }
        }
        return ranges
    }

    mutating func splitClip(atSourceTime sourceTime: Double, totalDuration: Double) -> UUID? {
        var clips = normalizedTimelineClips(totalDuration: totalDuration)
        guard let index = clips.firstIndex(where: {
            sourceTime > $0.sourceStart + Self.minimumClipDuration &&
            sourceTime < $0.sourceEnd - Self.minimumClipDuration
        }) else {
            return nil
        }

        let original = clips[index]
        var first = original
        first.sourceEnd = sourceTime
        first.fadeOut = 0
        var second = original
        second.id = UUID()
        second.sourceStart = sourceTime
        second.fadeIn = 0
        clips.replaceSubrange(index...index, with: [first, second])
        timelineClips = clips
        syncTrimToTimeline(totalDuration: totalDuration)
        return second.id
    }

    mutating func deleteClip(id: UUID, totalDuration: Double) -> UUID? {
        var clips = normalizedTimelineClips(totalDuration: totalDuration)
        guard clips.count > 1, let index = clips.firstIndex(where: { $0.id == id }) else {
            return nil
        }

        clips.remove(at: index)
        timelineClips = clips
        syncTrimToTimeline(totalDuration: totalDuration)
        return clips[min(index, clips.count - 1)].id
    }

    mutating func deleteTimelineRange(start: Double, end: Double, totalDuration: Double) -> UUID? {
        let duration = timelineDuration(totalDuration: totalDuration)
        guard duration > Self.minimumClipDuration else { return nil }

        let rangeStart = min(max(min(start, end), 0), max(duration - Self.minimumClipDuration, 0))
        let rangeEnd = min(max(max(start, end), rangeStart + Self.minimumClipDuration), duration)
        guard rangeEnd - rangeStart >= Self.minimumClipDuration else { return nil }

        var remaining: [VideoDemoTimelineClip] = []
        for segment in timelineSegments(totalDuration: totalDuration) {
            if segment.timelineEnd <= rangeStart || segment.timelineStart >= rangeEnd {
                remaining.append(segment.clip)
                continue
            }

            if rangeStart > segment.timelineStart + Self.minimumClipDuration {
                let sourceEnd = segment.sourceTime(forTimelineTime: min(rangeStart, segment.timelineEnd))
                if sourceEnd - segment.clip.sourceStart >= Self.minimumClipDuration {
                    var before = segment.clip
                    before.sourceEnd = sourceEnd
                    before.fadeOut = 0
                    remaining.append(before)
                }
            }

            if rangeEnd < segment.timelineEnd - Self.minimumClipDuration {
                let sourceStart = segment.sourceTime(forTimelineTime: max(rangeEnd, segment.timelineStart))
                if segment.clip.sourceEnd - sourceStart >= Self.minimumClipDuration {
                    var after = segment.clip
                    after.id = UUID()
                    after.sourceStart = sourceStart
                    after.fadeIn = 0
                    remaining.append(after)
                }
            }
        }

        guard !remaining.isEmpty else { return nil }
        timelineClips = remaining
        syncTrimToTimeline(totalDuration: totalDuration)

        let nextTimeline = min(rangeStart, max(timelineDuration(totalDuration: totalDuration) - 0.001, 0))
        return timelineSegments(totalDuration: totalDuration).first(where: { $0.contains(timelineTime: nextTimeline) })?.id
            ?? timelineClips.last?.id
    }

    mutating func trimClip(id: UUID, sourceStart: Double? = nil, sourceEnd: Double? = nil, totalDuration: Double) -> Bool {
        var clips = normalizedTimelineClips(totalDuration: totalDuration)
        guard let index = clips.firstIndex(where: { $0.id == id }) else { return false }

        var clip = clips[index]
        // A clip may not grow into the source range of any other clip (clips
        // can be in any order on the timeline).
        let others = clips.indices.filter { $0 != index }.map { clips[$0] }
        let lowerBound = others.map(\.sourceEnd).filter { $0 <= clip.sourceStart + 0.0001 }.max() ?? 0
        let upperBound = others.map(\.sourceStart).filter { $0 >= clip.sourceEnd - 0.0001 }.min() ?? totalDuration
        if let sourceStart {
            let floor = min(lowerBound, clip.sourceStart)
            clip.sourceStart = min(max(sourceStart, floor, 0), clip.sourceEnd - Self.minimumClipDuration)
        }
        if let sourceEnd {
            let ceiling = max(upperBound, clip.sourceEnd)
            clip.sourceEnd = min(max(sourceEnd, clip.sourceStart + Self.minimumClipDuration), min(ceiling, totalDuration))
        }

        guard clip.sourceDuration >= Self.minimumClipDuration else { return false }
        clip.speed = clip.normalizedSpeed
        clip.fadeIn = min(max(clip.fadeIn, 0), max(clip.outputDuration / 2, 0))
        clip.fadeOut = min(max(clip.fadeOut, 0), max(clip.outputDuration / 2, 0))
        clips[index] = clip
        timelineClips = clips
        syncTrimToTimeline(totalDuration: totalDuration)
        return true
    }

    mutating func updateClip(id: UUID, totalDuration: Double, update: (inout VideoDemoTimelineClip) -> Void) -> Bool {
        var clips = normalizedTimelineClips(totalDuration: totalDuration)
        guard let index = clips.firstIndex(where: { $0.id == id }) else { return false }
        update(&clips[index])
        clips[index].speed = clips[index].normalizedSpeed
        clips[index].fadeIn = min(max(clips[index].fadeIn, 0), max(clips[index].outputDuration / 2, 0))
        clips[index].fadeOut = min(max(clips[index].fadeOut, 0), max(clips[index].outputDuration / 2, 0))
        timelineClips = clips
        syncTrimToTimeline(totalDuration: totalDuration)
        return true
    }

    func overlayEffectsActive(at sourceTime: Double) -> [VideoDemoOverlayEffect] {
        overlayEffects.filter { effect in
            sourceTime >= effect.time && sourceTime <= effect.time + max(effect.duration, 0.1)
        }
    }

    /// Makes effect layers consistent: each effect keeps its chosen layer
    /// unless it overlaps an earlier effect on that layer (then it takes the
    /// next free one), and empty layers are compacted away. Returns the
    /// effects sorted by time. Runs at load and when a drag ends — never
    /// mid-drag, which is what kept re-layering pills under the cursor.
    static func normalizedEffectLayers(_ effects: [VideoDemoOverlayEffect]) -> [VideoDemoOverlayEffect] {
        var placed: [VideoDemoOverlayEffect] = []
        let ordered = effects.sorted {
            $0.time != $1.time ? $0.time < $1.time : $0.id.uuidString < $1.id.uuidString
        }
        for var effect in ordered {
            let start = effect.time
            let end = effect.time + max(effect.duration, 0.05)
            func conflicts(_ layer: Int) -> Bool {
                placed.contains {
                    $0.layer == layer && $0.time < end - 0.0001 && ($0.time + max($0.duration, 0.05)) > start + 0.0001
                }
            }
            var layer = max(effect.layer, 0)
            while conflicts(layer) { layer += 1 }
            effect.layer = layer
            placed.append(effect)
        }

        let usedLayers = Set(placed.map(\.layer)).sorted()
        let remap = Dictionary(uniqueKeysWithValues: usedLayers.enumerated().map { ($0.element, $0.offset) })
        return placed.map { effect in
            var updated = effect
            updated.layer = remap[effect.layer] ?? 0
            return updated
        }
    }

    mutating func setSingleTrim(start: Double, end: Double, totalDuration: Double) {
        let total = max(totalDuration, 0)
        guard total > 0 else {
            trimStart = 0
            trimEnd = 0
            timelineClips = []
            return
        }

        let safeStart = min(max(start, 0), max(total - Self.minimumClipDuration, 0))
        let safeEnd = min(max(end, safeStart + Self.minimumClipDuration), total)
        timelineClips = [VideoDemoTimelineClip(sourceStart: safeStart, sourceEnd: safeEnd)]
        syncTrimToTimeline(totalDuration: total)
    }

    private mutating func syncTrimToTimeline(totalDuration: Double) {
        let clips = normalizedTimelineClips(totalDuration: totalDuration)
        guard let first = clips.first, let last = clips.last else {
            trimStart = 0
            trimEnd = 0
            return
        }
        trimStart = first.sourceStart
        trimEnd = last.sourceEnd
    }

    // MARK: Geometry

    /// Logical canvas (short side 1080). Top-left origin everywhere in the
    /// model; the renderer flips at its boundary.
    func canvasSize() -> CGSize {
        aspectPreset.canvasSize(sourceSize: croppedSourceSize)
    }

    /// The output is narrower than the recording (9:16, 4:5, 1:1 of a wide
    /// screen): reframing can fill it.
    var canReframe: Bool {
        var landscape = self
        landscape.aspectPreset = .source
        let output = canvasSize()
        let scene = landscape.canvasSize()
        return VideoReframe.windowFraction(outputAspect: output.width / max(output.height, 1), sceneAspect: scene.width / max(scene.height, 1)) != nil
    }

    var reframeActive: Bool { reframe && canReframe }

    /// What gets rendered before the reframing window crops it: the same
    /// project at the recording's own shape.
    func reframeScene() -> VideoDemoProject {
        var scene = self
        scene.aspectPreset = .source
        return scene
    }

    /// Where the recording sits on the canvas when the camera is at rest.
    /// Always centered, so it is the same rect in top-left and bottom-left
    /// coordinates.
    func stageRect(in canvasSize: CGSize) -> CGRect {
        let margin = min(canvasSize.width, canvasSize.height) * CGFloat(min(max(padding, Self.paddingRange.lowerBound), Self.paddingRange.upperBound))
        let available = CGRect(origin: .zero, size: canvasSize).insetBy(dx: margin, dy: margin)
        guard available.width > 1, available.height > 1 else { return CGRect(origin: .zero, size: canvasSize) }
        let cropped = croppedSourceSize
        let sourceRatio = cropped.width > 0 && cropped.height > 0 ? cropped.width / cropped.height : 16 / 9
        let availableRatio = available.width / max(available.height, 1)

        let fitted: CGSize
        if sourceRatio > availableRatio {
            fitted = CGSize(width: available.width, height: available.width / sourceRatio)
        } else {
            fitted = CGSize(width: available.height * sourceRatio, height: available.height)
        }
        return CGRect(
            x: available.midX - fitted.width / 2,
            y: available.midY - fitted.height / 2,
            width: fitted.width,
            height: fitted.height
        )
    }

    /// Canvas point (top-left origin) for a point on the RECORDING
    /// (source-normalized) — the crop is applied.
    func canvasPoint(forVideoPoint point: CGPoint, canvasSize: CGSize) -> CGPoint {
        let stage = stageRect(in: canvasSize)
        let inCrop = crop.normalized.map(point)
        return CGPoint(x: stage.minX + stage.width * inCrop.x, y: stage.minY + stage.height * inCrop.y)
    }

    // MARK: Style

    var style: VideoStylePreset {
        VideoStylePreset(
            aspectPreset: aspectPreset,
            background: background,
            backgroundBlur: backgroundBlur,
            padding: padding,
            cornerRadius: cornerRadius,
            shadow: shadow,
            outline: outline,
            zoomSpeed: zoomSpeed,
            defaultZoomScale: defaultZoomScale,
            motionBlur: motionBlur,
            cursor: cursor,
            webcam: webcam,
            captionStyle: captionStyle,
            keystrokeStyle: keystrokeStyle
        )
    }

    /// Applies a saved look. The pointer's visibility is a per-recording
    /// fact (was it captured?) so it is left alone.
    mutating func apply(style: VideoStylePreset) {
        aspectPreset = style.aspectPreset
        background = style.background
        backgroundBlur = style.backgroundBlur
        padding = style.padding
        cornerRadius = style.cornerRadius
        shadow = style.shadow
        outline = style.outline
        zoomSpeed = style.zoomSpeed
        defaultZoomScale = style.defaultZoomScale
        motionBlur = style.motionBlur
        let visible = cursor.visible
        cursor = style.cursor
        cursor.visible = visible
        webcam = style.webcam
        captionStyle = style.captionStyle
        keystrokeStyle = style.keystrokeStyle
    }
}

// MARK: - Codable (versioned, with legacy migration)

extension VideoDemoProject {
    private enum CodingKeys: String, CodingKey {
        case version, id, sourcePath, createdAt, sourceWidth, sourceHeight, trimStart, trimEnd, timelineClips
        case aspectPreset, background, backgroundBlur, padding, cornerRadius, shadow, outline
        case zoomRegions, zoomSpeed, defaultZoomScale, motionBlur
        case overlayEffects, cursorSamples, clickEvents, nativeCursorVisible, cursor, audio
        case webcam, cameraLayouts, reframe, captions, transcriptLanguage, captionStyle, keystrokes, keystrokeStyle, crop
        case cards, music, clickSounds, transitions, captionTracks, sources, imageOverlayEffects, videoOverlayEffects
        // Legacy (v1) keys
        case backgroundPreset, customBackgroundPath, stageInset, shadowStrength, zoomKeyframes
        case showCursorOverlay, enlargeCursor, showClickRipple, smoothCursor, cursorScale, clickSpotlight, cursorMotionBlur
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        sourcePath = try container.decode(String.self, forKey: .sourcePath)
        createdAt = try container.decode(Date.self, forKey: .createdAt)
        sourceWidth = try container.decode(Double.self, forKey: .sourceWidth)
        sourceHeight = try container.decode(Double.self, forKey: .sourceHeight)
        trimStart = try container.decodeIfPresent(Double.self, forKey: .trimStart) ?? 0
        trimEnd = try container.decodeIfPresent(Double.self, forKey: .trimEnd) ?? 0
        timelineClips = try container.decodeIfPresent([VideoDemoTimelineClip].self, forKey: .timelineClips) ?? []
        // Image and video annotations are stored apart so older versions
        // still open the draft (they just don't see them).
        overlayEffects = Self.normalizedEffectLayers(
            (try container.decodeIfPresent([VideoDemoOverlayEffect].self, forKey: .overlayEffects) ?? [])
                + ((try? container.decodeIfPresent([VideoDemoOverlayEffect].self, forKey: .imageOverlayEffects)) ?? [])
                + ((try? container.decodeIfPresent([VideoDemoOverlayEffect].self, forKey: .videoOverlayEffects)) ?? [])
        )
        cursorSamples = try container.decodeIfPresent([VideoDemoCursorSample].self, forKey: .cursorSamples) ?? []
        clickEvents = try container.decodeIfPresent([VideoDemoClickEvent].self, forKey: .clickEvents) ?? []
        nativeCursorVisible = try container.decodeIfPresent(Bool.self, forKey: .nativeCursorVisible) ?? true
        version = Self.currentVersion
        webcam = (try? container.decode(VideoWebcamSettings.self, forKey: .webcam)) ?? VideoWebcamSettings()
        cameraLayouts = (try? container.decode([VideoCameraLayoutRegion].self, forKey: .cameraLayouts)) ?? []
        reframe = try container.decodeIfPresent(Bool.self, forKey: .reframe) ?? false
        captions = (try? container.decode([VideoCaptionLine].self, forKey: .captions)) ?? []
        transcriptLanguage = try? container.decodeIfPresent(String.self, forKey: .transcriptLanguage)
        captionStyle = (try? container.decode(VideoCaptionStyle.self, forKey: .captionStyle)) ?? VideoCaptionStyle()
        keystrokes = (try? container.decode([VideoKeystrokeEvent].self, forKey: .keystrokes)) ?? []
        keystrokeStyle = (try? container.decode(VideoKeystrokeStyle.self, forKey: .keystrokeStyle)) ?? VideoKeystrokeStyle()
        crop = (try? container.decode(VideoCropRect.self, forKey: .crop))?.normalized ?? .full
        cards = (try? container.decode(VideoTitleCards.self, forKey: .cards)) ?? VideoTitleCards()
        music = try? container.decodeIfPresent(VideoMusicTrack.self, forKey: .music)
        clickSounds = (try? container.decode(VideoClickSoundSettings.self, forKey: .clickSounds)) ?? VideoClickSoundSettings()
        transitions = (try? container.decode(VideoTransitionSettings.self, forKey: .transitions)) ?? VideoTransitionSettings()
        captionTracks = (try? container.decode(VideoCaptionTracks.self, forKey: .captionTracks)) ?? VideoCaptionTracks()
        sources = (try? container.decode([VideoProjectSource].self, forKey: .sources)) ?? []

        let storedVersion = try container.decodeIfPresent(Int.self, forKey: .version) ?? 1
        if storedVersion >= 2 {
            aspectPreset = (try? container.decode(AspectPreset.self, forKey: .aspectPreset)) ?? .widescreen
            background = (try? container.decode(VideoBackground.self, forKey: .background)) ?? VideoBackgroundCatalog.defaultBackground
            backgroundBlur = try container.decodeIfPresent(Double.self, forKey: .backgroundBlur) ?? 0
            padding = try container.decodeIfPresent(Double.self, forKey: .padding) ?? 0.085
            cornerRadius = try container.decodeIfPresent(Double.self, forKey: .cornerRadius) ?? 18
            shadow = try container.decodeIfPresent(Double.self, forKey: .shadow) ?? 0.55
            outline = try container.decodeIfPresent(Bool.self, forKey: .outline) ?? true
            zoomRegions = try container.decodeIfPresent([VideoZoomRegion].self, forKey: .zoomRegions) ?? []
            zoomSpeed = (try? container.decode(VideoZoomSpeed.self, forKey: .zoomSpeed)) ?? .smooth
            defaultZoomScale = try container.decodeIfPresent(Double.self, forKey: .defaultZoomScale) ?? 2
            motionBlur = try container.decodeIfPresent(Double.self, forKey: .motionBlur) ?? 0.5
            cursor = try container.decodeIfPresent(VideoCursorSettings.self, forKey: .cursor) ?? VideoCursorSettings()
            audio = try container.decodeIfPresent(VideoAudioSettings.self, forKey: .audio) ?? VideoAudioSettings()
            return
        }

        // v1 drafts: keyframe camera, preset backgrounds, flat cursor flags.
        let legacyAspect = try container.decodeIfPresent(String.self, forKey: .aspectPreset) ?? "widescreen"
        aspectPreset = AspectPreset(rawValue: legacyAspect) ?? .widescreen
        let legacyBackground = try container.decodeIfPresent(String.self, forKey: .backgroundPreset) ?? "graphite"
        let customPath = try container.decodeIfPresent(String.self, forKey: .customBackgroundPath) ?? ""
        background = customPath.isEmpty ? .gradient(legacyBackground) : .image(customPath)
        let legacyBlur = try container.decodeIfPresent(Double.self, forKey: .backgroundBlur) ?? 0
        backgroundBlur = min(max(legacyBlur / 18, 0), 1)
        let legacyInset = try container.decodeIfPresent(Double.self, forKey: .stageInset) ?? 0.085
        padding = legacyAspect == "source" ? 0 : legacyInset
        cornerRadius = try container.decodeIfPresent(Double.self, forKey: .cornerRadius) ?? 18
        let legacyShadow = try container.decodeIfPresent(Double.self, forKey: .shadowStrength) ?? 0.42
        shadow = min(max(legacyShadow / 0.8, 0), 1)
        outline = true
        let keyframes = try container.decodeIfPresent([VideoDemoZoomKeyframe].self, forKey: .zoomKeyframes) ?? []
        zoomRegions = Self.migrateZoomKeyframes(keyframes)
        zoomSpeed = .smooth
        defaultZoomScale = 2
        motionBlur = 0.5

        var cursor = VideoCursorSettings()
        cursor.visible = try container.decodeIfPresent(Bool.self, forKey: .showCursorOverlay) ?? !nativeCursorVisible
        if let scale = try container.decodeIfPresent(Double.self, forKey: .cursorScale) {
            cursor.size = min(max(scale, VideoCursorSettings.sizeRange.lowerBound), VideoCursorSettings.sizeRange.upperBound)
        }
        let smooth = try container.decodeIfPresent(Bool.self, forKey: .smoothCursor) ?? true
        cursor.smoothing = smooth ? .smooth : .off
        let ripple = try container.decodeIfPresent(Bool.self, forKey: .showClickRipple) ?? true
        cursor.clickEffect = ripple ? .ripple : .none
        cursor.motionBlur = try container.decodeIfPresent(Bool.self, forKey: .cursorMotionBlur) ?? false
        self.cursor = cursor
        audio = VideoAudioSettings()
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(Self.currentVersion, forKey: .version)
        try container.encode(id, forKey: .id)
        try container.encode(sourcePath, forKey: .sourcePath)
        try container.encode(createdAt, forKey: .createdAt)
        try container.encode(sourceWidth, forKey: .sourceWidth)
        try container.encode(sourceHeight, forKey: .sourceHeight)
        try container.encode(trimStart, forKey: .trimStart)
        try container.encode(trimEnd, forKey: .trimEnd)
        try container.encode(timelineClips, forKey: .timelineClips)
        try container.encode(aspectPreset, forKey: .aspectPreset)
        try container.encode(background, forKey: .background)
        try container.encode(backgroundBlur, forKey: .backgroundBlur)
        try container.encode(padding, forKey: .padding)
        try container.encode(cornerRadius, forKey: .cornerRadius)
        try container.encode(shadow, forKey: .shadow)
        try container.encode(outline, forKey: .outline)
        try container.encode(zoomRegions, forKey: .zoomRegions)
        try container.encode(zoomSpeed, forKey: .zoomSpeed)
        try container.encode(defaultZoomScale, forKey: .defaultZoomScale)
        try container.encode(motionBlur, forKey: .motionBlur)
        try container.encode(overlayEffects.filter { !$0.kind.isPicture }, forKey: .overlayEffects)
        let images = overlayEffects.filter { $0.kind == .image }
        if !images.isEmpty { try container.encode(images, forKey: .imageOverlayEffects) }
        // Its own key: v0.35 reads the images' list all or nothing, so a
        // kind it doesn't know there would hide every picture.
        let videos = overlayEffects.filter { $0.kind == .video }
        if !videos.isEmpty { try container.encode(videos, forKey: .videoOverlayEffects) }
        try container.encode(cursorSamples, forKey: .cursorSamples)
        try container.encode(clickEvents, forKey: .clickEvents)
        try container.encode(nativeCursorVisible, forKey: .nativeCursorVisible)
        try container.encode(cursor, forKey: .cursor)
        try container.encode(audio, forKey: .audio)
        try container.encode(webcam, forKey: .webcam)
        try container.encode(cameraLayouts, forKey: .cameraLayouts)
        try container.encode(reframe, forKey: .reframe)
        try container.encode(captions, forKey: .captions)
        try container.encodeIfPresent(transcriptLanguage, forKey: .transcriptLanguage)
        try container.encode(captionStyle, forKey: .captionStyle)
        try container.encode(keystrokes, forKey: .keystrokes)
        try container.encode(keystrokeStyle, forKey: .keystrokeStyle)
        try container.encode(crop, forKey: .crop)
        try container.encode(cards, forKey: .cards)
        try container.encodeIfPresent(music, forKey: .music)
        try container.encode(clickSounds, forKey: .clickSounds)
        try container.encode(transitions, forKey: .transitions)
        try container.encode(captionTracks, forKey: .captionTracks)
        if !sources.isEmpty { try container.encode(sources, forKey: .sources) }
    }

    /// Converts the old keyframe camera into regions: each run of zoomed
    /// keyframes holding one focus becomes a region spanning its ramp in
    /// and ramp out; a pan between zoomed focuses splits at the midpoint.
    static func migrateZoomKeyframes(_ keyframes: [VideoDemoZoomKeyframe]) -> [VideoZoomRegion] {
        let sorted = keyframes.sorted { $0.time < $1.time }
        var regions: [VideoZoomRegion] = []
        var index = 0
        while index < sorted.count {
            let keyframe = sorted[index]
            guard keyframe.scale > 1.02 else {
                index += 1
                continue
            }
            // Extend the run while the camera holds the same shot.
            var last = index
            while last + 1 < sorted.count,
                  sorted[last + 1].scale > 1.02,
                  abs(sorted[last + 1].focusX - keyframe.focusX) < 0.02,
                  abs(sorted[last + 1].focusY - keyframe.focusY) < 0.02,
                  abs(sorted[last + 1].scale - keyframe.scale) < 0.02 {
                last += 1
            }
            let previous = index > 0 ? sorted[index - 1] : nil
            let next = last + 1 < sorted.count ? sorted[last + 1] : nil
            let start: Double
            if let previous {
                start = previous.scale <= 1.02 ? previous.time : (previous.time + keyframe.time) / 2
            } else {
                start = max(keyframe.time - 0.8, 0)
            }
            let end: Double
            if let next {
                end = next.scale <= 1.02 ? next.time : (sorted[last].time + next.time) / 2
            } else {
                end = sorted[last].time + 1.5
            }
            regions.append(VideoZoomRegion(
                start: start,
                end: max(end, start + VideoZoomRegion.minimumDuration),
                scale: keyframe.scale,
                followsCursor: false,
                focusX: keyframe.focusX,
                focusY: keyframe.focusY,
                isAuto: false
            ))
            index = last + 1
        }
        return regions
    }
}

// MARK: - Style presets

/// Everything about the look of a video that isn't tied to one recording —
/// saved as the default for new recordings.
struct VideoStylePreset: Codable, Equatable {
    var aspectPreset: VideoDemoProject.AspectPreset
    var background: VideoBackground
    var backgroundBlur: Double
    var padding: Double
    var cornerRadius: Double
    var shadow: Double
    var outline: Bool
    var zoomSpeed: VideoZoomSpeed
    var defaultZoomScale: Double
    var motionBlur: Double
    var cursor: VideoCursorSettings
    var webcam: VideoWebcamSettings = VideoWebcamSettings()
    var captionStyle: VideoCaptionStyle = VideoCaptionStyle()
    var keystrokeStyle: VideoKeystrokeStyle = VideoKeystrokeStyle()

    private static let defaultsKey = "videoDefaultStylePreset"

    /// The built-in Shotnix look.
    static let factory = VideoStylePreset(
        aspectPreset: .widescreen,
        background: VideoBackgroundCatalog.defaultBackground,
        backgroundBlur: 0,
        padding: 0.085,
        cornerRadius: 18,
        shadow: 0.55,
        outline: true,
        zoomSpeed: .smooth,
        defaultZoomScale: 2,
        motionBlur: 0.5,
        cursor: VideoCursorSettings(),
        webcam: VideoWebcamSettings(),
        captionStyle: VideoCaptionStyle(),
        keystrokeStyle: VideoKeystrokeStyle()
    )

    static var savedDefault: VideoStylePreset? {
        guard let data = UserDefaults.standard.data(forKey: defaultsKey) else { return nil }
        return try? JSONDecoder().decode(VideoStylePreset.self, from: data)
    }

    static func saveAsDefault(_ preset: VideoStylePreset?) {
        guard let preset else {
            UserDefaults.standard.removeObject(forKey: defaultsKey)
            return
        }
        if let data = try? JSONEncoder().encode(preset) {
            UserDefaults.standard.set(data, forKey: defaultsKey)
        }
    }
}

extension VideoStylePreset {
    private enum CodingKeys: String, CodingKey {
        case aspectPreset, background, backgroundBlur, padding, cornerRadius, shadow, outline
        case zoomSpeed, defaultZoomScale, motionBlur, cursor, webcam, captionStyle, keystrokeStyle
    }

    /// Looks saved before a field existed still load.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let f = VideoStylePreset.factory
        aspectPreset = (try? c.decode(VideoDemoProject.AspectPreset.self, forKey: .aspectPreset)) ?? f.aspectPreset
        background = (try? c.decode(VideoBackground.self, forKey: .background)) ?? f.background
        backgroundBlur = try c.decodeIfPresent(Double.self, forKey: .backgroundBlur) ?? f.backgroundBlur
        padding = try c.decodeIfPresent(Double.self, forKey: .padding) ?? f.padding
        cornerRadius = try c.decodeIfPresent(Double.self, forKey: .cornerRadius) ?? f.cornerRadius
        shadow = try c.decodeIfPresent(Double.self, forKey: .shadow) ?? f.shadow
        outline = try c.decodeIfPresent(Bool.self, forKey: .outline) ?? f.outline
        zoomSpeed = (try? c.decode(VideoZoomSpeed.self, forKey: .zoomSpeed)) ?? f.zoomSpeed
        defaultZoomScale = try c.decodeIfPresent(Double.self, forKey: .defaultZoomScale) ?? f.defaultZoomScale
        motionBlur = try c.decodeIfPresent(Double.self, forKey: .motionBlur) ?? f.motionBlur
        cursor = (try? c.decode(VideoCursorSettings.self, forKey: .cursor)) ?? f.cursor
        webcam = (try? c.decode(VideoWebcamSettings.self, forKey: .webcam)) ?? f.webcam
        captionStyle = (try? c.decode(VideoCaptionStyle.self, forKey: .captionStyle)) ?? f.captionStyle
        keystrokeStyle = (try? c.decode(VideoKeystrokeStyle.self, forKey: .keystrokeStyle)) ?? f.keystrokeStyle
    }
}
