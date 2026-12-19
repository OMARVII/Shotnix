import AppKit
import UniformTypeIdentifiers

/// The image or video held by the clipboard.
enum ClipboardMedia {
    case image(NSImage)
    case video(URL)
}

/// Reads what the clipboard copied media is: a file copied in Finder, a
/// picture copied from a browser or Preview, or a movie copied as data.
@MainActor
enum ClipboardMediaReader {
    private static let videoDataTypes: [(type: NSPasteboard.PasteboardType, fileExtension: String)] = [
        (NSPasteboard.PasteboardType(UTType.quickTimeMovie.identifier), "mov"),
        (NSPasteboard.PasteboardType(UTType.mpeg4Movie.identifier), "mp4"),
        (NSPasteboard.PasteboardType(UTType.movie.identifier), "mov"),
    ]

    static func read(from pasteboard: NSPasteboard = .general) -> ClipboardMedia? {
        // Finder copies a file's URL (plus its icon): the file wins, never the icon.
        let urls = (pasteboard.readObjects(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]
        ) as? [URL]) ?? []
        if !urls.isEmpty {
            for url in urls {
                let type = (try? url.resourceValues(forKeys: [.contentTypeKey]))?.contentType
                    ?? UTType(filenameExtension: url.pathExtension)
                if type?.conforms(to: .movie) == true {
                    return .video(url)
                }
                if type?.conforms(to: .image) == true, let image = NSImage(contentsOf: url) {
                    return .image(image)
                }
            }
            return nil
        }

        for candidate in videoDataTypes {
            guard let data = pasteboard.data(forType: candidate.type) else { continue }
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ShotnixClipboard", isDirectory: true)
            let url = directory.appendingPathComponent(UUID().uuidString).appendingPathExtension(candidate.fileExtension)
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            if (try? data.write(to: url, options: .atomic)) != nil {
                return .video(url)
            }
        }

        if let image = NSImage(pasteboard: pasteboard) {
            return .image(image)
        }
        return nil
    }
}
