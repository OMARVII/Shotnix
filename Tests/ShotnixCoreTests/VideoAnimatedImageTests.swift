import AppKit
import CoreImage
import ImageIO
import SwiftUI
import UniformTypeIdentifiers
import XCTest
@testable import ShotnixCore

/// GIFs on the video (#44): each frame for as long as the file says, around
/// and around or once, at the finished video's speed, the same in the
/// preview and the export, with their transparency.
@MainActor
final class VideoAnimatedImageTests: XCTestCase {
    override class func setUp() {
        super.setUp()
        VideoTestStorage.isolate()
    }

    private var directory: URL!
    private let size = CGSize(width: 640, height: 360)
    private typealias T = VideoEditorTestModel

    override func setUp() async throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("shotnix-gif-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        VideoDemoDraftStore.delete(for: directory.appendingPathComponent("rec.mp4"))
        try? FileManager.default.removeItem(at: directory)
    }

    // MARK: Support

    /// A GIF of solid frames (`nil` color: a transparent left half over red).
    private func writeGIF(_ name: String, frames: [(NSColor?, Double)], loopCount: Int?, pixelSize: CGSize = CGSize(width: 120, height: 80)) throws -> URL {
        let url = directory.appendingPathComponent(name)
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, UTType.gif.identifier as CFString, frames.count, nil))
        if let loopCount {
            CGImageDestinationSetProperties(destination, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: loopCount]] as CFDictionary)
        }
        for (color, delay) in frames {
            let context = try XCTUnwrap(CGContext(data: nil, width: Int(pixelSize.width), height: Int(pixelSize.height), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            if let color {
                context.setFillColor(color.usingColorSpace(.sRGB)!.cgColor)
                context.fill(CGRect(origin: .zero, size: pixelSize))
            } else {
                context.clear(CGRect(origin: .zero, size: pixelSize))
                context.setFillColor(NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1).cgColor)
                context.fill(CGRect(x: pixelSize.width / 2, y: 0, width: pixelSize.width / 2, height: pixelSize.height))
            }
            let frameProperties = [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: delay, kCGImagePropertyGIFUnclampedDelayTime: delay]] as CFDictionary
            CGImageDestinationAddImage(destination, try XCTUnwrap(context.makeImage()), frameProperties)
        }
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return url
    }

    private let red = NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)
    private let green = NSColor(srgbRed: 0, green: 1, blue: 0, alpha: 1)
    private let blue = NSColor(srgbRed: 0, green: 0, blue: 1, alpha: 1)

    /// Red, green, blue: 0.4 s each, around and around.
    private func trafficGIF(loopCount: Int? = 0) throws -> URL {
        try writeGIF("rgb-\(UUID().uuidString).gif", frames: [(red, 0.4), (green, 0.4), (blue, 0.4)], loopCount: loopCount)
    }

    private func project(gif: URL, seconds: Double = 3, loops: Bool = true) async throws -> VideoDemoProject {
        let source = directory.appendingPathComponent("white.mp4")
        if !FileManager.default.fileExists(atPath: source.path) {
            try await VideoInspection.writeColorVideo(to: source, size: size, colors: [(.white, seconds)])
        }
        let stored = try VideoAssetStore.importFile(gif)
        var project = VideoInspection.project(for: source, seconds: seconds, size: size)
        var effect = VideoDemoOverlayEffect(kind: .image, time: 0, duration: seconds, x: 0.5, y: 0.5, width: 0.4, height: 0.4, text: "gif")
        effect.image = VideoOverlayImage(path: stored.path, name: "rgb.gif", aspect: 1.5, loops: loops)
        project.overlayEffects = [effect]
        return project
    }

    private func preview(_ project: VideoDemoProject, at time: Double, seconds: Double = 3) -> (r: Double, g: Double, b: Double) {
        let plan = VideoDemoExporter.makePlan(project: project, sourceDuration: seconds, recording: nil)
        let still = VideoFrameRenderer().render(source: CIImage(color: .white).cropped(to: CGRect(origin: .zero, size: size)), timelineTime: time, plan: plan, outputSize: size)
        return VideoInspection.color(of: still, size: size, x: 0.5, y: 0.5)
    }

    // MARK: Timing

    func testEachFrameShowsAsLongAsTheFileSays() throws {
        let url = try writeGIF("timing.gif", frames: [(red, 0.1), (green, 0.2), (blue, 0.3)], loopCount: 0)
        let animation = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil).flatMap(VideoAnimation.read))
        XCTAssertEqual(animation.frameCount, 3)
        XCTAssertEqual(animation.duration, 0.6, accuracy: 0.001)
        XCTAssertFalse(animation.playsOnceByDefault, "loop count 0: forever")
        XCTAssertEqual(animation.frameIndex(at: 0.05, loops: true), 0)
        XCTAssertEqual(animation.frameIndex(at: 0.15, loops: true), 1)
        XCTAssertEqual(animation.frameIndex(at: 0.45, loops: true), 2)
        XCTAssertEqual(animation.frameIndex(at: 0.65, loops: true), 0, "around again")
        XCTAssertEqual(animation.frameIndex(at: 0.95, loops: true), 2)
        XCTAssertEqual(animation.frameIndex(at: 0.65, loops: false), 2, "played once: the last frame stays")
        XCTAssertEqual(animation.frameIndex(at: 30, loops: false), 2)
        XCTAssertEqual(animation.frameIndex(at: -1, loops: true), 0)
    }

    func testFramesAskingForAlmostNoTimeShowForATenth() throws {
        let url = try writeGIF("fast.gif", frames: [(red, 0), (green, 0.01), (blue, 0.05)], loopCount: 0)
        let animation = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil).flatMap(VideoAnimation.read))
        XCTAssertEqual(animation.delays[0], 0.1, accuracy: 0.001, "as browsers show them")
        XCTAssertEqual(animation.delays[1], 0.1, accuracy: 0.001)
        XCTAssertEqual(animation.delays[2], 0.05, accuracy: 0.001)
    }

    func testTheFileSaysWhetherItPlaysOnce() throws {
        let once = try writeGIF("once.gif", frames: [(red, 0.2), (green, 0.2)], loopCount: 1)
        XCTAssertEqual(CGImageSourceCreateWithURL(once as CFURL, nil).flatMap(VideoAnimation.read)?.playsOnceByDefault, true)
        let still = directory.appendingPathComponent("still.png")
        try VideoInspection.writePNG(to: still, size: CGSize(width: 40, height: 40), color: .red)
        XCTAssertNil(CGImageSourceCreateWithURL(still as CFURL, nil).flatMap(VideoAnimation.read), "a still picture isn't animated")
        XCTAssertNil(VideoImageOverlayRenderer.animation(path: still.path))
        XCTAssertNotNil(VideoImageOverlayRenderer.picture(path: still.path, elapsed: 3, loops: true), "and draws as before")
    }

    // MARK: On the video

    func testAGIFPlaysTheSameInThePreviewAndTheExport() async throws {
        let project = try await project(gif: try trafficGIF())
        let output = directory.appendingPathComponent("gif.mp4")
        try await VideoDemoExporter.export(project: project, destinationURL: output, settings: VideoInspection.mp4Settings())
        // Red until 0.4 s, green until 0.8 s, blue until 1.2 s, then red again.
        for (time, expected, name) in [(0.6, (0.0, 1.0, 0.0), "green"), (1.0, (0.0, 0.0, 1.0), "blue"), (1.4, (1.0, 0.0, 0.0), "red again")] {
            let exported = VideoInspection.color(of: try VideoInspection.frame(of: output, at: time), x: 0.5, y: 0.5)
            XCTAssertTrue(VideoInspection.isClose(exported, expected, tolerance: 0.15), "export at \(time)s: \(name), got \(exported)")
            let drawn = preview(project, at: time)
            XCTAssertTrue(VideoInspection.isClose(drawn, exported, tolerance: 0.1), "preview \(drawn) matches export \(exported) at \(time)s")
        }
    }

    func testASpedUpClipDoesntSpeedTheGIFUp() async throws {
        var project = try await project(gif: try trafficGIF())
        project.timelineClips[0].speed = 2
        // 0.6 s into the finished video: green, as at normal speed (by the
        // recording's clock it would be 1.2 s in: red).
        let drawn = preview(project, at: 0.6)
        XCTAssertTrue(VideoInspection.isClose(drawn, (0, 1, 0), tolerance: 0.12), "the GIF keeps its own speed: \(drawn)")
    }

    func testPlayedOnceItStaysOnItsLastFrame() async throws {
        let project = try await project(gif: try trafficGIF(), loops: false)
        let drawn = preview(project, at: 2.0)
        XCTAssertTrue(VideoInspection.isClose(drawn, (0, 0, 1), tolerance: 0.12), "blue, the last frame: \(drawn)")
    }

    func testTransparentPartsShowTheVideo() async throws {
        let gif = try writeGIF("half.gif", frames: [(nil, 0.3), (nil, 0.3)], loopCount: 0)
        let project = try await project(gif: gif)
        let plan = VideoDemoExporter.makePlan(project: project, sourceDuration: 3, recording: nil)
        let still = VideoFrameRenderer().render(source: CIImage(color: .white).cropped(to: CGRect(origin: .zero, size: size)), timelineTime: 1.0, plan: plan, outputSize: size)
        // The GIF spans 0.3 to 0.7 of the width: its left half is clear.
        let clear = VideoInspection.color(of: still, size: size, x: 0.4, y: 0.5)
        let solid = VideoInspection.color(of: still, size: size, x: 0.6, y: 0.5)
        XCTAssertTrue(VideoInspection.isClose(clear, (1, 1, 1), tolerance: 0.08), "the video shows through: \(clear)")
        XCTAssertTrue(VideoInspection.isClose(solid, (1, 0, 0), tolerance: 0.12), "the GIF's own pixels: \(solid)")
    }

    // MARK: Drafts

    func testOlderDraftsLoopAndTheChoiceIsKept() throws {
        let old = #"{"path":"/x/a.gif","name":"a.gif","aspect":1.5,"opacity":1}"#
        let decoded = try JSONDecoder().decode(VideoOverlayImage.self, from: Data(old.utf8))
        XCTAssertTrue(decoded.loops, "drafts from before GIFs loop, as a GIF does")
        var once = decoded
        once.loops = false
        let again = try JSONDecoder().decode(VideoOverlayImage.self, from: JSONEncoder().encode(once))
        XCTAssertFalse(again.loops)
    }

    // MARK: Adding

    func testAddingAGIFUsesItsOwnDefaults() async throws {
        let model = try await T.make(in: directory, T.Options(seconds: 8))
        let looping = try XCTUnwrap(model.addImageOverlay(from: try trafficGIF(loopCount: 0), at: 0))
        let loopEffect = try XCTUnwrap(model.project.overlayEffects.first { $0.id == looping })
        XCTAssertEqual(loopEffect.image?.loops, true)
        XCTAssertEqual(loopEffect.duration, 5, accuracy: 0.05, "shown 5 s, like a picture")
        XCTAssertEqual(loopEffect.width, 0.28, accuracy: 0.001, "a small GIF is a sticker: bigger than a logo")
        XCTAssertGreaterThan(loopEffect.x, 0.5, "in the bottom-right corner")
        XCTAssertGreaterThan(loopEffect.y, 0.5)

        let once = try XCTUnwrap(model.addImageOverlay(from: try trafficGIF(loopCount: 1), at: 2))
        let onceEffect = try XCTUnwrap(model.project.overlayEffects.first { $0.id == once })
        XCTAssertEqual(onceEffect.image?.loops, false, "the file plays once")
        XCTAssertEqual(onceEffect.duration, 1.2, accuracy: 0.05, "shown for as long as it plays")

        model.setImageLoops(once, true)
        XCTAssertEqual(model.project.overlayEffects.first { $0.id == once }?.image?.loops, true)
        model.undo()
        XCTAssertEqual(model.project.overlayEffects.first { $0.id == once }?.image?.loops, false, "one undo step")
        model.stop()
    }

    func testADroppedImageLandsWhereItWasDropped() async throws {
        let model = try await T.make(in: directory, T.Options(seconds: 8))
        let id = try XCTUnwrap(model.addImageOverlay(from: try trafficGIF(), center: CGPoint(x: 0.25, y: 0.7)))
        let effect = try XCTUnwrap(model.project.overlayEffects.first { $0.id == id })
        XCTAssertEqual(effect.x, 0.25, accuracy: 0.001)
        XCTAssertEqual(effect.y, 0.7, accuracy: 0.001)
        let still = directory.appendingPathComponent("logo.png")
        try VideoInspection.writePNG(to: still, size: CGSize(width: 40, height: 40), color: .red)
        XCTAssertTrue(VideoStageView.isImage(try trafficGIF()))
        XCTAssertTrue(VideoStageView.isImage(still))
        let video = directory.appendingPathComponent("clip.mp4")
        try await VideoInspection.writeColorVideo(to: video, size: CGSize(width: 64, height: 36), colors: [(.white, 0.5)])
        XCTAssertFalse(VideoStageView.isImage(video), "a video isn't a picture: it comes in as a clip")
        XCTAssertTrue(VideoStageView.isMovie(video))
        XCTAssertFalse(VideoStageView.isMovie(still))
        model.stop()
    }

    // MARK: As drawn

    /// The image panel with a GIF selected, in every language
    /// (TMPDIR/shotnix-gif-snapshots): how long one play takes, and Loop.
    func testTheGIFPanelInEveryLanguage() async throws {
        let model = try await T.make(in: directory, T.Options(seconds: 8))
        let id = try XCTUnwrap(model.addImageOverlay(from: try trafficGIF(loopCount: 1), at: 1))
        model.selection = .overlay(id)
        let panelSize = CGSize(width: 318, height: 760)
        let host = NSHostingView(rootView: VideoInspectorView(model: model).frame(width: panelSize.width, height: panelSize.height).environment(\.colorScheme, TestAppearance.colorScheme))
        host.frame = NSRect(origin: .zero, size: panelSize)
        let window = NSWindow(contentRect: NSRect(origin: NSPoint(x: -9000, y: -9000), size: panelSize), styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = TestAppearance.appearance
        window.contentView = host
        window.orderFrontRegardless()
        defer { window.orderOut(nil); L10n.use(nil); model.stop() }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("shotnix-gif-snapshots", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for language in ["en"] + L10n.translations {
            L10n.use(language == "en" ? nil : language)
            model.objectWillChange.send()
            await T.settle(0.25)
            let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: rep)
            try XCTUnwrap(rep.representation(using: .png, properties: [:])).write(to: folder.appendingPathComponent("gif-panel-\(language).png"))
        }
    }

}
