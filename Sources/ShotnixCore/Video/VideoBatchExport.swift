import AppKit
import AVFoundation
import Combine
import UniformTypeIdentifiers

/// Several edited recordings exported one after another with the same
/// settings: each from its saved edit, as its editor would export it.
/// Recordings never opened in the editor have no edit and are skipped.
///
/// The queue gets one video at a time (only the one exporting holds its
/// project in memory), the Mac stays awake until the last one is done, and
/// quitting finishes the video in progress and leaves the rest.
@MainActor
final class VideoBatchExport: ObservableObject {
    static let shared = VideoBatchExport()

    /// What to do when a video with the same name is already in the folder.
    enum ExistingFile: String, CaseIterable, Identifiable {
        case keepBoth
        case replace
        case skip

        var id: String { rawValue }
        var title: String {
            switch self {
            case .keepBoth: return L("Keep both")
            case .replace: return L("Replace")
            case .skip: return L("Skip")
            }
        }
    }

    @MainActor
    final class Item: ObservableObject, Identifiable {
        enum State: Equatable {
            /// Looking for its edit.
            case checking
            case ready
            /// Never opened in the editor: nothing to export.
            case neverEdited
            /// In this run, not started yet.
            case waiting
            case exporting
            case exported(URL, bytes: Int64)
            /// A video with its name was already there (Skip).
            case skipped(URL)
            case failed(String)
            case cancelled
        }

        let id = UUID()
        let url: URL
        /// The list's counts and buttons follow each row's state.
        fileprivate weak var owner: VideoBatchExport?
        @Published fileprivate(set) var state: State = .checking {
            didSet { if state != oldValue { owner?.objectWillChange.send() } }
        }
        /// When its edit was last saved.
        @Published fileprivate(set) var editedAt: Date?
        /// The export while it runs.
        @Published fileprivate(set) var job: VideoExportQueue.Job?
        /// The video and what was saved beside it.
        fileprivate(set) var savedFiles: [URL] = []
        fileprivate var watch: AnyCancellable?

        init(url: URL, owner: VideoBatchExport? = nil) {
            self.url = url
            self.owner = owner
        }

        var fileName: String { url.lastPathComponent }
        var recordingName: String { url.deletingPathExtension().lastPathComponent }

        /// Start exports it: not done yet, or worth another try (a skipped
        /// one too, for when Replace was chosen since).
        var isExportable: Bool {
            switch state {
            case .ready, .failed, .cancelled, .skipped: return editedAt != nil
            default: return false
            }
        }

        /// Part of the run going on now.
        var isInRun: Bool { state == .waiting || state == .exporting }

        var statusText: String {
            switch state {
            case .checking: return L("Checking…")
            case .ready:
                guard let editedAt else { return "" }
                let when = editedAt.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened).locale(L10n.locale))
                return L("Last edited \(when)")
            case .neverEdited: return L("Never edited, so it's skipped")
            case .waiting: return L("Waiting…")
            case .exporting: return job?.statusText ?? L("Preparing…")
            case .exported(let url, let bytes): return L("Saved as “\(url.lastPathComponent)” · \(VideoEditorModel.formatBytes(bytes))")
            case .skipped(let url): return L("Skipped: “\(url.lastPathComponent)” is already there")
            case .failed(let message): return message
            case .cancelled: return L("Cancelled")
            }
        }
    }

    @Published private(set) var items: [Item] = []
    /// MP4 only; the rest (captions, subtitles, sound files, end card) as
    /// the last export from the editor left them.
    @Published var settings: VideoExportSettings
    @Published var folder: URL {
        didSet { UserDefaults.standard.set(folder.path, forKey: Self.folderKey) }
    }
    @Published var existingFile: ExistingFile = .keepBoth
    @Published private(set) var isRunning = false
    /// Something to say under the list (videos left out of a folder, a
    /// folder Shotnix can't write to).
    @Published private(set) var notice: String?
    /// What the last run did.
    @Published private(set) var summary: String?
    /// Which video of the run is exporting ("3 of 12").
    @Published private(set) var runPosition: (index: Int, total: Int)?
    private var runTotal = 0
    /// The videos this run started with (the summary counts only them).
    private var runIDs: Set<UUID> = []
    /// The settings at Start: the whole run uses them.
    private var runSettings = VideoExportSettings()

    /// The Mac is kept from sleeping while a run goes on.
    var keepsMacAwake: Bool { activity != nil }

    private static let folderKey = "videoBatchExportFolder"
    private var names: Set<String> = []
    private var activity: NSObjectProtocol?
    private var quitToken: AppTermination.Token?
    private var checking: Task<Void, Never>?
    /// The video this run is on (a stopped run's last export may still be
    /// wrapping up: it doesn't move a new run along).
    private var current: Item?
    /// Window still on screen when a run ends (else a toast says so).
    var isShown: () -> Bool = { false }

    init() {
        var settings = VideoExportSettings.fromSettings
        settings.format = .mp4
        self.settings = settings
        let saved = UserDefaults.standard.string(forKey: Self.folderKey)
        let path = saved.flatMap { FileManager.default.fileExists(atPath: $0) ? $0 : nil } ?? Settings.autoSaveLocation
        folder = URL(fileURLWithPath: path, isDirectory: true)
    }

    // MARK: The list

    var exportableCount: Int { items.filter(\.isExportable).count }

    /// Videos and folders (their videos, subfolders included). A video
    /// chosen on its own stays listed even without an edit, so you see why
    /// it won't export; a folder's unedited videos are only counted.
    func add(_ urls: [URL]) {
        var chosen: [URL] = []
        var scanned: [(folder: URL, videos: [URL])] = []
        for url in urls {
            var isFolder: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder) else { continue }
            if isFolder.boolValue {
                scanned.append((url, Self.videos(in: url)))
            } else if Self.isVideo(url) {
                chosen.append(url)
            }
        }
        var known = Set(items.map { VideoFileIdentity.canonicalURL($0.url).path })
        func fresh(_ urls: [URL]) -> [Item] {
            var added: [Item] = []
            for url in urls.sorted(by: Self.byName) {
                let path = VideoFileIdentity.canonicalURL(url).path
                guard known.insert(path).inserted else { continue }
                added.append(Item(url: url, owner: self))
            }
            return added
        }
        let chosenItems = fresh(chosen)
        let folderItems = scanned.map { (folder: $0.folder, items: fresh($0.videos)) }
        let added = chosenItems + folderItems.flatMap(\.items)
        guard !added.isEmpty else {
            if !scanned.isEmpty, scanned.allSatisfy({ $0.videos.isEmpty }) {
                notice = L("There are no videos in that folder.")
            }
            return
        }
        items.append(contentsOf: added)
        summary = nil
        notice = nil
        let previous = checking
        checking = Task { [weak self] in
            await previous?.value
            let found = await Self.editDates(added.map(\.url))
            guard let self else { return }
            var leftOut: [(folder: URL, count: Int)] = []
            for (item, date) in zip(added, found) {
                item.editedAt = date
                item.state = date == nil ? .neverEdited : .ready
            }
            // A folder's videos without an edit only clutter the list.
            for entry in folderItems {
                let unedited = entry.items.filter { $0.state == .neverEdited }
                guard !unedited.isEmpty else { continue }
                let ids = Set(unedited.map(\.id))
                self.items.removeAll { ids.contains($0.id) }
                leftOut.append((entry.folder, unedited.count))
            }
            if let first = leftOut.first {
                let count = leftOut.reduce(0) { $0 + $1.count }
                self.notice = leftOut.count == 1
                    ? L("\(count) videos in “\(first.folder.lastPathComponent)” were never edited, so they aren't listed.")
                    : L("\(count) videos in these folders were never edited, so they aren't listed.")
            }
        }
    }

    func remove(_ item: Item) {
        guard !item.isInRun else { return }
        items.removeAll { $0.id == item.id }
    }

    /// Empties the list (not while exporting).
    func clear() {
        guard !isRunning else { return }
        items.removeAll()
        notice = nil
        summary = nil
    }

    /// Looks again for edits of the videos that had none (back from
    /// opening one in the editor).
    func recheck() {
        let unedited = items.filter { $0.state == .neverEdited }
        guard !unedited.isEmpty, !isRunning else { return }
        Task { [weak self] in
            let found = await Self.editDates(unedited.map(\.url))
            guard self != nil else { return }
            for (item, date) in zip(unedited, found) where item.state == .neverEdited && date != nil {
                item.editedAt = date
                item.state = .ready
            }
        }
    }

    // MARK: Running

    func start() {
        guard !isRunning else { return }
        let run = items.filter(\.isExportable)
        guard !run.isEmpty else { return }
        guard Self.canWrite(to: folder) else {
            notice = VideoExportFailure.noPermission
            return
        }
        notice = nil
        summary = nil
        resetNames()
        for item in run {
            item.state = .waiting
            item.savedFiles = []
        }
        runTotal = run.count
        runIDs = Set(run.map(\.id))
        runSettings = settings
        isRunning = true
        // Hours of exports shouldn't stop when the Mac would doze off.
        activity = ProcessInfo.processInfo.beginActivity(options: [.idleSystemSleepDisabled, .userInitiated], reason: "Exporting videos")
        exportNext()
    }

    /// Stops the run: the video exporting now is cancelled, the ones
    /// waiting stay ready for the next Start.
    func stop() {
        guard isRunning else { return }
        for item in items {
            switch item.state {
            case .waiting: item.state = .ready
            case .exporting:
                if let job = item.job {
                    VideoExportQueue.shared.cancel(job)
                } else {
                    item.state = .cancelled
                }
            default: break
            }
        }
        endRun()
    }

    private func exportNext() {
        guard isRunning else { return }
        guard let item = items.first(where: { $0.state == .waiting }) else { return finishRun() }
        item.state = .exporting
        current = item
        let waiting = items.filter { $0.state == .waiting }.count
        runPosition = (max(runTotal - waiting, 1), max(runTotal, 1))
        updateQuitToken()
        let settings = runSettings
        Task { [weak self] in
            let prepared = await Self.prepare(item.url)
            guard let self, self.isRunning, self.current === item, item.state == .exporting else { return }
            let project: VideoDemoProject
            let recording: VideoDemoRecordingMetadata?
            let separate: Bool
            switch prepared {
            case .success(let value):
                (project, recording, separate) = (value.project, value.recording, value.hasVoiceAndSystem)
            case .failure(let failure):
                item.state = .failed(failure.message)
                return self.exportNext()
            }
            guard let destination = self.destination(for: item.recordingName) else {
                item.state = .skipped(self.plainDestination(for: item.recordingName))
                return self.exportNext()
            }
            var jobSettings = settings
            jobSettings.format = .mp4
            jobSettings.separateSound = jobSettings.separateSound && separate
            let job = VideoExportQueue.shared.enqueue(project: project, recording: recording, settings: jobSettings, destination: destination, toClipboard: false, announces: false)
            item.job = job
            item.watch = job.$state.sink { [weak self, weak item] state in
                // Published before it's stored: read it once it's in.
                Task { @MainActor in
                    guard let self, let item else { return }
                    self.jobChanged(job, item: item)
                }
            }
        }
    }

    private func jobChanged(_ job: VideoExportQueue.Job, item: Item) {
        guard item.job === job else { return }
        // The row reads the job's status through the item.
        item.objectWillChange.send()
        guard job.isDone else { return }
        item.watch = nil
        item.job = nil
        switch job.state {
        case .finished(let bytes):
            item.savedFiles = job.savedFiles
            item.state = .exported(job.destination, bytes: bytes)
        case .failed(let message):
            item.state = .failed(message)
        default:
            item.state = .cancelled
        }
        // Done with it: its project snapshot shouldn't stay in memory.
        VideoExportQueue.shared.dismiss(job)
        guard current === item else { return }
        exportNext()
    }

    private func finishRun() {
        let run = items.filter { runIDs.contains($0.id) }
        let exported = run.filter { if case .exported = $0.state { return true }; return false }.count
        let skipped = run.filter { if case .skipped = $0.state { return true }; return false }.count
        let failed = run.filter { if case .failed = $0.state { return true }; return false }.count
        var parts = [L("Exported: \(exported)")]
        if skipped > 0 { parts.append(L("Skipped: \(skipped)")) }
        if failed > 0 { parts.append(L("Failed: \(failed)")) }
        summary = parts.joined(separator: " · ")
        endRun()
        if exported > 0 {
            StarNudge.exportDidFinish()
            if !isShown(), !Self.isRunningTests {
                ToastWindow.show(message: L("Videos exported: \(exported)"), duration: 4)
            }
        }
    }

    private func endRun() {
        isRunning = false
        current = nil
        runPosition = nil
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        activity = nil
        AppTermination.end(quitToken)
        quitToken = nil
    }

    /// The quit question lists the videos still waiting; quitting finishes
    /// the one exporting (its own entry) and leaves them.
    private func updateQuitToken() {
        let waiting = items.filter { $0.state == .waiting }.count
        let old = quitToken
        quitToken = waiting > 0
            ? AppTermination.begin(L("Videos still waiting: \(waiting). They won't be exported if you quit."), asksBeforeQuit: true) { [weak self] done in
                self?.leaveTheRest()
                done()
            }
            : nil
        AppTermination.end(old)
    }

    /// Quitting: the waiting videos aren't started.
    private func leaveTheRest() {
        for item in items where item.state == .waiting { item.state = .ready }
        isRunning = false
        current = nil
        runPosition = nil
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        activity = nil
        quitToken = nil
    }

    // MARK: Names

    /// "Lesson 1 (edited).mp4", like an export from the editor. Two
    /// recordings with one name never write over each other; a video
    /// already in the folder is kept (a numbered name), replaced, or left
    /// alone (nil).
    func destination(for recordingName: String) -> URL? {
        let base = VideoEditorModel.exportBaseName(recordingName: recordingName)
        let plain = plainDestination(for: recordingName)
        let taken = { (url: URL) in self.names.contains(url.lastPathComponent.lowercased()) }
        let exists = { (url: URL) in FileManager.default.fileExists(atPath: url.path) }
        var url = plain
        if !taken(plain) {
            switch existingFile {
            case .replace: break
            case .skip: if exists(plain) { return nil }
            case .keepBoth: url = numbered(base, avoiding: { taken($0) || exists($0) })
            }
        } else {
            url = numbered(base, avoiding: { taken($0) || (self.existingFile != .replace && exists($0)) })
        }
        names.insert(url.lastPathComponent.lowercased())
        return url
    }

    func plainDestination(for recordingName: String) -> URL {
        folder.appendingPathComponent("\(VideoEditorModel.exportBaseName(recordingName: recordingName)).mp4")
    }

    /// Forgets the names given out (a new run).
    func resetNames() {
        names = []
    }

    private func numbered(_ base: String, avoiding: (URL) -> Bool) -> URL {
        var url = folder.appendingPathComponent("\(base).mp4")
        var suffix = 2
        while avoiding(url) {
            url = folder.appendingPathComponent("\(base) \(suffix).mp4")
            suffix += 1
        }
        return url
    }

    // MARK: Files

    static func isVideo(_ url: URL) -> Bool {
        guard let type = UTType(filenameExtension: url.pathExtension.lowercased()) else { return false }
        return type.conforms(to: .movie) && !type.conforms(to: .gif)
    }

    /// The videos in a folder and its subfolders, in Finder's order.
    static func videos(in folder: URL) -> [URL] {
        guard let walker = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return [] }
        var found: [URL] = []
        for case let url as URL in walker where isVideo(url) {
            if (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true { found.append(url) }
        }
        return found.sorted(by: byName)
    }

    /// "Lesson 2" before "Lesson 10".
    static func byName(_ a: URL, _ b: URL) -> Bool {
        a.path.localizedStandardCompare(b.path) == .orderedAscending
    }

    static func canWrite(to folder: URL) -> Bool {
        var isFolder: ObjCBool = false
        return FileManager.default.fileExists(atPath: folder.path, isDirectory: &isFolder) && isFolder.boolValue
            && FileManager.default.isWritableFile(atPath: folder.path)
    }

    /// When each video's edit was last saved (nil: never edited). Reads the
    /// drafts away from the main thread.
    nonisolated static func editDates(_ urls: [URL]) async -> [Date?] {
        await Task.detached(priority: .userInitiated) {
            urls.map { VideoDemoDraftStore.load(for: $0)?.savedAt }
        }.value
    }

    struct Prepared {
        let project: VideoDemoProject
        let recording: VideoDemoRecordingMetadata?
        /// The voice and the computer sound were recorded apart (the sound
        /// files can be saved).
        let hasVoiceAndSystem: Bool
    }

    struct PrepareFailure: Error {
        let message: String
    }

    /// The video's project as its editor would export it: the saved edit,
    /// for the file where it is now, with the recording's pointer path.
    nonisolated static func prepare(_ url: URL) async -> Result<Prepared, PrepareFailure> {
        let loaded: (VideoDemoProject, VideoDemoRecordingMetadata?)? = await Task.detached(priority: .userInitiated) {
            let canonical = VideoFileIdentity.canonicalURL(url)
            guard FileManager.default.fileExists(atPath: canonical.path) else { return nil }
            let recording = VideoDemoSidecarStore.load(for: canonical).map { VideoDemoSidecarStore.recordLocation(of: $0, for: canonical) }
            guard let draft = VideoDemoDraftStore.load(for: canonical) else { return nil }
            return (draft.project(sourcePath: canonical.path, recording: recording), recording)
        }.value
        guard let (project, recording) = loaded else {
            let missing = !FileManager.default.fileExists(atPath: url.path)
            return .failure(PrepareFailure(message: missing ? VideoExportFailure.missingSource : L("Its edit can't be found anymore. Open it in the video editor, then export again.")))
        }
        let asset = AVURLAsset(url: project.sourceURL)
        var counts: [Int] = []
        for track in (try? await asset.loadTracks(withMediaType: .audio)) ?? [] {
            let formats = (try? await track.load(.formatDescriptions)) ?? []
            counts.append(Int(formats.first.flatMap { CMAudioFormatDescriptionGetStreamBasicDescription($0)?.pointee.mChannelsPerFrame } ?? 2))
        }
        let kinds = counts.isEmpty ? [] : VideoAudioKind.resolve(recorded: recording?.audioTracks, channelCounts: counts)
        return .success(Prepared(project: project, recording: recording, hasVoiceAndSystem: kinds.contains(.microphone) && kinds.contains(.system)))
    }

    private static var isRunningTests: Bool { NSClassFromString("XCTestCase") != nil }
}
