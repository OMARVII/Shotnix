import AppKit
import UniformTypeIdentifiers
import XCTest
@testable import ShotnixCore

@MainActor
final class ClipboardMediaTests: XCTestCase {
    private var pasteboard: NSPasteboard!
    private var tempDirectory: URL!

    override func setUp() async throws {
        pasteboard = NSPasteboard.withUniqueName()
        pasteboard.clearContents()
        tempDirectory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: tempDirectory, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        pasteboard.releaseGlobally()
        try? FileManager.default.removeItem(at: tempDirectory)
    }

    private func pngData() throws -> Data {
        let rep = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: 4,
            pixelsHigh: 4,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ))
        return try XCTUnwrap(rep.representation(using: .png, properties: [:]))
    }

    private func writeImageFile(named name: String) throws -> URL {
        let url = tempDirectory.appendingPathComponent(name)
        try pngData().write(to: url)
        return url
    }

    func testReadsImageData() throws {
        pasteboard.setData(try pngData(), forType: .png)

        guard case .image(let image) = ClipboardMediaReader.read(from: pasteboard) else {
            return XCTFail("expected an image")
        }
        XCTAssertEqual(image.isValid, true)
    }

    func testReadsImageFileURL() throws {
        let url = try writeImageFile(named: "shot.png")
        pasteboard.clearContents()
        pasteboard.writeObjects([url as NSURL])

        guard case .image(let image) = ClipboardMediaReader.read(from: pasteboard) else {
            return XCTFail("expected an image file")
        }
        XCTAssertEqual(image.isValid, true)
    }

    func testReadsVideoFileURL() throws {
        let url = tempDirectory.appendingPathComponent("clip.mov")
        try Data().write(to: url)
        pasteboard.clearContents()
        pasteboard.writeObjects([url as NSURL])

        guard case .video(let videoURL) = ClipboardMediaReader.read(from: pasteboard) else {
            return XCTFail("expected a video file")
        }
        XCTAssertEqual(videoURL, url)
    }

    func testReadsVideoData() throws {
        let type = NSPasteboard.PasteboardType(UTType.quickTimeMovie.identifier)
        pasteboard.setData(Data([1, 2, 3]), forType: type)

        guard case .video(let url) = ClipboardMediaReader.read(from: pasteboard) else {
            return XCTFail("expected a video from data")
        }
        defer { try? FileManager.default.removeItem(at: url) }
        XCTAssertEqual(url.pathExtension, "mov")
        XCTAssertEqual(try Data(contentsOf: url), Data([1, 2, 3]))
    }

    func testNonMediaFileAndTextAreIgnored() throws {
        let url = tempDirectory.appendingPathComponent("notes.txt")
        try Data("hello".utf8).write(to: url)
        pasteboard.clearContents()
        pasteboard.writeObjects([url as NSURL])
        XCTAssertNil(ClipboardMediaReader.read(from: pasteboard))

        pasteboard.clearContents()
        pasteboard.setString("hello", forType: .string)
        XCTAssertNil(ClipboardMediaReader.read(from: pasteboard))
    }
}
