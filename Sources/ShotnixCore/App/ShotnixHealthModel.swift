import Foundation
import KeyboardShortcuts

enum ShotnixHealthKind: String, CaseIterable {
    case screenRecording
    case nativeShortcuts
    case updates
    case autoSave
    case shortcuts
    case version
}

enum ShotnixHealthState: String {
    case ok
    case warning
    case issue
    case info

    var isHealthy: Bool {
        switch self {
        case .ok, .info: return true
        case .warning, .issue: return false
        }
    }
}

struct ShotnixHealthRow: Identifiable, Equatable {
    let kind: ShotnixHealthKind
    let title: String
    let detail: String
    let symbolName: String
    let state: ShotnixHealthState
    let actionTitle: String?

    var id: String { kind.rawValue }
}

struct ShotnixHealthSnapshot: Equatable {
    let screenRecordingGranted: Bool
    /// A Shotnix shortcut and a macOS screenshot shortcut, both on, share
    /// their keys. macOS's shortcuts being on is not a conflict by itself.
    let sharesKeysWithMacOS: Bool
    let updatesConfigured: Bool
    let autoSavePath: String
    let autoSaveWritable: Bool
    let configuredShortcutCount: Int
    let expectedShortcutCount: Int
    let optionalUnassignedShortcutCount: Int
    let version: String
    let build: String

    @MainActor
    static func live(updatesConfigured: Bool = AppUpdateConfiguration.current != nil) -> ShotnixHealthSnapshot {
        let autoSavePath = Settings.autoSaveLocation
        return ShotnixHealthSnapshot(
            screenRecordingGranted: PermissionsManager.hasScreenRecordingPermission,
            sharesKeysWithMacOS: NativeShortcutManager.hasConflict,
            updatesConfigured: updatesConfigured,
            autoSavePath: autoSavePath,
            autoSaveWritable: isWritableAutoSavePath(autoSavePath),
            configuredShortcutCount: ShotnixShortcut.requiredConfiguredCount(),
            expectedShortcutCount: ShotnixShortcut.requiredShortcutCount,
            optionalUnassignedShortcutCount: ShotnixShortcut.optionalUnassignedCount(),
            version: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.16.0",
            build: Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "25"
        )
    }

    static func isWritableAutoSavePath(_ path: String, fileManager: FileManager = .default) -> Bool {
        var isDirectory = ObjCBool(false)
        guard fileManager.fileExists(atPath: path, isDirectory: &isDirectory),
              isDirectory.boolValue else {
            return false
        }
        return fileManager.isWritableFile(atPath: path)
    }
}

enum ShotnixHealthModel {
    static func rows(snapshot: ShotnixHealthSnapshot) -> [ShotnixHealthRow] {
        [
            screenRecordingRow(snapshot),
            nativeShortcutsRow(snapshot),
            updatesRow(snapshot),
            autoSaveRow(snapshot),
            shortcutsRow(snapshot),
            versionRow(snapshot)
        ]
    }

    static func summary(snapshot: ShotnixHealthSnapshot) -> ShotnixHealthState {
        let rows = rows(snapshot: snapshot).filter { $0.kind != .version }
        if rows.contains(where: { $0.state == .issue }) { return .issue }
        if rows.contains(where: { $0.state == .warning }) { return .warning }
        return .ok
    }

    private static func screenRecordingRow(_ snapshot: ShotnixHealthSnapshot) -> ShotnixHealthRow {
        ShotnixHealthRow(
            kind: .screenRecording,
            title: L("Screen Recording"),
            detail: snapshot.screenRecordingGranted ? L("Ready") : L("Permission needed"),
            symbolName: snapshot.screenRecordingGranted ? "checkmark.shield" : "exclamationmark.triangle",
            state: snapshot.screenRecordingGranted ? .ok : .issue,
            actionTitle: snapshot.screenRecordingGranted ? nil : L("Fix")
        )
    }

    private static func nativeShortcutsRow(_ snapshot: ShotnixHealthSnapshot) -> ShotnixHealthRow {
        ShotnixHealthRow(
            kind: .nativeShortcuts,
            title: L("Apple Shortcuts"),
            detail: snapshot.sharesKeysWithMacOS ? L("Conflict detected") : L("No conflict"),
            symbolName: snapshot.sharesKeysWithMacOS ? "keyboard.badge.exclamationmark" : "keyboard",
            state: snapshot.sharesKeysWithMacOS ? .warning : .ok,
            actionTitle: snapshot.sharesKeysWithMacOS ? L("Fix") : nil
        )
    }

    private static func updatesRow(_ snapshot: ShotnixHealthSnapshot) -> ShotnixHealthRow {
        ShotnixHealthRow(
            kind: .updates,
            title: L("Updates"),
            detail: snapshot.updatesConfigured ? L("Enabled") : L("Disabled"),
            symbolName: snapshot.updatesConfigured ? "arrow.triangle.2.circlepath.circle" : "arrow.triangle.2.circlepath.circle.fill",
            state: snapshot.updatesConfigured ? .ok : .warning,
            actionTitle: snapshot.updatesConfigured ? L("Check") : nil
        )
    }

    private static func autoSaveRow(_ snapshot: ShotnixHealthSnapshot) -> ShotnixHealthRow {
        ShotnixHealthRow(
            kind: .autoSave,
            title: L("Save Folder"),
            detail: snapshot.autoSaveWritable ? L("Writable") : L("Choose folder"),
            symbolName: snapshot.autoSaveWritable ? "folder.badge.gearshape" : "folder.badge.questionmark",
            state: snapshot.autoSaveWritable ? .ok : .issue,
            actionTitle: snapshot.autoSaveWritable ? nil : L("Fix")
        )
    }

    private static func shortcutsRow(_ snapshot: ShotnixHealthSnapshot) -> ShotnixHealthRow {
        // Only shortcuts that ship WITH a default count toward health.
        // Optional ones (timed capture, recording) are opt-in by design —
        // leaving them unassigned is a valid choice, never a yellow warning.
        let ready = snapshot.configuredShortcutCount == snapshot.expectedShortcutCount
        let detail: String
        if ready {
            detail = snapshot.optionalUnassignedShortcutCount > 0
                ? L("Ready · \(snapshot.optionalUnassignedShortcutCount) optional off")
                : L("All configured")
        } else {
            detail = L("\(snapshot.configuredShortcutCount)/\(snapshot.expectedShortcutCount) configured")
        }
        return ShotnixHealthRow(
            kind: .shortcuts,
            title: L("Shortcuts"),
            detail: detail,
            symbolName: ready ? "command.circle" : "command.circle.fill",
            state: ready ? .ok : .warning,
            actionTitle: ready ? nil : L("Fix")
        )
    }

    private static func versionRow(_ snapshot: ShotnixHealthSnapshot) -> ShotnixHealthRow {
        ShotnixHealthRow(
            kind: .version,
            title: L("Version"),
            detail: "\(snapshot.version) (\(snapshot.build))",
            symbolName: "info.circle",
            state: .info,
            actionTitle: nil
        )
    }
}

extension ShotnixShortcut {
    /// Optional shortcuts ship without a factory default (timed capture and
    /// the recording set) — the user opts in via Preferences → Shortcuts.
    var isOptional: Bool { name.defaultShortcut == nil }

    static var requiredShortcutCount: Int {
        allCases.filter { !$0.isOptional }.count
    }

    static func requiredConfiguredCount(getShortcut: (KeyboardShortcuts.Name) -> KeyboardShortcuts.Shortcut? = KeyboardShortcuts.getShortcut) -> Int {
        allCases.filter { !$0.isOptional }.reduce(0) { count, shortcut in
            getShortcut(shortcut.name) == nil ? count : count + 1
        }
    }

    static func optionalUnassignedCount(getShortcut: (KeyboardShortcuts.Name) -> KeyboardShortcuts.Shortcut? = KeyboardShortcuts.getShortcut) -> Int {
        allCases.filter(\.isOptional).reduce(0) { count, shortcut in
            getShortcut(shortcut.name) == nil ? count + 1 : count
        }
    }
}
