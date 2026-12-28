import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// The Export Several Videos window. Closing it while videos export leaves
/// them exporting; opening it again shows where they are.
@MainActor
final class VideoBatchExportWindowController: NSWindowController, NSWindowDelegate {
    static let shared = VideoBatchExportWindowController()

    private init() {
        let model = VideoBatchExport.shared
        let hostingController = NSHostingController(rootView: VideoBatchExportView(model: model))
        let window = NSWindow(contentViewController: hostingController)
        window.title = L("Export Several Videos")
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.backgroundColor = ShotnixTheme.stageTopColor
        window.isOpaque = false
        window.setContentSize(NSSize(width: 600, height: 700))
        window.minSize = NSSize(width: 540, height: 520)
        window.center()
        window.isReleasedWhenClosed = false
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        window.setFrameAutosaveName("ShotnixBatchExport")
        super.init(window: window)
        window.delegate = self
        model.isShown = { [weak window] in window.map { $0.isVisible && !$0.isMiniaturized } ?? false }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func show(adding urls: [URL] = []) {
        NSApp.ensureForegroundCapable()
        NSApp.activate(ignoringOtherApps: true)
        if !urls.isEmpty { VideoBatchExport.shared.add(urls) }
        window?.makeKeyAndOrderFront(nil)
    }

    func windowDidBecomeKey(_ notification: Notification) {
        // Back from opening a recording in the editor: it may have an edit now.
        VideoBatchExport.shared.recheck()
    }

    func windowWillClose(_ notification: Notification) {
        NSApp.restoreBackgroundOnlyActivationPolicyIfNeeded(excluding: notification.object as? NSWindow)
    }
}

struct VideoBatchExportView: View {
    @ObservedObject var model: VideoBatchExport
    @State private var dropTargeted = false

    /// Asks for recordings or folders, starting in `start` (empty when
    /// cancelled). Tests answer in its place.
    static var chooseVideos: @MainActor (_ start: URL) -> [URL] = { start in
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowedContentTypes = [.mpeg4Movie, .quickTimeMovie, .movie]
        panel.directoryURL = start
        panel.message = L("Choose recordings, or folders of them.")
        return panel.runModal() == .OK ? panel.urls : []
    }

    /// Asks for the folder the videos go to (nil when cancelled).
    static var chooseFolder: @MainActor (_ current: URL) -> URL? = { current in
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.directoryURL = current
        return panel.runModal() == .OK ? panel.url : nil
    }

    var body: some View {
        ZStack {
            ShotnixHUDBackground()
                .ignoresSafeArea()

            VStack(spacing: 0) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        header
                        videos
                        if let notice = model.notice {
                            PreferenceFootnote(text: notice)
                        }
                        unedited
                        PreferenceFootnote(text: uneditedNote)
                        exportSettings
                        PreferenceFootnote(text: L("Captions, subtitle files and sound files follow your last export from the editor."))
                        destination
                        PreferenceFootnote(text: namingNote)
                    }
                    .padding(.horizontal, 22)
                    .padding(.top, 34)
                    .padding(.bottom, 22)
                    .frame(maxWidth: 620, alignment: .topLeading)
                    .frame(maxWidth: .infinity, alignment: .top)
                }

                Divider()
                    .overlay(ShotnixTheme.ink(0.08))

                footer
                    .padding(.horizontal, 22)
                    .padding(.vertical, 14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(ShotnixTheme.shade(0.18))
            }
        }
        .overlay {
            if dropTargeted {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.accentColor, lineWidth: 3)
                    .padding(6)
                    .allowsHitTesting(false)
            }
        }
        .onDrop(of: [.fileURL], isTargeted: $dropTargeted, perform: drop)
        .frame(minWidth: 540, minHeight: 520)
    }

    // MARK: Sections

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(L("Export Several Videos"))
                .font(.system(size: 20, weight: .bold))
                .foregroundStyle(ShotnixTheme.ink(0.92))
            Text(L("Export your recordings one after another, each with its own edit and all with the same settings."))
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(ShotnixTheme.ink(0.55))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var videos: some View {
        PreferenceSection(L("Videos")) {
            if model.items.isEmpty {
                emptyList
            } else {
                ForEach(Array(model.items.enumerated()), id: \.element.id) { index, item in
                    if index > 0 { PreferenceDivider() }
                    VideoBatchRow(item: item, model: model)
                }
            }
            PreferenceDivider()
            HStack(spacing: 10) {
                Button(L("Add Videos…")) { addVideos() }
                    .buttonStyle(.bordered)
                Spacer(minLength: 8)
                if !model.items.isEmpty, !model.isRunning {
                    Button(L("Clear List")) { model.clear() }
                        .buttonStyle(.borderless)
                }
            }
            .controlSize(.small)
            .padding(.horizontal, 12)
            .frame(minHeight: 44)
        }
    }

    private var emptyList: some View {
        VStack(spacing: 6) {
            Image(systemName: "square.and.arrow.down.on.square")
                .font(.system(size: 26, weight: .regular))
                .foregroundStyle(ShotnixTheme.ink(0.4))
            Text(L("Drop recordings or folders here"))
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(ShotnixTheme.ink(0.78))
        }
        .padding(.horizontal, 24)
        .frame(maxWidth: .infinity, minHeight: 130)
    }

    /// What happens to recordings that have no edit.
    private var unedited: some View {
        PreferenceSection(L("Recordings You Haven't Edited")) {
            PreferenceRow(L("Edit them for me")) {
                Toggle("", isOn: $model.editsUnedited)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .accessibilityLabel(L("Edit them for me"))
            }
            if model.editsUnedited {
                PreferenceDivider()
                PreferenceRow(L("Add captions"), detail: L("Transcribed on this Mac · \(Self.captionLanguage)")) {
                    Toggle("", isOn: $model.addsCaptions)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .accessibilityLabel(L("Add captions"))
                }
            }
        }
        .allowsHitTesting(!model.isRunning)
        .opacity(model.isRunning ? 0.55 : 1)
    }

    private var uneditedNote: String {
        model.editsUnedited
            ? L("They get the look and zooms a new recording opens with, and you can change each one in the editor afterwards. Recordings you've opened there keep your edit.")
            : L("They're skipped. Turn this on to give them the look and zooms a new recording opens with.")
    }

    /// The language chosen for captions in the editor.
    private static var captionLanguage: String {
        let chosen = Settings.videoCaptionLanguage
        return chosen.isEmpty ? VideoEditorModel.systemLanguageTitle : Locale.current.localizedString(forIdentifier: chosen) ?? chosen
    }

    private var exportSettings: some View {
        PreferenceSection(L("Export Settings")) {
            PreferenceRow(L("Resolution")) {
                PreferenceSegmentedSelector(
                    selection: $model.settings.resolution,
                    options: VideoExportSettings.Resolution.allCases.map { PreferenceOption(value: $0, title: $0.title) },
                    width: 260
                )
            }
            PreferenceDivider()
            PreferenceRow(L("Frame rate")) {
                PreferenceSegmentedSelector(
                    selection: $model.settings.fps,
                    options: VideoExportSettings.frameRates.map { PreferenceOption(value: $0, title: "\($0) fps") }, // l10n-ignore: "fps" is the same in every language
                    width: 200
                )
            }
            PreferenceDivider()
            VStack(alignment: .leading, spacing: 0) {
                PreferenceRow(L("Quality")) {
                    let options = VideoExportSettings.Quality.allCases.map { PreferenceOption(value: $0, title: $0.title) }
                    PreferenceSegmentedSelector(selection: $model.settings.quality, options: options, width: Self.segmentedWidth(fitting: options, minimum: 230))
                }
                // Its own line: the long languages don't fit it beside the buttons.
                Text(model.settings.quality.detail)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(ShotnixTheme.ink(0.45))
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 12)
                    .padding(.top, -6)
                    .padding(.bottom, 10)
            }
            PreferenceDivider()
            PreferenceRow(L("Encoding")) {
                PreferenceSegmentedSelector(
                    selection: $model.settings.codec,
                    options: VideoExportSettings.Codec.allCases.map { PreferenceOption(value: $0, title: $0.title) },
                    width: 160
                )
            }
        }
        // Settled for the run: dimmed rather than disabled, which would
        // grey the chosen button out under its white text.
        .allowsHitTesting(!model.isRunning)
        .opacity(model.isRunning ? 0.55 : 1)
    }

    private var destination: some View {
        PreferenceSection(L("Save To")) {
            PreferenceRow(L("Folder"), detail: (model.folder.path as NSString).abbreviatingWithTildeInPath) {
                Button(L("Choose...")) {
                    if let url = Self.chooseFolder(model.folder) { model.folder = url }
                }
                .buttonStyle(.bordered)
            }
            PreferenceDivider()
            PreferenceRow(L("If the name is taken")) {
                let options = VideoBatchExport.ExistingFile.allCases.map { PreferenceOption(value: $0, title: $0.title) }
                PreferenceMenuSelector(selection: $model.existingFile, options: options, width: PreferenceMenuSelector.width(fitting: options, minimum: 130))
            }
        }
        .disabled(model.isRunning)
    }

    /// Each segment wide enough for the longest title ("Social Media").
    static func segmentedWidth<Value>(fitting options: [PreferenceOption<Value>], minimum: CGFloat) -> CGFloat {
        let font = NSFont.systemFont(ofSize: 12, weight: .semibold)
        let widest = options.map { ceil(($0.title as NSString).size(withAttributes: [.font: font]).width) }.max() ?? 0
        return max(minimum, (widest + 20) * CGFloat(options.count) + 4)
    }

    private var namingNote: String {
        guard let first = model.items.first else { return L("Videos are named as when you export from the editor.") }
        let example = "\(VideoEditorModel.exportBaseName(recordingName: first.recordingName)).mp4"
        return L("Videos are named as when you export from the editor, like “\(example)”.")
    }

    private var footer: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                if let status = footerStatus {
                    Text(status)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(ShotnixTheme.ink(0.8))
                        .monospacedDigit()
                }
                if model.isRunning {
                    Text(L("Your Mac stays awake until the last one is done. You can close this window."))
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(ShotnixTheme.ink(0.5))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            if model.isRunning {
                Button(L("Stop")) { model.stop() }
                    .controlSize(.large)
            } else {
                Button(model.startsAgain ? L("Export Again") : L("Start Export")) { model.start() }
                    .controlSize(.large)
                    .keyboardShortcut(.defaultAction)
                    .disabled(model.exportableCount == 0 && !model.startsAgain)
            }
        }
    }

    private var footerStatus: String? {
        if model.isRunning, let position = model.runPosition {
            return L("Exporting video \(position.index) of \(position.total)")
        }
        if let summary = model.summary { return summary }
        let count = model.exportableCount
        return count > 0 ? L("Videos to export: \(count)") : nil
    }

    // MARK: Adding

    private func addVideos() {
        let urls = Self.chooseVideos(URL(fileURLWithPath: Settings.autoSaveLocation, isDirectory: true))
        if !urls.isEmpty { model.add(urls) }
    }

    private func drop(_ providers: [NSItemProvider]) -> Bool {
        let providers = providers.filter { $0.canLoadObject(ofClass: URL.self) }
        guard !providers.isEmpty else { return false }
        Task { @MainActor in
            var urls: [URL] = []
            for provider in providers {
                if let url = await Self.fileURL(from: provider) { urls.append(url) }
            }
            model.add(urls)
        }
        return true
    }

    private static func fileURL(from provider: NSItemProvider) async -> URL? {
        await withCheckedContinuation { continuation in
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                continuation.resume(returning: url?.isFileURL == true ? url : nil)
            }
        }
    }
}

// MARK: - Row

private struct VideoBatchRow: View {
    @ObservedObject var item: VideoBatchExport.Item
    @ObservedObject var model: VideoBatchExport

    var body: some View {
        HStack(spacing: 10) {
            icon
                .frame(width: 18, height: 18)
            VStack(alignment: .leading, spacing: 3) {
                Text(item.fileName)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(ShotnixTheme.ink(item.state == .neverEdited && !item.isExportable ? 0.5 : 0.88))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(item.statusText)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(isProblem ? Color.orange : ShotnixTheme.ink(0.5))
                    .monospacedDigit()
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                if item.state == .exporting {
                    ProgressView(value: item.progress)
                        .progressViewStyle(.linear)
                        .controlSize(.mini)
                        .tint(Color.accentColor)
                }
            }
            Spacer(minLength: 8)
            actions
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, minHeight: 50, alignment: .leading)
    }

    private var isProblem: Bool {
        if case .failed = item.state { return true }
        return false
    }

    @ViewBuilder
    private var icon: some View {
        switch item.state {
        case .checking:
            ProgressView().controlSize(.small).scaleEffect(0.7)
        case .ready:
            Image(systemName: "film").foregroundStyle(ShotnixTheme.ink(0.6)).font(.system(size: 13))
        case .neverEdited:
            if item.isExportable {
                Image(systemName: "sparkles").foregroundStyle(ShotnixTheme.ink(0.6)).font(.system(size: 13))
            } else {
                Image(systemName: "minus.circle").foregroundStyle(ShotnixTheme.ink(0.4)).font(.system(size: 14))
            }
        case .waiting:
            Image(systemName: "clock").foregroundStyle(ShotnixTheme.ink(0.6)).font(.system(size: 13))
        case .exporting:
            ZStack {
                Circle().stroke(ShotnixTheme.ink(0.18), lineWidth: 2.5)
                Circle()
                    .trim(from: 0, to: min(max(item.progress, 0.03), 1))
                    .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            .padding(1)
        case .exported:
            Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.green).font(.system(size: 15))
        case .skipped:
            Image(systemName: "arrow.uturn.forward.circle").foregroundStyle(ShotnixTheme.ink(0.5)).font(.system(size: 14))
        case .failed:
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Color.orange).font(.system(size: 13))
        case .cancelled:
            Image(systemName: "xmark.circle").foregroundStyle(ShotnixTheme.ink(0.55)).font(.system(size: 14))
        }
    }

    @ViewBuilder
    private var actions: some View {
        HStack(spacing: 4) {
            if case .exported = item.state {
                Button {
                    NSWorkspace.shared.activateFileViewerSelecting(item.savedFiles)
                } label: {
                    Image(systemName: "folder").frame(width: 24, height: 24)
                }
                .buttonStyle(.borderless)
                .help(L("Show in Finder"))
                .accessibilityLabel(L("Show in Finder"))
            }
            if item.state == .neverEdited {
                Button(L("Open in Editor")) {
                    VideoDemoEditorWindowController.open(videoURL: item.url)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
            if !item.isInRun {
                Button {
                    model.remove(item)
                } label: {
                    Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).frame(width: 22, height: 24)
                }
                .buttonStyle(.borderless)
                .foregroundStyle(ShotnixTheme.ink(0.5))
                .help(L("Remove from the list"))
                .accessibilityLabel(L("Remove from the list"))
            }
        }
    }
}
