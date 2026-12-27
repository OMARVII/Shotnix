import AppKit
import SwiftUI
import XCTest
@testable import ShotnixCore

/// The clip panel's Picture section (#41): a picture fade where a fade is
/// looked for. The first and last clips offer the video's fade from and to
/// black, a clip next to a cut offers that cut's transition, and the panel
/// and Style change the same settings.
@MainActor
final class VideoClipPictureTests: XCTestCase {
    override class func setUp() {
        super.setUp()
        VideoTestStorage.isolate()
    }

    private typealias T = VideoEditorTestModel
    private var directory: URL!
    private var windows: [NSWindow] = []

    override func setUp() async throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("shotnix-clip-picture-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        L10n.use(nil)
        windows.forEach { $0.orderOut(nil) }
        windows.removeAll()
        VideoDemoDraftStore.delete(for: directory.appendingPathComponent("rec.mp4"))
        try? FileManager.default.removeItem(at: directory)
    }

    /// A recording cut into three clips at 2 s and 4 s.
    private func threeClips() async throws -> VideoEditorModel {
        let model = try await T.make(in: directory, T.Options(seconds: 6))
        for time in [2.0, 4.0] {
            model.seek(to: time)
            model.splitAtPlayhead()
        }
        XCTAssertEqual(model.segments.count, 3)
        return model
    }

    private func edges(_ model: VideoEditorModel, _ index: Int) -> VideoClipPictureEdges? {
        VideoClipPictureEdges.of(model.segments[index].id, segments: model.segments, cards: model.project.cards)
    }

    // MARK: What each clip offers

    func testAOneClipRecordingOffersBothFades() async throws {
        let model = try await T.make(in: directory, T.Options(seconds: 6))
        XCTAssertEqual(model.segments.count, 1)
        XCTAssertEqual(edges(model, 0), VideoClipPictureEdges(start: .fadeFromBlack, end: .fadeToBlack), "the common case: no cuts, both fades right in the clip's panel")
    }

    func testEachEndOffersWhatIsThere() async throws {
        let model = try await threeClips()
        let ids = model.segments.map(\.id)
        XCTAssertEqual(edges(model, 0), VideoClipPictureEdges(start: .fadeFromBlack, end: .transitionOut(ids[1])))
        XCTAssertEqual(edges(model, 1), VideoClipPictureEdges(start: .transitionIn, end: .transitionOut(ids[2])))
        XCTAssertEqual(edges(model, 2), VideoClipPictureEdges(start: .transitionIn, end: .fadeToBlack))
    }

    func testATitleCardTakesTheVideosFadeAtItsEnd() async throws {
        let model = try await T.make(in: directory, T.Options(seconds: 6))
        model.mutate { $0.cards.intro.enabled = true }
        XCTAssertEqual(edges(model, 0), VideoClipPictureEdges(start: .none, end: .fadeToBlack), "the video starts on the card, not on the clip")
        model.mutate { $0.cards.outro.enabled = true }
        XCTAssertTrue(edges(model, 0)?.isEmpty == true, "with both cards the clip has nothing of its own: no empty section")
    }

    // MARK: The same settings as Style

    func testTheClipsFadeIsTheVideosFadeWithOneUndoStep() async throws {
        let model = try await T.make(in: directory, T.Options(seconds: 6))
        model.endGesture()
        let before = model.project.transitions
        // A slider drag: many values, one step.
        for value in [0.2, 0.74, 1.26] { model.setVideoFadeIn(value) }
        model.endGesture()
        model.setVideoFadeOut(2.04)
        model.endGesture()
        XCTAssertEqual(model.project.transitions.fadeIn, 1.3, accuracy: 0.0001, "tenths, as in Style")
        XCTAssertEqual(model.project.transitions.fadeOut, 2.0, accuracy: 0.0001)
        model.undo()
        XCTAssertEqual(model.project.transitions.fadeOut, 0, accuracy: 0.0001)
        XCTAssertEqual(model.project.transitions.fadeIn, 1.3, accuracy: 0.0001, "each fade its own step")
        model.undo()
        XCTAssertEqual(model.project.transitions, before)
    }

    func testTransitionOutIsTheNextClipsTransitionIn() async throws {
        let model = try await threeClips()
        let first = model.segments[0].id, second = model.segments[1].id
        guard case .transitionOut(let next) = edges(model, 0)?.end else { return XCTFail("the first clip offers its way out") }
        XCTAssertEqual(next, second)
        model.setTransition(into: next, kind: .fadeThroughBlack)
        XCTAssertEqual(model.project.transitions.transition(into: second).kind, .fadeThroughBlack, "the second clip's Transition in says the same")
        XCTAssertEqual(model.project.transitions.transition(into: first).kind, .none)
        XCTAssertEqual(model.transitionCuts.first?.kind, .fadeThroughBlack, "and the cut's marker on the timeline")
    }

    // MARK: As drawn

    private func mount(_ model: VideoEditorModel, size: CGSize) async -> NSView {
        let host = NSHostingView(rootView: VideoInspectorView(model: model).frame(width: size.width, height: size.height).environment(\.colorScheme, TestAppearance.colorScheme))
        host.frame = NSRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: NSRect(origin: NSPoint(x: -9000, y: -9000), size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = TestAppearance.appearance
        window.contentView = host
        window.orderFrontRegardless()
        windows.append(window)
        await T.settle(0.4)
        return host
    }

    private func picture(_ host: NSView, _ name: String) throws {
        let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("shotnix-clip-picture-snapshots", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try XCTUnwrap(rep.representation(using: .png, properties: [:])).write(to: folder.appendingPathComponent("\(name).png"))
    }

    /// The clip panel of a one-clip recording and of a middle clip, in
    /// every language (TMPDIR/shotnix-clip-picture-snapshots).
    func testTheClipPanelInEveryLanguage() async throws {
        try TestOptIn.pictures()
        let single = try await T.make(in: directory, T.Options(seconds: 6))
        single.selection = .clip(single.segments[0].id)
        let host = await mount(single, size: CGSize(width: 318, height: 900))
        for language in ["en"] + L10n.translations {
            L10n.use(language == "en" ? nil : language)
            single.objectWillChange.send()
            await T.settle(0.2)
            try picture(host, "single-\(language)")
        }
        L10n.use(nil)
        windows.forEach { $0.orderOut(nil) }
        single.stop()
        VideoDemoDraftStore.delete(for: directory.appendingPathComponent("rec.mp4"))

        let cut = try await threeClips()
        cut.setTransition(into: cut.segments[2].id, kind: .fadeThroughBlack)
        cut.selection = .clip(cut.segments[1].id)
        let middle = await mount(cut, size: CGSize(width: 318, height: 900))
        for language in ["en"] + L10n.translations {
            L10n.use(language == "en" ? nil : language)
            cut.objectWillChange.send()
            await T.settle(0.2)
            try picture(middle, "middle-\(language)")
        }
        cut.stop()
    }
}
