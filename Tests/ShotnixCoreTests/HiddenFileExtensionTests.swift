import AppKit
import XCTest
@testable import ShotnixCore

/// Settings > File Name > Hide file extension: Finder lists saved files
/// without ".png" or ".mp4"; the name on disk keeps it.
@MainActor
final class HiddenFileExtensionTests: XCTestCase {
    private var suiteName: String!
    private var folder: URL!

    override func setUp() async throws {
        suiteName = "ShotnixCoreTests.HiddenExtension.\(UUID().uuidString)"
        Settings.defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("snx-ext-\(UUID().uuidString.prefix(6))", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        Settings.defaults.removePersistentDomain(forName: suiteName)
        Settings.defaults = .standard
        try? FileManager.default.removeItem(at: folder)
    }

    private func isExtensionHidden(_ url: URL) throws -> Bool {
        var url = url
        url.removeAllCachedResourceValues()
        return try XCTUnwrap(url.resourceValues(forKeys: [.hasHiddenExtensionKey]).hasHiddenExtension)
    }

    private func picture() throws -> NSImage {
        let context = try XCTUnwrap(CGContext(data: nil, width: 20, height: 20, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(NSColor.systemTeal.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: 20, height: 20))
        return NSImage(cgImage: try XCTUnwrap(context.makeImage()), size: NSSize(width: 20, height: 20))
    }

    private func autoSave(_ name: String) async throws -> URL {
        let image = try picture()
        return try await withCheckedThrowingContinuation { continuation in
            ImageExporter.autoSave(image: image, in: folder, baseName: name, format: "png") { continuation.resume(with: $0) }
        }
    }

    func testScreenshotsKeepTheirExtensionShownUntilItsTurnedOn() async throws {
        XCTAssertFalse(Settings.hidesFileExtension, "off unless someone turns it on")
        let before = try await autoSave("Before")
        XCTAssertFalse(try isExtensionHidden(before))

        Settings.hidesFileExtension = true
        let saved = try await autoSave("After")
        XCTAssertTrue(try isExtensionHidden(saved))
        XCTAssertEqual(saved.lastPathComponent, "After.png", "the file itself keeps it")
        XCTAssertNotNil(NSImage(contentsOf: saved))
    }

    func testAFinishedExportHidesItsExtensionAlsoWhenItReplacesAFile() throws {
        Settings.hidesFileExtension = true
        let output = folder.appendingPathComponent("lesson.mp4")
        for round in ["new", "replaced"] {
            let working = VideoExportFiles.temporaryURL(beside: output, fileExtension: "mp4")
            try Data(round.utf8).write(to: working)
            try VideoExportFiles.replace(output, with: working)
            XCTAssertTrue(try isExtensionHidden(output), round)
            XCTAssertEqual(try String(contentsOf: output, encoding: .utf8), round)
        }
    }

    func testADraggedFileCarriesTheHiddenExtension() throws {
        Settings.hidesFileExtension = true
        let data = try XCTUnwrap(ImageExporter.pngData(from: try XCTUnwrap(picture().bestCGImage)))
        let file = try XCTUnwrap(ImageExporter.dragFile(data: data, named: "Dragged"))
        XCTAssertTrue(try isExtensionHidden(file))
        XCTAssertEqual(file.pathExtension, "png")
    }
}
