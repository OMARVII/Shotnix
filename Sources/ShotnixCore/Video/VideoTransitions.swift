import AppKit
import CoreImage
import SwiftUI

// MARK: - Model

enum VideoTransitionKind: String, Codable, CaseIterable, Identifiable {
    /// A hard cut.
    case none
    /// The two clips blend into each other.
    case dissolve
    /// Out to black, then in from black.
    case fadeThroughBlack

    var id: String { rawValue }

    var title: String {
        switch self {
        case .none: return L("Hard cut")
        case .dissolve: return L("Dissolve")
        case .fadeThroughBlack: return L("Dip to black")
        }
    }

    var symbol: String {
        switch self {
        case .none: return "scissors"
        case .dissolve: return "square.on.square.intersection.dashed"
        case .fadeThroughBlack: return "circle.lefthalf.filled"
        }
    }
}

/// A transition chosen for one cut: the one leading INTO `clipID`.
struct VideoClipTransition: Codable, Equatable {
    var clipID: UUID
    var kind: VideoTransitionKind
    var duration: Double
}

/// How the video opens, closes, and moves between clips.
struct VideoTransitionSettings: Codable, Equatable {
    static let durationRange: ClosedRange<Double> = 0.2...2
    static let fadeRange: ClosedRange<Double> = 0...3

    /// Seconds the video fades in from black at the very start.
    var fadeIn = 0.0
    /// Seconds it fades out to black at the very end.
    var fadeOut = 0.0
    /// Every cut between clips, unless a cut has its own.
    var betweenClips: VideoTransitionKind = .none
    var duration = 0.5
    /// Per-cut choices (keyed by the clip after the cut).
    var overrides: [VideoClipTransition] = []

    init() {}

    /// The transition into `clipID`.
    func transition(into clipID: UUID) -> (kind: VideoTransitionKind, duration: Double) {
        if let own = overrides.first(where: { $0.clipID == clipID }) {
            return (own.kind, own.duration)
        }
        return (betweenClips, duration)
    }

    var isEmpty: Bool {
        fadeIn <= 0.001 && fadeOut <= 0.001 && betweenClips == .none && overrides.allSatisfy { $0.kind == .none }
    }

    private enum CodingKeys: String, CodingKey { case fadeIn, fadeOut, betweenClips, duration, overrides }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        fadeIn = try c.decodeIfPresent(Double.self, forKey: .fadeIn) ?? 0
        fadeOut = try c.decodeIfPresent(Double.self, forKey: .fadeOut) ?? 0
        betweenClips = (try? c.decode(VideoTransitionKind.self, forKey: .betweenClips)) ?? .none
        duration = try c.decodeIfPresent(Double.self, forKey: .duration) ?? 0.5
        overrides = (try? c.decode([VideoClipTransition].self, forKey: .overrides)) ?? []
    }
}

// MARK: - Timing

/// One cut's transition as it plays on the edited timeline.
struct VideoTransitionSpan: Equatable {
    /// The cut, timeline seconds.
    let time: Double
    let kind: VideoTransitionKind
    let duration: Double
    /// The last moment of the clip before the cut and the first of the
    /// one after (source seconds) — the frames a dissolve holds.
    let outgoingSource: Double
    let incomingSource: Double
    /// Index of the clip after the cut.
    let index: Int

    var start: Double { time - duration / 2 }
    var end: Double { time + duration / 2 }

    /// 0 → 1 across the transition.
    func progress(at time: Double) -> Double {
        min(max((time - start) / max(duration, 0.0001), 0), 1)
    }

    /// Timeline moments the held frames are rendered at: just before the
    /// cut (the outgoing clip's last look) and just after it.
    var outgoingTime: Double { time - 0.0005 }
    var incomingTime: Double { time + 0.0005 }
}

enum VideoTransitionTiming {
    /// Transitions at every cut, sized so each fits inside both clips
    /// (half of it plays on either side of the cut).
    static func spans(settings: VideoTransitionSettings, segments: [VideoDemoTimelineSegment]) -> [VideoTransitionSpan] {
        guard segments.count > 1 else { return [] }
        var spans: [VideoTransitionSpan] = []
        for index in 1..<segments.count {
            let before = segments[index - 1]
            let after = segments[index]
            let chosen = settings.transition(into: after.id)
            guard chosen.kind != .none else { continue }
            let room = min(before.duration, after.duration)
            let duration = min(max(chosen.duration, VideoTransitionSettings.durationRange.lowerBound), VideoTransitionSettings.durationRange.upperBound, room)
            guard duration >= 0.05 else { continue }
            // One frame inside each clip, so the held frame is the clip's own.
            let outgoing = max(before.clip.sourceEnd - 1.0 / 60, before.clip.sourceStart)
            spans.append(VideoTransitionSpan(
                time: after.timelineStart,
                kind: chosen.kind,
                duration: duration,
                outgoingSource: outgoing,
                incomingSource: after.clip.sourceStart,
                index: index
            ))
        }
        return spans
    }

    /// How dark the frame is (0 clear → 1 black) at `time` from the fades
    /// at the video's start and end.
    static func edgeFade(time: Double, duration: Double, fadeIn: Double, fadeOut: Double) -> Double {
        var black = 0.0
        if fadeIn > 0.001 {
            black = max(black, 1 - min(max(time / fadeIn, 0), 1))
        }
        if fadeOut > 0.001, duration > 0 {
            black = max(black, 1 - min(max((duration - time) / fadeOut, 0), 1))
        }
        return VideoCameraEasing.glide(black)
    }

    /// Darkness of a dip-to-black at `time`: 1 exactly on the cut.
    static func dip(_ span: VideoTransitionSpan, at time: Double) -> Double {
        let half = max(span.duration / 2, 0.0001)
        return VideoCameraEasing.glide(1 - min(abs(time - span.time) / half, 1))
    }
}

/// A frame the renderer needs from the caller (the held side of a dissolve).
struct VideoHeldFrameRequest: Equatable {
    /// Source-axis seconds of the frame.
    let sourceTime: Double
}

extension VideoRenderPlan {
    func transition(at time: Double) -> VideoTransitionSpan? {
        transitions.first { time >= $0.start && time <= $0.end }
    }

    /// The source frame a dissolve at `time` holds on its other side (nil
    /// when nothing is needed). Preview and export fetch it the same way.
    func heldFrameRequest(at time: Double) -> VideoHeldFrameRequest? {
        guard let span = transition(at: time), span.kind == .dissolve else { return nil }
        return VideoHeldFrameRequest(sourceTime: time < span.time ? span.incomingSource : span.outgoingSource)
    }
}

// MARK: - Editor

extension VideoEditorModel {
    func setTransition(into clipID: UUID, kind: VideoTransitionKind?, duration: Double? = nil) {
        mutate(coalesce: duration == nil ? nil : "transition-\(clipID)") { project in
            var overrides = project.transitions.overrides
            let current = project.transitions.transition(into: clipID)
            overrides.removeAll { $0.clipID == clipID }
            let newKind = kind ?? current.kind
            let newDuration = duration ?? current.duration
            // Matching the default for every cut needs no entry.
            if newKind != project.transitions.betweenClips || abs(newDuration - project.transitions.duration) > 0.001 {
                overrides.append(VideoClipTransition(clipID: clipID, kind: newKind, duration: newDuration))
            }
            // Drop entries for clips that are gone.
            let ids = Set(project.timelineClips.map(\.id))
            project.transitions.overrides = overrides.filter { ids.contains($0.clipID) }
        }
    }

    /// The whole video's fade from black at its start (Style, and the
    /// first clip's panel). Tenths of a second.
    func setVideoFadeIn(_ value: Double) {
        setStyle(coalesce: "fade-in-video") { $0.transitions.fadeIn = (value * 10).rounded() / 10 }
    }

    /// The whole video's fade to black at its end (Style, and the last
    /// clip's panel).
    func setVideoFadeOut(_ value: Double) {
        setStyle(coalesce: "fade-out-video") { $0.transitions.fadeOut = (value * 10).rounded() / 10 }
    }

    /// Timeline moments of every cut, with what plays there.
    var transitionCuts: [(time: Double, clipID: UUID, kind: VideoTransitionKind)] {
        guard segments.count > 1 else { return [] }
        return (1..<segments.count).map { index in
            let segment = segments[index]
            return (segment.timelineStart, segment.id, project.transitions.transition(into: segment.id).kind)
        }
    }
}

/// Fades and transitions, in the Style tab.
struct VideoTransitionsSection: View {
    @ObservedObject var model: VideoEditorModel

    private var settings: VideoTransitionSettings { model.project.transitions }

    var body: some View {
        VideoInspectorSection(L("Fades and transitions")) {
            VideoSliderRow(
                title: L("Fade in from black"),
                value: Binding(get: { settings.fadeIn }, set: { model.setVideoFadeIn($0) }),
                range: VideoTransitionSettings.fadeRange,
                defaultValue: 0,
                format: { $0 < 0.05 ? L("Off") : VideoEditorModel.formatTenths($0) },
                onEditingEnded: { model.endGesture() }
            )
            VideoSliderRow(
                title: L("Fade out to black"),
                value: Binding(get: { settings.fadeOut }, set: { model.setVideoFadeOut($0) }),
                range: VideoTransitionSettings.fadeRange,
                defaultValue: 0,
                format: { $0 < 0.05 ? L("Off") : VideoEditorModel.formatTenths($0) },
                onEditingEnded: { model.endGesture() }
            )
            VStack(alignment: .leading, spacing: 6) {
                Text(L("Between clips"))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(VideoEditorTheme.textPrimary)
                VideoSegmented(options: VideoTransitionKind.allCases.map { ($0, $0.title) }, selection: Binding(
                    get: { settings.betweenClips },
                    set: { value in model.setStyle { $0.transitions.betweenClips = value } }
                ))
            }
            if settings.betweenClips != .none {
                VideoSliderRow(
                    title: L("Length"),
                    value: Binding(get: { settings.duration }, set: { value in model.setStyle(coalesce: "transition-length") { $0.transitions.duration = (value * 10).rounded() / 10 } }),
                    range: VideoTransitionSettings.durationRange,
                    defaultValue: 0.5,
                    format: { VideoEditorModel.formatTenths($0) },
                    onEditingEnded: { model.endGesture() }
                )
            }
            Text(model.segments.count > 1
                 ? L("Applies at every cut. Click a cut's marker on the timeline, or select a clip, to choose one for that cut only.")
                 : L("Split the video (S) to make cuts; each can dissolve or dip to black."))
                .font(.system(size: 10.5))
                .foregroundStyle(VideoEditorTheme.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// What the clip panel offers for the picture at each end of a clip:
/// the video's own fade where the clip starts or ends the video, the cut's
/// transition where another clip is next to it. A title card at that end
/// takes the video's fade, so the clip offers none there.
struct VideoClipPictureEdges: Equatable {
    enum Start: Equatable {
        case fadeFromBlack
        case transitionIn
        case none
    }

    enum End: Equatable {
        case fadeToBlack
        /// The cut into the next clip (its "Transition in").
        case transitionOut(UUID)
        case none
    }

    let start: Start
    let end: End

    static func of(_ clipID: UUID, segments: [VideoDemoTimelineSegment], cards: VideoTitleCards) -> VideoClipPictureEdges? {
        guard let index = segments.firstIndex(where: { $0.id == clipID }) else { return nil }
        let start: Start = index > 0 ? .transitionIn : (cards.intro.enabled ? .none : .fadeFromBlack)
        let end: End = index < segments.count - 1 ? .transitionOut(segments[index + 1].id) : (cards.outro.enabled ? .none : .fadeToBlack)
        return VideoClipPictureEdges(start: start, end: end)
    }

    var isEmpty: Bool { start == .none && end == .none }
}

/// The picture at both ends of the selected clip, in the clip inspector,
/// next to the clip's sound fades: where a fade gets looked for.
struct VideoClipPictureSection: View {
    @ObservedObject var model: VideoEditorModel
    let segment: VideoDemoTimelineSegment

    private var settings: VideoTransitionSettings { model.project.transitions }

    var body: some View {
        if let edges = VideoClipPictureEdges.of(segment.id, segments: model.segments, cards: model.project.cards), !edges.isEmpty {
            VideoInspectorSection(L("Picture")) {
                switch edges.start {
                case .fadeFromBlack:
                    VideoSliderRow(
                        title: L("Fade in from black"),
                        value: Binding(get: { settings.fadeIn }, set: { model.setVideoFadeIn($0) }),
                        range: VideoTransitionSettings.fadeRange,
                        defaultValue: 0,
                        format: { $0 < 0.05 ? L("Off") : VideoEditorModel.formatTenths($0) },
                        onEditingEnded: { model.endGesture() }
                    )
                case .transitionIn:
                    transition(L("Transition in"), into: segment.id)
                case .none:
                    EmptyView()
                }
                switch edges.end {
                case .fadeToBlack:
                    VideoSliderRow(
                        title: L("Fade out to black"),
                        value: Binding(get: { settings.fadeOut }, set: { model.setVideoFadeOut($0) }),
                        range: VideoTransitionSettings.fadeRange,
                        defaultValue: 0,
                        format: { $0 < 0.05 ? L("Off") : VideoEditorModel.formatTenths($0) },
                        onEditingEnded: { model.endGesture() }
                    )
                case .transitionOut(let next):
                    transition(L("Transition out"), into: next)
                case .none:
                    EmptyView()
                }
            }
        }
    }

    /// One cut's transition: a hard cut, a dissolve, or a dip to black.
    @ViewBuilder
    private func transition(_ title: String, into clipID: UUID) -> some View {
        let current = settings.transition(into: clipID)
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(VideoEditorTheme.textPrimary)
            VideoSegmented(options: VideoTransitionKind.allCases.map { ($0, $0.title) }, selection: Binding(
                get: { current.kind },
                set: { value in model.setTransition(into: clipID, kind: value) }
            ))
        }
        if current.kind != .none {
            VideoSliderRow(
                title: L("Length"),
                value: Binding(get: { current.duration }, set: { value in model.setTransition(into: clipID, kind: nil, duration: (value * 10).rounded() / 10) }),
                range: VideoTransitionSettings.durationRange,
                defaultValue: settings.duration,
                format: { VideoEditorModel.formatTenths($0) },
                onEditingEnded: { model.endGesture() }
            )
        }
    }
}

/// Small markers on the cuts: click one to choose how that cut plays (in
/// the clip inspector), or right-click for a quick pick.
struct VideoTransitionMarkers: View {
    let model: VideoEditorModel
    let geometry: VideoTimelineGeometry
    let clipTop: CGFloat

    /// Cuts far enough apart for a marker each — packed cuts share one
    /// (a cut with a transition wins); every cut is still in its clip's
    /// inspector.
    private var shownCuts: [(time: Double, clipID: UUID, kind: VideoTransitionKind)] {
        var kept: [(time: Double, clipID: UUID, kind: VideoTransitionKind)] = []
        for cut in model.transitionCuts {
            if let last = kept.last, geometry.x(cut.time) - geometry.x(last.time) < 26 {
                if cut.kind != .none, last.kind == .none { kept[kept.count - 1] = cut }
                continue
            }
            kept.append(cut)
        }
        return kept
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(shownCuts, id: \.clipID) { cut in
                Button {
                    model.selection = .clip(cut.clipID)
                    model.seek(to: cut.time)
                } label: {
                    Image(systemName: cut.kind == .none ? "plus" : cut.kind.symbol)
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundStyle(cut.kind == .none ? Color.white.opacity(0.85) : Color.black.opacity(0.85))
                        .frame(width: 20, height: 20)
                        .background(Circle().fill(cut.kind == .none ? Color.black.opacity(0.7) : Color.white.opacity(0.95)))
                        .overlay(Circle().strokeBorder(Color.white.opacity(0.45), lineWidth: 1))
                        .shadow(color: .black.opacity(0.4), radius: 2, y: 1)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .contextMenu {
                    ForEach(VideoTransitionKind.allCases) { kind in
                        Button {
                            model.setTransition(into: cut.clipID, kind: kind)
                        } label: {
                            if kind == cut.kind {
                                Label(kind.title, systemImage: "checkmark")
                            } else {
                                Text(kind.title)
                            }
                        }
                    }
                }
                .help(cut.kind == .none ? L("A cut — click to add a transition") : L("\(cut.kind.title) — click to change"))
                .accessibilityLabel(cut.kind == .none ? L("Cut, no transition") : L("\(cut.kind.title) transition"))
                .offset(x: geometry.x(cut.time) - 10, y: clipTop + (VideoTimelineMetrics.clipTrackHeight - 20) / 2)
            }
        }
    }
}
