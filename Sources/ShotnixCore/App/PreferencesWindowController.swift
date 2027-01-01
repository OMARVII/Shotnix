import AppKit
import AVFoundation
import KeyboardShortcuts
import SwiftUI
import ServiceManagement

enum PreferencesTab: Int, CaseIterable {
    case general = 0
    case shortcuts = 1
    case screenshots = 2
    case recording = 3
    case about = 4

    var title: String {
        switch self {
        case .general: return L("General")
        case .shortcuts: return L("Shortcuts")
        case .screenshots: return L("Screenshots")
        case .recording: return L("Recording")
        case .about: return L("About")
        }
    }

    var symbolName: String {
        switch self {
        case .general: return "gearshape"
        case .shortcuts: return "keyboard"
        case .screenshots: return "camera"
        case .recording: return "record.circle"
        case .about: return "info.circle"
        }
    }
}

@MainActor
final class PreferencesSelectionModel: ObservableObject {
    @Published var selectedTab: PreferencesTab = .general
}

@MainActor
final class PreferencesWindowController: NSWindowController, NSWindowDelegate {
    
    static let shared = PreferencesWindowController()

    private let selection = PreferencesSelectionModel()
    
    private init() {
        let hostingController = NSHostingController(rootView: PreferencesRootView(selection: selection))
        let window = NSWindow(contentViewController: hostingController)
        window.title = L("Shotnix Preferences")
        window.styleMask = [.titled, .closable, .resizable, .fullSizeContentView]
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.backgroundColor = ShotnixTheme.stageTopColor
        window.isOpaque = false
        window.isMovableByWindowBackground = true
        window.setContentSize(NSSize(width: 560, height: 620))
        window.minSize = NSSize(width: 520, height: 520)
        window.center()
        window.isReleasedWhenClosed = false
        // Opening Settings brings the window to the desktop the user is on,
        // also over a full-screen app. Left on another desktop it stayed
        // there, and the menu's Settings button seemed to do nothing.
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        
        super.init(window: window)
        window.delegate = self
    }
    
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    func show(tab: PreferencesTab = .general) {
        NSApp.ensureForegroundCapable()
        NSApp.activate(ignoringOtherApps: true)

        selection.selectedTab = tab
        window?.makeKeyAndOrderFront(nil)
    }
    
    func windowWillClose(_ notification: Notification) {
        NSApp.restoreBackgroundOnlyActivationPolicyIfNeeded(excluding: notification.object as? NSWindow)
    }
}

// MARK: - SwiftUI Views

struct PreferencesRootView: View {
    @ObservedObject var selection: PreferencesSelectionModel

    var body: some View {
        ZStack {
            ShotnixHUDBackground()
                .ignoresSafeArea()

            VStack(spacing: 0) {
                PreferencesTabStrip(selectedTab: $selection.selectedTab)

                Divider()
                    .overlay(ShotnixTheme.ink(0.08))

                Group {
                    switch selection.selectedTab {
                    case .general:
                        GeneralSettingsView()
                    case .shortcuts:
                        ShortcutsSettingsView()
                    case .screenshots:
                        ScreenshotsSettingsView()
                    case .recording:
                        RecordingSettingsView()
                    case .about:
                        AboutSettingsView()
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(minWidth: 520, idealWidth: 560, minHeight: 520, idealHeight: 620)
    }
}

struct PreferencesTabStrip: View {
    @Binding var selectedTab: PreferencesTab

    var body: some View {
        GeometryReader { proxy in
            let available = max(320, proxy.size.width - 118)
            let tabWidth = Self.tabWidth(fitting: available)
            let count = CGFloat(PreferencesTab.allCases.count)
            HStack(spacing: 8) {
                ForEach(PreferencesTab.allCases, id: \.self) { tab in
                    PreferencesTabButton(
                        tab: tab,
                        width: tabWidth,
                        isSelected: selectedTab == tab,
                        action: { selectedTab = tab }
                    )
                }
            }
            .frame(width: min(count * tabWidth + (count - 1) * 8, available))
            .position(x: proxy.size.width / 2, y: 46)
        }
        .frame(height: 86)
        .background(ShotnixTheme.shade(0.12))
    }

    /// 74 pt per tab as designed. When a translated title needs more, every
    /// tab widens as far as the window allows (titles still shrink to fit).
    static func tabWidth(fitting available: CGFloat) -> CGFloat {
        let font = NSFont.systemFont(ofSize: 11, weight: .semibold)
        let widest = PreferencesTab.allCases
            .map { ceil(($0.title as NSString).size(withAttributes: [.font: font]).width) }
            .max() ?? 0
        let count = CGFloat(PreferencesTab.allCases.count)
        let room = (available - 8 * (count - 1)) / count
        return max(74, min(widest + 4, room))
    }
}

private struct PreferencesTabButton: View {
    let tab: PreferencesTab
    let width: CGFloat
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 5) {
                Image(systemName: tab.symbolName)
                    .font(.system(size: 18, weight: .semibold))
                    .frame(height: 20)

                Text(tab.title)
                    .font(.system(size: 11, weight: .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .foregroundStyle(isSelected ? Color.accentColor : ShotnixTheme.ink(0.62))
            .frame(width: width, height: 56)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(isSelected ? ShotnixTheme.ink(0.08) : Color.clear)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(isSelected ? Color.accentColor.opacity(0.35) : Color.clear, lineWidth: 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
        .help(tab.title)
    }
}

private struct PreferencesPane<Content: View>: View {
    let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                content
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 22)
            .frame(maxWidth: 560, alignment: .topLeading)
            .frame(maxWidth: .infinity, alignment: .top)
        }
    }
}

private struct PreferencesPaneWithFooter<Content: View, Footer: View>: View {
    let content: Content
    let footer: Footer

    init(
        @ViewBuilder content: () -> Content,
        @ViewBuilder footer: () -> Footer
    ) {
        self.content = content()
        self.footer = footer()
    }

    var body: some View {
        VStack(spacing: 0) {
            PreferencesPane {
                content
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
}

struct PreferenceSection<Content: View>: View {
    let title: String
    let content: Content

    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(ShotnixTheme.ink(0.86))

            VStack(spacing: 0) {
                content
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(ShotnixTheme.ink(0.055), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(ShotnixTheme.ink(0.08), lineWidth: 1)
            )
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct PreferenceRow<Trailing: View>: View {
    let title: String
    let detail: String?
    let trailing: Trailing

    init(_ title: String, detail: String? = nil, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.detail = detail
        self.trailing = trailing()
    }

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(ShotnixTheme.ink(0.88))
                    .lineLimit(1)

                if let detail {
                    Text(detail)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(ShotnixTheme.ink(0.45))
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }

            Spacer(minLength: 12)

            trailing
                .controlSize(.small)
        }
        .frame(maxWidth: .infinity, minHeight: detail == nil ? 44 : 50, alignment: .leading)
        .padding(.horizontal, 12)
    }
}

struct PreferenceDivider: View {
    var body: some View {
        Divider()
            .overlay(ShotnixTheme.ink(0.08))
            .padding(.leading, 12)
    }
}

struct PreferenceFootnote: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(ShotnixTheme.ink(0.45))
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 2)
    }
}

struct PreferenceOption<Value: Hashable>: Identifiable {
    let value: Value
    let title: String

    var id: Value { value }
}

struct PreferenceMenuSelector<Value: Hashable>: View {
    @Binding var selection: Value
    let options: [PreferenceOption<Value>]
    var width: CGFloat = 156
    var isEnabled = true

    private var selectedTitle: String {
        options.first { $0.value == selection }?.title ?? options.first?.title ?? ""
    }

    var body: some View {
        Menu {
            ForEach(options) { option in
                Button {
                    selection = option.value
                } label: {
                    Text(option.title)
                }
            }
        } label: {
            HStack(spacing: 8) {
                Text(selectedTitle)
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)

                Spacer(minLength: 6)

                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(ShotnixTheme.ink(isEnabled ? 0.44 : 0.22))
            }
            .foregroundStyle(ShotnixTheme.ink(isEnabled ? 0.86 : 0.34))
            .padding(.horizontal, 10)
            .frame(width: width, height: 28)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(ShotnixTheme.ink(isEnabled ? 0.08 : 0.045))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(ShotnixTheme.ink(isEnabled ? 0.10 : 0.05), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
    }
}

extension PreferenceMenuSelector {
    /// Wide enough for the longest title, as a pop-up button sizes itself to
    /// its menu, and never narrower than the other selectors.
    static func width(fitting options: [PreferenceOption<Value>], minimum: CGFloat = 156) -> CGFloat {
        let font = NSFont.systemFont(ofSize: 12, weight: .semibold)
        let widest = options.map { ceil(($0.title as NSString).size(withAttributes: [.font: font]).width) }.max() ?? 0
        // The padding, the gaps and spacer before the chevron, the chevron.
        return max(minimum, widest + 52)
    }
}

struct PreferenceSegmentedSelector<Value: Hashable>: View {
    @Binding var selection: Value
    let options: [PreferenceOption<Value>]
    var width: CGFloat = 156

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options) { option in
                Button {
                    selection = option.value
                } label: {
                    Text(option.title)
                        .font(.system(size: 12, weight: .semibold))
                        .lineLimit(1)
                        .frame(maxWidth: .infinity)
                        .frame(height: 24)
                        .foregroundStyle(option.value == selection ? Color.white : ShotnixTheme.ink(0.58))
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(option.value == selection ? Color.accentColor.opacity(0.95) : Color.clear)
                        )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2)
        .frame(width: width, height: 28)
        .background(ShotnixTheme.ink(0.07), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(ShotnixTheme.ink(0.10), lineWidth: 1)
        )
    }
}

struct GeneralSettingsView: View {
    @AppStorage("playSounds") var playSounds = true
    @AppStorage("showMenuBarIcon") var showMenuBarIcon = true
    @AppStorage("hideDesktopIconsWhileCapturing") var hideDesktopIcons = false
    @AppStorage("afterCaptureShowOverlay") var showOverlay = true
    @AppStorage("afterCaptureSaveAutomatically") var saveAutomatically = true
    @AppStorage("overlayOnLeft") var overlayOnLeft = true
    @AppStorage("overlayTimeout") var overlayTimeout: Double = 6.0
    
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var language = AppLanguage().choice
    @State private var appearance = ShotnixAppearance.current

    /// System Default, named after the Mac's language, then each language in
    /// its own words.
    static func languageOptions(system: String = AppLanguage.systemLanguage()) -> [PreferenceOption<String?>] {
        [PreferenceOption(value: nil, title: L("System Default (\(AppLanguage.localizedName(system)))"))]
            + AppLanguage.all.map { PreferenceOption(value: $0, title: AppLanguage.endonym($0)) }
    }

    var body: some View {
        PreferencesPane {
            PreferenceSection(L("Shotnix appearance")) {
                HStack(spacing: 12) {
                    Text(L("Shotnix appearance"))
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(ShotnixTheme.ink(0.88))
                        .lineLimit(1)
                    Spacer(minLength: 12)
                    PreferenceAppearancePicker(selection: Binding(get: { appearance }, set: chooseAppearance))
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 11)
            }

            PreferenceFootnote(text: L("Auto follows your Mac's appearance."))

            PreferenceSection(L("Language")) {
                PreferenceRow(L("Language")) {
                    let options = Self.languageOptions()
                    PreferenceMenuSelector(
                        selection: Binding(get: { language }, set: chooseLanguage),
                        options: options,
                        width: PreferenceMenuSelector.width(fitting: options)
                    )
                }
            }
            // Coming back from System Settings, where Shotnix's language can be set too.
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                language = AppLanguage().choice
            }

            PreferenceFootnote(text: L("Shotnix restarts to switch languages. You can also set it in System Settings → General → Language & Region → Applications."))

            PreferenceSection(L("Startup")) {
                PreferenceRow(L("Launch Shotnix at login")) {
                    Toggle("", isOn: $launchAtLogin)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .onChange(of: launchAtLogin) { newValue in
                            do {
                                if newValue { try SMAppService.mainApp.register() }
                                else { try SMAppService.mainApp.unregister() }
                            } catch {
                                launchAtLogin.toggle()
                            }
                        }
                }
            }

            PreferenceSection(L("Sounds")) {
                PreferenceRow(L("Play capture sound")) {
                    Toggle("", isOn: $playSounds)
                        .labelsHidden()
                        .toggleStyle(.switch)
                }
            }

            PreferenceSection(L("Menu Bar")) {
                PreferenceRow(L("Show menu bar icon")) {
                    Toggle("", isOn: $showMenuBarIcon)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .onChange(of: showMenuBarIcon) { newValue in
                            guard !newValue else { return }
                            DispatchQueue.main.async {
                                confirmHideMenuBarIcon()
                            }
                        }
                }

                PreferenceDivider()

                PreferenceRow(L("Hide desktop icons in screenshots")) {
                    Toggle("", isOn: $hideDesktopIcons)
                        .labelsHidden()
                        .toggleStyle(.switch)
                }
            }

            PreferenceSection(L("After Capture")) {
                PreferenceRow(L("Show Quick Access Overlay")) {
                    Toggle("", isOn: $showOverlay)
                        .labelsHidden()
                        .toggleStyle(.switch)
                }

                PreferenceDivider()

                PreferenceRow(L("Save automatically")) {
                    Toggle("", isOn: $saveAutomatically)
                        .labelsHidden()
                        .toggleStyle(.switch)
                }

                PreferenceDivider()

                PreferenceRow(L("Overlay position")) {
                    PreferenceSegmentedSelector(
                        selection: $overlayOnLeft,
                        options: [
                            PreferenceOption(value: true, title: L("Left")),
                            PreferenceOption(value: false, title: L("Right"))
                        ]
                    )
                }

                PreferenceDivider()

                PreferenceRow(L("Auto-dismiss overlay")) {
                    PreferenceMenuSelector(
                        selection: $overlayTimeout,
                        options: [
                            PreferenceOption(value: 3.0, title: L("\(3) seconds")),
                            PreferenceOption(value: 6.0, title: L("\(6) seconds")),
                            PreferenceOption(value: 10.0, title: L("\(10) seconds")),
                            PreferenceOption(value: 30.0, title: L("\(30) seconds")),
                            PreferenceOption(value: -1.0, title: L("Never"))
                        ]
                    )
                }
            }

            PreferenceFootnote(text: L("Choose what happens immediately after taking a screenshot."))
        }
    }

    /// Every open window turns light or dark at once.
    private func chooseAppearance(_ choice: ShotnixAppearance) {
        appearance = choice
        ShotnixAppearance.current = choice
        ShotnixAppearance.apply(choice)
    }

    /// Stored at once; Shotnix shows it after a restart, now or at the next launch.
    private func chooseLanguage(_ choice: String?) {
        language = choice
        AppLanguage().choice = choice
        guard let next = AppLanguage.languageAfterRestart(with: choice) else { return }
        DispatchQueue.main.async {
            offerRestart(toUse: next)
        }
    }

    private func offerRestart(toUse language: String) {
        let alert = NSAlert()
        alert.messageText = L("Restart Shotnix to use \(AppLanguage.endonym(language))?")
        alert.informativeText = L("Otherwise, Shotnix switches languages the next time it opens.")
        alert.addButton(withTitle: L("Restart Now"))
        alert.addButton(withTitle: L("Later")).keyEquivalent = "\u{1b}"
        if alert.runModal() == .alertFirstButtonReturn {
            AppRelaunch.restart(reopeningSettings: true)
        }
    }

    /// The status item is the app's only entry point — confirm before hiding it
    /// and explain how to get back (relaunching Shotnix reopens Preferences).
    private func confirmHideMenuBarIcon() {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = L("Hide the Menu Bar Icon?")
        alert.informativeText = L("The menu bar icon is Shotnix's main entry point. While it is hidden, open Shotnix again from Finder, Launchpad, or Spotlight to bring these Preferences back.")
        alert.addButton(withTitle: L("Hide Icon"))
        alert.addButton(withTitle: L("Cancel"))

        if alert.runModal() != .alertFirstButtonReturn {
            showMenuBarIcon = true
        }
    }
}
struct ShortcutsSettingsView: View {
    private var screenshotShortcuts: [ShotnixShortcut] {
        ShotnixShortcut.allCases.filter { $0.section == .screenshots }
    }

    private var toolShortcuts: [ShotnixShortcut] {
        ShotnixShortcut.allCases.filter { $0.section == .tools }
    }

    private var recordingShortcuts: [ShotnixShortcut] {
        ShotnixShortcut.allCases.filter { $0.section == .recording }
    }

    /// Shotnix's shortcuts on the keys of a macOS screenshot shortcut that is
    /// on. Kept up to date while the tab is open: the notice and the marks on
    /// the rows go the moment the last shared key is changed.
    @State private var clashes: [ShortcutClash] = []
    @State private var canRestoreAppleShortcuts = false

    private var sharedWithMacOS: Set<ShotnixShortcut> { Set(clashes.map(\.shortcut)) }

    private func refreshSharedKeys() {
        clashes = NativeShortcutManager.clashes
        canRestoreAppleShortcuts = NativeShortcutManager.someAppleShortcutsAreOff
    }

    var body: some View {
        PreferencesPaneWithFooter {
            if !clashes.isEmpty {
                SharedKeysNotice(keys: NativeShortcutManager.keyList(clashes)) {
                    NativeShortcutManager.disableByChoice()
                    refreshSharedKeys()
                }
            }

            ShortcutSection(title: L("Screenshots"), shortcuts: screenshotShortcuts, sharedWithMacOS: sharedWithMacOS)

            PreferenceFootnote(text: L("Hotkeys are system-wide and active while Shotnix is running. The ⌘⇧3 default works best after Apple's screenshot shortcut is disabled."))

            ShortcutSection(title: L("Recording"), shortcuts: recordingShortcuts, sharedWithMacOS: sharedWithMacOS)

            PreferenceFootnote(text: L("Recording shortcuts are unassigned by default — click a field to set one. Stop Recording also cancels recording setup. While recording, \(RecordingStopHotkey.displayText) always stops it, from any app."))

            ShortcutSection(title: L("Advanced Tools"), shortcuts: toolShortcuts, sharedWithMacOS: sharedWithMacOS)

            PreferenceFootnote(text: L("Capture Text and Scrolling Capture come without shortcuts, so ⌘⇧O and ⌘⇧S keep meaning Open and Save As in your other apps — click a field to set your own. Pressing the Scrolling Capture shortcut again finishes a scrolling capture."))
        } footer: {
            HStack {
                Button(L("Reset Defaults")) {
                    HotkeyManager.resetDefaults()
                    refreshSharedKeys()
                }
                .buttonStyle(.bordered)

                Spacer()

                Button(L("Restore Apple Shortcuts")) {
                    let environment = NativeShortcutManager.environment
                    if environment.restore() {
                        environment.showToast(L("Apple screenshot shortcuts restored."))
                    } else {
                        environment.showToast(L("Could not restore Apple shortcuts."))
                        environment.openKeyboardSettings()
                    }
                    refreshSharedKeys()
                }
                .buttonStyle(.bordered)
                // Nothing to bring back while they are all on.
                .disabled(!canRestoreAppleShortcuts)
                .help(L("Re-enable Apple's ⌘⇧3/4/5 screenshot shortcuts"))
            }
        }
        .onAppear(perform: refreshSharedKeys)
        // A new key in one of the fields, or a change made in System Settings
        // while Shotnix was in the background.
        .onReceive(NotificationCenter.default.publisher(for: NativeShortcutManager.shotnixShortcutDidChange).receive(on: DispatchQueue.main)) { _ in
            refreshSharedKeys()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refreshSharedKeys()
        }
    }
}

/// On the Shortcuts tab while Shotnix shares keys with macOS's own screenshot
/// shortcuts: says which keys, and offers both ways out. Changing the keys in
/// the fields below is one; the button is the other.
struct SharedKeysNotice: View {
    let keys: String
    let disableAppleShortcuts: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color(nsColor: .systemOrange))
                .padding(.top, 1)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 4) {
                Text(L("Shotnix and macOS both use \(keys)"))
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(ShotnixTheme.ink(0.9))
                    .fixedSize(horizontal: false, vertical: true)

                Text(L("Choose other keys for Shotnix below, or turn the macOS shortcuts off."))
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(ShotnixTheme.ink(0.62))
                    .fixedSize(horizontal: false, vertical: true)

                Button(L("Disable Apple Shortcuts"), action: disableAppleShortcuts)
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .padding(.top, 4)
            }

            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .systemOrange).opacity(0.10), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(Color(nsColor: .systemOrange).opacity(0.30), lineWidth: 1)
        )
    }
}

private struct ShortcutSection: View {
    let title: String
    let shortcuts: [ShotnixShortcut]
    var sharedWithMacOS: Set<ShotnixShortcut> = []

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(ShotnixTheme.ink(0.86))

            VStack(spacing: 0) {
                ForEach(shortcuts) { shortcut in
                    ShortcutRecorderRow(shortcut: shortcut, sharesKeysWithMacOS: sharedWithMacOS.contains(shortcut))

                    if shortcut.id != shortcuts.last?.id {
                        Divider()
                            .padding(.leading, 14)
                            .overlay(ShotnixTheme.ink(0.08))
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(ShotnixTheme.ink(0.055))
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(ShotnixTheme.ink(0.08), lineWidth: 1)
            )
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct ShortcutRecorderRow: View {
    let shortcut: ShotnixShortcut
    var sharesKeysWithMacOS = false

    var body: some View {
        HStack(spacing: 12) {
            Text(shortcut.title)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(ShotnixTheme.ink(0.88))
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)

            // Which fields to change, for someone who keeps macOS's shortcuts.
            if sharesKeysWithMacOS {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color(nsColor: .systemOrange))
                    .help(L("macOS uses these keys too"))
                    .accessibilityLabel(L("macOS uses these keys too"))
            }

            KeyboardShortcuts.Recorder("", name: shortcut.name)
                .frame(width: 134)
        }
        .frame(height: 42)
        .padding(.horizontal, 14)
    }
}
struct ScreenshotsSettingsView: View {
    @AppStorage("screenshotFormat") var screenshotFormat = "png"
    @AppStorage("jpegQuality") var jpegQuality: Double = 0.95
    @AppStorage("afterCaptureCopyToClipboard") var copyToClipboard = true
    @AppStorage("autoSaveLocation") var autoSaveLocation = ""
    @AppStorage("filenameTemplate") var filenameTemplate = Settings.defaultFilenameTemplate
    @AppStorage("hidesFileExtension") var hidesFileExtension = false
    @AppStorage("windowCaptureShadow") var windowCaptureShadow = true
    @AppStorage("timedCaptureDelaySeconds") var timedCaptureDelay = 5

    /// The folder, from the stored value this view watches: the row then
    /// shows a new folder the moment it's chosen. Read straight from
    /// `Settings`, it kept the old one until the tab was opened again.
    var displayLocation: String {
        Settings.autoSaveLocation(stored: autoSaveLocation)
    }

    /// Asks for a folder, starting in `current`. Nil when the person
    /// cancels. Tests answer in their place.
    static var chooseFolder: @MainActor (_ current: String) -> URL? = { current in
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.directoryURL = URL(fileURLWithPath: current)
        return panel.runModal() == .OK ? panel.url : nil
    }

    private var filenamePreview: String {
        let trimmed = filenameTemplate.trimmingCharacters(in: .whitespaces)
        let template = trimmed.isEmpty ? Settings.defaultFilenameTemplate : filenameTemplate
        let name = ImageExporter.renderFilenameTemplate(template)
        return hidesFileExtension ? name : "\(name).\(screenshotFormat)"
    }

    var body: some View {
        PreferencesPane {
            PreferenceSection(L("Export Format")) {
                PreferenceRow(L("Format")) {
                    // WebP is only offered where macOS can actually write it.
                    PreferenceMenuSelector(
                        selection: $screenshotFormat,
                        options: ImageExporter.availableFormats.map { format in
                            PreferenceOption(value: format, title: ["png": "PNG", "jpeg": "JPEG", "webp": "WebP"][format] ?? format.uppercased())
                        }
                    )
                }

                if screenshotFormat == "jpeg" {
                    PreferenceDivider()

                    PreferenceRow(L("JPEG Quality")) {
                        HStack(spacing: 8) {
                            Slider(value: $jpegQuality, in: 0.1...1.0)
                                .frame(width: 140)

                            Text(L("\(Int(jpegQuality * 100))%"))
                                .font(.system(size: 12, weight: .semibold, design: .monospaced))
                                .foregroundStyle(ShotnixTheme.ink(0.56))
                                .frame(width: 38, alignment: .trailing)
                        }
                    }
                }
            }

            PreferenceSection(L("Clipboard")) {
                PreferenceRow(L("Copy screenshots to clipboard")) {
                    Toggle("", isOn: $copyToClipboard)
                        .labelsHidden()
                        .toggleStyle(.switch)
                }
            }

            PreferenceFootnote(text: L("New screenshots are copied automatically. Turn this off if you only want to use the overlay or history actions."))

            CaptureSelectionPreferences()

            PreferenceSection(L("Window Capture")) {
                PreferenceRow(L("Shadow and transparent padding")) {
                    Toggle("", isOn: $windowCaptureShadow)
                        .labelsHidden()
                        .toggleStyle(.switch)
                }
            }

            PreferenceFootnote(text: L("Window captures are isolated — nothing overlapping shows through. With this on they get transparent padding and a soft drop shadow."))

            PreferenceSection(L("Timed Capture")) {
                PreferenceRow(L("Countdown")) {
                    PreferenceMenuSelector(
                        selection: $timedCaptureDelay,
                        options: [3, 5, 10].map { PreferenceOption(value: $0, title: L("\($0) seconds")) }
                    )
                }
            }

            PreferenceFootnote(text: L("Timed Capture selects the area first, then counts down before the shot — time to open menus or hover states. Esc cancels."))

            TextRecognitionPreferences()

            PreferenceSection(L("Save Location")) {
                PreferenceRow(L("Auto-save folder"), detail: displayLocation) {
                    Button(L("Choose...")) {
                        guard let url = Self.chooseFolder(displayLocation) else { return }
                        if Settings.setAutoSaveLocation(url.path) {
                            autoSaveLocation = Settings.autoSaveLocation
                        } else {
                            ToastWindow.show(message: L("Choose a writable folder for auto-save."))
                        }
                    }
                    .buttonStyle(.bordered)
                }
            }

            PreferenceFootnote(text: L("Directory where screenshots are saved if Auto-Save is enabled."))

            PreferenceSection(L("File Name")) {
                PreferenceRow(L("Template")) {
                    TextField("", text: $filenameTemplate, prompt: Text(Settings.defaultFilenameTemplate))
                        .textFieldStyle(.plain)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(ShotnixTheme.ink(0.86))
                        .padding(.horizontal, 10)
                        .frame(width: 230, height: 28)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(ShotnixTheme.ink(0.08))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .stroke(ShotnixTheme.ink(0.10), lineWidth: 1)
                        )
                }

                PreferenceDivider()

                PreferenceRow(L("Hide file extension")) {
                    Toggle("", isOn: $hidesFileExtension)
                        .labelsHidden()
                        .toggleStyle(.switch)
                }

                PreferenceDivider()

                PreferenceRow(L("Preview")) {
                    Text(filenamePreview)
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundStyle(ShotnixTheme.ink(0.56))
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }

            PreferenceFootnote(text: L("Used for screenshots and recordings. Tokens: %y year, %m month, %d day, %H hour, %M minute, %S second. Leave empty to restore the default."))

            PreferenceFootnote(text: L("Hide file extension leaves .png or .mp4 out of the names Finder shows for new files. If Finder is set to show all filename extensions, they still appear."))

            HistoryPreferences()
        }
    }
}

private struct MicrophoneOption: Identifiable {
    let id: String
    let name: String
}

private enum MicrophoneDeviceProvider {
    static var options: [MicrophoneOption] {
        let deviceTypes: [AVCaptureDevice.DeviceType]
        if #available(macOS 14.0, *) {
            deviceTypes = [.microphone, .externalUnknown]
        } else {
            deviceTypes = [.builtInMicrophone, .externalUnknown]
        }

        return AVCaptureDevice.DiscoverySession(
            deviceTypes: deviceTypes,
            mediaType: .audio,
            position: .unspecified
        )
        .devices
        .sorted { $0.localizedName.localizedCaseInsensitiveCompare($1.localizedName) == .orderedAscending }
        .map { MicrophoneOption(id: $0.uniqueID, name: $0.localizedName) }
    }
}

struct RecordingSettingsView: View {
    @AppStorage("recordingFPS") var fps = 60
    @AppStorage("recordingQuality") var quality = "high"
    @AppStorage("recordingShowsCursor") var showsCursor = true
    @AppStorage("recordingEditableCursor") var editableCursor = true
    @AppStorage("recordingSystemAudio") var systemAudio = false
    @AppStorage("recordingMicrophone") var microphone = false
    @AppStorage("recordingMicrophoneDeviceID") var microphoneDeviceID = ""
    @AppStorage("openVideoEditorAfterRecording") var openVideoEditorAfterRecording = true
    @AppStorage("autoZoomNewRecordings") var autoZoomNewRecordings = true
    @AppStorage("recordingKeystrokes") var keystrokes = false
    @AppStorage("recordingAllKeys") var allKeys = false
    @AppStorage("recordingCamera") var camera = false
    @AppStorage("recordingCameraDeviceID") var cameraDeviceID = ""
    @AppStorage("recordingCountdownSeconds") var countdown = 0
    @AppStorage("recordingHidesMenuBarIcons") var hidesMenuBarIcons = false
    @AppStorage("recordingHidesDesktopIcons") var hidesDesktopIcons = false
    @State private var keystrokeAccess = VideoKeystrokeFormatter.isAllowed

    private var microphones: [MicrophoneOption] { MicrophoneDeviceProvider.options }

    /// A full-display recording of the main screen at the chosen settings.
    private var sizeEstimate: String {
        let screen = NSScreen.main ?? NSScreen.screens.first
        let scale = screen?.backingScaleFactor ?? 2
        let size = screen?.frame.size ?? CGSize(width: 1512, height: 982)
        let bytes = RecordingSizeEstimate.bytesPerMinute(
            pixelWidth: Int(size.width * scale),
            pixelHeight: Int(size.height * scale),
            fps: fps,
            quality: RecordingQuality(rawValue: quality) ?? .high,
            systemAudio: systemAudio,
            microphone: microphone
        )
        return L("Full screen: \(RecordingSizeEstimate.label(bytesPerMinute: bytes))")
    }

    var body: some View {
        PreferencesPane {
            PreferenceSection(L("Video")) {
                PreferenceRow(L("Quality"), detail: sizeEstimate) {
                    PreferenceMenuSelector(
                        selection: $quality,
                        options: [
                            PreferenceOption(value: "balanced", title: L("Balanced")),
                            PreferenceOption(value: "high", title: L("High")),
                            PreferenceOption(value: "max", title: L("Max"))
                        ]
                    )
                }

                PreferenceDivider()

                PreferenceRow(L("Frame rate")) {
                    PreferenceSegmentedSelector(
                        selection: $fps,
                        options: [
                            PreferenceOption(value: 30, title: "30 fps"), // l10n-ignore: fps is never translated
                            PreferenceOption(value: 60, title: "60 fps") // l10n-ignore
                        ]
                    )
                }

                PreferenceDivider()

                PreferenceRow(L("Countdown")) {
                    PreferenceMenuSelector(
                        selection: $countdown,
                        options: Settings.recordingCountdownChoices.map {
                            PreferenceOption(value: $0, title: $0 == 0 ? L("Off") : L("\($0) seconds"))
                        }
                    )
                }

                PreferenceDivider()

                PreferenceRow(L("Show cursor")) {
                    Toggle("", isOn: $showsCursor)
                        .labelsHidden()
                        .toggleStyle(.switch)
                }

                PreferenceDivider()

                PreferenceRow(L("Editable cursor")) {
                    Toggle("", isOn: $editableCursor)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .disabled(!showsCursor)
                }

                PreferenceDivider()

                PreferenceRow(L("Open editor after recording")) {
                    Toggle("", isOn: $openVideoEditorAfterRecording)
                        .labelsHidden()
                        .toggleStyle(.switch)
                }

                PreferenceDivider()

                PreferenceRow(L("Auto-zoom new recordings")) {
                    Toggle("", isOn: $autoZoomNewRecordings)
                        .labelsHidden()
                        .toggleStyle(.switch)
                }

                PreferenceDivider()

                PreferenceRow(L("Show keyboard shortcuts")) {
                    HStack(spacing: 8) {
                        if keystrokes && !keystrokeAccess {
                            Button(L("Allow Access…")) {
                                VideoKeystrokeFormatter.requestAccess()
                                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
                            }
                            .controlSize(.small)
                        }
                        Toggle("", isOn: Binding(
                            get: { keystrokes },
                            set: { on in
                                keystrokes = on
                                if on && !VideoKeystrokeFormatter.isAllowed {
                                    VideoKeystrokeFormatter.requestAccess()
                                }
                                keystrokeAccess = VideoKeystrokeFormatter.isAllowed
                            }
                        ))
                        .labelsHidden()
                        .toggleStyle(.switch)
                    }
                }

                PreferenceDivider()

                PreferenceRow(L("Show all keys"), detail: L("Also records what you type")) {
                    Toggle("", isOn: $allKeys)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .disabled(!keystrokes)
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                keystrokeAccess = VideoKeystrokeFormatter.isAllowed
            }

            PreferenceFootnote(text: L("Editable cursor records the pointer separately so the editor can smooth it, resize it, and keep it crisp when zoomed — the video editor adds it back on export (the raw recording file has no pointer). Auto-zoom makes a fresh recording open already produced: the camera zooms to follow your clicks. Keyboard shortcuts records only ⌘, ⌃ and ⌥ combos (plus Esc and F-keys) so the editor can show them as keycaps; macOS asks for Accessibility access. Show all keys adds everything you type, and that text stays with the recording on your Mac — password fields are left out, but a password typed anywhere else isn't. High quality is the default; Max keeps more detail but creates larger files. The countdown gives you a moment after pressing Record; Esc cancels it. Stop a recording with \(RecordingStopHotkey.displayText) from any app — plain Esc stays with the app you're recording."))

            PreferenceSection(L("Audio")) {
                PreferenceRow(L("Record system audio")) {
                    Toggle("", isOn: $systemAudio)
                        .labelsHidden()
                        .toggleStyle(.switch)
                }

                PreferenceDivider()

                PreferenceRow(L("Record microphone")) {
                    Toggle("", isOn: $microphone)
                        .labelsHidden()
                        .toggleStyle(.switch)
                }

                PreferenceDivider()

                PreferenceRow(L("Microphone")) {
                    PreferenceMenuSelector(
                        selection: $microphoneDeviceID,
                        options: [PreferenceOption(value: "", title: L("System Default"))]
                            + microphones.map { PreferenceOption(value: $0.id, title: $0.name) },
                        width: 190,
                        isEnabled: microphone
                    )
                }
            }

            PreferenceFootnote(text: L("Microphone recording requires macOS microphone permission. System audio excludes Shotnix sounds to avoid feedback."))

            PreferenceSection(L("Camera")) {
                PreferenceRow(L("Record camera")) {
                    Toggle("", isOn: $camera)
                        .labelsHidden()
                        .toggleStyle(.switch)
                }

                PreferenceDivider()

                PreferenceRow(L("Camera")) {
                    PreferenceMenuSelector(
                        selection: $cameraDeviceID,
                        options: [PreferenceOption(value: "", title: L("System Default"))]
                            + CameraCapture.devices.map { PreferenceOption(value: $0.uniqueID, title: $0.localizedName) },
                        width: 190,
                        isEnabled: camera
                    )
                }
            }

            PreferenceFootnote(text: L("Your camera is recorded as its own layer: a live bubble shows while you record (it never appears in the screen capture), and the editor lets you move, resize, and restyle it — or hide it — afterwards."))

            PreferenceSection(L("Privacy")) {
                // Before macOS 26 other apps' menu bar icons are their own
                // windows: there's no leaving them out as one.
                if RecordingMenuBar.controlCenterHostsEveryItem {
                    PreferenceRow(L("Hide menu bar icons")) {
                        Toggle("", isOn: $hidesMenuBarIcons)
                            .labelsHidden()
                            .toggleStyle(.switch)
                    }

                    PreferenceDivider()
                }

                PreferenceRow(L("Hide desktop icons")) {
                    Toggle("", isOn: $hidesDesktopIcons)
                        .labelsHidden()
                        .toggleStyle(.switch)
                }
            }

            PreferenceFootnote(text: !RecordingMenuBar.controlCenterHostsEveryItem
                ? L("Hide desktop icons covers the files, folders and widgets on the display you record until the recording stops.")
                : !RecordingMenuBar.iconsCanBeLeftOutOnTheirOwn
                ? L("Hide menu bar icons leaves the whole menu bar out of the video, app menus included, while you still see it on your screen: on this version of macOS the icons can't be left out on their own. Hide desktop icons covers the files, folders and widgets on the display you record until the recording stops.")
                : L("Hide menu bar icons leaves the icons and the clock on the right of the menu bar out of the video, while you still see them on your screen. Hide desktop icons covers the files, folders and widgets on the display you record until the recording stops. The recording timer in the menu bar and the purple indicator beside it are always left out."))

            // Leftover video data (VideoDataCleanup.swift).
            PreferenceSection(L("Storage")) {
                VideoDataSettingsRow()
            }

            PreferenceFootnote(text: L("Clean Up lists what it would remove — the data of recordings Shotnix can't find, camera footage and pictures nothing uses, and clipboard exports older than a day — and asks first. On its own, Shotnix only removes clipboard exports older than a day; the data of your recordings stays until you clean it up here."))
        }
    }
}

struct AboutSettingsView: View {
    let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.41.0"
    
    var body: some View {
        PreferencesPane {
            HStack(spacing: 14) {
                Image(nsImage: NSImage(named: "NSApplicationIcon") ?? NSImage(systemSymbolName: "camera.viewfinder", accessibilityDescription: nil)!)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 58, height: 58)
                    .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))

                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: "Shotnix")
                        .font(.system(size: 22, weight: .bold))
                        .foregroundStyle(ShotnixTheme.ink(0.94))
                    Text(L("Version \(version)"))
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(ShotnixTheme.ink(0.48))
                }

                Spacer(minLength: 12)

                Button(L("Check for Updates")) {
                    (NSApp.delegate as? AppDelegate)?.checkForUpdates(nil)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(ShotnixTheme.ink(0.055), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(ShotnixTheme.ink(0.08), lineWidth: 1)
            )
            
            VStack(alignment: .leading, spacing: 8) {
                Text(L("What's New"))
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(ShotnixTheme.ink(0.86))
                
                ScrollView {
                    // The release notes stay in English (l10n-ignore); everything around them is localized.
                    Text(verbatim: """
                    Version 0.41.0
                    • Show all keys: what you type appears in your videos too, not only shortcuts
                    • Record Window picks a window by pointing at it, and Tab opens the list

                    Version 0.40.0
                    • Export Several Videos can edit recordings you never opened, with your look, zooms and captions
                    • Change your look, export again, and those edits follow it

                    Version 0.39.0
                    • Capture open menus, popovers, launcher panels and notifications
                    • Capture Window picks a menu or panel on its own, or a window with its open menus

                    Version 0.38.0
                    • The sound on the timeline is easy to see over any recording
                    • Hide the file extension of what you save, in Settings > Screenshots
                    • Esc closes a selection whichever app has the keyboard

                    Version 0.37.0
                    • Load an image or video from the clipboard, under Tools
                    • Window recordings show the views you open while recording

                    Version 0.36.1
                    • Type over a word in Edit by text to fix its spelling

                    Version 0.36.0
                    • Video clips play on your videos, with their sound

                    Version 0.35.0
                    • GIFs play on your videos, and pictures and GIFs can be dropped on the preview

                    Version 0.34.2
                    • A menu that's open when you start an area screenshot stays in the shot
                    • A callout's tail leaves the bubble as a full wedge at any angle

                    Version 0.34.1
                    • The picture's fades are in the clip panel, next to the sound's

                    Version 0.34.0
                    • Export Several Videos: export your edited recordings one after another, all with the same settings

                    Version 0.33.3
                    • Shotnix asks about macOS's screenshot shortcuts only when the keys really clash, and lets you keep both
                    • A prompt Shotnix opens by itself no longer leaves the menu and Settings dead until a restart
                    • "Hide menu bar icons" works on macOS 27
                    • Videos exported to an iCloud Drive folder are no longer hidden
                    • Clicking the speed field selects its number again on macOS 27

                    Version 0.33.2
                    • Settings shows a new save folder as soon as you choose it

                    Version 0.33.1
                    • Taking a screenshot no longer brings an open video editor, Settings or History in front of the app you're in

                    Version 0.33.0
                    • Light mode: Shotnix is light when your Mac is light and dark when it's dark
                    • Pick Auto, Light or Dark in Settings > General > Appearance

                    Version 0.32.0
                    • Freeze the screen while you select an area, so the shot shows the moment you pressed the shortcut
                    • Recordings can hide the menu bar icons (macOS 26) and the desktop icons
                    • The recording timer and macOS's purple indicator stay out of recordings on macOS 26
                    • Area screenshots on a Retina display are sharp wherever the selection lands

                    Version 0.31.1
                    • The one-time GitHub star ask also shows once after your third finished video export

                    Version 0.31.0
                    • Turn a sound up to 300%, with loud moments held back so they never crackle
                    • Even out loudness gets quiet recordings with a loud click all the way up
                    • The first screenshot after waking the Mac or plugging in a display is quick again

                    Version 0.30.0
                    • Type any speed, like 1.3×, in the field next to the speed buttons
                    • Text gets a font, a weight and a color, and a spotlight sets how far it dims
                    • The export can also save the voice and the computer sound as their own files

                    Version 0.29.0
                    • Enhance voice has Low cut and Presence sliders to shape how your voice sounds
                    • ⌘A selects the whole video, so one click sets the speed or sound of every clip
                    • Remove all clears every caption line, and the Transcript menu sits above the lines

                    Version 0.28.0
                    • The computer sound dips under your voice by itself, and a lane on the timeline shows every dip
                    • A clip or any part of the video can have its own Voice and Computer sound levels

                    Version 0.27.3
                    • Text in the screenshot editor can have an outline that stands out on any background
                    • New installs save every screenshot as a file, and Shotnix says once where an unsaved one went
                    • Save on the preview no longer makes a second copy of an auto-saved screenshot

                    Version 0.27.2
                    • The timeline shows its scroll bar while the pointer is over it, so you can tell it scrolls

                    Version 0.27.1
                    • Zooms move straight to what they show, without bending on the way in

                    Version 0.27.0
                    • Shotnix speaks Japanese, from the menu bar to the video editor
                    • Remove Ums catches Japanese hesitations: えー, えーと and えっと
                    • Chinese and Japanese captions break between words, not every few characters
                    • A blur in the video editor has its own Strength slider

                    Version 0.26.5
                    • Starting an area or full-screen recording no longer risks a crash on macOS 26, and neither does taking a screenshot

                    Version 0.26.4
                    • Remove Ums and cutting words in the transcript follow the recording's sound: each filler goes completely and the next word stays whole

                    Version 0.26.3
                    • After a crash, Shotnix offers to send the report by email or as a GitHub issue: nothing is sent unless you send it, and it never includes your screenshots or recordings

                    Version 0.26.2
                    • Recordings are up to 10 times smaller with the same picture: a still screen costs almost nothing, and text stays sharp
                    • The “Made with Shotnix” end card is off unless you switch it on in the Export window

                    Version 0.26.1
                    • Exporting a long recording no longer fills your Mac's memory: an export uses about the same memory from start to finish
                    • Automatic updates install on their own once Shotnix is idle, instead of waiting for you to quit
                    • Recordings use the standard H.264 profile, so every player and website opens them

                    Version 0.26.0
                    • Shotnix speaks Russian and Ukrainian too, from the menu bar to the video editor, in Apple's own words
                    • Remove Ums catches Chinese, Russian, and Ukrainian hesitations (嗯, э, е)
                    • Buttons in History, text recognition, and export make room for longer words

                    Version 0.25.0
                    • Shotnix speaks German, French, and Simplified Chinese: every menu, window, and notice, the screenshot editor, and the whole video editor, in the words macOS itself uses
                    • Pick Shotnix's language in Settings → General; it restarts in the new language and asks about unsaved edits first
                    • Toasts wrap between words, Quit & Reopen after granting permission restarts safely, and a few buttons that were cut off now fit

                    Version 0.24.1
                    • The screenshot editor's toolbar sits straight: a clicked tool no longer stays shrunk toward a corner, every tool has even room on all sides, and hover matches the selection's rounded shape
                    • Buttons on History cards and the capture thumbnail spring back after a click, and toasts, badges, and the countdown grow from their center

                    Version 0.24.0
                    • Heads-up: Esc no longer stops a recording from other apps; press ⌃⌘Esc, or Esc while Shotnix is in front. New installs leave ⌘⇧S and ⌘⇧O free for other apps (yours stay if you use them). Recordings move to 60 fps once; pick 30 again in Settings if you prefer it
                    • Screenshot editor: Spotlight, callouts, a freehand highlighter, rounded rectangles, text in any size and weight, crop you can undo, full-resolution saves on any display, and it asks before closing or quitting with unsaved edits
                    • Blur and pixelate now fully cover what's under them, with a strength slider
                    • Adjust a selection before the shot (hold ⇧ as you let go), Capture All Displays, and scrolling capture that stitches pages cleanly
                    • Text recognition keeps columns and tables, finds links, and lets you choose languages
                    • History keeps captures as long as you choose, shows its size, filters by type, and supports keyboard selection, ⌘Z undo, and type-to-search
                    • Recording: pause and resume, discard, a countdown, crash-safe recordings, window recordings that follow the window, HEVC on 5K and larger displays, and no Shotnix toasts or HUD in your recordings
                    • Video editor: background music, logos and image overlays, title cards, transitions, several recordings in one video, caption looks and on-device translation, and exports that run in the background
                    • M now mutes only the preview, captions use your voice only, Shorten Pauses leaves typing alone, and clicking an annotation on the video selects it
                    • Fixed: screenshots taken in the same second overwriting each other, microphone dropouts shifting the audio, the display sleeping mid-recording, and much more

                    Version 0.23.1
                    • Recordings default to 60 fps, so scrolling, animations, and video stay smooth in 60 fps exports. If you picked 30 fps, Shotnix keeps it
                    • Captions keep sentences together: when a long sentence splits across two lines, its last word no longer rides along into the next sentence

                    Version 0.23.0
                    • The video editor is rebuilt: a big preview, a tabbed inspector, and a full-width timeline — and one renderer for preview and export, so what you see is exactly what you export
                    • Zooms are blocks on the Zoom track: drag to move, drag an edge to resize; the camera follows your cursor or aims by hand, and Auto Zoom lands before each click
                    • The real macOS cursor, redrawn smooth at any size with click effects — plus backgrounds, padding, rounded corners, and shadows
                    • Annotations (text, arrows, highlights, blur) live in a dock above the preview, in any color and line weight
                    • Your camera as its own layer: bubble shapes, background blur or removal, a cutout look, and full-camera or side-by-side layouts
                    • Captions and edit-by-text, made on your Mac: cut the video by deleting words, remove ums and long pauses in one click, save subtitles
                    • Cleaner sound: separate voice and computer levels, Enhance voice, and even loudness on export
                    • Vertical videos that follow your cursor, crop, and export to MP4 or GIF — or straight to the clipboard
                    • The timed-capture countdown is redesigned
                    • Fixed: installing updates on macOS 26, recordings losing their data when renamed or moved, recording colors, and exports that looked lighter than the preview

                    Version 0.22.0
                    • Post-capture thumbnails now stack: take several screenshots in a row and they pile into a tidy column, each new capture landing on top. Dismiss any card and the ones above drop down smoothly. Five per screen; the oldest bows out beyond that
                    • Swiping a thumbnail away now visibly slides it off screen (the slide animation silently never ran before)

                    Version 0.21.1
                    • The Select tool in the screenshot editor now uses a proper pointer icon, so it reads as Select at a glance
                    • Fixed: switching tools while a text box was still open no longer drops a surprise text annotation on your next click — the text commits the moment you switch tools

                    Version 0.21.0
                    • The video timeline is redesigned as a pro editing surface — labeled zoom blocks you drag to retime ("1.8×"), color-coded callout pills spanning exactly when they're on screen, click dots, and the clip strip anchoring the bottom
                    • Callouts are fully editable: drag them on the video itself with resize handles, drag their pill in time, drag an edge to set when they appear and disappear, and drag up or down to move between lanes — every gesture is one undo step
                    • Overlapping callouts stack into lanes automatically, drags are smooth with clean snapping, and recorded clicks can be retimed or deleted right on the timeline
                    • New preview mute button (or press M) silences the editor while you review — export audio is untouched
                    • Annotation editor: grab and move any drawn shape with any tool, hover shows what's draggable, resize from the handles, and double-click text to edit it
                    • Fixed: a freeze when pressing ⌘X/⌘C with the post-capture thumbnail focused, blurry area recordings, screenshots of Shotnix's own windows, and capture feedback now appears before you move the mouse

                    Version 0.20.5
                    • Menu bar full? Shotnix now notices when macOS hides its icon: a heads-up toast, relaunching the app opens the menu as a floating panel, and a new assignable Open Command Center shortcut works without the icon

                    Version 0.20.4
                    • Command center opens instantly with a quick settle animation, collapses Health to one line when all is well, shows full-width warning tiles with real badges, hides rows that can't be used, and scrolls bar-free
                    • Exported cursor now follows the recorded timeline exactly — no more drift out of sync with clicks and zooms
                    • Export save panel suggests a clean file name

                    Version 0.20.3
                    • The Health tile no longer warns about shortcuts you chose not to set — Timed Capture and Recording shortcuts are optional, and a fresh install now shows green

                    Version 0.20.2
                    • The post-capture thumbnail now fills the whole card — small captures zoom to fill, and small text renders noticeably crisper
                    • The thumbnail floats a bit higher on screen, clear of the Dock

                    Version 0.20.1
                    • Smoother auto-zoom — the camera no longer darts: every move gets a real duration, nearby clicks share one held shot, back-to-back shots glide directly between focus points, and zoom-outs are one smooth motion
                    • Preview and export now share a single zoom camera — the point you pick genuinely centers, and black beyond the frame is impossible

                    Version 0.20.0
                    • Recordings open already produced — auto-zoom follows your recorded clicks with zero editing, ready to export (toggle in Preferences → Recording)
                    • GIF export — pick MP4 or GIF in the export panel, with frame rate and size options that are remembered
                    • Exports now match the preview exactly: gradient backgrounds, background blur, rounded corners, and text sizing
                    • Zoom never shows black beyond the video edge — the camera clamps to the frame
                    • Optional "Made with Shotnix" end card on MP4 exports

                    Version 0.19.2
                    • A one-time ask to star Shotnix on GitHub after your tenth screenshot — a clickable toast, then a dismissible line in the history panel. Choose once and it never returns

                    Version 0.19.1
                    • Fixed the app crashing instantly on launch on many Macs — app resources are now located correctly inside the app package

                    Version 0.19.0
                    • True window capture — isolated windows with optional shadow and transparent padding, nothing overlapping bakes in
                    • Timed capture with a cancellable 3/5/10s countdown, and hold Space to move a selection while dragging
                    • History search — find captures by the text inside them — plus undo delete with a 7-day trash
                    • Setup checklist onboarding, a menu bar recording timer (click to stop), and instant ⌘⇧3 with no display chooser
                    • Faster everywhere: instant crosshair, ~80ms quicker shutter, no focus stealing, smoother recording, history scrolling, and editor scrubbing

                    Version 0.18.1
                    • Fixed black screenshots and recordings on external displays — captures on secondary monitors now grab the correct screen

                    Version 0.18.0
                    • Recording hotkeys — assign shortcuts to start and stop recording, and Escape stops a recording in progress
                    • Multi-display polish — fullscreen capture asks which display (or all), and overlays, toasts, and pins appear on the screen you captured
                    • Custom file names — template with date/time tokens and live preview in Screenshots settings
                    • Copy Text from the post-capture overlay, and click the save toast to reveal the file in Finder
                    • Annotation editor — canvas zoom, Shift/Option drawing constraints, arrow-key nudging, and it remembers your tool, color, and line width
                    • Reliability — interrupted recordings are saved instead of lost, failed text extraction no longer clears your clipboard, and barcode scanning goes beyond QR

                    Version 0.17.4
                    • Cursor polish: adjustable cursor size, click spotlight, and motion-blur trail on fast moves
                    • Editors now stay reachable — open a photo or video editor and Shotnix gets a Dock icon and ⌘-Tab entry so you can always switch back

                    Version 0.17.3
                    • Premium effects: text labels, arrows, highlights, blur boxes, and exported callout layers
                    • Auto zoom presets, effect lane markers, smoother cursor interpolation, and social export polish

                    Version 0.17.2
                    • Per-segment speed controls: 0.5x, 1x, 1.5x, and 2x
                    • Clip mute plus fade-in/fade-out controls while preserving recorded audio tracks

                    Version 0.17.1
                    • Proper clip timeline with split at playhead, delete, ripple delete, undo/redo, and selected clip trim
                    • Export now stitches multi-segment compositions with cuts, speed, audio, cursor, and zoom mapping

                    Version 0.17.0
                    • Video Demo Editor foundation with preview stage, frame presets, backgrounds, trim, and MP4 export
                    • Video timeline now supports split, delete, ripple, selected clip trim, and stitched MP4 export
                    • Timeline UI now uses a ruler, video/audio track, zoom lane, trim handles, and full-height playhead
                    • Recordings can open directly into the video editor
                    • Command Center can open a video file or reopen the last recording

                    Version 0.16.0
                    • New Command Center replaces the plain menu bar dropdown
                    • Health status now surfaces permissions, shortcuts, updates, save folder, and version
                    • Quick Access, History, and pinned screenshot menus now share the premium HUD style

                    Version 0.15.4
                    • Quick Access thumbnails now show the full screenshot with a premium blurred backdrop
                    • DisplayLink still screenshots now retry through a stream capture path when the still image path returns black
                    • Shortcut preferences now scroll cleanly and keep Reset Defaults reachable

                    Version 0.15.3
                    • Screenshot captures now play a bundled Shotnix capture sound reliably
                    • The capture sound is packaged with the app bundle for signed releases

                    Version 0.15.2
                    • Quick Access thumbnail drag-and-drop now exports reliably to Finder and other apps
                    • Copy and Save buttons keep responding while thumbnail drag remains available from non-button areas

                    Version 0.15.1
                    • Annotation editor windows now open larger by default to reduce immediate scrolling
                    • Editor sizing stays capped to the visible screen for smaller or accessibility-scaled displays
                    • Crop confirmation now stays fully visible in the toolbar

                    Version 0.15.0
                    • First-run onboarding now guides Screen Recording and Apple screenshot shortcut setup
                    • Shotnix can disable conflicting macOS screenshot shortcuts and confirms when setup is ready
                    • The quick-access thumbnail now defaults to the left side on fresh installs

                    Version 0.14.1
                    • Overlay Save now writes to the configured Save Location immediately
                    • Save uses the same quick confirmation experience as Copy
                    • Record Window now captures the selected window more sharply

                    Version 0.14.0
                    • New screenshots copy to the clipboard by default
                    • Added a Screenshots preference to disable automatic clipboard copying

                    Version 0.13.0-beta
                    • Redesigned Capture History with premium dark-glass styling
                    • More compact four-column capture cards with smoother preview framing
                    • Refined history panel spacing, hover states, and card borders

                    Version 0.12.0-beta
                    • Custom image backdrops and generated image presets for presentation-ready exports
                    • Refined annotation editor chrome, toolbar spacing, and background popovers
                    • Numbered markers and color swatches render cleanly in the editor

                    Version 0.11.0-beta
                    • Per-image Backdrop controls for presentation-ready screenshot exports
                    • Annotation editor now previews styled backgrounds exactly as saved
                    • Save panels, editor restore, and local signing are more reliable

                    Version 0.10.2-beta
                    • Record Window now shows premium preview cards with app icons and target details
                    • Desktop/backstop windows are filtered out of the picker
                    • Select controls no longer crowd the right scrollbar edge

                    Version 0.10.1
                    • Back-to-back recordings and screenshots no longer get stuck after stopping recording
                    • Screen recordings preserve Retina scale for sharper MP4 output

                    Version 0.10.0-beta
                    • Record an area, selected window, or fullscreen display
                    • Configure system audio, microphone, cursor, quality, and FPS before recording
                    • Live recording HUD with timer, stop control, audio state, and mic level feedback
                    • Record Window now uses a selectable window picker instead of a blocking overlay

                    Version 0.9.9-beta
                    • QR code scanning from a selected screen area
                    • Smart QR results for links, email, phone, SMS, Wi-Fi, and plain text

                    Version 0.9.8-beta
                    • About now includes Website, GitHub, and Report Issue links
                    • First-launch welcome copy now better reflects the full capture workflow

                    Version 0.9.7-beta
                    • Closing a Shotnix window no longer drops the app from Cmd-Tab when other windows remain open
                    • Annotation editor toolbar no longer overlaps the traffic light buttons
                    • Arrow annotations render cleanly — shaft now stops at the arrowhead instead of overlapping it

                    Version 0.9.6-beta
                    • ⌘⇧3 fullscreen capture alias
                    • Fixed annotation move undo correctness
                    • Hide desktop icons while capturing now works during capture flows
                    • Safer WebP fallback and release signing cleanup
                    • Performance polish for annotation, overlay, history, and scrolling capture

                    Version 0.9.5-beta
                    • Premium branding, app icon, menu bar icon, and first-launch welcome screen
                    • Adaptive colors and haptic feedback
                    • Premium DMG installer branding

                    Version 0.9.2-beta
                    • WebP export support (macOS 14+)
                    • First-launch onboarding with permission guide
                    • After-capture auto-actions (auto-copy, auto-save)
                    • Fixed multi-display capture coordinates
                    • Screenshot colors now match display calibration exactly

                    Version 0.9.1-beta
                    • Pixel-perfect screenshot quality (fixed CoreGraphics resampling blur)
                    • Correct DPI metadata for Retina captures
                    • Timestamped filenames — "Shotnix 2026-04-12 at 10.30.48"
                    • Auto-disable conflicting macOS screenshot shortcuts on first launch
                    • Fixed windows not coming to front (preferences, history, annotation)
                    • Crash guards for empty screen arrays and async cleanup races

                    Version 0.9.0-beta
                    • Area, window, and fullscreen capture
                    • Scrolling capture for long content
                    • OCR text recognition (⌘⇧O)
                    • Full annotation editor
                    • Quick access overlay with drag-and-drop
                    • Pin screenshots to desktop
                    • Capture history with grid browser
                    • Global hotkeys (⌘⇧3/4/5/6/7)
                    • Launch at login support
                    • Full settings window
                    """)
                    .font(.system(size: 12))
                    .foregroundStyle(ShotnixTheme.ink(0.72))
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .background(ShotnixTheme.ink(0.055), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(ShotnixTheme.ink(0.08), lineWidth: 1)
                )
                .frame(height: 220)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            
            VStack(spacing: 8) {
                Text(L("© 2026 Shotnix Contributors"))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(ShotnixTheme.ink(0.42))
                Text(L("MIT License — Free and open source"))
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(ShotnixTheme.ink(0.36))

                VStack(spacing: 8) {
                    HStack(spacing: 8) {
                        AboutLinkButton(title: L("Website")) {
                            openURL("https://shotnix.com/")
                        }

                        AboutLinkButton(title: L("Support")) {
                            openURL("https://shotnix.com/support")
                        }

                        AboutLinkButton(title: "GitHub") { // l10n-ignore: a name
                            openURL("https://github.com/OMARVII/Shotnix")
                        }
                    }

                    HStack(spacing: 8) {
                        AboutLinkButton(title: L("Privacy Policy")) {
                            openURL("https://shotnix.com/privacy")
                        }

                        AboutLinkButton(title: L("Report Issue")) {
                            openURL("https://github.com/OMARVII/Shotnix/issues/new")
                        }

                        // The developer's X profile, where new versions are
                        // shown first: a mark like the others, not an ask.
                        AboutLinkButton(help: "@OmarKhaledVII", action: { openURL("https://x.com/OmarKhaledVII") }) { // l10n-ignore: a name
                            XMark()
                                .fill(style: FillStyle(eoFill: true))
                                .frame(width: 11, height: 11)
                                .accessibilityLabel(Text(verbatim: "X")) // l10n-ignore: a name
                        }
                    }
                }
                .frame(maxWidth: 378)
                .padding(.top, 4)
            }
            .padding(.top, 2)
            .frame(maxWidth: .infinity, alignment: .center)
        }
    }

    private func openURL(_ string: String) {
        if let url = URL(string: string) {
            NSWorkspace.shared.open(url)
        }
    }
}

private struct AboutLinkButton<Label: View>: View {
    let help: String
    let action: () -> Void
    let label: Label

    init(title: String, action: @escaping () -> Void) where Label == Text {
        self.init(help: title, action: action) { Text(title) }
    }

    init(help: String, action: @escaping () -> Void, @ViewBuilder label: () -> Label) {
        self.help = help
        self.action = action
        self.label = label()
    }

    var body: some View {
        Button(action: action) {
            label
                .font(.system(size: 12, weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.9)
                .frame(maxWidth: .infinity)
                .frame(height: 26)
        }
        .buttonStyle(.plain)
        .foregroundStyle(ShotnixTheme.ink(0.82))
        .background(ShotnixTheme.ink(0.075), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .stroke(ShotnixTheme.ink(0.08), lineWidth: 1)
        )
        .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        .help(help)
    }
}

/// The X logo, drawn from its 24-point outline (fill it even-odd).
private struct XMark: Shape {
    func path(in rect: CGRect) -> Path {
        let scale = min(rect.width, rect.height) / 24
        let origin = CGPoint(x: rect.midX - 12 * scale, y: rect.midY - 12 * scale)
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: origin.x + x * scale, y: origin.y + y * scale) }
        var path = Path()
        path.addLines([
            point(18.901, 1.153), point(22.581, 1.153), point(14.541, 10.343), point(24, 22.846),
            point(16.594, 22.846), point(10.794, 15.262), point(4.156, 22.846), point(0.474, 22.846),
            point(9.074, 13.016), point(0, 1.154), point(7.594, 1.154), point(12.837, 8.086),
        ])
        path.closeSubpath()
        path.addLines([point(17.61, 20.644), point(19.649, 20.644), point(6.486, 3.24), point(4.298, 3.24)])
        path.closeSubpath()
        return path
    }
}
