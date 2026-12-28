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

    /// `movieFolder` is where a movie copied as data is written, the save
    /// folder when nil.
    static func read(from pasteboard: NSPasteboard = .general, movieFolder: URL? = nil) -> ClipboardMedia? {
        // Finder copies a file's URL (plus its icon): the file wins, never the icon.
        let urls = (pasteboard.readObjects(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]
        ) as? [URL]) ?? []
        if !urls.isEmpty {
            // A file moved or deleted since it was copied is still on the
            // clipboard by name: nothing to open.
            for url in urls where (try? url.checkResourceIsReachable()) == true {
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
            guard let data = pasteboard.data(forType: candidate.type), !data.isEmpty else { continue }
            // Into the save folder, named like a recording: the editor keeps
            // a video's edits by its file, and macOS empties the temporary
            // folder after a few days.
            let directory = movieFolder ?? URL(fileURLWithPath: Settings.autoSaveLocation, isDirectory: true)
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let url = ImageExporter.uniqueURL(in: directory, baseName: ImageExporter.timestampedName, pathExtension: candidate.fileExtension)
            if (try? data.write(to: url, options: .withoutOverwriting)) != nil {
                FinderVisibility.hideExtensionIfWanted(url)
                return .video(url)
            }
        }

        if let image = NSImage(pasteboard: pasteboard) {
            return .image(image)
        }
        return nil
    }
}
