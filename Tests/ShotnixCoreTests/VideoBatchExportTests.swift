import AVFoundation
import XCTest
@testable import ShotnixCore

/// Export Several Videos: which recordings it lists, the names it gives,
/// and runs that export each video from its own edit, one at a time.
@MainActor
final class VideoBatchExportTests: XCTestCase {
    override class func setUp() {
        super.setUp()
        VideoTestStorage.isolate()
    }

    private var directory: URL!
    private var output: URL!
    private var model: VideoBatchExport!

    override func setUp() async throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("shotnix-batch-\(UUID().uuidString)", isDirectory: true)
        output = directory.appendingPathComponent("Exports", isDirectory: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        model = VideoBatchExport()
        model.folder = output
        var settings = VideoInspection.mp4Settings()
        settings.subtitles = nil
        settings.separateSound = false
        settings.burnCaptions = true
        model.settings = settings
    }

    override func tearDown() async throws {
        if model.isRunning { model.stop() }
        for job in VideoExportQueue.shared.jobs where !job.isDone { VideoExportQueue.shared.cancel(job) }
        try await waitUntil(timeout: 20) { VideoExportQueue.shared.jobs.allSatisfy(\.isDone) }
        for job in VideoExportQueue.shared.jobs { VideoExportQueue.shared.dismiss(job) }
        try? FileManager.default.removeItem(at: directory)
    }

    // MARK: Helpers

    /// A short recording, edited (a saved draft) unless `edited` is false.
    @discardableResult
    private func recording(_ relativePath: String, edited: Bool = true, seconds: Double = 1, aspect: VideoDemoProject.AspectPreset = .widescreen, captions: [VideoCaptionLine] = []) async throws -> URL {
        let url = directory.appendingPathComponent(relativePath)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try await VideoTestSupport.writeFakeRecording(to: url, size: CGSize(width: 320, height: 200), seconds: seconds, fps: 10)
        if edited {
            var project = VideoDemoProject.make(sourceURL: url, duration: seconds, sourceSize: CGSize(width: 320, height: 200))
            project.cursor.visible = false
            project.aspectPreset = aspect
            project.captions = captions
            XCTAssertTrue(VideoDemoDraftStore.save(project, for: url))
        } else {
            VideoDemoDraftStore.delete(for: url)
        }
        return url
    }

    private func waitUntil(timeout: Double = 30, _ condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            if Date() > deadline { return XCTFail("timed out") }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
    }

    private func checked() async throws {
        try await waitUntil { model.items.allSatisfy { $0.state != .checking } }
    }

    private func names() -> [String] {
        let root = directory.resolvingSymlinksInPath().path + "/"
        return model.items.map { $0.url.resolvingSymlinksInPath().path.replacingOccurrences(of: root, with: "") }
    }

    private func videoSize(_ url: URL) async throws -> CGSize {
        let tracks = try await AVURLAsset(url: url).loadTracks(withMediaType: .video)
        let track = try XCTUnwrap(tracks.first)
        return try await track.load(.naturalSize)
    }

    // MARK: The list

    func testAFolderListsItsEditedRecordingsInFinderOrder() async throws {
        try await recording("Lessons/Lesson 10.mp4")
        try await recording("Lessons/Lesson 2.mp4")
        try await recording("Lessons/Lesson 1.mp4")
        try await recording("Lessons/Part 2/Lesson 11.mp4")
        try await recording("Lessons/Raw take.mp4", edited: false)
        try Data("notes".utf8).write(to: directory.appendingPathComponent("Lessons/notes.txt"))

        model.add([directory.appendingPathComponent("Lessons")])
        try await checked()
        try await waitUntil { model.notice != nil }

        XCTAssertEqual(names(), ["Lessons/Lesson 1.mp4", "Lessons/Lesson 2.mp4", "Lessons/Lesson 10.mp4", "Lessons/Part 2/Lesson 11.mp4"], "Lesson 2 before Lesson 10, subfolders included, the unedited take left out")
        XCTAssertEqual(model.exportableCount, 4)
        let folder = "Lessons"
        XCTAssertEqual(model.notice, L("\(1) videos in “\(folder)” were never edited, so they aren't listed."))
        XCTAssertEqual(model.notice, "1 video in “Lessons” was never edited, so it isn't listed.", "one video, in the singular")
        XCTAssertTrue(model.items.allSatisfy { $0.statusText.hasPrefix("Last edited ") }, "each row says when its edit was saved")
    }

    func testAVideoChosenOnItsOwnStaysListedEvenWithoutAnEdit() async throws {
        let raw = try await recording("Raw.mp4", edited: false)
        model.add([raw])
        try await checked()
        XCTAssertEqual(model.items.first?.state, .neverEdited)
        XCTAssertEqual(model.items.first?.statusText, L("Never edited, so it's skipped"))
        XCTAssertEqual(model.exportableCount, 0, "nothing to export: Start stays off")

        // Opened in the editor meanwhile: the window looks again.
        var project = VideoDemoProject.make(sourceURL: raw, duration: 1, sourceSize: CGSize(width: 320, height: 200))
        project.cursor.visible = false
        VideoDemoDraftStore.save(project, for: raw)
        model.recheck()
        try await waitUntil { model.items.first?.state == .ready }
        XCTAssertEqual(model.exportableCount, 1)
    }

    func testTheSameVideoIsListedOnce() async throws {
        let url = try await recording("Demo.mp4")
        let link = directory.appendingPathComponent("Link to Demo.mp4")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: url)
        model.add([url])
        model.add([url, link, directory])
        try await checked()
        XCTAssertEqual(model.items.count, 1, "a second add, a symlink, and its folder don't list it again")
    }

    func testAnEmptyFolderSaysSo() throws {
        let empty = directory.appendingPathComponent("Empty", isDirectory: true)
        try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)
        model.add([empty])
        XCTAssertTrue(model.items.isEmpty)
        XCTAssertEqual(model.notice, L("There are no videos in that folder."))
    }

    // MARK: Names

    func testNamesFollowTheEditorAndNeverWriteOverEachOther() throws {
        XCTAssertEqual(model.plainDestination(for: "Lesson 1").lastPathComponent, "\(VideoEditorModel.exportBaseName(recordingName: "Lesson 1")).mp4")
        try Data("old".utf8).write(to: output.appendingPathComponent("Lesson 1 (edited).mp4"))

        model.existingFile = .keepBoth
        XCTAssertEqual(model.destination(for: "Lesson 1")?.lastPathComponent, "Lesson 1 (edited) 2.mp4", "the video already there is kept")
        XCTAssertEqual(model.destination(for: "Lesson 1")?.lastPathComponent, "Lesson 1 (edited) 3.mp4", "a second recording with the same name gets its own")
        XCTAssertEqual(model.destination(for: "Lesson 2")?.lastPathComponent, "Lesson 2 (edited).mp4")

        model.resetNames()
        model.existingFile = .replace
        XCTAssertEqual(model.destination(for: "Lesson 1")?.lastPathComponent, "Lesson 1 (edited).mp4", "replaced")
        XCTAssertEqual(model.destination(for: "lesson 1")?.lastPathComponent, "lesson 1 (edited) 2.mp4", "but never twice in one run, whatever the case")

        model.resetNames()
        model.existingFile = .skip
        XCTAssertNil(model.destination(for: "Lesson 1"), "left alone")
        XCTAssertEqual(model.destination(for: "Lesson 3")?.lastPathComponent, "Lesson 3 (edited).mp4")
    }

    // MARK: Runs

    func testEachVideoExportsWithItsOwnEditOneAtATime() async throws {
        try await recording("Lessons/Lesson 1.mp4", aspect: .widescreen)
        try await recording("Lessons/Lesson 2.mp4", aspect: .square, captions: [VideoCaptionLine(start: 0.1, end: 0.8, text: "Hello")])
        try await recording("Lessons/Lesson 3.mp4", aspect: .vertical)
        model.settings.subtitles = .srt
        model.add([directory.appendingPathComponent("Lessons")])
        try await checked()

        model.start()
        XCTAssertTrue(model.isRunning)
        XCTAssertTrue(model.keepsMacAwake, "the Mac stays awake while it runs")
        XCTAssertTrue(AppTermination.asksBeforeQuit, "quitting asks first")
        try await waitUntil { VideoExportQueue.shared.jobs.contains { !$0.isDone } }
        XCTAssertTrue(AppTermination.descriptions.contains(L("Videos still waiting: \(2). They won't be exported if you quit.")), "\(AppTermination.descriptions)")

        var mostAtOnce = 0
        while model.isRunning {
            mostAtOnce = max(mostAtOnce, VideoExportQueue.shared.jobs.filter { !$0.isDone }.count)
            XCTAssertTrue(VideoExportQueue.shared.jobs.allSatisfy { !$0.announces }, "no panel per video")
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        XCTAssertEqual(mostAtOnce, 1, "the queue gets one video at a time")
        XCTAssertFalse(model.keepsMacAwake)
        XCTAssertFalse(AppTermination.isBusy)
        XCTAssertTrue(VideoExportQueue.shared.jobs.isEmpty, "finished exports don't stay in memory")
        XCTAssertEqual(model.summary, L("Exported: \(3)"))

        let widescreen = try await videoSize(output.appendingPathComponent("Lesson 1 (edited).mp4"))
        let square = try await videoSize(output.appendingPathComponent("Lesson 2 (edited).mp4"))
        let vertical = try await videoSize(output.appendingPathComponent("Lesson 3 (edited).mp4"))
        XCTAssertEqual(widescreen, CGSize(width: 1280, height: 720), "16:9 at 720p")
        XCTAssertEqual(square, CGSize(width: 720, height: 720), "its own edit: square")
        XCTAssertEqual(vertical.width, 720, "its own edit: vertical")
        XCTAssertGreaterThan(vertical.height, vertical.width)

        let second = try XCTUnwrap(model.items.first { $0.recordingName == "Lesson 2" })
        guard case .exported(let url, let bytes) = second.state else { return XCTFail("\(second.state)") }
        XCTAssertEqual(url.lastPathComponent, "Lesson 2 (edited).mp4")
        XCTAssertGreaterThan(bytes, 0)
        XCTAssertTrue(second.statusText.contains("Lesson 2 (edited).mp4"))
        let srt = output.appendingPathComponent("Lesson 2 (edited).srt")
        XCTAssertTrue(second.savedFiles.contains(srt), "Show in Finder selects its subtitles too")
        XCTAssertTrue(try String(contentsOf: srt, encoding: .utf8).contains("Hello"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: output.appendingPathComponent("Lesson 1 (edited).srt").path), "no captions, no subtitles file")
    }

    func testVideosAlreadyThereCanBeSkipped() async throws {
        try await recording("Lesson 1.mp4")
        try await recording("Lesson 2.mp4")
        let existing = output.appendingPathComponent("Lesson 1 (edited).mp4")
        try Data("done last time".utf8).write(to: existing)
        model.existingFile = .skip
        model.add([directory])
        try await checked()
        model.start()
        try await waitUntil { !model.isRunning }

        XCTAssertEqual(try String(contentsOf: existing, encoding: .utf8), "done last time", "left alone")
        XCTAssertEqual(model.items.first?.state, .skipped(existing))
        XCTAssertEqual(model.items.first?.statusText, L("Skipped: “\("Lesson 1 (edited).mp4")” is already there"))
        guard case .exported = model.items.last?.state else { return XCTFail("\(String(describing: model.items.last?.state))") }
        XCTAssertEqual(model.summary, "\(L("Exported: \(1)")) · \(L("Skipped: \(1)"))")
        // Replace chosen afterwards: the skipped one goes on the next Start,
        // and the summary speaks only of that run.
        model.existingFile = .replace
        XCTAssertEqual(model.exportableCount, 1)
        model.start()
        try await waitUntil { !model.isRunning }
        guard case .exported(let replaced, _) = model.items.first?.state else { return XCTFail("\(String(describing: model.items.first?.state))") }
        XCTAssertEqual(replaced, existing)
        XCTAssertNotEqual(try? String(contentsOf: existing, encoding: .utf8), "done last time", "replaced by the video")
        XCTAssertEqual(model.summary, L("Exported: \(1)"))
    }

    /// All done: the same list can go again, but a failed one goes alone.
    func testAFinishedListCanBeExportedAgain() async throws {
        try await recording("A.mp4")
        let second = try await recording("B.mp4")
        model.add([directory])
        try await checked()
        XCTAssertFalse(model.startsAgain)
        model.start()
        try await waitUntil { !model.isRunning }
        XCTAssertEqual(model.exportableCount, 0)
        XCTAssertTrue(model.startsAgain)
        let aside = directory.appendingPathComponent("B.away")
        try FileManager.default.moveItem(at: second, to: aside)
        model.start()
        try await waitUntil { !model.isRunning }
        XCTAssertTrue(FileManager.default.fileExists(atPath: output.appendingPathComponent("A (edited) 2.mp4").path), "both kept")
        XCTAssertEqual(model.summary, "\(L("Exported: \(1)")) · \(L("Failed: \(1)"))")
        try FileManager.default.moveItem(at: aside, to: second)
        XCTAssertFalse(model.startsAgain, "only the failed one is left to do")
        model.start()
        try await waitUntil { !model.isRunning }
        XCTAssertEqual(model.summary, L("Exported: \(1)"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: output.appendingPathComponent("A (edited) 3.mp4").path))
    }

    func testStopCancelsTheVideoInProgressAndKeepsTheRestForLater() async throws {
        try await recording("A.mp4", seconds: 8)
        try await recording("B.mp4", seconds: 8)
        try await recording("C.mp4", seconds: 8)
        model.add([directory])
        try await checked()
        model.start()
        try await waitUntil { model.items.first?.job != nil }

        model.stop()
        XCTAssertFalse(model.isRunning)
        XCTAssertFalse(model.keepsMacAwake)
        try await waitUntil(timeout: 20) { model.items.first?.state == .cancelled }
        XCTAssertEqual(model.items.dropFirst().map(\.state), [.ready, .ready], "not started")
        XCTAssertFalse(FileManager.default.fileExists(atPath: output.appendingPathComponent("B (edited).mp4").path))
        XCTAssertEqual(model.exportableCount, 3, "the cancelled one can go again too")
        try await waitUntil { !AppTermination.isBusy }
    }

    func testQuittingFinishesTheVideoInProgressAndLeavesTheRest() async throws {
        try await recording("A.mp4", seconds: 4)
        try await recording("B.mp4", seconds: 4)
        model.add([directory])
        try await checked()
        model.start()
        try await waitUntil { model.items.first?.job != nil }

        var quit = false
        AppTermination.finishAll { quit = true }
        try await waitUntil(timeout: 60) { quit && model.items.first?.state != .exporting }
        guard case .exported = model.items.first?.state else { return XCTFail("the one in progress finishes: \(String(describing: model.items.first?.state))") }
        XCTAssertEqual(model.items.last?.state, .ready, "the one waiting isn't started")
        XCTAssertFalse(model.isRunning)
        XCTAssertFalse(model.keepsMacAwake)
    }

    func testAVideoThatWentMissingFailsWithoutStoppingTheRest() async throws {
        let gone = try await recording("A.mp4")
        try await recording("B.mp4")
        model.add([directory])
        try await checked()
        try FileManager.default.removeItem(at: gone)
        model.start()
        try await waitUntil { !model.isRunning }
        XCTAssertEqual(model.items.first?.state, .failed(VideoExportFailure.missingSource))
        guard case .exported = model.items.last?.state else { return XCTFail("\(String(describing: model.items.last?.state))") }
        XCTAssertEqual(model.summary, "\(L("Exported: \(1)")) · \(L("Failed: \(1)"))")
    }

    func testAFolderShotnixCantWriteToStopsBeforeStarting() async throws {
        try await recording("A.mp4")
        model.add([directory])
        try await checked()
        model.folder = directory.appendingPathComponent("Not there", isDirectory: true)
        model.start()
        XCTAssertFalse(model.isRunning)
        XCTAssertEqual(model.notice, VideoExportFailure.noPermission)
        XCTAssertEqual(model.items.first?.state, .ready)
    }

    /// The batch export of a recording edited in the real editor matches
    /// that editor's own export, frame for frame: the pointer path the
    /// draft leaves in the recording's data, zooms, the background.
    func testABatchExportMatchesTheEditorsOwnExport() async throws {
        let url = directory.appendingPathComponent("Clip.mp4")
        try await VideoTestSupport.writeFakeRecording(to: url, size: CGSize(width: 640, height: 400), seconds: 3, fps: 30)
        let (samples, clicks) = VideoTestSupport.scriptedPointer(duration: 3)
        let metadata = VideoDemoRecordingMetadata(videoURLPath: url.path, createdAt: Date(), duration: 3, sourceWidth: 640, sourceHeight: 400, fps: 30, nativeCursorVisible: false, cursorSamples: samples, clickEvents: clicks)
        XCTAssertTrue(VideoDemoSidecarStore.save(metadata, for: url))
        VideoDemoDraftStore.delete(for: url)

        let editor = VideoEditorModel(videoURL: url)
        await editor.load()
        XCTAssertTrue(editor.isReady)
        editor.setStyle { $0.background = .color(VideoRGBA(0.9, 0.2, 0.3)) }
        _ = editor.addZoom(at: 1.2, length: 1.2)
        editor.saveDraftNow()
        let draft = try XCTUnwrap(VideoDemoDraftStore.load(for: url))
        XCTAssertTrue(draft.project.cursorSamples.isEmpty, "the draft leaves the pointer path in the recording's data")
        guard case .success(let prepared) = await VideoBatchExport.prepare(url) else { return XCTFail("prepare") }
        XCTAssertEqual(prepared.project.cursorSamples, samples, "the batch puts the pointer path back, as the editor does")
        XCTAssertEqual(prepared.project.zoomRegions, editor.project.zoomRegions)

        let settings = model.settings
        let fromEditor = directory.appendingPathComponent("From editor.mp4")
        editor.enqueueExport(to: fromEditor, settings: settings, toClipboard: false)
        let job = try XCTUnwrap(editor.exportJobs.last)
        try await waitUntil(timeout: 60) { job.isDone }
        VideoExportQueue.shared.dismiss(job)
        editor.stop()

        model.add([url])
        try await checked()
        model.start()
        try await waitUntil(timeout: 60) { !model.isRunning }
        let fromBatch = output.appendingPathComponent("Clip (edited).mp4")
        guard case .exported = model.items.first?.state else { return XCTFail("\(String(describing: model.items.first?.state))") }

        let editorDuration = try await AVURLAsset(url: fromEditor).load(.duration).seconds
        let batchDuration = try await AVURLAsset(url: fromBatch).load(.duration).seconds
        XCTAssertEqual(batchDuration, editorDuration, accuracy: 0.05)
        for time in [0.3, 1.5, 2.6] {
            let a = try VideoInspection.frame(of: fromEditor, at: time)
            let b = try VideoInspection.frame(of: fromBatch, at: time)
            XCTAssertEqual(a.width, b.width)
            XCTAssertEqual(a.height, b.height)
            for (x, y) in [(0.05, 0.05), (0.5, 0.5), (0.3, 0.4), (0.7, 0.6)] {
                let ca = VideoInspection.color(of: a, x: x, y: y)
                let cb = VideoInspection.color(of: b, x: x, y: y)
                XCTAssertTrue(VideoInspection.isClose(ca, cb, tolerance: 0.03), "frame at \(time)s, point (\(x), \(y)): \(ca) vs \(cb)")
            }
        }
        let corner = VideoInspection.color(of: try VideoInspection.frame(of: fromBatch, at: 0.3), x: 0.01, y: 0.01)
        XCTAssertTrue(VideoInspection.isClose(corner, (0.9, 0.2, 0.3), tolerance: 0.12), "the edit's background: \(corner)")
    }

    func testTheEditorRestoresADraftTheSameWay() throws {
        var project = VideoDemoProject.make(sourceURL: URL(fileURLWithPath: "/old/place/Demo.mp4"), duration: 2, sourceSize: CGSize(width: 320, height: 200))
        project.cursorSamples = []
        let record = VideoDemoDraftRecord(sourcePath: "/old/place/Demo.mp4", savedAt: Date(), project: project)
        let metadata = VideoDemoRecordingMetadata(videoURLPath: "/new/place/Demo.mp4", createdAt: Date(), duration: 2, sourceWidth: 320, sourceHeight: 200, fps: 30, nativeCursorVisible: true, cursorSamples: [VideoDemoCursorSample(time: 0.5, x: 10, y: 20)], clickEvents: [])
        let restored = record.project(sourcePath: "/new/place/Demo.mp4", recording: metadata)
        XCTAssertEqual(restored.sourcePath, "/new/place/Demo.mp4", "where the video is now")
        XCTAssertEqual(restored.cursorSamples, metadata.cursorSamples, "the pointer path from the recording")
    }
}
