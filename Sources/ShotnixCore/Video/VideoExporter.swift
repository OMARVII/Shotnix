import AppKit
import AVFoundation
import CoreImage
import ImageIO
import UniformTypeIdentifiers

struct VideoDemoMetadata: Equatable {
    let duration: Double
    let sourceSize: CGSize
    let fps: Double
}

/// Renders the edited video: reads the cut/retimed recording frame by
/// frame, composes every frame with the SAME renderer the preview uses,
/// and encodes with the hardware encoder (H.264/HEVC) — or writes a GIF.
enum VideoDemoExporter {
    static let endCardDuration = 2.0

    static func metadata(for sourceURL: URL) async throws -> VideoDemoMetadata {
        let source = try await VideoSourceTracks.load(url: sourceURL)
        return VideoDemoMetadata(duration: source.duration, sourceSize: source.size, fps: source.frameRate)
    }

    /// What the export is busy with, for the progress UI.
    enum Phase: Equatable {
        case preparing
        /// Measuring the whole mix once to even out its loudness.
        case balancingLoudness(Double)
        case rendering(Double)
        /// Writing the voice and the computer sound to their own files.
        case savingSound(Double)
    }

    /// Returns non-fatal warnings.
    @discardableResult
    static func export(
        project inputProject: VideoDemoProject,
        recording: VideoDemoRecordingMetadata? = nil,
        destinationURL: URL,
        settings: VideoExportSettings = VideoExportSettings(),
        range: VideoExportRange = .whole,
        progress: @escaping @Sendable (Double) async -> Void = { _ in },
        phase: @escaping @Sendable (Phase) async -> Void = { _ in },
        shouldCancel: @escaping @Sendable () async -> Bool = { false }
    ) async throws -> [String] {
        await phase(.preparing)
        let source = try await VideoSourceTracks.load(url: inputProject.sourceURL)
        var project = inputProject
        project.sourceWidth = Double(source.size.width)
        project.sourceHeight = Double(source.size.height)
        let total = project.sourceAxisDuration ?? source.duration
        // Just a part of the timeline: its own project, the song picking up
        // where that part heard it.
        var musicOffset = 0.0
        // Video annotations' stretches on the whole timeline: a part picks
        // a clip up mid-play, as the whole video would show it there.
        var clipRanges: [UUID: [ClosedRange<Double>]]?
        if case .timeline(let span) = range {
            guard !project.isOnlyCard(span, totalDuration: total) else {
                throw VideoDemoExportError.exportFailed(L("That part of the timeline is only a title card. Include a moment of the video in the range, then export again."))
            }
            let wholeSegments = project.timelineSegments(totalDuration: total)
            clipRanges = Dictionary(project.overlayEffects.filter { $0.kind == .video }.map { ($0.id, $0.timelineRanges(segments: wholeSegments)) }, uniquingKeysWith: { first, _ in first })
            let trimmed = project.trimmed(toTimeline: span, totalDuration: total)
            project = trimmed.project
            musicOffset = trimmed.musicOffset
        }
        // Captions shown in the editor but not wanted in the pixels (a
        // subtitles file carries them instead).
        if !settings.burnCaptions {
            project.captionStyle.visible = false
        }
        let segments = project.timelineSegments(totalDuration: total)
        guard !segments.isEmpty else { throw VideoDemoExportError.invalidTrim }

        var camera: VideoCameraSource?
        if let webcam = recording?.webcam, project.webcam.visible {
            camera = await VideoCameraSource.load(webcam)
        }
        let kinds = VideoAudioKind.resolve(recorded: recording?.audioTracks, channelCounts: source.audioChannelCounts)
        let audioSources = await VideoAudioSource.resolved(from: source, kinds: kinds, enhancedVoice: project.audio.enhancedVoice)

        var extras = VideoEditExtras()
        extras.tail = project.timelineTail
        var appendedMetadata: [UUID: VideoDemoRecordingMetadata] = [:]
        if project.hasAppendedSources {
            for added in project.sources where !added.isPrimary {
                guard let url = VideoSourceLocator.resolve(added) else {
                    throw VideoDemoExportError.exportFailed(L("“\(added.name)” can't be found. Put it back where it was, or remove it from this video (Style → Recordings), then export again."))
                }
                if let metadata = VideoDemoSidecarStore.load(for: url) { appendedMetadata[added.id] = metadata }
            }
            let layout = await VideoSourceLayout.load(project: project, primary: source, primaryAudio: audioSources, primaryCamera: camera, includeCameras: project.webcam.visible, enhancedVoice: project.audio.enhancedVoice)
            // There but unreadable (damaged, not a video): say so, rather
            // than export its part as silent black.
            if let unreadable = project.sources.first(where: { added in !added.isPrimary && !(layout?.entries.contains { $0.source.id == added.id } ?? false) }) {
                throw VideoDemoExportError.exportFailed(L("“\(unreadable.name)” can't be read — it may be damaged, still being saved, or in a format this Mac can't play. Remove it from this video (Style → Recordings), or put a working copy in its place, then export again."))
            }
            extras.layout = layout
        }
        let allKinds = kinds + project.sources.filter { !$0.isPrimary }.flatMap(\.audioKinds)
        // Where you talk: the music and the computer sound dip under it.
        let ducksComputerSound = project.audio.duckSystem && allKinds.contains(.microphone) && allKinds.contains(.system)
        var speech: [String: [ClosedRange<Double>]] = [:]
        if project.music?.ducking == true || ducksComputerSound {
            if let index = VideoAudioKind.voiceTrackIndex(in: kinds) {
                speech[""] = await VideoVoiceActivity.speech(url: project.sourceURL, trackIndex: index, systemTrackIndex: kinds.firstIndex(of: .system))
            }
            for added in project.sources where !added.isPrimary {
                guard let index = VideoAudioKind.voiceTrackIndex(in: added.audioKinds), let url = VideoSourceLocator.resolve(added) else { continue }
                speech[added.id.uuidString] = await VideoVoiceActivity.speech(url: url, trackIndex: index, systemTrackIndex: added.audioKinds.firstIndex(of: .system))
            }
        }
        if ducksComputerSound {
            extras.computerSoundDips = VideoComputerSoundDucking.dips(project: project, primaryKinds: kinds, speech: speech, segments: segments)
        }
        if let music = project.music, let file = await VideoAudioFile.load(music.url) {
            let voice = VideoMusicDucking.voiceOnTimeline(project: project, primaryKinds: kinds, speech: speech, segments: segments)
            extras.music = VideoMusicInput(file: file, settings: music, voice: voice, timelineOffset: musicOffset)
            // The song carries on under the end card and fades out at the
            // very end of the file.
            if settings.format == .mp4, settings.endCard { extras.musicTail = endCardDuration }
        }
        if project.clickSounds.enabled {
            let times = VideoClickSound.times(project: project, segments: segments)
            if !times.isEmpty, let url = try? VideoClickSound.fileURL(), let file = await VideoAudioFile.load(url) {
                extras.clicks = VideoClickSoundInput(file: file, times: times, volume: project.clickSounds.volume)
            }
        }
        // Video annotations' clips; one that can't be found is left out
        // (the rest of the video still exports) and named in a warning.
        var clipWarnings: [String] = []
        let clipEffects = project.overlayEffects.filter { $0.kind == .video && $0.image != nil }
        if !clipEffects.isEmpty {
            var files: [String: VideoOverlayClipFile] = [:]
            for effect in clipEffects {
                guard let image = effect.image, files[image.path] == nil else { continue }
                if let file = await VideoOverlayClipFile.load(URL(fileURLWithPath: image.path)) {
                    files[image.path] = file
                } else if !clipWarnings.contains(where: { $0.contains(image.name) }) {
                    clipWarnings.append(L("“\(image.name)” can't be found, so it's not in this video."))
                }
            }
            extras.overlayClips = VideoOverlayClipsInput.make(
                effects: clipEffects,
                segments: segments,
                files: files,
                ranges: clipRanges.map { ranges in { ranges[$0.id] ?? [] } },
                origin: musicOffset
            )
        }

        let edit = try VideoCompositionBuilder.build(
            source: source,
            segments: segments,
            audio: project.audio,
            camera: camera,
            audioSources: audioSources,
            // A fully muted recording adds no sound of its own.
            includeAudio: !project.audio.isSilent(kinds: allKinds),
            extras: extras
        )
        let plan = makePlan(project: project, sourceDuration: total, recording: recording, hasWebcam: edit.cameraTrack != nil, appendedMetadata: appendedMetadata)
        let canvas = plan.outputCanvasSize
        let outputSize = settings.outputSize(canvas: canvas)
        let timelineDuration = edit.duration.seconds
        let frames = plan.transitions.contains { $0.kind == .dissolve } ? VideoSourceFrames(project: project) : nil

        if settings.format == .gif {
            let working = settings.gifWorkingBytes(duration: timelineDuration, canvas: canvas)
            guard working <= VideoExportSettings.gifMemoryLimit else {
                let memory = ByteCountFormatter.string(fromByteCount: working, countStyle: .memory)
                throw VideoDemoExportError.exportFailed(L("This GIF is too long for its size — it would need about \(memory) of memory. Pick a smaller size or fewer frames per second, export part of the video, or choose MP4."))
            }
        }
        let estimate = settings.estimatedBytes(duration: timelineDuration, canvas: canvas, hasAudio: !edit.mixedAudioTracks.isEmpty)
        let temporaryURL = VideoExportFiles.temporaryURL(beside: destinationURL, fileExtension: settings.fileExtension)
        try VideoExportFiles.checkSpace(for: temporaryURL, needed: estimate)
        VideoExportFiles.remember(temporaryURL)

        let cancel = CancellationFlag()
        let watcher = Task.detached(priority: .utility) {
            while !Task.isCancelled {
                if await shouldCancel() {
                    cancel.set()
                    return
                }
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
        }
        defer { watcher.cancel() }
        defer { VideoExportFiles.cleanUp(temporaryURL) }

        var warnings: [String]
        var audioGain = 1.0
        if settings.format == .gif {
            await phase(.rendering(0))
            try await writeGIF(
                edit: edit,
                plan: plan,
                frames: frames,
                outputSize: outputSize,
                fps: Double(settings.gifFPS),
                duration: timelineDuration,
                to: temporaryURL,
                cancel: cancel,
                progress: progress
            )
            warnings = []
        } else {
            (warnings, audioGain) = try await writeMovie(
                edit: edit,
                plan: plan,
                frames: frames,
                project: project,
                settings: settings,
                outputSize: outputSize,
                duration: timelineDuration,
                to: temporaryURL,
                cancel: cancel,
                progress: progress,
                phase: phase
            )
        }

        warnings = clipWarnings + warnings
        // Swapped in whole: an existing file stays until the new one is ready.
        try VideoExportFiles.replace(destinationURL, with: temporaryURL)
        if settings.format == .mp4, settings.separateSound {
            await phase(.savingSound(0))
            warnings += try await writeSeparateSound(edit: edit, segments: segments, audio: project.audio, extras: extras, gain: audioGain, beside: destinationURL, cancel: cancel) { fraction in
                Task { await phase(.savingSound(fraction)) }
            }
        }
        await progress(1)
        return warnings
    }

    /// "Demo - Voice.m4a" or "Demo - Computer sound.m4a" beside "Demo.mp4".
    static func separateSoundURL(_ kind: VideoAudioKind, beside destination: URL) -> URL {
        let base = destination.deletingPathExtension()
        let name = kind == .system ? L("\(base.lastPathComponent) - Computer sound") : L("\(base.lastPathComponent) - Voice")
        return base.deletingLastPathComponent().appendingPathComponent(name).appendingPathExtension("m4a")
    }

    /// The voice and the computer sound, each in its own file beside the
    /// video, cut, timed and leveled as in it. The computer sound keeps its
    /// level where it dipped under the voice (that was for the mix), both get
    /// the video's loudness gain so they add up as they sounded there, and
    /// neither has the music or clicks. Returns a warning for a file that
    /// couldn't be written (the video itself is saved). Video annotations'
    /// sound stays out of both (it's in the video's mix).
    private static func writeSeparateSound(edit: VideoEditComposition, segments: [VideoDemoTimelineSegment], audio: VideoAudioSettings, extras: VideoEditExtras, gain: Double, beside destination: URL, cancel: CancellationFlag, progress: @escaping @Sendable (Double) -> Void) async throws -> [String] {
        var undipped = extras
        undipped.computerSoundDips = []
        let kinds = [VideoAudioKind.microphone, .system].filter(edit.audioKinds.contains)
        var failed = false
        for (index, kind) in kinds.enumerated() {
            let tracks = zip(edit.audioTracks, edit.audioKinds).filter { $0.1 == kind }.map(\.0)
            let mix = VideoCompositionBuilder.audioMix(for: edit, segments: segments, audio: audio, extras: kind == .system ? undipped : extras)
            let ids = Set(tracks.map(\.trackID))
            mix?.inputParameters = mix?.inputParameters.filter { ids.contains($0.trackID) } ?? []
            do {
                try await writeSound(edit: edit, tracks: tracks, mix: mix, gain: gain, to: separateSoundURL(kind, beside: destination), cancel: cancel) { fraction in
                    progress((Double(index) + fraction) / Double(kinds.count))
                }
            } catch VideoDemoExportError.cancelled {
                throw VideoDemoExportError.cancelled
            } catch {
                failed = true
            }
        }
        return failed ? [L("The video is saved, but the voice and computer sound couldn't all be saved as their own files.")] : []
    }

    /// Some of the edit's sound tracks, mixed and written as an .m4a.
    private static func writeSound(edit: VideoEditComposition, tracks: [AVMutableCompositionTrack], mix: AVAudioMix?, gain: Double, to url: URL, cancel: CancellationFlag, progress: @escaping @Sendable (Double) -> Void) async throws {
        let reader = try AVAssetReader(asset: edit.composition)
        let output = AVAssetReaderAudioMixOutput(audioTracks: tracks, audioSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: 48_000,
            AVNumberOfChannelsKey: 2,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ])
        output.audioMix = mix
        output.audioTimePitchAlgorithm = .spectral
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { throw VideoDemoExportError.exportFailed(L("Couldn't read the recording. Check that its file is still there, then export again.")) }
        reader.add(output)
        let temporary = VideoExportFiles.temporaryURL(beside: url, fileExtension: "m4a")
        VideoExportFiles.remember(temporary)
        defer { VideoExportFiles.cleanUp(temporary) }
        let writer = try AVAssetWriter(outputURL: temporary, fileType: .m4a)
        let input = AVAssetWriterInput(mediaType: .audio, outputSettings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: 48_000,
            AVNumberOfChannelsKey: 2,
            AVEncoderBitRateKey: 192_000,
        ])
        input.expectsMediaDataInRealTime = false
        guard writer.canAdd(input) else { throw VideoDemoExportError.exportFailed(L("Couldn't write the video. Check that there's free space and that you can save to that folder, then export again.")) }
        writer.add(input)
        guard reader.startReading() else {
            throw reader.error.map { VideoDemoExportError.system($0) } ?? VideoDemoExportError.exportFailed(L("Couldn't read the recording. Check that its file is still there, then export again."))
        }
        guard writer.startWriting() else {
            throw writer.error.map { VideoDemoExportError.system($0) } ?? VideoDemoExportError.exportFailed(L("Couldn't write the video. Check that there's free space and that you can save to that folder, then export again."))
        }
        writer.startSession(atSourceTime: .zero)
        let total = max(edit.duration.seconds, 0.001)
        let queue = DispatchQueue(label: "com.shotnix.export.sound")
        let sound = VideoLimitedAudio(gain: gain) { output.copyNextSampleBuffer() }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            var finished = false
            input.requestMediaDataWhenReady(on: queue) {
                guard !finished else { return }
                while input.isReadyForMoreMediaData {
                    let appended = autoreleasepool { () -> Bool in
                        guard !cancel.isSet, let sample = sound.next() else { return false }
                        progress(min(max(CMSampleBufferGetPresentationTimeStamp(sample).seconds / total, 0), 1))
                        return input.append(sample)
                    }
                    if !appended {
                        finished = true
                        input.markAsFinished()
                        continuation.resume()
                        return
                    }
                }
            }
        }
        if cancel.isSet {
            reader.cancelReading()
            writer.cancelWriting()
            throw VideoDemoExportError.cancelled
        }
        if reader.status == .failed {
            writer.cancelWriting()
            throw reader.error.map { VideoDemoExportError.system($0) } ?? VideoDemoExportError.exportFailed(L("Couldn't read the recording. Check that its file is still there, then export again."))
        }
        await writer.finishWriting()
        guard writer.status == .completed else {
            throw writer.error.map { VideoDemoExportError.system($0) } ?? VideoDemoExportError.exportFailed(L("Couldn't write the video. Check that there's free space and that you can save to that folder, then export again."))
        }
        try VideoExportFiles.replace(url, with: temporary)
    }

    static func makePlan(project: VideoDemoProject, sourceDuration: Double, recording: VideoDemoRecordingMetadata?, hasWebcam: Bool = false, appendedMetadata: [UUID: VideoDemoRecordingMetadata] = [:]) -> VideoRenderPlan {
        let artwork = VideoCursorArtwork(metadata: VideoSourcesPointer.artworkMetadata(primary: recording, project: project, appended: appendedMetadata))
        let cursorTrack = VideoSourcesPointer.cursorTrack(project: project, duration: sourceDuration)
        let layoutProject = project.reframeActive ? project.reframeScene() : project
        let canvas = layoutProject.canvasSize()
        let stage = layoutProject.stageRect(in: canvas)
        let normalizedStage = CGRect(
            x: stage.minX / canvas.width,
            y: stage.minY / canvas.height,
            width: stage.width / canvas.width,
            height: stage.height / canvas.height
        )
        let segments = project.timelineSegments(totalDuration: sourceDuration)
        let duration = project.outputDuration(segments: segments)
        let camera = VideoCameraTrack.build(
            regions: project.zoomRegions,
            segments: segments,
            timelineDuration: duration,
            speed: project.zoomSpeed,
            stage: normalizedStage,
            crop: project.crop.normalized,
            cursor: cursorTrack.map { track in { track.visiblePosition(at: $0) } }
        )
        let outputCanvas = project.canvasSize()
        var reframe: VideoReframe?
        if project.reframeActive,
           let fraction = VideoReframe.windowFraction(outputAspect: outputCanvas.width / max(outputCanvas.height, 1), sceneAspect: canvas.width / max(canvas.height, 1)) {
            reframe = VideoReframe.build(
                windowFraction: fraction,
                camera: camera,
                cursorTrack: cursorTrack,
                segments: segments,
                canvas: canvas,
                stage: stage,
                crop: project.crop.normalized,
                duration: duration
            )
        }
        return VideoRenderPlan(
            project: layoutProject,
            sourceDuration: sourceDuration,
            artwork: artwork,
            pointPixelScale: recording?.pointPixelScale ?? project.sources.compactMap(\.pointPixelScale).first,
            cursorTrack: cursorTrack,
            camera: camera,
            hasWebcam: hasWebcam,
            outputCanvasSize: outputCanvas,
            reframe: reframe
        )
    }

    /// Reader output for the edit: the screen alone, or screen + camera +
    /// video annotations' clips through the pass-through compositor (camera
    /// frames land in `store`, clip frames in `clips`).
    fileprivate static func videoOutput(for edit: VideoEditComposition, frameRate: Double, store: VideoCameraFrameStore, clips: VideoOverlayClipFrames?, settings: [String: Any]) -> AVAssetReaderVideoCompositionOutput {
        if let composition = VideoCameraComposition.videoComposition(for: edit, frameRate: frameRate, store: store, clips: clips) {
            let output = AVAssetReaderVideoCompositionOutput(videoTracks: VideoCameraComposition.sourceTracks(for: edit, clips: clips != nil), videoSettings: settings)
            output.videoComposition = composition
            return output
        }
        let output = AVAssetReaderVideoCompositionOutput(videoTracks: [edit.videoTrack], videoSettings: settings)
        output.videoComposition = VideoCompositionBuilder.readerVideoComposition(for: edit, frameRate: frameRate)
        return output
    }

    /// The export's store for clip frames (nil: no clips): kept no bigger
    /// than the video, and only until they're drawn.
    fileprivate static func clipFrames(for edit: VideoEditComposition, outputSize: CGSize) -> VideoOverlayClipFrames? {
        edit.overlayClips.map { VideoOverlayClipFrames(tracks: $0, maxSide: min(1920, max(outputSize.width, outputSize.height, 2)), capacity: 48) }
    }

    // MARK: MP4

    private static func writeMovie(
        edit: VideoEditComposition,
        plan: VideoRenderPlan,
        frames: VideoSourceFrames?,
        project: VideoDemoProject,
        settings: VideoExportSettings,
        outputSize: CGSize,
        duration: Double,
        to url: URL,
        cancel: CancellationFlag,
        progress: @escaping @Sendable (Double) async -> Void,
        phase: @escaping @Sendable (Phase) async -> Void
    ) async throws -> (warnings: [String], audioGain: Double) {
        let fps = Double(settings.fps)
        let reader = try AVAssetReader(asset: edit.composition)
        let cameraStore = VideoCameraFrameStore(capacity: 48)
        cameraStore.setFindsPerson(plan.webcam?.needsPersonMask ?? false)
        let clipFrames = clipFrames(for: edit, outputSize: outputSize)
        let videoOutput = videoOutput(for: edit, frameRate: fps, store: cameraStore, clips: clipFrames, settings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any],
            kCVPixelBufferMetalCompatibilityKey as String: true,
        ])
        videoOutput.alwaysCopiesSampleData = false
        guard reader.canAdd(videoOutput) else { throw VideoDemoExportError.exportFailed(L("Couldn't read the recording. Check that its file is still there, then export again.")) }
        reader.add(videoOutput)

        var audioOutput: AVAssetReaderAudioMixOutput?
        if !edit.mixedAudioTracks.isEmpty {
            // Float, so a mix that adds up past full scale (voice over the
            // computer's sound) isn't clipped before the loudness gain.
            let output = AVAssetReaderAudioMixOutput(audioTracks: edit.mixedAudioTracks, audioSettings: [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: 48_000,
                AVNumberOfChannelsKey: 2,
                AVLinearPCMBitDepthKey: 32,
                AVLinearPCMIsFloatKey: true,
                AVLinearPCMIsBigEndianKey: false,
                AVLinearPCMIsNonInterleaved: false,
            ])
            output.audioMix = edit.audioMix
            output.audioTimePitchAlgorithm = .spectral
            output.alwaysCopiesSampleData = false
            if reader.canAdd(output) {
                reader.add(output)
                audioOutput = output
            }
        }

        // Even loudness: measure the final mix once, then apply one gain.
        var audioGain = 1.0
        if audioOutput != nil, project.audio.normalizeLoudness {
            await phase(.balancingLoudness(0))
            audioGain = try await measureLoudnessGain(edit: edit, cancel: cancel) { fraction in
                Task { await phase(.balancingLoudness(fraction)) }
            }
        }
        await phase(.rendering(0))

        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        writer.shouldOptimizeForNetworkUse = true
        var compression: [String: Any] = [
            AVVideoAverageBitRateKey: settings.videoBitrate(for: outputSize),
            AVVideoExpectedSourceFrameRateKey: settings.fps,
            AVVideoMaxKeyFrameIntervalKey: settings.fps * 2,
            AVVideoAllowFrameReorderingKey: true,
        ]
        if settings.codec == .h264 {
            compression[AVVideoProfileLevelKey] = AVVideoProfileLevelH264HighAutoLevel
            compression[AVVideoH264EntropyModeKey] = AVVideoH264EntropyModeCABAC
        }
        let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: settings.codec == .hevc ? AVVideoCodecType.hevc : AVVideoCodecType.h264,
            AVVideoWidthKey: Int(outputSize.width),
            AVVideoHeightKey: Int(outputSize.height),
            AVVideoCompressionPropertiesKey: compression,
            AVVideoColorPropertiesKey: [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
            ],
        ])
        videoInput.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: videoInput, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: Int(outputSize.width),
            kCVPixelBufferHeightKey as String: Int(outputSize.height),
            kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any],
            kCVPixelBufferMetalCompatibilityKey as String: true,
        ])
        guard writer.canAdd(videoInput) else { throw VideoDemoExportError.exportFailed(L("Couldn't set up the video encoder. Choose H.264 or a lower resolution, then export again.")) }
        writer.add(videoInput)

        var audioInput: AVAssetWriterInput?
        if audioOutput != nil {
            let input = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: 48_000,
                AVNumberOfChannelsKey: 2,
                AVEncoderBitRateKey: 192_000,
            ])
            input.expectsMediaDataInRealTime = false
            if writer.canAdd(input) {
                writer.add(input)
                audioInput = input
            }
        }

        guard reader.startReading() else {
            throw reader.error.map { VideoDemoExportError.system($0) } ?? VideoDemoExportError.exportFailed(L("Couldn't read the recording. Check that its file is still there, then export again."))
        }
        guard writer.startWriting() else {
            throw writer.error.map { VideoDemoExportError.system($0) } ?? VideoDemoExportError.exportFailed(L("Couldn't write the video. Check that there's free space and that you can save to that folder, then export again."))
        }
        writer.startSession(atSourceTime: .zero)

        let job = MovieJob(
            reader: reader,
            writer: writer,
            videoOutput: videoOutput,
            videoInput: videoInput,
            adaptor: adaptor,
            audioOutput: audioOutput,
            audioInput: audioInput,
            audioGain: audioGain,
            plan: plan,
            frames: frames,
            cameraStore: edit.cameraTrack == nil ? nil : cameraStore,
            clipFrames: clipFrames,
            outputSize: outputSize,
            fps: fps,
            duration: duration,
            endCard: settings.endCard ? EndCard(background: project.background) : nil,
            cancel: cancel,
            progress: { value in
                await progress(value)
                await phase(.rendering(value))
            }
        )
        try await job.run()
        return (job.warnings, audioGain)
    }

    private struct EndCard {
        let background: VideoBackground
    }

    /// Reads the edit's final mix once to find the gain that lands it at
    /// −16 LUFS (the limiter then keeps peaks under −1 dBFS).
    private static func measureLoudnessGain(edit: VideoEditComposition, cancel: CancellationFlag, progress: @escaping (Double) -> Void = { _ in }) async throws -> Double {
        guard !edit.mixedAudioTracks.isEmpty else { return 1 }
        let reader = try AVAssetReader(asset: edit.composition)
        let output = AVAssetReaderAudioMixOutput(audioTracks: edit.mixedAudioTracks, audioSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: 48_000,
            AVNumberOfChannelsKey: 2,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ])
        output.audioMix = edit.audioMix
        output.audioTimePitchAlgorithm = .spectral
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { return 1 }
        reader.add(output)
        guard reader.startReading() else { return 1 }
        let meter = VideoLoudnessMeter(channels: 2, sampleRate: 48_000)
        let total = max(edit.duration.seconds, 0.001)
        var reported = 0.0
        try output.forEachSampleBuffer { sample in
            if cancel.isSet {
                reader.cancelReading()
                throw VideoDemoExportError.cancelled
            }
            let reached = CMSampleBufferGetPresentationTimeStamp(sample).seconds / total
            if reached - reported > 0.02 {
                reported = reached
                progress(min(max(reached, 0), 1))
            }
            guard let block = CMSampleBufferGetDataBuffer(sample) else { return true }
            var length = 0
            var pointer: UnsafeMutablePointer<Int8>?
            guard CMBlockBufferGetDataPointer(block, atOffset: 0, lengthAtOffsetOut: nil, totalLengthOut: &length, dataPointerOut: &pointer) == noErr,
                  let pointer else { return true }
            let count = length / MemoryLayout<Float>.size
            pointer.withMemoryRebound(to: Float.self, capacity: count) { floats in
                meter.add(interleaved: UnsafeBufferPointer(start: floats, count: count))
            }
            return true
        }
        return meter.gain()
    }

    /// Owns the reader→render→writer loop. Video and audio are pumped on
    /// their own queues, the way AVAssetWriter wants to be fed.
    private final class MovieJob: @unchecked Sendable {
        let reader: AVAssetReader
        let writer: AVAssetWriter
        private var writerFailed = false
        let videoOutput: AVAssetReaderVideoCompositionOutput
        let videoInput: AVAssetWriterInput
        let adaptor: AVAssetWriterInputPixelBufferAdaptor
        let audioOutput: AVAssetReaderAudioMixOutput?
        let audioInput: AVAssetWriterInput?
        let audioGain: Double
        let plan: VideoRenderPlan
        /// Held frames for dissolves (nil: none in this video).
        let frames: VideoSourceFrames?
        let cameraStore: VideoCameraFrameStore?
        /// Video annotations' clip frames (nil: none in this video).
        let clipFrames: VideoOverlayClipFrames?
        let outputSize: CGSize
        let fps: Double
        let duration: Double
        let endCard: EndCard?
        let cancel: CancellationFlag
        let progress: @Sendable (Double) async -> Void
        private(set) var warnings: [String] = []

        private let renderer = VideoFrameRenderer()
        private let context = VideoRenderContext.makeContext()
        /// Frames are rendered in sRGB — exactly what the preview shows —
        /// and tagged so; the encoder converts them to HD video colors.
        /// (Rendering straight into Rec.709 used the camera curve, which
        /// players don't undo: mid-tones came out ~7% lighter.)
        private let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        private let videoQueue = DispatchQueue(label: "com.shotnix.export.video", qos: .userInitiated)
        private let audioQueue = DispatchQueue(label: "com.shotnix.export.audio", qos: .userInitiated)
        private var lastFrame: CIImage?
        private var cardBase: CIImage?
        private var lastTime: CMTime = .zero
        private var endCardFrame = 0
        private var videoDone = false
        private var lastReported = -1.0

        init(
            reader: AVAssetReader,
            writer: AVAssetWriter,
            videoOutput: AVAssetReaderVideoCompositionOutput,
            videoInput: AVAssetWriterInput,
            adaptor: AVAssetWriterInputPixelBufferAdaptor,
            audioOutput: AVAssetReaderAudioMixOutput?,
            audioInput: AVAssetWriterInput?,
            audioGain: Double,
            plan: VideoRenderPlan,
            frames: VideoSourceFrames?,
            cameraStore: VideoCameraFrameStore?,
            clipFrames: VideoOverlayClipFrames?,
            outputSize: CGSize,
            fps: Double,
            duration: Double,
            endCard: EndCard?,
            cancel: CancellationFlag,
            progress: @escaping @Sendable (Double) async -> Void
        ) {
            self.reader = reader
            self.writer = writer
            self.videoOutput = videoOutput
            self.videoInput = videoInput
            self.adaptor = adaptor
            self.audioOutput = audioOutput
            self.audioInput = audioInput
            self.audioGain = audioGain
            self.plan = plan
            self.frames = frames
            self.cameraStore = cameraStore
            self.clipFrames = clipFrames
            self.outputSize = outputSize
            self.fps = fps
            self.duration = duration
            self.endCard = endCard
            self.cancel = cancel
            self.progress = progress
        }

        func run() async throws {
            let group = DispatchGroup()
            group.enter()
            videoInput.requestMediaDataWhenReady(on: videoQueue) { [self] in
                // A pool per frame: the writer can keep asking for frames
                // for the whole export, and without one every decoded frame
                // stayed alive until it paused (a 3-minute Retina recording
                // grew the app past 70 GB).
                while videoInput.isReadyForMoreMediaData {
                    guard autoreleasepool(invoking: writeNextVideoFrame) else {
                        finishVideo(group)
                        return
                    }
                }
            }

            if let audioOutput, let audioInput {
                group.enter()
                var finished = false
                // Even out loudness's gain, then the limiter (so a level
                // past 100% never crackles).
                let sound = VideoLimitedAudio(gain: audioGain) { audioOutput.copyNextSampleBuffer() }
                audioInput.requestMediaDataWhenReady(on: audioQueue) {
                    guard !finished else { return }
                    while audioInput.isReadyForMoreMediaData {
                        // A pool per buffer, like the video's.
                        let appended = autoreleasepool { () -> Bool in
                            guard !self.cancel.isSet, let sample = sound.next() else { return false }
                            return audioInput.append(sample)
                        }
                        if !appended {
                            finished = true
                            audioInput.markAsFinished()
                            group.leave()
                            return
                        }
                    }
                }
            }

            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                group.notify(queue: .global(qos: .userInitiated)) {
                    continuation.resume()
                }
            }

            if cancel.isSet {
                reader.cancelReading()
                writer.cancelWriting()
                throw VideoDemoExportError.cancelled
            }
            if reader.status == .failed {
                writer.cancelWriting()
                throw reader.error.map { VideoDemoExportError.system($0) } ?? VideoDemoExportError.exportFailed(L("Couldn't read the recording. Check that its file is still there, then export again."))
            }
            await writer.finishWriting()
            if writer.status != .completed {
                throw writer.error.map { VideoDemoExportError.system($0) } ?? VideoDemoExportError.exportFailed(L("Couldn't write the video. Check that there's free space and that you can save to that folder, then export again."))
            }
        }

        private var videoFinished = false

        /// Writes the next frame: the timeline's, then the end card's.
        /// False once the video is complete, failed, or cancelled.
        private func writeNextVideoFrame() -> Bool {
            if cancel.isSet { return false }
            if !videoDone {
                if appendNextFrame() { return true }
                videoDone = true
                // The card starts on the next pass, once the writer is ready.
                return endCard != nil
            }
            guard let card = endCard, !writerFailed else { return false }
            return appendEndCardFrame(card)
        }

        private func finishVideo(_ group: DispatchGroup) {
            guard !videoFinished else { return }
            videoFinished = true
            videoInput.markAsFinished()
            group.leave()
        }

        /// Output frames run on their OWN clock (n / fps): the latest
        /// source frame is held while the camera, cursor, and effects keep
        /// moving — a 30fps recording exports genuinely smooth 60fps motion.
        private var outputIndex = 0
        private var currentSample: CMSampleBuffer?
        private var pendingSample: CMSampleBuffer?
        private var lastCameraFrame: VideoCameraFrame?
        private var lastClipFrames: [UUID: CIImage] = [:]
        private var sourceFinished = false

        /// Returns false when the timeline is exhausted.
        private func appendNextFrame() -> Bool {
            let timescale = CMTimeScale(max(Int(fps.rounded()), 1))
            let time = CMTime(value: CMTimeValue(outputIndex), timescale: timescale)
            let seconds = time.seconds
            guard seconds < duration - 0.0005 else { return false }

            while true {
                if pendingSample == nil, !sourceFinished {
                    pendingSample = videoOutput.copyNextSampleBuffer()
                    if pendingSample == nil { sourceFinished = true }
                }
                guard let next = pendingSample,
                      CMSampleBufferGetPresentationTimeStamp(next).seconds <= seconds + 0.0005 else { break }
                currentSample = next
                pendingSample = nil
            }
            if currentSample == nil, let first = pendingSample {
                // Before the first source frame: show it early rather than black.
                currentSample = first
            }

            let source = currentSample.flatMap { CMSampleBufferGetImageBuffer($0) }.map { CIImage(cvPixelBuffer: $0) }
            var options = VideoFrameRenderer.Options(frameRate: fps)
            if let cameraStore, let sample = currentSample {
                if let frame = cameraStore.camera(at: CMSampleBufferGetPresentationTimeStamp(sample).seconds, tolerance: 0.02) {
                    lastCameraFrame = frame
                }
                options.webcamFrame = lastCameraFrame?.image
                options.webcamMask = lastCameraFrame?.mask
            }
            if let clipFrames, let sample = currentSample {
                let time = CMSampleBufferGetPresentationTimeStamp(sample).seconds
                lastClipFrames = clipFrames.pictures(at: time, tolerance: 0.02, keeping: lastClipFrames)
                options.clipFrames = lastClipFrames
                clipFrames.discard(before: time - 0.1)
            }
            if let frames, let request = plan.heldFrameRequest(at: seconds) {
                options.transitionFrame = frames.image(at: request.sourceTime)
            }
            let image = renderer.render(
                source: source,
                timelineTime: seconds,
                plan: plan,
                outputSize: outputSize,
                options: options
            )
            if append(image, at: time) {
                lastFrame = image
                lastTime = time
            } else if writer.status == .failed {
                // Disk full, encoder error: stop now instead of rendering
                // the rest for nothing.
                writerFailed = true
                return false
            }
            outputIndex += 1
            report(seconds / max(duration + (endCard == nil ? 0 : VideoDemoExporter.endCardDuration), 0.001))
            return true
        }

        /// Returns false when the card is complete.
        private func appendEndCardFrame(_ card: EndCard) -> Bool {
            let total = Int((VideoDemoExporter.endCardDuration * fps).rounded())
            guard endCardFrame < total else { return false }
            endCardFrame += 1
            let frameDuration = CMTime(value: 1, timescale: CMTimeScale(max(Int(fps.rounded()), 1)))
            let time = lastTime + CMTimeMultiply(frameDuration, multiplier: Int32(endCardFrame))
            let progressInCard = Double(endCardFrame) / Double(max(total, 1))
            let fade = min(Double(endCardFrame) / (0.4 * fps), 1)
            if cardBase == nil {
                cardBase = VideoEndCard.base(size: outputSize, background: card.background, context: context)
            }
            let cardImage = VideoEndCard.image(base: cardBase!, size: outputSize, appear: progressInCard)
            var frame = cardImage
            if let last = lastFrame, fade < 1 {
                frame = cardImage.applyingFilter("CIDissolveTransition", parameters: [
                    kCIInputTargetImageKey: cardImage,
                    kCIInputImageKey: last,
                    kCIInputTimeKey: VideoCameraEasing.glide(fade),
                ])
            }
            _ = append(frame, at: time)
            report((duration + progressInCard * VideoDemoExporter.endCardDuration) / (duration + VideoDemoExporter.endCardDuration))
            return true
        }

        private func append(_ image: CIImage, at time: CMTime) -> Bool {
            guard let pool = adaptor.pixelBufferPool else { return false }
            var buffer: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer)
            guard let buffer else { return false }
            CVBufferSetAttachment(buffer, kCVImageBufferCGColorSpaceKey, colorSpace, .shouldPropagate)
            CVBufferSetAttachment(buffer, kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_709_2, .shouldPropagate)
            CVBufferSetAttachment(buffer, kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_sRGB, .shouldPropagate)
            context.render(image, to: buffer, bounds: CGRect(origin: .zero, size: outputSize), colorSpace: colorSpace)
            return adaptor.append(buffer, withPresentationTime: time)
        }

        private func report(_ value: Double) {
            let clamped = min(max(value, 0), 0.995)
            guard clamped - lastReported >= 0.004 else { return }
            lastReported = clamped
            let progress = self.progress
            Task { await progress(clamped) }
        }
    }

    // MARK: GIF

    private static func writeGIF(
        edit: VideoEditComposition,
        plan: VideoRenderPlan,
        frames: VideoSourceFrames?,
        outputSize: CGSize,
        fps: Double,
        duration: Double,
        to url: URL,
        cancel: CancellationFlag,
        progress: @escaping @Sendable (Double) async -> Void
    ) async throws {
        let reader = try AVAssetReader(asset: edit.composition)
        let cameraStore = VideoCameraFrameStore(capacity: 48)
        cameraStore.setFindsPerson(plan.webcam?.needsPersonMask ?? false)
        let clipFrames = clipFrames(for: edit, outputSize: outputSize)
        let output = videoOutput(for: edit, frameRate: fps, store: cameraStore, clips: clipFrames, settings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any],
        ])
        output.alwaysCopiesSampleData = false
        var lastCameraFrame: VideoCameraFrame?
        var lastClipFrames: [UUID: CIImage] = [:]
        guard reader.canAdd(output) else { throw VideoDemoExportError.exportFailed(L("Couldn't read the recording for the GIF. Try exporting a shorter part, or choose MP4.")) }
        reader.add(output)
        guard reader.startReading() else {
            throw reader.error.map { VideoDemoExportError.system($0) } ?? VideoDemoExportError.exportFailed(L("Couldn't read the recording for the GIF. Try exporting a shorter part, or choose MP4."))
        }

        // The reader delivers a frame for every started 1/fps (a partial last
        // one included). A GIF refuses to finish with more frames than it
        // declared, so declare the upper bound (fewer is fine).
        let estimated = max(Int((duration * fps).rounded(.up)) + 1, 1)
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.gif.identifier as CFString, estimated, nil) else {
            throw VideoDemoExportError.exportFailed(L("Couldn't create the GIF file. Check that you can save to that folder, then export again."))
        }
        CGImageDestinationSetProperties(destination, [
            kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0],
        ] as CFDictionary)
        let delay = 1 / fps
        let frameProperties = [
            kCGImagePropertyGIFDictionary: [
                kCGImagePropertyGIFUnclampedDelayTime: delay,
                kCGImagePropertyGIFDelayTime: delay,
            ],
        ] as CFDictionary

        let renderer = VideoFrameRenderer()
        let context = VideoRenderContext.makeContext()
        let rect = CGRect(origin: .zero, size: outputSize)
        var written = 0
        while true {
            if cancel.isSet {
                reader.cancelReading()
                throw VideoDemoExportError.cancelled
            }
            // A pool per frame, so each decoded frame goes once it's in
            // the GIF. Nil: the edit is over.
            let added = autoreleasepool { () -> Bool? in
                guard let sample = output.copyNextSampleBuffer() else { return nil }
                guard written < estimated, let pixelBuffer = CMSampleBufferGetImageBuffer(sample) else { return false }
                let time = CMSampleBufferGetPresentationTimeStamp(sample).seconds
                var options = VideoFrameRenderer.Options(frameRate: fps)
                if edit.cameraTrack != nil {
                    if let frame = cameraStore.camera(at: time, tolerance: 0.02) { lastCameraFrame = frame }
                    options.webcamFrame = lastCameraFrame?.image
                    options.webcamMask = lastCameraFrame?.mask
                }
                if let clipFrames {
                    lastClipFrames = clipFrames.pictures(at: time, tolerance: 0.02, keeping: lastClipFrames)
                    options.clipFrames = lastClipFrames
                    clipFrames.discard(before: time - 0.1)
                }
                if let frames, let request = plan.heldFrameRequest(at: time) {
                    options.transitionFrame = frames.image(at: request.sourceTime)
                }
                let image = renderer.render(
                    source: CIImage(cvPixelBuffer: pixelBuffer),
                    timelineTime: time,
                    plan: plan,
                    outputSize: outputSize,
                    options: options
                )
                guard let cgImage = context.createCGImage(image, from: rect, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)) else { return false }
                CGImageDestinationAddImage(destination, cgImage, frameProperties)
                return true
            }
            guard let added else { break }
            guard added else { continue }
            written += 1
            if written.isMultiple(of: 4) {
                await progress(min(Double(written) / Double(estimated), 0.99))
            }
        }
        if reader.status == .failed {
            throw reader.error.map { VideoDemoExportError.system($0) } ?? VideoDemoExportError.exportFailed(L("Couldn't read the recording for the GIF. Try exporting a shorter part, or choose MP4."))
        }
        guard written > 0, CGImageDestinationFinalize(destination) else {
            throw VideoDemoExportError.exportFailed(L("Couldn't write the GIF. Check that there's free space, or export a shorter part."))
        }
    }
}

extension AVAssetReaderOutput {
    /// Hands each sample buffer to `body` in its own autorelease pool, until
    /// the output runs out or `body` returns false. Without the pools a loop
    /// over a whole track keeps every buffer it read until the loop ends.
    func forEachSampleBuffer(_ body: (CMSampleBuffer) throws -> Bool) rethrows {
        while try autoreleasepool(invoking: { () throws -> Bool in
            guard let sample = copyNextSampleBuffer() else { return false }
            return try body(sample)
        }) {}
    }
}

/// Thread-safe one-way flag.
final class CancellationFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false

    var isSet: Bool {
        lock.lock()
        defer { lock.unlock() }
        return value
    }

    func set() {
        lock.lock()
        value = true
        lock.unlock()
    }
}

/// "Made with Shotnix" outro, drawn on the project's own background.
enum VideoEndCard {
    /// The blurred, dimmed backdrop — rasterized once per export.
    static func base(size: CGSize, background: VideoBackground, context: CIContext) -> CIImage {
        let rect = CGRect(origin: .zero, size: size)
        let blurred = VideoBackgroundRenderer.image(for: background, blur: 0.6, size: size)
        let dim = CIImage(color: CIColor(red: 0, green: 0, blue: 0, alpha: 0.35)).cropped(to: rect)
        let image = dim.composited(over: blurred).cropped(to: rect)
        if let cgImage = context.createCGImage(image, from: rect, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)) {
            return CIImage(cgImage: cgImage)
        }
        return image
    }

    static func image(base: CIImage, size: CGSize, appear: Double) -> CIImage {
        let rect = CGRect(origin: .zero, size: size)
        var image = base
        if let overlay = overlay(size: size, appear: appear) {
            image = overlay.composited(over: image)
        }
        return image.cropped(to: rect)
    }

    private static func overlay(size: CGSize, appear: Double) -> CIImage? {
        let width = Int(size.width)
        let height = Int(size.height)
        guard width > 0, height > 0,
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let unit = min(size.width, size.height) / 1080
        let rise = CGFloat(1 - VideoCameraEasing.spring(min(appear * 2.4, 1))) * 24 * unit
        let graphics = NSGraphicsContext(cgContext: context, flipped: false)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = graphics

        let iconSide = 132 * unit
        if let icon = NSImage(named: NSImage.applicationIconName) {
            let iconRect = CGRect(x: size.width / 2 - iconSide / 2, y: size.height / 2 + 6 * unit - rise, width: iconSide, height: iconSide)
            icon.draw(in: iconRect)
        }
        // Burned into the video, in English like the brand.
        let title = NSAttributedString(string: "Made with Shotnix", attributes: [ // l10n-ignore
            .font: NSFont.systemFont(ofSize: 54 * unit, weight: .bold),
            .foregroundColor: NSColor.white,
        ])
        let titleSize = title.size()
        title.draw(at: CGPoint(x: size.width / 2 - titleSize.width / 2, y: size.height / 2 - 70 * unit - rise))
        let link = NSAttributedString(string: "shotnix.com — free & open source", attributes: [ // l10n-ignore
            .font: NSFont.systemFont(ofSize: 26 * unit, weight: .semibold),
            .foregroundColor: NSColor.white.withAlphaComponent(0.72),
        ])
        let linkSize = link.size()
        link.draw(at: CGPoint(x: size.width / 2 - linkSize.width / 2, y: size.height / 2 - 118 * unit - rise))
        NSGraphicsContext.restoreGraphicsState()
        return context.makeImage().map { CIImage(cgImage: $0) }
    }
}
