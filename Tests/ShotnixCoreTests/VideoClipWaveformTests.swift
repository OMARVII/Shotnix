import AppKit
import SwiftUI
import XCTest
@testable import ShotnixCore

/// The sound drawn on a timeline clip has to be readable whatever the
/// recording looks like: over a white page as well as a dark one.
@MainActor
final class VideoClipWaveformTests: XCTestCase {
    private let size = CGSize(width: 600, height: VideoTimelineMetrics.clipTrackHeight)

    /// Loud for the first half, silent for the second.
    private func clip(over color: NSColor, waveform: Bool = true) throws -> NSBitmapImageRep {
        let picture = NSImage(size: NSSize(width: 160, height: 90), flipped: false) { rect in
            color.setFill()
            rect.fill()
            return true
        }
        let segment = VideoDemoTimelineSegment(clip: VideoDemoTimelineClip(sourceStart: 0, sourceEnd: 10), timelineStart: 0)
        let view = VideoClipFilmstrip(
            segment: segment,
            width: size.width,
            height: size.height,
            thumbnails: [VideoTimelineThumbnail(time: 5, image: picture)],
            waveform: waveform ? VideoWaveform(peaks: [Float](repeating: 1, count: 250) + [Float](repeating: 0, count: 250)) : nil,
            sourceAspect: 16 / 9
        )
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        return NSBitmapImageRep(cgImage: try XCTUnwrap(renderer.cgImage))
    }

    /// Brightness of every point across the middle of the sound strip.
    private func levels(_ picture: NSBitmapImageRep, from: CGFloat, to: CGFloat, atHeight fraction: CGFloat) throws -> [CGFloat] {
        let scale = CGFloat(picture.pixelsWide) / size.width
        let y = Int(size.height * fraction * scale)
        return try stride(from: from, to: to, by: 0.5).map { x in
            let color = try XCTUnwrap(picture.colorAt(x: Int(x * scale), y: y)?.usingColorSpace(.sRGB))
            return (color.redComponent + color.greenComponent + color.blueComponent) / 3
        }
    }

    func testTheSoundStandsOutOverLightAndDarkRecordings() throws {
        for color in [NSColor.white, .black, NSColor(white: 0.5, alpha: 1)] {
            let picture = try clip(over: color)
            let loud = try levels(picture, from: 40, to: 260, atHeight: 0.8)
            XCTAssertGreaterThan(try XCTUnwrap(loud.max()) - XCTUnwrap(loud.min()), 0.5, "bars against what's behind them, over \(color)")
            let silent = try levels(picture, from: 340, to: 560, atHeight: 0.8)
            // The seams between the thumbnails show a little through the strip.
            XCTAssertLessThan(try XCTUnwrap(silent.max()) - XCTUnwrap(silent.min()), 0.1, "nothing where nothing sounds, over \(color)")
        }
    }

    func testTheRecordingStillShowsAboveTheSoundAndWithoutAny() throws {
        let top = try levels(try clip(over: .white), from: 40, to: 560, atHeight: 0.25)
        XCTAssertGreaterThan(top.sorted()[top.count / 2], 0.95)
        let mute = try levels(try clip(over: .white, waveform: false), from: 40, to: 560, atHeight: 0.8)
        XCTAssertGreaterThan(mute.sorted()[mute.count / 2], 0.95, "no strip on a recording without sound")
    }
}
