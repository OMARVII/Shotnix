import Foundation

/// How Finder shows the files Shotnix saves.
enum FinderVisibility {
    /// Clears the "hidden" flag on a finished file.
    ///
    /// In an iCloud Drive folder macOS sets that flag on a file whose name
    /// starts with a dot, a few seconds after it appears, and the flag stays
    /// when the file is renamed: the file is there and complete, and Finder
    /// doesn't show it. The working file keeps its dot, which is also what
    /// keeps iCloud from uploading a half-written file.
    static func unhide(_ url: URL) {
        var url = url
        url.removeAllCachedResourceValues()
        guard (try? url.resourceValues(forKeys: [.isHiddenKey]))?.isHidden == true else { return }
        var values = URLResourceValues()
        values.isHidden = false
        try? url.setResourceValues(values)
    }

    /// Finder lists the file without its ".png" or ".mp4", when that's turned
    /// on in Settings. The name on disk keeps it, so the file opens and
    /// uploads as before.
    static func hideExtensionIfWanted(_ url: URL) {
        guard Settings.hidesFileExtension else { return }
        setExtensionHidden(true, for: url)
    }

    static func setExtensionHidden(_ hidden: Bool, for url: URL) {
        var url = url
        var values = URLResourceValues()
        values.hasHiddenExtension = hidden
        try? url.setResourceValues(values)
    }
}
