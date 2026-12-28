import AVFoundation
import CoreGraphics

extension VideoDemoProject {
    /// A tall recording in a wide frame would be a sliver.
    mutating func fitTallSource() {
        if sourceHeight > sourceWidth * 1.1, aspectPreset == .widescreen || aspectPreset == .classic {
            aspectPreset = .source
        }
    }

    /// The zooms a new recording opens with: they follow its clicks.
    mutating func addAutoZooms(totalDuration: Double) {
        guard Settings.autoZoomNewRecordings, zoomRegions.isEmpty, !clickEvents.isEmpty else { return }
        zoomRegions = VideoAutoZoomPlanner.regions(
            clicks: clicksInsideCrop,
            cursorSamples: cursorSamples,
            segments: timelineSegments(totalDuration: totalDuration),
            scale: defaultZoomScale,
            speed: zoomSpeed
        )
    }
}

/// The edit Shotnix makes for a recording nobody edited: what the editor
/// shows when a new recording opens (your saved look, zooms on the clicks),
/// with captions if you want them.
enum VideoAutoEdit {
    struct Options: Equatable {
        var captions = false
        /// BCP-47 (empty: the Mac's own language).
        var language = ""
    }

    /// `previous` is an edit Shotnix made before: its transcript is used
    /// again, since transcribing is the slow part.
    static func project(
        for url: URL,
        recording: VideoDemoRecordingMetadata?,
        options: Options,
        previous: VideoDemoProject? = nil,
        progress: @escaping @Sendable (VideoCaptionTranscriber.Stage) -> Void = { _ in }
    ) async throws -> VideoDemoProject {
        let source = try await VideoSourceTracks.load(url: url)
        var project = VideoDemoProject.make(sourceURL: url)
        if let recording { project.apply(metadata: recording) }
        project.sourceWidth = Double(source.size.width)
        project.sourceHeight = Double(source.size.height)
        project.fitTallSource()
        if project.trimEnd <= 0 || project.trimEnd > source.duration { project.trimEnd = source.duration }
        project.ensureTimeline(totalDuration: source.duration)
        if recording != nil { project.addAutoZooms(totalDuration: source.duration) }
        guard options.captions, !source.audio.isEmpty else { return project }

        if let previous, !previous.captions.isEmpty, sameLanguage(previous.transcriptLanguage, options.language) {
            project.captions = previous.captions
            project.transcriptLanguage = previous.transcriptLanguage
        } else {
            do {
                let result = try await transcribe(url, source: source, recording: recording, tone: project.audio.voiceTone, language: options.language, progress: progress)
                project.captions = VideoCaptionBuilder.lines(from: result.words)
                project.transcriptLanguage = result.language
            } catch VideoCaptionTranscriber.Failure.nothingHeard {
                // Nobody speaks in this one: no captions, nothing wrong.
                return project
            } catch VideoCaptionTranscriber.Failure.noAudio {
                return project
            }
        }
        project.captionStyle.visible = true
        return project
    }

    private static func transcribe(
        _ url: URL,
        source: VideoSourceTracks,
        recording: VideoDemoRecordingMetadata?,
        tone: VideoVoiceTone,
        language: String,
        progress: @escaping @Sendable (VideoCaptionTranscriber.Stage) -> Void
    ) async throws -> VideoCaptionTranscriber.Result {
        let kinds = VideoAudioKind.resolve(recorded: recording?.audioTracks, channelCounts: source.audioChannelCounts)
        var enhanced: URL?
        var voiceStart = 0.0
        if let index = VideoAudioKind.voiceTrackIndex(in: kinds) {
            enhanced = VideoVoiceEnhancer.readyURL(for: url, trackIndex: index, preferring: tone)
            let start = source.audioRanges[index].start.seconds
            if start.isFinite { voiceStart = start }
        }
        let voice = VideoCaptionTranscriber.source(recording: url, kinds: kinds, enhancedVoice: enhanced, voiceStart: voiceStart)
        return try await VideoCaptionTranscriber.transcribe(
            url: voice.url,
            trackIndex: voice.trackIndex,
            timeOffset: voice.offset,
            languageIdentifier: language.isEmpty ? nil : language,
            progress: progress
        )
    }

    /// The transcript is in the language asked for now (its region aside).
    static func sameLanguage(_ transcript: String?, _ requested: String) -> Bool {
        guard let transcript else { return false }
        let wanted = requested.isEmpty ? Locale.current : Locale(identifier: requested)
        return Locale(identifier: transcript).language.languageCode == wanted.language.languageCode
    }
}
