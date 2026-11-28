import Foundation

/// Files Shotnix writes through a working file whose name starts with a dot.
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
}
