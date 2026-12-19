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

    /// A movie copied as data becomes a file in the save folder, named like
    /// a recording: the editor keeps a video's edits by its file, and the
    /// temporary folder gets emptied.
    func testReadsVideoData() throws {
        let type = NSPasteboard.PasteboardType(UTType.quickTimeMovie.identifier)
        pasteboard.setData(Data([1, 2, 3]), forType: type)
        let folder = tempDirectory.appendingPathComponent("Save folder", isDirectory: true)

        guard case .video(let url) = ClipboardMediaReader.read(from: pasteboard, movieFolder: folder) else {
            return XCTFail("expected a video from data")
        }
        XCTAssertEqual(url.pathExtension, "mov")
        XCTAssertEqual(url.deletingLastPathComponent().standardizedFileURL, folder.standardizedFileURL)
        XCTAssertEqual(try Data(contentsOf: url), Data([1, 2, 3]))

        // A second one in the same second never replaces the first.
        guard case .video(let second) = ClipboardMediaReader.read(from: pasteboard, movieFolder: folder) else {
            return XCTFail("expected a second video from data")
        }
        XCTAssertNotEqual(second, url)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).count, 2)
    }

    /// A file moved or deleted after it was copied is still on the
    /// clipboard by name. There's nothing to open, so it's "nothing there",
    /// not an editor on a missing file.
    func testAFileThatIsGoneIsIgnored() throws {
        let video = tempDirectory.appendingPathComponent("gone.mov")
        try Data([1]).write(to: video)
        pasteboard.clearContents()
        pasteboard.writeObjects([video as NSURL])
        try FileManager.default.removeItem(at: video)
        XCTAssertNil(ClipboardMediaReader.read(from: pasteboard))

        // With a file that's still there next to it, that one opens.
        let image = try writeImageFile(named: "kept.png")
        let gone = tempDirectory.appendingPathComponent("gone.png")
        try pngData().write(to: gone)
        pasteboard.clearContents()
        pasteboard.writeObjects([gone as NSURL, image as NSURL])
        try FileManager.default.removeItem(at: gone)
        guard case .image = ClipboardMediaReader.read(from: pasteboard) else {
            return XCTFail("expected the image that still exists")
        }
    }

    /// Finder puts the file's icon on the clipboard next to its URL: a
    /// copied text file must not open as a picture of its icon.
    func testAFinderCopyOfAnotherFileIsNotItsIcon() throws {
        let url = tempDirectory.appendingPathComponent("notes.txt")
        try Data("hello".utf8).write(to: url)
        let item = NSPasteboardItem()
        item.setString(url.absoluteString, forType: .fileURL)
        item.setData(try XCTUnwrap(NSWorkspace.shared.icon(forFile: url.path).tiffRepresentation), forType: .tiff)
        pasteboard.clearContents()
        pasteboard.writeObjects([item])
        XCTAssertNil(ClipboardMediaReader.read(from: pasteboard))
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
