import AppKit
import AVFoundation
import CoreImage
import SwiftUI
import XCTest
@testable import ShotnixCore

/// Videos on the video (#44): a clip plays at its own speed over the
/// recording, once (then holds its last frame) or around and around, with
/// its sound at its own level — the same in the preview and the export.
@MainActor
final class VideoOverlayClipTests: XCTestCase {
    override class func setUp() {
        super.setUp()
        VideoTestStorage.isolate()
    }

    private var directory: URL!
    private let size = CGSize(width: 640, height: 360)

    override func setUp() async throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("shotnix-clip-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        VideoDemoDraftStore.delete(for: directory.appendingPathComponent("rec.mp4"))
        try? FileManager.default.removeItem(at: directory)
    }

    // MARK: Support

    private let red = NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)
    private let green = NSColor(srgbRed: 0, green: 1, blue: 0, alpha: 1)
    private let blue = NSColor(srgbRed: 0, green: 0, blue: 1, alpha: 1)

    /// Red, green, blue for 0.5 s each, with an 880 Hz tone for its first
    /// second.
    private func trafficClip(_ name: String = "clip.mp4") async throws -> URL {
        let url = directory.appendingPathComponent(name)
        try await VideoInspection.writeColorVideo(to: url, size: CGSize(width: 320, height: 180), colors: [(red, 0.5), (green, 0.5), (blue, 0.5)], toneSeconds: 1, toneFrequency: 880)
        return url
    }

    /// A silent white recording with the clip over its middle.
    private func project(clip: URL, seconds: Double = 3, start: Double = 0, length: Double? = nil, loops: Bool = false, volume: Double = 1, soundOn: Bool = true) async throws -> VideoDemoProject {
        let source = directory.appendingPathComponent("white.mp4")
        if !FileManager.default.fileExists(atPath: source.path) {
            try await VideoInspection.writeColorVideo(to: source, size: size, colors: [(.white, seconds)])
        }
        let stored = try VideoAssetStore.importFile(clip)
        var project = VideoInspection.project(for: source, seconds: seconds, size: size)
        var effect = VideoDemoOverlayEffect(kind: .video, time: start, duration: length ?? seconds - start, x: 0.5, y: 0.5, width: 0.4, height: 0.4, text: "clip")
        effect.image = VideoOverlayImage(path: stored.path, name: clip.lastPathComponent, aspect: 16.0 / 9, loops: loops, video: VideoOverlayVideo(duration: 1.5, hasSound: true, soundOn: soundOn, volume: volume))
        project.overlayEffects = [effect]
        return project
    }

    private func exportedColor(_ url: URL, at time: Double) throws -> (r: Double, g: Double, b: Double) {
        VideoInspection.color(of: try VideoInspection.frame(of: url, at: time), x: 0.5, y: 0.5)
    }

    private func assertColor(_ color: (r: Double, g: Double, b: Double), _ expected: (Double, Double, Double), _ message: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(VideoInspection.isClose(color, expected, tolerance: 0.15), "\(message): got \(color)", file: file, line: line)
    }

    private func placement(start: Double, end: Double, entry: Double = 0, loops: Bool, clip: Double = 1.5) -> VideoOverlayClipLayout.Placement {
        VideoOverlayClipLayout.Placement(effectID: UUID(), path: "/clip.mp4", start: start, end: end, entry: entry, loops: loops, clipDuration: clip, frameDuration: 1.0 / 30)
    }

    // MARK: Layout

    func testTheClipPlaysLapByLapOrHoldsItsLastFrame() {
        // A bar as long as the clip: one play.
        let once = VideoOverlayClipLayout.pieces(of: placement(start: 1, end: 2.5, loops: false))
        XCTAssertEqual(once.count, 1)
        XCTAssertEqual(once[0].start, 1, accuracy: 0.0001)
        XCTAssertEqual(once[0].length, 1.5, accuracy: 0.0001)
        XCTAssertFalse(once[0].cutShort)

        // Longer without Loop: one play, then its last frame held.
        let held = VideoOverlayClipLayout.pieces(of: placement(start: 0, end: 4, loops: false))
        XCTAssertEqual(held.count, 2)
        XCTAssertFalse(held[0].holds)
        XCTAssertTrue(held[1].holds)
        XCTAssertEqual(held[1].start, 1.5, accuracy: 0.0001)
        XCTAssertEqual(held[1].length, 2.5, accuracy: 0.0001)
        XCTAssertEqual(held[1].clipStart, 1.5 - 1.0 / 30, accuracy: 0.0001, "the last frame")

        // Longer with Loop: around again, the last lap cut where the bar ends.
        let looped = VideoOverlayClipLayout.pieces(of: placement(start: 0, end: 4, loops: true))
        XCTAssertEqual(looped.map(\.clipStart), [0, 0, 0])
        XCTAssertEqual(looped.map(\.length).reduce(0, +), 4, accuracy: 0.0001)
        XCTAssertEqual(looped[2].length, 1, accuracy: 0.0001)
        XCTAssertTrue(looped[2].cutShort, "the bar ends mid-lap")
        XCTAssertFalse(looped.contains(where: \.holds))

        // Shorter: the clip is cut off.
        let short = VideoOverlayClipLayout.pieces(of: placement(start: 0, end: 0.8, loops: false))
        XCTAssertEqual(short.count, 1)
        XCTAssertEqual(short[0].length, 0.8, accuracy: 0.0001)
        XCTAssertTrue(short[0].cutShort)

        // Picked up mid-play (a part exported on its own).
        let resumed = VideoOverlayClipLayout.pieces(of: placement(start: 0, end: 2, entry: 1.0, loops: true))
        XCTAssertEqual(resumed.first?.clipStart ?? -1, 1.0, accuracy: 0.0001)
        XCTAssertEqual(resumed.first?.length ?? -1, 0.5, accuracy: 0.0001)
        XCTAssertEqual(resumed.dropFirst().first?.clipStart ?? -1, 0, accuracy: 0.0001)
    }

    func testClipsShareLanesAndAFifthAtOnceIsLeftOut() {
        func effect(_ time: Double, _ duration: Double) -> VideoDemoOverlayEffect {
            var effect = VideoDemoOverlayEffect(kind: .video, time: time, duration: duration)
            effect.image = VideoOverlayImage(path: "/clip.mp4", name: "clip.mp4", aspect: 1, loops: true, video: VideoOverlayVideo(duration: 1.5, hasSound: true))
            return effect
        }
        // One after another: the same lane.
        let sequential = VideoOverlayClipLayout.placements(effects: [effect(0, 1), effect(1, 1), effect(2, 1)], ranges: { [($0.time)...($0.time + $0.duration)] }, clips: ["/clip.mp4": (1.5, 1.0 / 30)], duration: 10)
        XCTAssertEqual(Set(sequential.placements.map(\.lane)), [0])
        // Five at once: four lanes, one left out.
        let crowded = (0..<5).map { _ in effect(0, 2) }
        let packed = VideoOverlayClipLayout.placements(effects: crowded, ranges: { [($0.time)...($0.time + $0.duration)] }, clips: ["/clip.mp4": (1.5, 1.0 / 30)], duration: 10)
        XCTAssertEqual(packed.placements.count, 4)
        XCTAssertEqual(Set(packed.placements.map(\.lane)), [0, 1, 2, 3])
        XCTAssertEqual(packed.dropped.count, 1)
        // Stretches moved apart play on from where the last one stopped.
        let apart = VideoOverlayClipLayout.placements(effects: [effect(0, 2)], ranges: { _ in [0...0.6, 2...3] }, clips: ["/clip.mp4": (1.5, 1.0 / 30)], duration: 10)
        XCTAssertEqual(apart.placements.map(\.entry), [0, 0.6])
        // A part of the timeline exported on its own picks it up mid-play.
        let part = VideoOverlayClipLayout.placements(effects: [effect(0, 3)], ranges: { _ in [0...3] }, clips: ["/clip.mp4": (1.5, 1.0 / 30)], origin: 1, duration: 1.5)
        XCTAssertEqual(part.placements.count, 1)
        XCTAssertEqual(part.placements[0].start, 0, accuracy: 0.0001)
        XCTAssertEqual(part.placements[0].end, 1.5, accuracy: 0.0001)
        XCTAssertEqual(part.placements[0].entry, 1, accuracy: 0.0001)
    }

    func testTheSoundRampsAtEveryEdgeAndFadesWhereTheBarCutsIn() {
        let id = UUID()
        let pieces = [
            VideoOverlayClipLayout.Piece(effectID: id, start: 1, clipStart: 0, length: 1.5, holds: false),
            { var piece = VideoOverlayClipLayout.Piece(effectID: id, start: 2.5, clipStart: 0, length: 1, holds: false); piece.cutShort = true; return piece }(),
        ]
        let line = VideoOverlayClipMix.keyframes(pieces: pieces, levels: [id: 0.5])
        XCTAssertEqual(line.first, VideoMusicMix.Keyframe(time: 0, volume: 0), "silent before it plays")
        XCTAssertEqual(line[2].time, 1.02, accuracy: 0.0001, "20 ms in")
        XCTAssertEqual(line[2].volume, 0.5, accuracy: 0.0001)
        XCTAssertEqual(line[3].time, 2.48, accuracy: 0.0001, "20 ms out at the loop seam")
        XCTAssertEqual(line.last?.time ?? 0, 3.5, accuracy: 0.0001)
        XCTAssertEqual(line[line.count - 2].time, 3.5 - VideoOverlayClipMix.cutFade, accuracy: 0.0001, "a fade where the bar ends mid-clip")
        XCTAssertEqual(VideoOverlayClipMix.keyframes(pieces: pieces, levels: [id: 0]).count, 1, "sound off: silent throughout")
    }

    // MARK: Drafts

    func testDraftsKeepVideosApartSoOlderVersionsStillOpen() throws {
        var project = VideoDemoProject.make(sourceURL: URL(fileURLWithPath: "/tmp/rec.mp4"), duration: 5, sourceSize: size)
        var picture = VideoDemoOverlayEffect(kind: .image, time: 0, duration: 2)
        picture.image = VideoOverlayImage(path: "/logo.png", name: "logo.png", aspect: 1)
        var clip = VideoDemoOverlayEffect(kind: .video, time: 1, duration: 2)
        clip.image = VideoOverlayImage(path: "/clip.mp4", name: "clip.mp4", aspect: 16.0 / 9, loops: false, video: VideoOverlayVideo(duration: 1.5, hasSound: true, soundOn: false, volume: 0.4))
        project.overlayEffects = [picture, clip, VideoDemoOverlayEffect(kind: .text, time: 0)]
        let data = try JSONEncoder().encode(project)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let kinds = { (key: String) in ((json[key] as? [[String: Any]]) ?? []).compactMap { $0["kind"] as? String } }
        XCTAssertEqual(kinds("overlayEffects"), ["text"])
        XCTAssertEqual(kinds("imageOverlayEffects"), ["image"], "v0.35 reads this list all or nothing: no video in it")
        XCTAssertEqual(kinds("videoOverlayEffects"), ["video"])

        let reopened = try JSONDecoder().decode(VideoDemoProject.self, from: data)
        let restored = try XCTUnwrap(reopened.overlayEffects.first { $0.kind == .video })
        XCTAssertEqual(restored.image?.video, VideoOverlayVideo(duration: 1.5, hasSound: true, soundOn: false, volume: 0.4))
        XCTAssertEqual(restored.image?.loops, false)

        // A picture saved before videos existed has none.
        let old = #"{"path":"/logo.png","name":"logo.png","aspect":1,"opacity":1,"loops":true}"#
        XCTAssertNil(try JSONDecoder().decode(VideoOverlayImage.self, from: Data(old.utf8)).video)
    }

    // MARK: Export

    func testTheExportPlaysTheClipOnceThenHoldsItsLastFrame() async throws {
        let project = try await project(clip: try await trafficClip())
        let output = directory.appendingPathComponent("once.mp4")
        let warnings = try await VideoDemoExporter.export(project: project, destinationURL: output, settings: VideoInspection.mp4Settings())
        XCTAssertEqual(warnings, [])
        assertColor(try exportedColor(output, at: 0.3), (1, 0, 0), "red first")
        assertColor(try exportedColor(output, at: 0.75), (0, 1, 0), "then green")
        assertColor(try exportedColor(output, at: 1.25), (0, 0, 1), "then blue")
        assertColor(try exportedColor(output, at: 2.4), (0, 0, 1), "blue stays: played once")
        assertColor(VideoInspection.color(of: try VideoInspection.frame(of: output, at: 1.0), x: 0.1, y: 0.1), (1, 1, 1), "the recording around it")
    }

    func testLoopStartsTheClipOverSoundIncluded() async throws {
        let project = try await project(clip: try await trafficClip(), loops: true)
        let output = directory.appendingPathComponent("loop.mp4")
        try await VideoDemoExporter.export(project: project, destinationURL: output, settings: VideoInspection.mp4Settings())
        assertColor(try exportedColor(output, at: 1.8), (1, 0, 0), "lap two starts red")
        assertColor(try exportedColor(output, at: 2.3), (0, 1, 0), "then green again")
        let samples = try VideoInspection.audio(of: output)
        let first = VideoInspection.toneLevel(samples, frequency: 880, from: 0.1, to: 0.9)
        XCTAssertGreaterThan(first, 0.2, "its sound plays")
        XCTAssertLessThan(VideoInspection.toneLevel(samples, frequency: 880, from: 1.1, to: 1.4), first * 0.1, "the clip is silent after its first second")
        XCTAssertGreaterThan(VideoInspection.toneLevel(samples, frequency: 880, from: 1.6, to: 2.4), first * 0.8, "and sounds again on lap two")
    }

    func testTheClipsSoundFollowsItsVolumeAndSwitch() async throws {
        let full = try await project(clip: try await trafficClip())
        let half = try await project(clip: try await trafficClip("half.mp4"), volume: 0.5)
        let off = try await project(clip: try await trafficClip("off.mp4"), soundOn: false)
        var levels: [Double] = []
        for (index, project) in [full, half, off].enumerated() {
            let output = directory.appendingPathComponent("sound-\(index).mp4")
            try await VideoDemoExporter.export(project: project, destinationURL: output, settings: VideoInspection.mp4Settings())
            levels.append(VideoInspection.toneLevel(try VideoInspection.audio(of: output), frequency: 880, from: 0.1, to: 0.9))
        }
        XCTAssertGreaterThan(levels[0], 0.2)
        XCTAssertEqual(levels[1] / levels[0], 0.5, accuracy: 0.08, "half volume: about −6 dB")
        XCTAssertLessThan(levels[2], levels[0] * 0.02, "Play its sound off: silent")
    }

    // MARK: Shapes

    /// A clip whose left half is see-through (HEVC with alpha, or ProRes
    /// 4444) over a red right half.
    private func writeAlphaClip(_ url: URL, codec: AVVideoCodecType = .hevcWithAlpha, size: CGSize = CGSize(width: 320, height: 180), seconds: Double = 1) async throws {
        try? FileManager.default.removeItem(at: url)
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: codec,
            AVVideoWidthKey: Int(size.width),
            AVVideoHeightKey: Int(size.height),
        ])
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: Int(size.width),
            kCVPixelBufferHeightKey as String: Int(size.height),
        ])
        writer.add(input)
        XCTAssertTrue(writer.startWriting(), "\(writer.error.map(String.init(describing:)) ?? "")")
        writer.startSession(atSourceTime: .zero)
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        for frame in 0..<Int(seconds * 30) {
            while !input.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 2_000_000) }
            var buffer: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, try XCTUnwrap(adaptor.pixelBufferPool), &buffer)
            let pixels = try XCTUnwrap(buffer)
            CVBufferSetAttachment(pixels, kCVImageBufferCGColorSpaceKey, space, .shouldPropagate)
            CVPixelBufferLockBaseAddress(pixels, [])
            let context = try XCTUnwrap(CGContext(data: CVPixelBufferGetBaseAddress(pixels), width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(pixels), space: space, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue))
            context.clear(CGRect(origin: .zero, size: size))
            context.setFillColor(red.cgColor)
            context.fill(CGRect(x: size.width / 2, y: 0, width: size.width / 2, height: size.height))
            CVPixelBufferUnlockBaseAddress(pixels, [])
            adaptor.append(pixels, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: 30))
        }
        input.markAsFinished()
        await writer.finishWriting()
        XCTAssertEqual(writer.status, .completed, "\(writer.error.map(String.init(describing:)) ?? "")")
    }

    func testASeeThroughClipKeepsItsTransparency() async throws {
        for codec in [AVVideoCodecType.hevcWithAlpha, .proRes4444] {
            let clip = directory.appendingPathComponent("sticker-\(codec.rawValue).mov")
            try await writeAlphaClip(clip, codec: codec)
            var project = try await project(clip: clip, length: 2)
            project.overlayEffects[0].image?.video = VideoOverlayVideo(duration: 1, hasSound: false)
            let output = directory.appendingPathComponent("alpha-\(codec.rawValue).mp4")
            try await VideoDemoExporter.export(project: project, destinationURL: output, settings: VideoInspection.mp4Settings())
            let frame = try VideoInspection.frame(of: output, at: 0.5)
            // The overlay spans 0.3…0.7 across: its left half lets the recording through.
            assertColor(VideoInspection.color(of: frame, x: 0.4, y: 0.5), (1, 1, 1), "\(codec.rawValue): see-through half shows the recording")
            assertColor(VideoInspection.color(of: frame, x: 0.6, y: 0.5), (1, 0, 0), "\(codec.rawValue): solid half is red")
        }
    }

    func testARotatedClipIsShownUpright() async throws {
        // Stored landscape (red | blue), shown portrait like a phone clip.
        let clip = directory.appendingPathComponent("phone.mp4")
        try await VideoInspection.writeSplitVideo(to: clip, size: CGSize(width: 320, height: 180), left: red, right: blue, seconds: 1, transform: CGAffineTransform(rotationAngle: .pi / 2))
        let upright = try VideoInspection.frame(of: clip, at: 0.3)
        XCTAssertEqual(upright.width, 180)
        let top = VideoInspection.color(of: upright, x: 0.5, y: 0.25)
        let bottom = VideoInspection.color(of: upright, x: 0.5, y: 0.75)
        XCTAssertFalse(VideoInspection.isClose(top, bottom), "the clip's halves differ upright")

        var project = try await project(clip: clip, length: 2)
        project.overlayEffects[0].width = 0.2
        project.overlayEffects[0].image?.aspect = 180.0 / 320
        project.overlayEffects[0].image?.video = VideoOverlayVideo(duration: 1, hasSound: false)
        let output = directory.appendingPathComponent("upright.mp4")
        try await VideoDemoExporter.export(project: project, destinationURL: output, settings: VideoInspection.mp4Settings())
        let frame = try VideoInspection.frame(of: output, at: 0.5)
        // 128 × 227 px around the middle of 640 × 360.
        assertColor(VideoInspection.color(of: frame, x: 0.5, y: (180 - 56) / 360.0), (top.r, top.g, top.b), "its top as players show it")
        assertColor(VideoInspection.color(of: frame, x: 0.5, y: (180 + 56) / 360.0), (bottom.r, bottom.g, bottom.b), "its bottom as players show it")
    }

    func testARotatedRecordingWithAClipLooksAsItDidWithout() async throws {
        // A portrait phone recording (green | white stored sideways).
        let source = directory.appendingPathComponent("portrait.mp4")
        try await VideoInspection.writeSplitVideo(to: source, size: CGSize(width: 640, height: 360), left: green, right: .white, seconds: 2, transform: CGAffineTransform(rotationAngle: .pi / 2))
        let uprightSize = CGSize(width: 360, height: 640)
        let plain = VideoInspection.project(for: source, seconds: 2, size: uprightSize)
        var withClip = plain
        let stored = try VideoAssetStore.importFile(try await trafficClip())
        var effect = VideoDemoOverlayEffect(kind: .video, time: 0, duration: 2, x: 0.5, y: 0.5, width: 0.3, height: 0.1, text: "clip")
        effect.image = VideoOverlayImage(path: stored.path, name: "clip.mp4", aspect: 16.0 / 9, loops: false, video: VideoOverlayVideo(duration: 1.5, hasSound: true))
        withClip.overlayEffects = [effect]
        let without = directory.appendingPathComponent("without.mp4")
        let with = directory.appendingPathComponent("with.mp4")
        try await VideoDemoExporter.export(project: plain, destinationURL: without, settings: VideoInspection.mp4Settings())
        try await VideoDemoExporter.export(project: withClip, destinationURL: with, settings: VideoInspection.mp4Settings())
        let a = try VideoInspection.frame(of: without, at: 0.3)
        let b = try VideoInspection.frame(of: with, at: 0.3)
        XCTAssertEqual(a.width, b.width)
        XCTAssertEqual(a.height, b.height)
        let top = VideoInspection.color(of: a, x: 0.5, y: 0.1)
        let bottom = VideoInspection.color(of: a, x: 0.5, y: 0.9)
        XCTAssertFalse(VideoInspection.isClose(top, bottom), "the recording's halves differ upright")
        XCTAssertTrue(VideoInspection.isClose(VideoInspection.color(of: b, x: 0.5, y: 0.1), top), "top of the recording unchanged")
        XCTAssertTrue(VideoInspection.isClose(VideoInspection.color(of: b, x: 0.5, y: 0.9), bottom), "bottom of the recording unchanged")
        assertColor(VideoInspection.color(of: b, x: 0.5, y: 0.5), (1, 0, 0), "and the clip on top")
    }

    func testACameraAndAClipPlayTogether() async throws {
        let screen = directory.appendingPathComponent("screen.mp4")
        try await VideoInspection.writeColorVideo(to: screen, size: size, colors: [(.white, 3)])
        let cameraURL = directory.appendingPathComponent("camera.mp4")
        try await VideoInspection.writeColorVideo(to: cameraURL, size: CGSize(width: 320, height: 240), colors: [(NSColor(srgbRed: 1, green: 1, blue: 0, alpha: 1), 3)])
        let metadata = VideoDemoRecordingMetadata(
            videoURLPath: screen.path, createdAt: Date(), duration: 3, sourceWidth: Double(size.width), sourceHeight: Double(size.height),
            fps: 30, nativeCursorVisible: false, cursorSamples: [], clickEvents: [],
            webcam: VideoWebcamRecording(path: cameraURL.path, offset: 0, width: 320, height: 240)
        )
        var plain = VideoInspection.project(for: screen, seconds: 3, size: size)
        plain.apply(metadata: metadata)
        plain.cursor.visible = false
        plain.webcam.visible = true
        plain.webcam.anchor = .bottomRight
        plain.webcam.size = 0.3
        var withClip = plain
        let stored = try VideoAssetStore.importFile(try await trafficClip())
        var effect = VideoDemoOverlayEffect(kind: .video, time: 0, duration: 3, x: 0.3, y: 0.3, width: 0.3, height: 0.3, text: "clip")
        effect.image = VideoOverlayImage(path: stored.path, name: "clip.mp4", aspect: 16.0 / 9, loops: false, video: VideoOverlayVideo(duration: 1.5, hasSound: true))
        withClip.overlayEffects = [effect]
        let without = directory.appendingPathComponent("camera-only.mp4")
        let with = directory.appendingPathComponent("camera-clip.mp4")
        try await VideoDemoExporter.export(project: plain, recording: metadata, destinationURL: without, settings: VideoInspection.mp4Settings())
        try await VideoDemoExporter.export(project: withClip, recording: metadata, destinationURL: with, settings: VideoInspection.mp4Settings())
        let reference = try VideoInspection.frame(of: without, at: 0.3)
        // Somewhere in the lower right the camera's yellow shows.
        let candidates = [(0.85, 0.8), (0.8, 0.75), (0.9, 0.85), (0.75, 0.7), (0.85, 0.7)]
        let yellow = try XCTUnwrap(candidates.first { VideoInspection.isClose(VideoInspection.color(of: reference, x: $0.0, y: $0.1), (1, 1, 0), tolerance: 0.2) }, "the camera is on the video")
        let frame = try VideoInspection.frame(of: with, at: 0.3)
        assertColor(VideoInspection.color(of: frame, x: yellow.0, y: yellow.1), (1, 1, 0), "the camera still shows")
        assertColor(VideoInspection.color(of: frame, x: 0.3, y: 0.3), (1, 0, 0), "and the clip plays")
    }

    // MARK: Timing on the edit

    func testASpedUpOrCutRecordingDoesntChangeTheClip() async throws {
        var fast = try await project(clip: try await trafficClip())
        fast.timelineClips = [VideoDemoTimelineClip(sourceStart: 0, sourceEnd: 3, speed: 2)]
        let fastOutput = directory.appendingPathComponent("fast.mp4")
        try await VideoDemoExporter.export(project: fast, destinationURL: fastOutput, settings: VideoInspection.mp4Settings())
        assertColor(try exportedColor(fastOutput, at: 0.75), (0, 1, 0), "at 2× the clip still shows green at 0.75 s")
        assertColor(try exportedColor(fastOutput, at: 1.25), (0, 0, 1), "and blue at 1.25 s")
        let samples = try VideoInspection.audio(of: fastOutput)
        let tone = VideoInspection.toneLevel(samples, frequency: 880, from: 0.1, to: 0.9)
        XCTAssertGreaterThan(tone, 0.2, "its sound at its own pitch")
        XCTAssertLessThan(VideoInspection.toneLevel(samples, frequency: 880, from: 1.1, to: 1.4), tone * 0.1, "for its own second")

        // Half a second cut out under it: the clip plays straight on.
        var cut = try await project(clip: try await trafficClip("cut.mp4"))
        cut.timelineClips = [VideoDemoTimelineClip(sourceStart: 0, sourceEnd: 0.5), VideoDemoTimelineClip(sourceStart: 1, sourceEnd: 3)]
        let cutOutput = directory.appendingPathComponent("cut.mp4")
        try await VideoDemoExporter.export(project: cut, destinationURL: cutOutput, settings: VideoInspection.mp4Settings())
        assertColor(try exportedColor(cutOutput, at: 0.75), (0, 1, 0), "green right after the cut, not skipped ahead")
    }

    func testAPartExportedOnItsOwnPicksTheClipUpMidPlay() async throws {
        let project = try await project(clip: try await trafficClip())
        let output = directory.appendingPathComponent("part.mp4")
        try await VideoDemoExporter.export(project: project, destinationURL: output, settings: VideoInspection.mp4Settings(), range: .timeline(1.0...2.5))
        assertColor(try exportedColor(output, at: 0.25), (0, 0, 1), "1.25 s into the clip: blue, as the whole video shows it there")
    }

    func testAMissingClipIsLeftOutAndNamed() async throws {
        let project = try await project(clip: try await trafficClip())
        try FileManager.default.removeItem(atPath: try XCTUnwrap(project.overlayEffects.first?.image?.path))
        let output = directory.appendingPathComponent("missing.mp4")
        let warnings = try await VideoDemoExporter.export(project: project, destinationURL: output, settings: VideoInspection.mp4Settings())
        XCTAssertEqual(warnings.count, 1)
        XCTAssertTrue(warnings.first?.contains("clip.mp4") == true, "\(warnings)")
        assertColor(try exportedColor(output, at: 0.3), (1, 1, 1), "the video still exports, without it")
    }

    // MARK: Other outputs

    func testSeparateSoundFilesGIFsAndEvenLoudness() async throws {
        // A recording with a voice (440 Hz) under the clip's 880 Hz.
        let source = directory.appendingPathComponent("voice.mp4")
        try await VideoInspection.writeColorVideo(to: source, size: size, colors: [(.white, 3)], toneSeconds: 3, toneFrequency: 440)
        let metadata = VideoDemoRecordingMetadata(
            videoURLPath: source.path, createdAt: Date(), duration: 3, sourceWidth: Double(size.width), sourceHeight: Double(size.height),
            fps: 30, nativeCursorVisible: false, cursorSamples: [], clickEvents: [], audioTracks: [.microphone]
        )
        var project = VideoInspection.project(for: source, seconds: 3, size: size)
        project.apply(metadata: metadata)
        project.cursor.visible = false
        project.audio.enhanceVoice = false
        let stored = try VideoAssetStore.importFile(try await trafficClip())
        var effect = VideoDemoOverlayEffect(kind: .video, time: 0, duration: 3, x: 0.5, y: 0.5, width: 0.4, height: 0.4, text: "clip")
        effect.image = VideoOverlayImage(path: stored.path, name: "clip.mp4", aspect: 16.0 / 9, loops: false, video: VideoOverlayVideo(duration: 1.5, hasSound: true))
        project.overlayEffects = [effect]

        var settings = VideoInspection.mp4Settings()
        settings.separateSound = true
        let video = directory.appendingPathComponent("Lesson.mp4")
        try await VideoDemoExporter.export(project: project, recording: metadata, destinationURL: video, settings: settings)
        let mix = try VideoInspection.audio(of: video)
        XCTAssertGreaterThan(VideoInspection.toneLevel(mix, frequency: 880, from: 0.1, to: 0.9), 0.1, "the clip is in the video's mix")
        let voice = try VideoInspection.audio(of: VideoDemoExporter.separateSoundURL(.microphone, beside: video))
        let voiceTone = VideoInspection.toneLevel(voice, frequency: 440, from: 0.1, to: 0.9)
        XCTAssertGreaterThan(voiceTone, 0.1)
        XCTAssertLessThan(VideoInspection.toneLevel(voice, frequency: 880, from: 0.1, to: 0.9), voiceTone * 0.05, "the voice file is the voice alone")

        // Even out loudness measures the clip with the rest.
        project.audio.normalizeLoudness = true
        let even = directory.appendingPathComponent("even.mp4")
        try await VideoDemoExporter.export(project: project, recording: metadata, destinationURL: even, settings: VideoInspection.mp4Settings())
        XCTAssertGreaterThan(VideoInspection.toneLevel(try VideoInspection.audio(of: even), frequency: 880, from: 0.1, to: 0.9), 0.05)

        // A GIF shows the clip (no sound to carry).
        var gif = VideoExportSettings()
        gif.format = .gif
        gif.resolution = .p720
        gif.gifFPS = 10
        let gifURL = directory.appendingPathComponent("clip.gif")
        try await VideoDemoExporter.export(project: project, recording: metadata, destinationURL: gifURL, settings: gif)
        let gifSource = try XCTUnwrap(CGImageSourceCreateWithURL(gifURL as CFURL, nil))
        for (index, expected, name) in [(3, (1.0, 0.0, 0.0), "red at 0.3 s"), (8, (0.0, 1.0, 0.0), "green at 0.8 s"), (13, (0.0, 0.0, 1.0), "blue at 1.3 s")] {
            let frame = try XCTUnwrap(CGImageSourceCreateImageAtIndex(gifSource, index, nil))
            assertColor(VideoInspection.color(of: frame, x: 0.5, y: 0.5), expected, "GIF \(name)")
        }
    }

    /// The export lets go of clip frames as it draws them: a 20 s loop of a
    /// 1080p clip never piles up frames (the reader decodes only a little
    /// ahead).
    func testTheExportKeepsOnlyAFewClipFrames() async throws {
        let clipURL = directory.appendingPathComponent("big.mp4")
        try await VideoInspection.writeColorVideo(to: clipURL, size: CGSize(width: 1920, height: 1080), colors: [(red, 0.5), (green, 0.5)])
        let source = directory.appendingPathComponent("long.mp4")
        try await VideoInspection.writeColorVideo(to: source, size: size, colors: [(.white, 20)])
        let tracks = try await VideoSourceTracks.load(url: source)
        let loaded = await VideoOverlayClipFile.load(clipURL)
        let file = try XCTUnwrap(loaded)
        var effect = VideoDemoOverlayEffect(kind: .video, time: 0, duration: 20)
        effect.image = VideoOverlayImage(path: clipURL.path, name: "big.mp4", aspect: 16.0 / 9, loops: true, video: VideoOverlayVideo(duration: 1, hasSound: false))
        let segments = [VideoDemoTimelineSegment(clip: VideoDemoTimelineClip(sourceStart: 0, sourceEnd: 20), timelineStart: 0)]
        var extras = VideoEditExtras()
        extras.overlayClips = VideoOverlayClipsInput.make(effects: [effect], segments: segments, files: [clipURL.path: file])
        let edit = try VideoCompositionBuilder.build(source: tracks, segments: segments, audio: VideoAudioSettings(), extras: extras)
        let clips = VideoOverlayClipFrames(tracks: try XCTUnwrap(edit.overlayClips), maxSide: 1280, capacity: 48)
        let reader = try AVAssetReader(asset: edit.composition)
        let output = AVAssetReaderVideoCompositionOutput(videoTracks: VideoCameraComposition.sourceTracks(for: edit, clips: true), videoSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        output.videoComposition = VideoCameraComposition.videoComposition(for: edit, frameRate: 30, store: VideoCameraFrameStore(capacity: 4), clips: clips)
        reader.add(output)
        XCTAssertTrue(reader.startReading())
        var frames = 0
        var shown: [UUID: CIImage] = [:]
        var missing = 0
        while let sample = output.copyNextSampleBuffer() {
            let time = CMSampleBufferGetPresentationTimeStamp(sample).seconds
            let found = clips.pictures(at: time, tolerance: 0.02)
            if found[effect.id] == nil { missing += 1 }
            shown = clips.pictures(at: time, tolerance: 0.02, keeping: shown)
            clips.discard(before: time - 0.1)
            frames += 1
        }
        XCTAssertGreaterThan(frames, 550)
        XCTAssertEqual(missing, 0, "every frame had its clip frame")
        XCTAssertLessThan(clips.maxHeld, 16, "frames don't pile up")
    }

    // MARK: In the editor

    private typealias T = VideoEditorTestModel

    func testAddingAVideoPlaysItOnceInACornerWithItsSound() async throws {
        let model = try await T.make(in: directory, T.Options(seconds: 6))
        defer { model.stop() }
        let clip = try await trafficClip()
        XCTAssertTrue(VideoStageView.isMovie(clip))
        XCTAssertFalse(VideoStageView.isImage(clip))
        let id = try await XCTUnwrapAsync(await model.addVideoOverlay(from: clip, at: 1))
        let effect = try XCTUnwrap(model.project.overlayEffects.first { $0.id == id })
        XCTAssertEqual(effect.kind, .video)
        XCTAssertEqual(effect.duration, 1.5, accuracy: 0.05, "one play")
        XCTAssertEqual(effect.image?.loops, false, "plays once")
        XCTAssertEqual(effect.image?.video?.hasSound, true)
        XCTAssertEqual(effect.image?.video?.soundOn, true)
        XCTAssertEqual(effect.width, 0.28, accuracy: 0.001, "a small clip goes to a corner")
        XCTAssertGreaterThan(effect.x, 0.5)
        XCTAssertGreaterThan(effect.y, 0.5)
        XCTAssertEqual(model.selection, .overlay(id))
        XCTAssertEqual(model.playback.edit?.overlayClips?.lanes.count, 1, "the player has it")
        XCTAssertNotNil(model.playback.edit?.overlayClips?.lanes.first?.audio, "with its sound")
        XCTAssertEqual(model.undoLabel, "Add Video")

        model.undo()
        XCTAssertNil(model.playback.edit?.overlayClips, "undo takes it out of the player")
        model.redo()
        XCTAssertEqual(model.playback.edit?.overlayClips?.lanes.count, 1, "redo puts it back")

        let dropped = try await XCTUnwrapAsync(await model.addVideoOverlay(from: clip, at: 3, center: CGPoint(x: 0.25, y: 0.7)))
        let landed = try XCTUnwrap(model.project.overlayEffects.first { $0.id == dropped })
        XCTAssertEqual(landed.x, 0.25, accuracy: 0.001, "dropped: where it landed")
        XCTAssertEqual(landed.y, 0.7, accuracy: 0.001)

        let text = directory.appendingPathComponent("notes.mov")
        try Data("not a video".utf8).write(to: text)
        let refused = await model.addVideoOverlay(from: text)
        XCTAssertNil(refused)
        XCTAssertEqual(model.notice?.message, L("Couldn't open that video"))
    }

    /// A draft with a clip, opened: the clip is in the player from the
    /// first moment, so a still taken right away (snapshots, the AI
    /// connector's previews) shows it.
    func testAnOpenedDraftHasItsClipRightAway() async throws {
        var project = try await project(clip: try await trafficClip(), start: 1, length: 3, loops: true)
        let source = project.sourceURL
        project.overlayEffects[0].width = 0.5
        XCTAssertTrue(VideoDemoDraftStore.save(project, for: source))
        defer { VideoDemoDraftStore.delete(for: source) }
        let model = VideoEditorModel(videoURL: source)
        await model.load()
        defer { model.stop() }
        XCTAssertTrue(model.isReady)
        XCTAssertEqual(model.playback.edit?.overlayClips?.lanes.count, 1, "in the first player build")
        let size = CGSize(width: 320, height: 180)
        for (time, expected, name) in [(1.75, (0.0, 1.0, 0.0), "green"), (2.75, (1.0, 0.0, 0.0), "red on lap two")] {
            let still = try XCTUnwrap(model.previewRenderer.still(size: size, at: time)?.cgImage(forProposedRect: nil, context: nil, hints: nil))
            assertColor(VideoInspection.color(of: still, x: 0.5, y: 0.5), expected, "still at \(time)s: \(name)")
        }
        // Worked out from the draft alone, before any player has it.
        let effect = try XCTUnwrap(model.project.overlayEffects.first)
        XCTAssertEqual(VideoOverlayClipStill.clipTime(of: effect, at: 1.75, segments: model.segments) ?? -1, 0.75, accuracy: 0.01)
        XCTAssertEqual(VideoOverlayClipStill.clipTime(of: effect, at: 2.75, segments: model.segments) ?? -1, 0.25, accuracy: 0.01, "looped")
        XCTAssertNil(VideoOverlayClipStill.clipTime(of: effect, at: 0.5, segments: model.segments), "not on screen yet")
    }

    func testSoundAndPlaceChangesDontRebuildThePlayerButMovingItsBarDoes() async throws {
        let model = try await T.make(in: directory, T.Options(seconds: 6))
        defer { model.stop() }
        let id = try await XCTUnwrapAsync(await model.addVideoOverlay(from: try await trafficClip(), at: 1))
        let rebuilds = model.playback.itemRebuilds
        model.setClipVolume(id, 0.5)
        model.endGesture()
        model.setClipSound(id, on: false)
        model.setClipSound(id, on: true)
        model.setImageOpacity(id, 0.6)
        model.setImageWidth(id, 0.4)
        model.placeImage(id, .topLeft)
        XCTAssertEqual(model.playback.itemRebuilds, rebuilds, "sound, size and place swap the mix or redraw only")
        let lane = try XCTUnwrap(model.playback.edit?.overlayClips?.lanes.first?.audio)
        let params = try XCTUnwrap(model.playback.player.currentItem?.audioMix?.inputParameters.first { $0.trackID == lane.trackID })
        var start: Float = 0, end: Float = 0
        var range = CMTimeRange()
        XCTAssertTrue(params.getVolumeRamp(for: CMTime(seconds: 1.75, preferredTimescale: 600), startVolume: &start, endVolume: &end, timeRange: &range))
        XCTAssertEqual(start, 0.5, accuracy: 0.01, "half volume in the player's mix")

        // Dragging its bar: one rebuild once it's let go.
        for step in 1...5 {
            model.setOverlayWindow(id, start: 1 + Double(step) * 0.1, end: 2.5 + Double(step) * 0.1, coalesce: "overlay-\(id)")
        }
        XCTAssertEqual(model.playback.itemRebuilds, rebuilds, "not on every step")
        model.finishOverlayDrag()
        XCTAssertEqual(model.playback.itemRebuilds, rebuilds + 1)
        let start2 = try XCTUnwrap(model.playback.edit?.overlayClips?.lanes.first?.shown.first?.start)
        XCTAssertEqual(start2, 1.5, accuracy: 0.05, "the player plays it where the bar is now")
    }

    func testThePreviewShowsTheClipAsTheExportDoes() async throws {
        let model = try await T.make(in: directory, T.Options(seconds: 6))
        defer { model.stop() }
        let id = try await XCTUnwrapAsync(await model.addVideoOverlay(from: try await trafficClip(), at: 1))
        for (time, expected, name) in [(1.3, (1.0, 0.0, 0.0), "red"), (1.75, (0.0, 1.0, 0.0), "green"), (2.25, (0.0, 0.0, 1.0), "blue"), (3.5, (0.0, 0.0, 1.0), "blue held")] {
            model.seek(to: time)
            var picture: CIImage?
            for _ in 0..<60 {
                try await Task.sleep(nanoseconds: 50_000_000)
                if let frame = model.playback.frame(forHostTime: CACurrentMediaTime()), abs(frame.time - time) < 0.05 {
                    picture = model.playback.overlayClipPictures(at: frame.time)[id]
                    if picture != nil { break }
                }
            }
            if time > 2.6 {
                XCTAssertNil(picture, "after its bar ends nothing is drawn at \(time)s")
                continue
            }
            let frame = try XCTUnwrap(picture, "a clip frame arrives with the recording's at \(time)s")
            assertColor(VideoInspection.color(of: frame, size: frame.extent.size, x: 0.5, y: 0.5), expected, "preview \(name) at \(time)s")
        }
        // A still decoded on its own (snapshots) shows it too.
        let still = try XCTUnwrap(model.previewRenderer.still(size: CGSize(width: 320, height: 200), at: 1.75)?.cgImage(forProposedRect: nil, context: nil, hints: nil))
        let effect = try XCTUnwrap(model.project.overlayEffects.first { $0.id == id })
        let canvas = model.project.canvasSize()
        let rect = effect.imageRect(in: canvas)
        assertColor(VideoInspection.color(of: still, x: Double(rect.midX / canvas.width), y: 1 - Double(rect.midY / canvas.height)), (0, 1, 0), "still at 1.75 s")
    }

    func testThePreviewHearsWhatTheExportWrites() async throws {
        let model = try await T.make(in: directory, T.Options(seconds: 6))
        defer { model.stop() }
        let id = try await XCTUnwrapAsync(await model.addVideoOverlay(from: try await trafficClip(), at: 1))
        model.setClipVolume(id, 0.5)
        let edit = try XCTUnwrap(model.playback.edit)
        let mix = try XCTUnwrap(model.playback.player.currentItem?.audioMix)
        let preview = try readLeft(edit.composition, tracks: edit.mixedAudioTracks, mix: mix)
        let output = directory.appendingPathComponent("parity.mp4")
        var project = model.project
        project.audio.normalizeLoudness = false
        try await VideoDemoExporter.export(project: project, destinationURL: output, settings: VideoInspection.mp4Settings())
        let file = AVURLAsset(url: output)
        let exported = try readLeft(file, tracks: try await file.loadTracks(withMediaType: .audio), mix: nil)
        for (from, to) in [(1.1, 1.9), (2.1, 2.4), (2.7, 3.5)] {
            let a = VideoInspection.toneLevel(preview, frequency: 880, from: from, to: to)
            let b = VideoInspection.toneLevel(exported, frequency: 880, from: from, to: to)
            XCTAssertEqual(a, b, accuracy: max(0.02, b * 0.15), "880 Hz \(from)–\(to) s: preview \(a), export \(b)")
        }
        XCTAssertGreaterThan(VideoInspection.toneLevel(preview, frequency: 880, from: 1.1, to: 1.9), 0.08, "heard at half volume")
    }

    // MARK: As drawn

    /// The video panel with a clip selected, in every language
    /// (TMPDIR/shotnix-clip-snapshots): its length, Loop, and its sound —
    /// and the line that says a clip has none.
    func testTheVideoPanelInEveryLanguage() async throws {
        try TestOptIn.pictures()
        let model = try await T.make(in: directory, T.Options(seconds: 8))
        let id = try await XCTUnwrapAsync(await model.addVideoOverlay(from: try await trafficClip(), at: 1))
        let silentURL = directory.appendingPathComponent("silent.mp4")
        try await VideoInspection.writeColorVideo(to: silentURL, size: CGSize(width: 320, height: 180), colors: [(red, 0.5)])
        let silent = try await XCTUnwrapAsync(await model.addVideoOverlay(from: silentURL, at: 4))
        let panelSize = CGSize(width: 318, height: 860)
        let host = NSHostingView(rootView: VideoInspectorView(model: model).frame(width: panelSize.width, height: panelSize.height).environment(\.colorScheme, TestAppearance.colorScheme))
        host.frame = NSRect(origin: .zero, size: panelSize)
        let window = NSWindow(contentRect: NSRect(origin: NSPoint(x: -9000, y: -9000), size: panelSize), styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = TestAppearance.appearance
        window.contentView = host
        window.orderFrontRegardless()
        defer { window.orderOut(nil); L10n.use(nil); model.stop() }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("shotnix-clip-snapshots", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for language in ["en"] + L10n.translations {
            L10n.use(language == "en" ? nil : language)
            for (name, selected) in [("sound", id), ("silent", silent)] {
                model.selection = .overlay(selected)
                model.objectWillChange.send()
                await T.settle(0.25)
                let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                host.cacheDisplay(in: host.bounds, to: rep)
                try XCTUnwrap(rep.representation(using: .png, properties: [:])).write(to: folder.appendingPathComponent("clip-panel-\(name)-\(language).png"))
            }
        }
    }

    /// The left channel of `tracks` mixed by `mix` to stereo 48 kHz floats
    /// (the export writes stereo; read both sides the same way).
    private func readLeft(_ asset: AVAsset, tracks: [AVAssetTrack], mix: AVAudioMix?) throws -> [Float] {
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderAudioMixOutput(audioTracks: tracks, audioSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 2,
            AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false,
        ])
        output.audioMix = mix
        reader.add(output)
        XCTAssertTrue(reader.startReading())
        var samples: [Float] = []
        while let sample = output.copyNextSampleBuffer(), let block = CMSampleBufferGetDataBuffer(sample) {
            var chunk = [Float](repeating: 0, count: CMBlockBufferGetDataLength(block) / 4)
            _ = chunk.withUnsafeMutableBytes { CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: $0.count, destination: $0.baseAddress!) }
            samples += chunk
        }
        return stride(from: 0, to: samples.count, by: 2).map { samples[$0] }
    }

    private func XCTUnwrapAsync<V>(_ value: V?, file: StaticString = #filePath, line: UInt = #line) async throws -> V {
        try XCTUnwrap(value, file: file, line: line)
    }
}

