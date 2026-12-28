import AppKit
import SwiftUI
import XCTest
@testable import ShotnixCore

private final class BatchHost: NSHostingView<AnyView> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// The Export Several Videos window as drawn: every row state, in every
/// language (pictures in TMPDIR/shotnix-batch-snapshots), and a click on
/// Start Export.
@MainActor
final class VideoBatchExportWindowTests: XCTestCase {
    override class func setUp() {
        super.setUp()
        VideoTestStorage.isolate()
    }

    private let size = CGSize(width: 600, height: 1040)
    private var directory: URL!
    private var windows: [NSWindow] = []
    private var model: VideoBatchExport!

    override func setUp() async throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("shotnix-batch-window-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory.appendingPathComponent("Exports"), withIntermediateDirectories: true)
        model = VideoBatchExport()
        model.folder = directory.appendingPathComponent("Exports", isDirectory: true)
        var settings = VideoInspection.mp4Settings()
        settings.subtitles = nil
        settings.separateSound = false
        model.settings = settings
    }

    override func tearDown() async throws {
        L10n.use(nil)
        if model.isRunning { model.stop() }
        for job in VideoExportQueue.shared.jobs where !job.isDone { VideoExportQueue.shared.cancel(job) }
        let deadline = Date().addingTimeInterval(20)
        while VideoExportQueue.shared.jobs.contains(where: { !$0.isDone }), Date() < deadline {
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        for job in VideoExportQueue.shared.jobs { VideoExportQueue.shared.dismiss(job) }
        windows.forEach { $0.orderOut(nil) }
        windows.removeAll()
        try? FileManager.default.removeItem(at: directory)
    }

    private func recording(_ name: String, edited: Bool = true, seconds: Double = 1) async throws -> URL {
        let url = directory.appendingPathComponent(name)
        try await VideoTestSupport.writeFakeRecording(to: url, size: CGSize(width: 320, height: 200), seconds: seconds, fps: 10)
        if edited {
            var project = VideoDemoProject.make(sourceURL: url, duration: seconds, sourceSize: CGSize(width: 320, height: 200))
            project.cursor.visible = false
            VideoDemoDraftStore.save(project, for: url)
        } else {
            VideoDemoDraftStore.delete(for: url)
        }
        return url
    }

    private func open() async -> NSView {
        let page = VideoBatchExportView(model: model).frame(width: size.width, height: size.height)
        let host = BatchHost(rootView: AnyView(page))
        host.frame = NSRect(origin: .zero, size: size)
        // Far off screen, in the window list like a visible one: SwiftUI
        // answers clicks only in a window that is.
        let window = NSWindow(contentRect: NSRect(origin: NSPoint(x: -9000, y: -9000), size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = TestAppearance.appearance
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.orderFrontRegardless()
        windows.append(window)
        await settle(host)
        return host
    }

    private func settle(_ host: NSView, _ seconds: TimeInterval = 0.3) async {
        host.layoutSubtreeIfNeeded()
        try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
        host.layoutSubtreeIfNeeded()
    }

    @discardableResult
    private func picture(of host: NSView, _ name: String) throws -> NSBitmapImageRep {
        let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("shotnix-batch-snapshots", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try XCTUnwrap(rep.representation(using: .png, properties: [:])).write(to: folder.appendingPathComponent("\(name).png"))
        return rep
    }

    /// A click in top-left view coordinates.
    private func click(_ point: CGPoint, in host: NSView) async {
        guard let window = host.window else { return }
        let location = NSPoint(x: point.x, y: host.bounds.height - point.y)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = NSEvent.mouseEvent(with: type, location: location, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
            window.sendEvent(event)
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        await settle(host)
    }

    private func waitUntil(timeout: Double = 30, _ condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            if Date() > deadline { return XCTFail("timed out") }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
    }

    func testTheEmptyWindowInEveryLanguage() async throws {
        try TestOptIn.pictures()
        let host = await open()
        for language in ["en"] + L10n.translations {
            L10n.use(language == "en" ? nil : language)
            model.objectWillChange.send()
            await settle(host, 0.15)
            try picture(of: host, "empty-\(language)")
        }
    }

    /// Every row state at once, in every language: exported, skipped (a
    /// video with that name was there), failed (the file went missing),
    /// exporting, and a recording never edited.
    func testEveryRowStateInEveryLanguage() async throws {
        try TestOptIn.pictures()
        let first = try await recording("Lesson 1.mp4")
        let second = try await recording("Lesson 2.mp4")
        let third = try await recording("Lesson 3.mp4")
        let fourth = try await recording("Lesson 4.mp4", seconds: 60)
        let raw = try await recording("Raw take.mp4", edited: false)
        try Data("there already".utf8).write(to: model.folder.appendingPathComponent("Lesson 2 (edited).mp4"))
        model.existingFile = .skip
        model.add([first, second, third, fourth, raw])
        try await waitUntil { model.items.allSatisfy { $0.state != .checking } }
        try FileManager.default.removeItem(at: third)
        let host = await open()
        try picture(of: host, "ready-en")

        model.start()
        try await waitUntil(timeout: 60) { (model.items[3].job?.progress ?? 0) > 0.05 }
        for language in ["en"] + L10n.translations {
            L10n.use(language == "en" ? nil : language)
            model.objectWillChange.send()
            await settle(host, 0.15)
            try picture(of: host, "running-\(language)")
        }
        L10n.use(nil)
        try await waitUntil(timeout: 60) { !model.isRunning }
        await settle(host)
        try picture(of: host, "finished-en")
    }

    /// Start Export is a real button in the corner: one click starts the run.
    func testStartExportStartsOnOneClick() async throws {
        let url = try await recording("Lesson 1.mp4")
        model.add([url])
        try await waitUntil { model.items.first?.state == .ready }
        let host = await open()
        XCTAssertFalse(model.isRunning)
        // The button sits at the bottom right, inside the footer's padding.
        await click(CGPoint(x: size.width - 22 - 30, y: size.height - 14 - 14), in: host)
        XCTAssertTrue(model.isRunning || model.summary != nil, "the click started the run")
        try await waitUntil { !model.isRunning }
        guard case .exported = model.items.first?.state else { return XCTFail("\(String(describing: model.items.first?.state))") }
        await settle(host)
        try picture(of: host, "done-en")
    }
}
