import AppKit
import ScreenCaptureKit
import XCTest
@testable import ShotnixCore

/// The menu bar on this Mac, captured with the filter a recording builds
/// when "Hide menu bar icons" is on. Skipped where nothing can be told
/// (no permission, the menu bar hidden, the screen locked).
@MainActor
final class RecordingMenuBarLiveTests: XCTestCase {

    /// Points along the strip's rows that stand out from their neighbour:
    /// text and icons. Zero for a plain stretch of wallpaper.
    private func detail(in image: CGImage, from start: Double, to end: Double) -> Int {
        let width = image.width, height = image.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        guard let context = CGContext(data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return 0 }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        var count = 0
        for y in 3..<max(3, height - 3) {
            var previous = -1
            for x in Int(Double(width) * start)..<Int(Double(width) * end) {
                let offset = (y * width + x) * 4
                let luminance = (Int(pixels[offset]) * 3 + Int(pixels[offset + 1]) * 6 + Int(pixels[offset + 2])) / 10
                if previous >= 0, abs(luminance - previous) > 40 { count += 1 }
                previous = luminance
            }
        }
        return count
    }

    func testHidingTheIconsLeavesThemOutOfTheVideoOnThisMac() async throws {
        _ = NSApplication.shared
        if let session = CGSessionCopyCurrentDictionary() as? [String: Any], session["CGSSessionScreenIsLocked"] as? Bool == true {
            throw XCTSkip("the screen is locked")
        }
        let content: SCShareableContent
        do {
            content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        } catch {
            throw XCTSkip("no screen recording permission: \(error.localizedDescription)")
        }
        let display = try XCTUnwrap(content.displays.first { $0.displayID == CGMainDisplayID() } ?? content.displays.first)
        let look = RecordingMenuBar.look(controlCenter: RecordingMenuBar.controlCenterProcessID())
        let itemsAreWindows = RecordingMenuBar.itemsAreWindows(look.controlCenter)
        let menuBar = RecordingMenuBar.filter(
            for: .withoutIcons,
            phase: .steady,
            canLeaveOutControlCenter: RecordingCaptureFilter.controlCenter(in: content) != nil,
            onScreen: Set(look.controlCenter.map(\.id)),
            recorderItems: [],
            dots: look.dots,
            itemsAreWindows: itemsAreWindows
        )
        let hidden = RecordingCaptureFilter.displayFilter(display: display, content: content, ownApplication: nil, menuBar: menuBar)
        let shown = RecordingCaptureFilter.displayFilter(display: display, content: content, ownApplication: nil)
        if #available(macOS 14.2, *) {
            XCTAssertEqual(hidden.includeMenuBar, itemsAreWindows, "the whole bar goes only where its icons are drawn into it")
            XCTAssertTrue(shown.includeMenuBar)
        }

        // The right half of the bar: icons, clock.
        let configuration = SCStreamConfiguration()
        configuration.sourceRect = CGRect(x: Double(display.width) / 2, y: 0, width: Double(display.width) / 2, height: 24)
        configuration.width = display.width / 2
        configuration.height = 24
        configuration.showsCursor = false
        let before = try await SCScreenshotManager.captureImage(contentFilter: shown, configuration: configuration)
        let shownDetail = detail(in: before, from: 0.4, to: 1)
        guard shownDetail > 200 else {
            throw XCTSkip("no icons in the menu bar to leave out (hidden, or a full-screen app): \(shownDetail)")
        }
        let after = try await SCScreenshotManager.captureImage(contentFilter: hidden, configuration: configuration)
        let hiddenDetail = detail(in: after, from: 0.4, to: 0.97)
        XCTAssertLessThan(hiddenDetail, shownDetail / 20, "the icons and the clock are out of the picture (\(shownDetail) points of detail with them, \(hiddenDetail) without)")
    }
}
