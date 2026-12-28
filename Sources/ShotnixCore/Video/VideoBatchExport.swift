import AppKit
import AVFoundation
import Combine
import UniformTypeIdentifiers

/// Several edited recordings exported one after another with the same
/// settings: each from its saved edit, as its editor would export it.
/// Recordings never opened in the editor have no edit: they're skipped, or
/// Shotnix edits them (VideoAutoEdit). An edit opened in the editor is
/// yours and never changed; one Shotnix made is made again on the next run,
/// so a new look reaches it.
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
        /// Shotnix made that edit, and nobody has opened it since.
        @Published fileprivate(set) var isAutomatic = false
        /// Recorded with Shotnix (not just any video).
        fileprivate(set) var isRecording = false
        /// The folder it was found in (nil: chosen on its own).
        fileprivate(set) var folder: URL?
        /// Its captions being made, before the export starts.
        @Published fileprivate(set) var captions: VideoCaptionJob?
        /// The export while it runs.
        @Published fileprivate(set) var job: VideoExportQueue.Job?
        /// The video and what was saved beside it.
        fileprivate(set) var savedFiles: [URL] = []
        fileprivate var watch: AnyCancellable?

        init(url: URL, owner: VideoBatchExport? = nil) {
            self.url = url
            self.owner = owner
        }

        fileprivate func take(_ edit: Edit) {
            editedAt = edit.savedAt
            isAutomatic = edit.isAutomatic
            isRecording = edit.isRecording
        }

        var fileName: String { url.lastPathComponent }
        var recordingName: String { url.deletingPathExtension().lastPathComponent }

        /// Start exports it: not done yet, or worth another try (a skipped
        /// one too, for when Replace was chosen since).
        var isExportable: Bool {
            switch state {
            case .neverEdited: return owner?.editsUnedited ?? false
            case .ready, .failed, .cancelled, .skipped: return editedAt != nil || (owner?.editsUnedited ?? false)
            default: return false
            }
        }

        /// Shotnix makes (or made again) the edit it exports with.
        var getsAutomaticEdit: Bool { (owner?.editsUnedited ?? false) && (editedAt == nil || isAutomatic) }

        /// How it's listed while it isn't in a run.
        fileprivate var idleState: State { editedAt == nil ? .neverEdited : .ready }

        /// What fills the row's bar.
        var progress: Double { job?.progress ?? captions?.fraction ?? 0 }

        /// Part of the run going on now.
        var isInRun: Bool { state == .waiting || state == .exporting }

        var statusText: String {
            switch state {
            case .checking: return L("Checking…")
            case .ready:
                guard let editedAt else { return "" }
                let when = editedAt.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened).locale(L10n.locale))
                return isAutomatic ? L("Edited by Shotnix \(when)") : L("Last edited \(when)")
            case .neverEdited: return getsAutomaticEdit ? L("Never edited, so Shotnix edits it") : L("Never edited, so it's skipped")
            case .waiting: return L("Waiting…")
            case .exporting: return job?.statusText ?? captions?.title ?? L("Preparing…")
            case .exported(let url, let bytes): return L("Saved as “\(url.lastPathComponent)” · \(VideoEditorModel.formatBytes(bytes))")
            case .skipped(let url): return L("Skipped: “\(url.lastPathComponent)” is already there")
            case .failed(let message): return message
            case .cancelled: return L("Cancelled")
            }
        }
    }

    @Published private(set) var items: [Item] = []
    /// Everything added, with the videos of a folder that aren't listed.
    private var all: [Item] = []
    /// Shotnix edits the recordings that have no edit (else they're skipped).
    @Published var editsUnedited: Bool {
        didSet {
            guard editsUnedited != oldValue else { return }
            UserDefaults.standard.set(editsUnedited, forKey: Self.editsUneditedKey)
            arrange()
        }
    }
    /// Those edits get captions.
    @Published var addsCaptions: Bool {
        didSet { UserDefaults.standard.set(addsCaptions, forKey: Self.addsCaptionsKey) }
    }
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
    /// How it edits unedited recordings (nil: it doesn't).
    private var runAutoEdit: VideoAutoEdit.Options?

    /// The Mac is kept from sleeping while a run goes on.
    var keepsMacAwake: Bool { activity != nil }

    private static let folderKey = "videoBatchExportFolder"
    private static let editsUneditedKey = "videoBatchExportEditsUnedited"
    private static let addsCaptionsKey = "videoBatchExportAddsCaptions"
    private var preparing: Task<Void, Never>?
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
        editsUnedited = UserDefaults.standard.bool(forKey: Self.editsUneditedKey)
        addsCaptions = UserDefaults.standard.bool(forKey: Self.addsCaptionsKey)
        let saved = UserDefaults.standard.string(forKey: Self.folderKey)
        let path = saved.flatMap { FileManager.default.fileExists(atPath: $0) ? $0 : nil } ?? Settings.autoSaveLocation
        folder = URL(fileURLWithPath: path, isDirectory: true)
    }

    // MARK: The list

    var exportableCount: Int { items.filter(\.isExportable).count }

    /// Everything went out: Start does it all again (another resolution,
    /// another look), without adding the videos again.
    var startsAgain: Bool { exportableCount == 0 && !exportedItems.isEmpty }

    private var exportedItems: [Item] {
        items.filter { if case .exported = $0.state { return true }; return false }
    }

    /// Videos and folders (their videos, subfolders included). A video
    /// chosen on its own stays listed even without an edit, so you see why
    /// it won't export; a folder's unedited videos are only counted, unless
    /// Shotnix edits them (its own recordings only: a folder may hold
    /// finished videos too).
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
        func fresh(_ urls: [URL], in folder: URL? = nil) -> [Item] {
            var added: [Item] = []
            for url in urls.sorted(by: Self.byName) {
                let path = VideoFileIdentity.canonicalURL(url).path
                guard known.insert(path).inserted else { continue }
                let item = Item(url: url, owner: self)
                item.folder = folder
                added.append(item)
            }
            return added
        }
        let chosenItems = fresh(chosen)
        let added = chosenItems + scanned.flatMap { fresh($0.videos, in: $0.folder) }
        guard !added.isEmpty else {
            if !scanned.isEmpty, scanned.allSatisfy({ $0.videos.isEmpty }) {
                notice = L("There are no videos in that folder.")
            }
            return
        }
        // One left out of a folder before, now added again: listed anew.
        let paths = Set(added.map { VideoFileIdentity.canonicalURL($0.url).path })
        all.removeAll { paths.contains(VideoFileIdentity.canonicalURL($0.url).path) }
        all.append(contentsOf: added)
        items.append(contentsOf: added)
        summary = nil
        notice = nil
        let previous = checking
        checking = Task { [weak self] in
            await previous?.value
            let found = await Self.edits(added.map(\.url))
            guard let self else { return }
            for (item, edit) in zip(added, found) {
                item.take(edit)
                item.state = item.idleState
            }
            self.arrange()
        }
    }

    /// Lists what can export or was chosen on its own, and says what a
    /// folder held besides.
    private func arrange() {
        func isListed(_ item: Item) -> Bool {
            guard item.state == .neverEdited, item.folder != nil else { return true }
            return editsUnedited && item.isRecording
        }
        items = all.filter(isListed)
        let leftOut = all.filter { !isListed($0) }
        guard !leftOut.isEmpty else {
            notice = nil
            return
        }
        let folders = Set(leftOut.compactMap(\.folder))
        if editsUnedited {
            notice = L("\(leftOut.count) videos weren't recorded with Shotnix, so they aren't listed.")
        } else if folders.count == 1, let folder = folders.first {
            notice = L("\(leftOut.count) videos in “\(folder.lastPathComponent)” were never edited, so they aren't listed.")
        } else {
            notice = L("\(leftOut.count) videos in these folders were never edited, so they aren't listed.")
        }
    }

    func remove(_ item: Item) {
        guard !item.isInRun else { return }
        all.removeAll { $0.id == item.id }
        items.removeAll { $0.id == item.id }
    }

    /// Empties the list (not while exporting).
    func clear() {
        guard !isRunning else { return }
        all.removeAll()
        items.removeAll()
        notice = nil
        summary = nil
    }

    /// Looks again at the videos without an edit of yours (back from
    /// opening one in the editor).
    func recheck() {
        let unedited = all.filter { $0.state != .checking && ($0.editedAt == nil || $0.isAutomatic) }
        guard !unedited.isEmpty, !isRunning else { return }
        Task { [weak self] in
            let found = await Self.edits(unedited.map(\.url))
            guard let self, !self.isRunning else { return }
            var foundOne = false
            for (item, edit) in zip(unedited, found) where edit.savedAt != nil {
                item.take(edit)
                guard item.state == .neverEdited else { continue }
                item.state = .ready
                foundOne = true
            }
            if foundOne { self.arrange() }
        }
    }

    // MARK: Running

    func start() {
        guard !isRunning else { return }
        let run = startsAgain ? exportedItems : items.filter(\.isExportable)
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
        runAutoEdit = editsUnedited ? VideoAutoEdit.Options(captions: addsCaptions, language: Settings.videoCaptionLanguage) : nil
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
            case .waiting: item.state = item.idleState
            case .exporting:
                if let job = item.job {
                    VideoExportQueue.shared.cancel(job)
                } else {
                    preparing?.cancel()
                    item.captions = nil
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
        // No transcript for a video that won't be exported.
        if item.getsAutomaticEdit, isLeftAlone(item.recordingName) {
            item.state = .skipped(plainDestination(for: item.recordingName))
            return exportNext()
        }
        let settings = runSettings
        let autoEdit = runAutoEdit
        let report: @Sendable (VideoCaptionTranscriber.Stage) -> Void = { [weak item] stage in
            Task { @MainActor in
                guard let item, item.state == .exporting, item.job == nil else { return }
                item.captions = VideoCaptionJob(stage: stage)
            }
        }
        preparing = Task { [weak self] in
            let prepared = await Self.prepare(item.url, autoEdit: autoEdit, progress: report)
            // Stopped meanwhile (and maybe started again).
            guard !Task.isCancelled, let self, self.isRunning, self.current === item, item.state == .exporting else { return }
            item.captions = nil
            let project: VideoDemoProject
            let recording: VideoDemoRecordingMetadata?
            let separate: Bool
            switch prepared {
            case .success(let value):
                (project, recording, separate) = (value.project, value.recording, value.hasVoiceAndSystem)
                item.isAutomatic = value.isAutomatic
                item.editedAt = value.editedAt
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
            // Captions asked for here show up somewhere, whatever the last
            // export from the editor left out.
            if item.isAutomatic, autoEdit?.captions == true, jobSettings.subtitles == nil { jobSettings.burnCaptions = true }
            let job = VideoExportQueue.shared.enqueue(project: project, recording: recording, settings: jobSettings, destination: destination, toClipboard: false, announces: false)
            item.job = job
            self.updateQuitToken()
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
        // One still being edited hasn't started exporting: quitting drops it.
        let waiting = items.filter { $0.state == .waiting || ($0.state == .exporting && $0.job == nil && $0.getsAutomaticEdit) }.count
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
        preparing?.cancel()
        for item in items where item.state == .waiting || (item.state == .exporting && item.job == nil) {
            item.captions = nil
            item.state = item.idleState
        }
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
            case .skip: if isLeftAlone(recordingName) { return nil }
            case .keepBoth: url = numbered(base, avoiding: { taken($0) || exists($0) })
            }
        } else {
            url = numbered(base, avoiding: { taken($0) || (self.existingFile != .replace && exists($0)) })
        }
        names.insert(url.lastPathComponent.lowercased())
        return url
    }

    /// A video with its name is there, and those are skipped.
    private func isLeftAlone(_ recordingName: String) -> Bool {
        let plain = plainDestination(for: recordingName)
        return existingFile == .skip && !names.contains(plain.lastPathComponent.lowercased())
            && FileManager.default.fileExists(atPath: plain.path)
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

    /// What's known about a video's edit.
    struct Edit: Sendable {
        /// When it was last saved (nil: never edited).
        var savedAt: Date?
        var isAutomatic = false
        var isRecording = false
    }

    /// Reads the drafts away from the main thread.
    nonisolated static func edits(_ urls: [URL]) async -> [Edit] {
        await Task.detached(priority: .userInitiated) {
            urls.map { url in
                let draft = VideoDemoDraftStore.load(for: url)
                return Edit(savedAt: draft?.savedAt, isAutomatic: draft?.automatic == true, isRecording: VideoDemoSidecarStore.load(for: url) != nil)
            }
        }.value
    }

    struct Prepared {
        let project: VideoDemoProject
        let recording: VideoDemoRecordingMetadata?
        /// The voice and the computer sound were recorded apart (the sound
        /// files can be saved).
        let hasVoiceAndSystem: Bool
        /// Shotnix made the edit.
        var isAutomatic = false
        var editedAt: Date?
    }

    struct PrepareFailure: Error {
        let message: String
    }

    /// The video's project as its editor would export it: the saved edit,
    /// for the file where it is now, with the recording's pointer path.
    /// With `autoEdit`, a video without an edit of yours gets one, saved
    /// like the editor's so it can be opened and changed.
    nonisolated static func prepare(
        _ url: URL,
        autoEdit: VideoAutoEdit.Options? = nil,
        progress: @escaping @Sendable (VideoCaptionTranscriber.Stage) -> Void = { _ in }
    ) async -> Result<Prepared, PrepareFailure> {
        let canonical = VideoFileIdentity.canonicalURL(url)
        guard FileManager.default.fileExists(atPath: canonical.path) else {
            return .failure(PrepareFailure(message: VideoExportFailure.missingSource))
        }
        var (draft, recording): (VideoDemoDraftRecord?, VideoDemoRecordingMetadata?) = await Task.detached(priority: .userInitiated) {
            let recording = VideoDemoSidecarStore.load(for: canonical).map { VideoDemoSidecarStore.recordLocation(of: $0, for: canonical) }
            return (VideoDemoDraftStore.load(for: canonical), recording)
        }.value
        if let autoEdit, draft == nil || draft?.automatic == true {
            do {
                let made = try await VideoAutoEdit.project(for: canonical, recording: recording, options: autoEdit, previous: draft?.project, progress: progress)
                try Task.checkCancellation()
                // Opened in the editor while its captions were made: that
                // edit is yours now, and wins.
                let now = VideoDemoDraftStore.load(for: canonical)
                if let now, now.automatic != true {
                    draft = now
                } else {
                    var saved = made
                    // Drafts leave the pointer path in the recording's data.
                    if let recording, recording.cursorSamples == saved.cursorSamples { saved.cursorSamples = [] }
                    VideoDemoDraftStore.save(saved, for: canonical, automatic: true)
                    draft = VideoDemoDraftRecord(sourcePath: canonical.path, savedAt: Date(), project: made, automatic: true)
                }
            } catch {
                return .failure(PrepareFailure(message: error.localizedDescription))
            }
        }
        guard let draft else {
            return .failure(PrepareFailure(message: L("Its edit can't be found anymore. Open it in the video editor, then export again.")))
        }
        let project = draft.project(sourcePath: canonical.path, recording: recording)
        let asset = AVURLAsset(url: project.sourceURL)
        var counts: [Int] = []
        for track in (try? await asset.loadTracks(withMediaType: .audio)) ?? [] {
            let formats = (try? await track.load(.formatDescriptions)) ?? []
            counts.append(Int(formats.first.flatMap { CMAudioFormatDescriptionGetStreamBasicDescription($0)?.pointee.mChannelsPerFrame } ?? 2))
        }
        let kinds = counts.isEmpty ? [] : VideoAudioKind.resolve(recorded: recording?.audioTracks, channelCounts: counts)
        return .success(Prepared(project: project, recording: recording, hasVoiceAndSystem: kinds.contains(.microphone) && kinds.contains(.system), isAutomatic: draft.automatic == true, editedAt: draft.savedAt))
    }

    private static var isRunningTests: Bool { NSClassFromString("XCTestCase") != nil }
}
