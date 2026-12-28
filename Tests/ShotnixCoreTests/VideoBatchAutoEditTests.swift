import AVFoundation
import XCTest
@testable import ShotnixCore

/// Export Several Videos with "Edit them for me": recordings without an
/// edit get the one a new recording opens with, and an edit of yours is
/// never touched.
@MainActor
final class VideoBatchAutoEditTests: XCTestCase {
    override class func setUp() {
        super.setUp()
        VideoTestStorage.isolate()
    }

    private var directory: URL!
    private var output: URL!
    private var model: VideoBatchExport!
    private var savedLook: VideoStylePreset?

    override func setUp() async throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("shotnix-batch-edit-\(UUID().uuidString)", isDirectory: true)
        output = directory.appendingPathComponent("Exports", isDirectory: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        savedLook = VideoStylePreset.savedDefault
        VideoStylePreset.saveAsDefault(look(VideoRGBA(0.9, 0.2, 0.3)))
        model = VideoBatchExport()
        model.folder = output
        model.editsUnedited = true
        model.addsCaptions = false
        var settings = VideoInspection.mp4Settings()
        settings.subtitles = nil
        settings.separateSound = false
        model.settings = settings
    }

    override func tearDown() async throws {
        if model.isRunning { model.stop() }
        for job in VideoExportQueue.shared.jobs where !job.isDone { VideoExportQueue.shared.cancel(job) }
        try await waitUntil(timeout: 20) { VideoExportQueue.shared.jobs.allSatisfy(\.isDone) }
        for job in VideoExportQueue.shared.jobs { VideoExportQueue.shared.dismiss(job) }
        model.editsUnedited = false
        model.addsCaptions = false
        VideoStylePreset.saveAsDefault(savedLook)
        try? FileManager.default.removeItem(at: directory)
    }

    private func look(_ color: VideoRGBA) -> VideoStylePreset {
        var look = VideoStylePreset.factory
        look.background = .color(color)
        return look
    }

    /// A video as Shotnix records it (with the pointer's path and clicks),
    /// or just any video.
    @discardableResult
    private func video(_ name: String, isRecording: Bool = true, size: CGSize = CGSize(width: 640, height: 400), seconds: Double = 3, audioSeconds: Double? = nil) async throws -> URL {
        let url = directory.appendingPathComponent(name)
        try await VideoTestSupport.writeFakeRecording(to: url, size: size, seconds: seconds, fps: 10, audioSeconds: audioSeconds)
        VideoDemoDraftStore.delete(for: url)
        if isRecording {
            let (samples, clicks) = VideoTestSupport.scriptedPointer(duration: seconds)
            let metadata = VideoDemoRecordingMetadata(videoURLPath: url.path, createdAt: Date(), duration: seconds, sourceWidth: size.width, sourceHeight: size.height, fps: 10, nativeCursorVisible: false, cursorSamples: samples, clickEvents: clicks)
            XCTAssertTrue(VideoDemoSidecarStore.save(metadata, for: url))
        }
        return url
    }

    private func waitUntil(timeout: Double = 60, _ condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            if Date() > deadline { return XCTFail("timed out") }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
    }

    private func add(_ urls: [URL]) async throws {
        model.add(urls)
        try await waitUntil { model.items.allSatisfy { $0.state != .checking } }
    }

    private func run() async throws {
        model.start()
        try await waitUntil { !model.isRunning }
    }

    private func corner(of name: String) throws -> (Double, Double, Double) {
        let color = VideoInspection.color(of: try VideoInspection.frame(of: output.appendingPathComponent(name), at: 0.2), x: 0.01, y: 0.01)
        return (Double(color.0), Double(color.1), Double(color.2))
    }

    // MARK: The edit

    /// What the editor makes of a new recording, for wide and tall ones.
    func testTheEditIsTheOneANewRecordingOpensWith() async throws {
        for (name, size) in [("Wide.mp4", CGSize(width: 640, height: 400)), ("Tall.mp4", CGSize(width: 300, height: 640))] {
            let url = try await video(name, size: size)
            guard case .success(let made) = await VideoBatchExport.prepare(url, autoEdit: .init()) else { return XCTFail("prepare") }
            XCTAssertTrue(made.isAutomatic)
            VideoDemoDraftStore.delete(for: url)

            let editor = VideoEditorModel(videoURL: url)
            await editor.load()
            XCTAssertTrue(editor.isReady)
            XCTAssertFalse(editor.project.zoomRegions.isEmpty, "the clicks give zooms")
            func plain(_ project: VideoDemoProject) -> VideoDemoProject {
                // Made at different moments, with fresh IDs.
                var project = project
                project.id = editor.project.id
                project.createdAt = editor.project.createdAt
                project.sourcePath = editor.project.sourcePath
                project.zoomRegions = project.zoomRegions.map { var zoom = $0; zoom.id = editor.project.id; return zoom }
                project.timelineClips = project.timelineClips.map { var clip = $0; clip.id = editor.project.id; return clip }
                return project
            }
            XCTAssertEqual(plain(made.project), plain(editor.project), name)
            editor.stop()
        }
    }

    func testANewLookReachesItsOwnEditsAndNeverYours() async throws {
        let mine = try await video("Mine.mp4")
        var project = VideoDemoProject.make(sourceURL: mine, duration: 3, sourceSize: CGSize(width: 640, height: 400))
        project.background = .color(VideoRGBA(0.1, 0.7, 0.2))
        VideoDemoDraftStore.save(project, for: mine)
        let before = try XCTUnwrap(VideoDemoDraftStore.load(for: mine))
        let raw = try await video("Raw.mp4")

        try await add([mine, raw])
        XCTAssertEqual(model.items.map(\.state), [.ready, .neverEdited])
        XCTAssertEqual(model.exportableCount, 2)
        XCTAssertEqual(model.items[1].statusText, L("Never edited, so Shotnix edits it"))
        try await run()
        XCTAssertEqual(model.summary, L("Exported: \(2)"))
        XCTAssertTrue(VideoInspection.isClose(try corner(of: "Raw (edited).mp4"), (0.9, 0.2, 0.3), tolerance: 0.12), "your saved look")
        XCTAssertTrue(VideoInspection.isClose(try corner(of: "Mine (edited).mp4"), (0.1, 0.7, 0.2), tolerance: 0.12), "your own edit")
        let made = try XCTUnwrap(VideoDemoDraftStore.load(for: raw))
        XCTAssertEqual(made.automatic, true)
        XCTAssertFalse(made.project.zoomRegions.isEmpty)
        XCTAssertTrue(made.project.cursorSamples.isEmpty, "the pointer path stays in the recording's data")

        // Another look: the edit Shotnix made follows, yours doesn't.
        VideoStylePreset.saveAsDefault(look(VideoRGBA(0.1, 0.2, 0.9)))
        model.existingFile = .replace
        XCTAssertTrue(model.startsAgain, "without adding them again")
        try await run()
        XCTAssertEqual(model.summary, L("Exported: \(2)"))
        XCTAssertTrue(VideoInspection.isClose(try corner(of: "Raw (edited).mp4"), (0.1, 0.2, 0.9), tolerance: 0.12))
        XCTAssertTrue(VideoInspection.isClose(try corner(of: "Mine (edited).mp4"), (0.1, 0.7, 0.2), tolerance: 0.12))
        XCTAssertEqual(VideoDemoDraftStore.load(for: mine), before, "not even saved again")
    }

    /// Opening an edit Shotnix made in the editor makes it yours.
    func testOpeningItInTheEditorMakesItYours() async throws {
        let raw = try await video("Raw.mp4")
        guard case .success = await VideoBatchExport.prepare(raw, autoEdit: .init()) else { return XCTFail("prepare") }
        let editor = VideoEditorModel(videoURL: raw)
        await editor.load()
        editor.setStyle { $0.background = .color(VideoRGBA(0.1, 0.7, 0.2)) }
        editor.stop()
        XCTAssertNil(VideoDemoDraftStore.load(for: raw)?.automatic)
        guard case .success(let again) = await VideoBatchExport.prepare(raw, autoEdit: .init()) else { return XCTFail("prepare") }
        XCTAssertFalse(again.isAutomatic)
        XCTAssertEqual(again.project.background, .color(VideoRGBA(0.1, 0.7, 0.2)))
    }

    // MARK: The list

    /// A folder may hold finished videos too: only recordings are edited.
    func testAFolderListsItsRecordingsAndLeavesOtherVideosOut() async throws {
        try await video("Lesson 1.mp4")
        try await video("Holiday.mp4", isRecording: false)
        try await add([directory])
        XCTAssertEqual(model.items.map(\.fileName), ["Lesson 1.mp4"])
        XCTAssertEqual(model.notice, "1 video wasn't recorded with Shotnix, so it isn't listed.")

        // Off: neither has an edit. On again: the recording is back.
        model.editsUnedited = false
        XCTAssertTrue(model.items.isEmpty)
        XCTAssertEqual(model.exportableCount, 0)
        let folder = directory.lastPathComponent
        XCTAssertEqual(model.notice, L("\(2) videos in “\(folder)” were never edited, so they aren't listed."))
        model.editsUnedited = true
        XCTAssertEqual(model.items.map(\.fileName), ["Lesson 1.mp4"])

        // Chosen on its own, any video can go.
        try await add([directory.appendingPathComponent("Holiday.mp4")])
        XCTAssertEqual(model.items.map(\.fileName), ["Lesson 1.mp4", "Holiday.mp4"])
        XCTAssertNil(model.notice)
        try await run()
        XCTAssertEqual(model.summary, L("Exported: \(2)"))
    }

    func testTurnedOffNothingIsEdited() async throws {
        model.editsUnedited = false
        let raw = try await video("Raw.mp4")
        try await add([raw])
        XCTAssertEqual(model.exportableCount, 0)
        model.start()
        XCTAssertFalse(model.isRunning)
        XCTAssertNil(VideoDemoDraftStore.load(for: raw))
    }

    // MARK: Captions

    /// A recording without speech exports without captions.
    func testASilentRecordingStillExports() async throws {
        model.addsCaptions = true
        let raw = try await video("Silent.mp4")
        try await add([raw])
        try await run()
        XCTAssertEqual(model.summary, L("Exported: \(1)"), model.items.first?.statusText ?? "")
        XCTAssertEqual(VideoDemoDraftStore.load(for: raw)?.project.captions, [])
    }

    /// The transcript of the last run is used again (transcribing is slow),
    /// unless captions are wanted in another language now.
    func testTheTranscriptIsKeptForTheNextRun() async throws {
        let raw = try await video("Talk.mp4", audioSeconds: 3)
        let line = VideoCaptionLine(start: 0.5, end: 2, text: "Hello there")
        var previous = VideoDemoProject.make(sourceURL: raw)
        previous.captions = [line]
        previous.transcriptLanguage = "en-US"
        let recording = VideoDemoSidecarStore.load(for: raw)
        let made = try await VideoAutoEdit.project(for: raw, recording: recording, options: .init(captions: true, language: "en-GB"), previous: previous)
        XCTAssertEqual(made.captions, [line])
        XCTAssertTrue(made.captionStyle.visible)
        XCTAssertFalse(VideoAutoEdit.sameLanguage("en-US", "de-DE"))
        XCTAssertFalse(VideoAutoEdit.sameLanguage(nil, "de-DE"))
        let without = try await VideoAutoEdit.project(for: raw, recording: recording, options: .init(captions: false), previous: previous)
        XCTAssertTrue(without.captions.isEmpty)
    }

    /// An edit saved in the editor while Shotnix was making one wins.
    func testAnEditMadeMeanwhileWins() async throws {
        let raw = try await video("Raw.mp4", audioSeconds: 3)
        var mine = VideoDemoProject.make(sourceURL: raw, duration: 3, sourceSize: CGSize(width: 640, height: 400))
        mine.background = .color(VideoRGBA(0.1, 0.7, 0.2))
        let saved = mine
        // The first thing transcribing reports: the editor saves right then.
        let result = await VideoBatchExport.prepare(raw, autoEdit: .init(captions: true, language: "en-US")) { _ in
            VideoDemoDraftStore.save(saved, for: raw)
        }
        guard case .success(let prepared) = result else { throw XCTSkip("no transcription on this Mac: \(result)") }
        XCTAssertFalse(prepared.isAutomatic)
        XCTAssertEqual(prepared.project.background, saved.background)
        XCTAssertNil(VideoDemoDraftStore.load(for: raw)?.automatic)
    }

    /// A spoken lesson gets its words as captions in the picture, even when
    /// the last export from the editor left captions out. Opt-in: it may
    /// download the language model the first time.
    func testASpokenLessonGetsCaptions() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SHOTNIX_SPEECH_TEST"] == "1", "Set SHOTNIX_SPEECH_TEST=1 to run the on-device speech test")
        let language = Settings.videoCaptionLanguage
        Settings.videoCaptionLanguage = "en-US"
        defer { Settings.videoCaptionLanguage = language }
        let speech = directory.appendingPathComponent("speech.aiff")
        try TestSpeech.say(["-v", "Samantha", "-o", speech.path, "[[slnc 800]] Open the settings panel. Then turn on dark mode and save your changes."])
        let lesson = try await video("Lesson.mp4", seconds: 8)
        let spoken = directory.appendingPathComponent("Spoken.mp4")
        let mix = AVMutableComposition()
        for (file, type) in [(lesson, AVMediaType.video), (speech, .audio)] {
            let asset = AVURLAsset(url: file)
            let tracks = try await asset.loadTracks(withMediaType: type)
            let source = try XCTUnwrap(tracks.first)
            let range = try await source.load(.timeRange)
            try XCTUnwrap(mix.addMutableTrack(withMediaType: type, preferredTrackID: kCMPersistentTrackID_Invalid)).insertTimeRange(range, of: source, at: .zero)
        }
        let writer = try XCTUnwrap(AVAssetExportSession(asset: mix, presetName: AVAssetExportPresetHighestQuality))
        try await writer.export(to: spoken, as: .mp4)
        VideoDemoSidecarStore.save(try XCTUnwrap(VideoDemoSidecarStore.load(for: lesson)), for: spoken)

        try await add([spoken])
        model.settings.burnCaptions = false
        try await run()
        XCTAssertEqual(model.summary, L("Exported: \(1)"), model.items.first?.statusText ?? "")
        let plain = output.appendingPathComponent("Without.mp4")
        try FileManager.default.moveItem(at: output.appendingPathComponent("Spoken (edited).mp4"), to: plain)

        model.clear()
        model.addsCaptions = true
        try await add([spoken])
        var stages: Set<String> = []
        model.start()
        try await waitUntil {
            if let job = model.items.first?.captions { stages.insert(job.title) }
            return !model.isRunning
        }
        XCTAssertEqual(model.summary, L("Exported: \(1)"), model.items.first?.statusText ?? "")
        XCTAssertFalse(stages.isEmpty, "the row says it's listening")
        let captions = try XCTUnwrap(VideoDemoDraftStore.load(for: spoken)).project.captions
        let text = captions.map(\.text).joined(separator: " ").lowercased()
        XCTAssertTrue(text.contains("settings") && text.contains("dark mode"), text)
        let line = try XCTUnwrap(captions.first)
        let time = (line.start + line.end) / 2
        let with = try VideoInspection.frame(of: output.appendingPathComponent("Spoken (edited).mp4"), at: time)
        let without = try VideoInspection.frame(of: plain, at: time)
        let differs = stride(from: 0.3, through: 0.7, by: 0.01).contains { x in
            stride(from: 0.75, through: 0.97, by: 0.01).contains { y in
                !VideoInspection.isClose(VideoInspection.color(of: with, x: x, y: y), VideoInspection.color(of: without, x: x, y: y), tolerance: 0.15)
            }
        }
        XCTAssertTrue(differs, "the words are drawn into the picture")
    }

    // MARK: Stopping

    func testAnUneditedVideoCanGoAgainAfterStop() async throws {
        try await video("A.mp4", seconds: 6)
        try await video("B.mp4", seconds: 6)
        try await add([directory])
        model.start()
        model.stop()
        XCTAssertEqual(model.items.map(\.state), [.cancelled, .neverEdited])
        XCTAssertEqual(model.exportableCount, 2)
        XCTAssertFalse(AppTermination.isBusy)
        try await run()
        XCTAssertEqual(model.summary, L("Exported: \(2)"))
    }

    /// Quitting while an edit is being made starts no export.
    func testQuittingWhileItEditsLeavesEverythingForLater() async throws {
        try await video("A.mp4")
        try await video("B.mp4")
        try await add([directory])
        model.start()
        XCTAssertNil(model.items.first?.job)
        var quit = false
        AppTermination.finishAll { quit = true }
        try await waitUntil { quit }
        XCTAssertFalse(model.isRunning)
        XCTAssertFalse(model.keepsMacAwake)
        XCTAssertEqual(model.items.map(\.state), [.neverEdited, .neverEdited])
        try await Task.sleep(nanoseconds: 500_000_000)
        XCTAssertTrue(VideoExportQueue.shared.jobs.isEmpty)
    }

    /// Draft files from before this field load as yours.
    func testAnOlderDraftIsYours() throws {
        let project = VideoDemoProject.make(sourceURL: URL(fileURLWithPath: "/tmp/Old.mp4"), duration: 2, sourceSize: CGSize(width: 320, height: 200))
        let data = try JSONEncoder().encode(VideoDemoDraftRecord(sourcePath: "/tmp/Old.mp4", savedAt: Date(), project: project))
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("automatic"))
        XCTAssertNil(try JSONDecoder().decode(VideoDemoDraftRecord.self, from: data).automatic)
    }
}
