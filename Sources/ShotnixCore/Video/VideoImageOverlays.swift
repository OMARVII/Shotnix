import AppKit
import CoreImage
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Model

/// The picture an image annotation shows: a logo, a watermark, a
/// screenshot. It's pinned to the frame (zooms don't move it), sized as a
/// fraction of the frame's width, and kept at its own shape.
struct VideoOverlayImage: Codable, Equatable {
    /// Shotnix's own copy (Application Support), so moving or deleting the
    /// original never breaks the draft.
    var path: String
    /// The file name it was added from.
    var name: String
    /// Width / height.
    var aspect: Double
    var opacity: Double = 1
    /// An animated picture (a GIF) starts over while it's on screen; off,
    /// it plays once and stays on its last frame. Stills ignore it.
    var loops: Bool = true
    /// A video clip's length and sound (nil: a picture).
    var video: VideoOverlayVideo?

    init(path: String, name: String, aspect: Double, opacity: Double = 1, loops: Bool = true, video: VideoOverlayVideo? = nil) {
        self.path = path
        self.name = name
        self.aspect = aspect
        self.opacity = opacity
        self.loops = loops
        self.video = video
    }

    private enum CodingKeys: String, CodingKey { case path, name, aspect, opacity, loops, video }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        path = try c.decode(String.self, forKey: .path)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? URL(fileURLWithPath: path).lastPathComponent
        aspect = try c.decodeIfPresent(Double.self, forKey: .aspect) ?? 1
        opacity = try c.decodeIfPresent(Double.self, forKey: .opacity) ?? 1
        loops = try c.decodeIfPresent(Bool.self, forKey: .loops) ?? true
        video = try c.decodeIfPresent(VideoOverlayVideo.self, forKey: .video)
    }
}

/// Where an image can snap to.
enum VideoImagePlacement: String, CaseIterable, Identifiable {
    case topLeft, topRight, center, bottomLeft, bottomRight

    var id: String { rawValue }

    var title: String {
        switch self {
        case .topLeft: return L("Top left")
        case .topRight: return L("Top right")
        case .center: return L("Center")
        case .bottomLeft: return L("Bottom left")
        case .bottomRight: return L("Bottom right")
        }
    }

    var symbol: String {
        switch self {
        case .topLeft: return "arrow.up.left"
        case .topRight: return "arrow.up.right"
        case .center: return "circle.dotted"
        case .bottomLeft: return "arrow.down.left"
        case .bottomRight: return "arrow.down.right"
        }
    }

    /// Center (output-normalized, y down) for an image `width` wide (a
    /// fraction of the frame's width) with a margin of 4% of the short side.
    func center(width: Double, aspect: Double, canvas: CGSize) -> CGPoint {
        guard canvas.width > 0, canvas.height > 0 else { return CGPoint(x: 0.5, y: 0.5) }
        let margin = Double(min(canvas.width, canvas.height)) * 0.04
        let w = Double(canvas.width) * width
        let h = w / max(aspect, 0.01)
        let left = (margin + w / 2) / Double(canvas.width)
        let right = 1 - left
        let top = (margin + h / 2) / Double(canvas.height)
        let bottom = 1 - top
        switch self {
        case .topLeft: return CGPoint(x: left, y: top)
        case .topRight: return CGPoint(x: right, y: top)
        case .center: return CGPoint(x: 0.5, y: 0.5)
        case .bottomLeft: return CGPoint(x: left, y: bottom)
        case .bottomRight: return CGPoint(x: right, y: bottom)
        }
    }
}

extension VideoDemoOverlayEffect {
    /// An image annotation's rect in an output frame of `size` pixels
    /// (bottom-left origin).
    func imageRect(in size: CGSize) -> CGRect {
        let aspect = CGFloat(max(image?.aspect ?? 1, 0.01))
        let w = size.width * CGFloat(min(max(width, 0.02), 1))
        let h = w / aspect
        let cx = size.width * CGFloat(x)
        let cy = size.height * (1 - CGFloat(y))
        return CGRect(x: cx - w / 2, y: cy - h / 2, width: w, height: h)
    }
}

// MARK: - Stored copies

extension VideoDemoProject {
    /// Pictures and songs this project uses (Shotnix's own copies).
    var assetPaths: Set<String> {
        var paths = Set(overlayEffects.compactMap { $0.image?.path })
        if let music { paths.insert(music.path) }
        return paths
    }
}

/// Pictures and music added to a video are copied here, so the draft keeps
/// working when the originals move.
enum VideoAssetStore {
    static var folder: URL {
        VideoStorageLocation.root
            .appendingPathComponent("Shotnix", isDirectory: true)
            .appendingPathComponent("VideoAssets", isDirectory: true)
    }

    /// Copies `url` in (a clone on the same disk, so it's instant and takes
    /// no extra space there). Files already inside are returned as-is.
    static func importFile(_ url: URL) throws -> URL {
        let fileManager = FileManager.default
        let source = url.standardizedFileURL.resolvingSymlinksInPath()
        if source.deletingLastPathComponent().path == folder.standardizedFileURL.resolvingSymlinksInPath().path {
            return source
        }
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        let ext = source.pathExtension.isEmpty ? "dat" : source.pathExtension.lowercased()
        let destination = folder.appendingPathComponent("\(UUID().uuidString).\(ext)")
        try fileManager.copyItem(at: source, to: destination)
        // A copy keeps the original's date: stamp it, so the cleanup's grace
        // day covers edits no draft has saved yet.
        try? fileManager.setAttributes([.modificationDate: Date()], ofItemAtPath: destination.path)
        return destination
    }

    static func isStored(_ path: String) -> Bool {
        URL(fileURLWithPath: path).deletingLastPathComponent().standardizedFileURL.path == folder.standardizedFileURL.path
    }
}

// MARK: - Rendering

enum VideoImageOverlayRenderer {
    private static let cache = NSCache<NSString, CIImage>()

    /// The picture, decoded once (at most 2048 px on its long side) with
    /// its alpha kept.
    static func picture(path: String) -> CIImage? {
        let key = path as NSString
        if let cached = cache.object(forKey: key) { return cached }
        guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil) else { return nil }
        let index = CGImageSourceGetPrimaryImageIndex(source)
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: 2048,
            kCGImageSourceCreateThumbnailWithTransform: true,
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, index, options as CFDictionary) else { return nil }
        let image = CIImage(cgImage: cgImage)
        cache.setObject(image, forKey: key)
        return image
    }

    /// Pixel size (upright) of the picture at `url`.
    static func pixelSize(of url: URL) -> CGSize? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, CGImageSourceGetPrimaryImageIndex(source), nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Double,
              let height = properties[kCGImagePropertyPixelHeight] as? Double,
              width > 0, height > 0 else { return nil }
        // EXIF orientations 5–8 are rotated a quarter turn.
        let orientation = properties[kCGImagePropertyOrientation] as? Int ?? 1
        return orientation >= 5 ? CGSize(width: height, height: width) : CGSize(width: width, height: height)
    }

    /// The image placed into `rect` (output pixels), faded to `opacity`.
    static func placed(_ picture: CIImage, in rect: CGRect, opacity: Double) -> CIImage {
        let extent = picture.extent
        guard extent.width > 0, extent.height > 0, rect.width > 0.5, rect.height > 0.5 else { return CIImage.empty() }
        let sx = rect.width / extent.width
        let sy = rect.height / extent.height
        var image = picture.transformed(by: CGAffineTransform(translationX: -extent.minX, y: -extent.minY))
        if sy < 0.75 {
            // Big pictures shrunk a lot get a proper filter (no shimmer):
            // Lanczos scales y by the scale, x by scale × aspect ratio.
            image = image.applyingFilter("CILanczosScaleTransform", parameters: [kCIInputScaleKey: sy, kCIInputAspectRatioKey: sx / sy])
            let scaled = image.extent
            image = image.transformed(by: CGAffineTransform(translationX: rect.minX - scaled.minX, y: rect.minY - scaled.minY))
        } else {
            image = image.transformed(by: CGAffineTransform(scaleX: sx, y: sy)
                .concatenating(CGAffineTransform(translationX: rect.minX, y: rect.minY)))
        }
        if opacity < 0.999 {
            image = image.applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: CGFloat(max(opacity, 0)))])
        }
        return image
    }
}

// MARK: - Editing

extension VideoEditorModel {
    /// Picks a picture or a video clip and adds it at the playhead.
    func chooseImageOverlay() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.image, .movie]
        panel.message = L("Choose a picture, GIF, or video to place on the video")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let time = clock.time
        if VideoStageView.isMovie(url) {
            Task { await addVideoOverlay(from: url, at: time) }
        } else {
            addImageOverlay(from: url, at: time)
        }
    }

    @discardableResult
    func addImageOverlay(from url: URL, at time: Double? = nil, center dropPoint: CGPoint? = nil) -> UUID? {
        guard let size = VideoImageOverlayRenderer.pixelSize(of: url),
              let stored = try? VideoAssetStore.importFile(url) else {
            showNotice(L("Couldn't open that image"), symbol: "exclamationmark.triangle.fill")
            return nil
        }
        let aspect = Double(size.width / size.height)
        let animation = VideoImageOverlayRenderer.animation(path: stored.path)
        // A GIF that plays once shows for as long as it plays; the rest for 5 s.
        let loops = !(animation?.playsOnceByDefault ?? false)
        let length = animation.map { loops ? 5 : max($0.duration, 0.5) } ?? 5
        let at = time ?? clock.time
        let window = sourceWindow(timelineStart: at, timelineEnd: min(at + length, timelineDuration))
        let sourceStart = window.lowerBound
        let sourceEnd = window.upperBound
        let canvas = project.canvasSize()
        // Small pictures are logos (a corner), small GIFs stickers (a bigger
        // corner); big ones are screenshots (centered).
        let isSmall = size.width <= 900 && size.height <= 900
        let width = isSmall ? (animation == nil ? 0.14 : 0.28) : 0.5
        let placement: VideoImagePlacement = isSmall ? (animation == nil ? .topRight : .bottomRight) : .center
        // Dropped on the preview: centered where it landed.
        let center = dropPoint.map { CGPoint(x: min(max($0.x, 0.02), 0.98), y: min(max($0.y, 0.02), 0.98)) }
            ?? placement.center(width: width, aspect: aspect, canvas: canvas)
        var effect = VideoDemoOverlayEffect(
            kind: .image,
            time: sourceStart,
            duration: max(sourceEnd - sourceStart, 0.5),
            x: Double(center.x),
            y: Double(center.y),
            width: width,
            height: width * Double(canvas.width) / aspect / Double(max(canvas.height, 1)),
            text: url.deletingPathExtension().lastPathComponent
        )
        effect.image = VideoOverlayImage(path: stored.path, name: url.lastPathComponent, aspect: aspect, loops: loops)
        let overlapping = project.overlayEffects.filter { $0.time < effect.time + effect.duration && $0.time + $0.duration > effect.time }
        effect.layer = (overlapping.map(\.layer).max() ?? -1) + 1
        mutate { project in
            project.overlayEffects.append(effect)
            project.overlayEffects = VideoDemoProject.normalizedEffectLayers(project.overlayEffects)
        }
        selection = .overlay(effect.id)
        return effect.id
    }

    func setImageOpacity(_ id: UUID, _ opacity: Double) {
        updateOverlay(id, coalesce: "image-opacity-\(id)") { effect in
            effect.image?.opacity = min(max(opacity, 0.05), 1)
        }
    }

    func setImageLoops(_ id: UUID, _ loops: Bool) {
        updateOverlay(id) { effect in
            effect.image?.loops = loops
        }
    }

    func setImageWidth(_ id: UUID, _ width: Double) {
        updateOverlay(id, coalesce: "image-size-\(id)") { effect in
            effect.width = min(max(width, 0.04), 1)
        }
    }

    func placeImage(_ id: UUID, _ placement: VideoImagePlacement) {
        guard let effect = project.overlayEffects.first(where: { $0.id == id }), let image = effect.image else { return }
        let center = placement.center(width: effect.width, aspect: image.aspect, canvas: project.canvasSize())
        updateOverlay(id) { effect in
            effect.x = Double(center.x)
            effect.y = Double(center.y)
        }
    }

    /// Shows the image from the first moment of the video to the last
    /// (every part of the recording on the timeline, in any order).
    func showImageForWholeVideo(_ id: UUID) {
        guard let span = sourceSpanOnTimeline else { return }
        updateOverlay(id) { effect in
            effect.time = span.lowerBound
            effect.duration = max(span.upperBound - span.lowerBound, 0.2)
        }
    }

    /// Swaps the picture or clip for another file (either kind), keeping
    /// its place, size, opacity and timing.
    func replaceImage(_ id: UUID) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image, .movie]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        if VideoStageView.isMovie(url) {
            Task { await replaceWithVideo(id, from: url) }
            return
        }
        guard let size = VideoImageOverlayRenderer.pixelSize(of: url),
              let stored = try? VideoAssetStore.importFile(url) else {
            showNotice(L("Couldn't open that image"), symbol: "exclamationmark.triangle.fill")
            return
        }
        let loops = !(VideoImageOverlayRenderer.animation(path: stored.path)?.playsOnceByDefault ?? false)
        updateOverlay(id) { effect in
            let opacity = effect.image?.opacity ?? 1
            effect.kind = .image
            effect.image = VideoOverlayImage(path: stored.path, name: url.lastPathComponent, aspect: Double(size.width / size.height), opacity: opacity, loops: loops)
            effect.text = url.deletingPathExtension().lastPathComponent
        }
    }
}

// MARK: - Preview handles

/// Move and resize handles for the selected image, in frame space (zooms
/// don't move it). Corners resize around the opposite corner, keeping the
/// picture's shape.
struct VideoImageOverlayHandles: View {
    @ObservedObject var model: VideoEditorModel
    let effect: VideoDemoOverlayEffect
    let viewSize: CGSize

    @State private var origin: VideoDemoOverlayEffect?

    private var rect: CGRect {
        let r = effect.imageRect(in: viewSize)
        return CGRect(x: r.minX, y: viewSize.height - r.maxY, width: r.width, height: r.height)
    }

    var body: some View {
        let frame = rect
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 3, style: .continuous)
                .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                .background(Color.white.opacity(0.001))
                .frame(width: frame.width, height: frame.height)
                .offset(x: frame.minX, y: frame.minY)
                .onHover { inside in (inside ? NSCursor.openHand : NSCursor.arrow).set() }
                .gesture(
                    DragGesture(minimumDistance: 1, coordinateSpace: .global)
                        .onChanged { value in
                            if origin?.id != effect.id { origin = effect }
                            guard let origin else { return }
                            NSCursor.closedHand.set()
                            model.updateOverlay(effect.id, coalesce: "image-move-\(effect.id)") { overlay in
                                overlay.x = origin.x + Double(value.translation.width / max(viewSize.width, 1))
                                overlay.y = origin.y + Double(value.translation.height / max(viewSize.height, 1))
                            }
                        }
                        .onEnded { _ in
                            origin = nil
                            model.endGesture()
                        }
                )
                .help(L("Drag to move; drag a corner to resize"))

            ForEach(0..<4, id: \.self) { corner in
                let isRight = corner == 1 || corner == 3
                let isBottom = corner >= 2
                Circle()
                    .fill(Color.white)
                    .overlay(Circle().stroke(Color.accentColor, lineWidth: 1.5))
                    .frame(width: 11, height: 11)
                    .contentShape(Circle().inset(by: -7))
                    .offset(x: (isRight ? frame.maxX : frame.minX) - 5.5, y: (isBottom ? frame.maxY : frame.minY) - 5.5)
                    .onHover { inside in (inside ? NSCursor.crosshair : NSCursor.arrow).set() }
                    .gesture(
                        DragGesture(minimumDistance: 0, coordinateSpace: .global)
                            .onChanged { value in
                                if origin?.id != effect.id { origin = effect }
                                guard let origin else { return }
                                resize(from: origin, isRight: isRight, isBottom: isBottom, translation: value.translation)
                            }
                            .onEnded { _ in
                                origin = nil
                                model.endGesture()
                            }
                    )
            }
        }
    }

    private func resize(from origin: VideoDemoOverlayEffect, isRight: Bool, isBottom: Bool, translation: CGSize) {
        let aspect = CGFloat(max(origin.image?.aspect ?? 1, 0.01))
        let start = origin.imageRect(in: viewSize)
        // Top-left space: the corner opposite the one dragged stays put.
        let startTop = CGRect(x: start.minX, y: viewSize.height - start.maxY, width: start.width, height: start.height)
        let fixed = CGPoint(x: isRight ? startTop.minX : startTop.maxX, y: isBottom ? startTop.minY : startTop.maxY)
        let dragged = CGPoint(x: (isRight ? startTop.maxX : startTop.minX) + translation.width, y: (isBottom ? startTop.maxY : startTop.minY) + translation.height)
        // Follow whichever direction moved further, at the picture's shape.
        let widthFromX = abs(dragged.x - fixed.x)
        let widthFromY = abs(dragged.y - fixed.y) * aspect
        let width = max(max(widthFromX, widthFromY), viewSize.width * 0.04)
        let height = width / aspect
        let minX = isRight ? fixed.x : fixed.x - width
        let minY = isBottom ? fixed.y : fixed.y - height
        model.updateOverlay(effect.id, coalesce: "image-resize-\(effect.id)") { overlay in
            overlay.width = Double(width / max(viewSize.width, 1))
            overlay.x = Double((minX + width / 2) / max(viewSize.width, 1))
            overlay.y = Double((minY + height / 2) / max(viewSize.height, 1))
        }
    }
}

// MARK: - Inspector

struct VideoImageOverlayInspector: View {
    @ObservedObject var model: VideoEditorModel
    let overlay: VideoDemoOverlayEffect

    private var isVideo: Bool { overlay.kind == .video }

    var body: some View {
        if let image = overlay.image {
            VideoInspectorSection(isVideo ? L("Video") : L("Image")) {
                HStack(spacing: 10) {
                    thumbnail(image)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(image.name)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(VideoEditorTheme.textPrimary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Button(L("Replace…")) { model.replaceImage(overlay.id) }
                            .buttonStyle(.plain)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(Color.accentColor)
                    }
                    Spacer(minLength: 0)
                }
                if isVideo, let video = image.video {
                    Text(L("One play takes \(VideoEditorModel.format(video.duration))"))
                        .font(.system(size: 10.5))
                        .foregroundStyle(VideoEditorTheme.textTertiary)
                    VideoToggleRow(
                        title: L("Loop"),
                        detail: image.loops ? L("Starts over while it's on screen, sound included.") : L("Plays once, then holds its last frame."),
                        isOn: Binding(get: { image.loops }, set: { model.setImageLoops(overlay.id, $0) })
                    )
                } else if let animation = VideoImageOverlayRenderer.animation(path: image.path) {
                    Text(L("Animated · one play takes \(VideoEditorModel.format(animation.duration))"))
                        .font(.system(size: 10.5))
                        .foregroundStyle(VideoEditorTheme.textTertiary)
                    VideoToggleRow(
                        title: L("Loop"),
                        detail: image.loops ? L("Plays from the start again while it's on screen.") : L("Plays once, then stays on its last frame."),
                        isOn: Binding(get: { image.loops }, set: { model.setImageLoops(overlay.id, $0) })
                    )
                }
                if !FileManager.default.fileExists(atPath: image.path) {
                    warning(isVideo ? L("The video's file is gone — choose it again with Replace.") : L("The picture's file is gone — choose it again with Replace."))
                } else if isVideo, model.isClipCrowdedOut(overlay.id) {
                    warning(L("More than 4 videos play at this moment, so this one is hidden."))
                }
                VideoSliderRow(
                    title: L("Opacity"),
                    value: Binding(get: { image.opacity }, set: { model.setImageOpacity(overlay.id, $0) }),
                    range: 0.05...1,
                    defaultValue: 1,
                    format: { VideoEditorModel.formatPercent($0) },
                    onEditingEnded: { model.endGesture() }
                )
                VideoSliderRow(
                    title: L("Size"),
                    value: Binding(get: { overlay.width }, set: { model.setImageWidth(overlay.id, $0) }),
                    range: 0.04...1,
                    defaultValue: nil,
                    format: { VideoEditorModel.formatPercent($0) },
                    detail: L("Of the frame's width."),
                    onEditingEnded: { model.endGesture() }
                )
            }
            if isVideo, let video = image.video {
                VideoInspectorSection(L("Sound")) {
                    if video.hasSound {
                        VideoToggleRow(
                            title: L("Play its sound"),
                            isOn: Binding(get: { video.soundOn }, set: { model.setClipSound(overlay.id, on: $0) })
                        )
                        if video.soundOn {
                            VideoSliderRow(
                                title: L("Volume"),
                                value: Binding(get: { video.volume }, set: { model.setClipVolume(overlay.id, $0) }),
                                range: 0...1,
                                defaultValue: 1,
                                format: { VideoEditorModel.formatPercent($0) },
                                onEditingEnded: { model.endGesture() }
                            )
                        }
                    } else {
                        Text(L("This video has no sound."))
                            .font(.system(size: 11))
                            .foregroundStyle(VideoEditorTheme.textSecondary)
                    }
                }
            }
            VideoInspectorSection(L("Position")) {
                HStack(spacing: 6) {
                    ForEach(VideoImagePlacement.allCases) { placement in
                        Button {
                            model.placeImage(overlay.id, placement)
                        } label: {
                            Image(systemName: placement.symbol)
                                .font(.system(size: 12, weight: .semibold))
                                .frame(maxWidth: .infinity)
                                .frame(height: 28)
                        }
                        .buttonStyle(VideoSecondaryButtonStyle())
                        .help(placement.title)
                        .accessibilityLabel(placement.title)
                    }
                }
                Text(isVideo ? L("Or drag it on the preview. It stays put while the camera zooms.") : L("Or drag it on the preview. Images stay put while the camera zooms."))
                    .font(.system(size: 10.5))
                    .foregroundStyle(VideoEditorTheme.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            VideoInspectorSection(L("Timing")) {
                Button {
                    model.showImageForWholeVideo(overlay.id)
                } label: {
                    Label(L("Show for the whole video"), systemImage: "arrow.left.and.right")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(VideoSecondaryButtonStyle())
                Text(L("Or drag its bar on the timeline."))
                    .font(.system(size: 10.5))
                    .foregroundStyle(VideoEditorTheme.textTertiary)
            }
        }
    }

    private func warning(_ text: String) -> some View {
        Label(text, systemImage: "exclamationmark.triangle.fill")
            .font(.system(size: 10.5, weight: .medium))
            .foregroundStyle(Color.orange)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private func thumbnail(_ image: VideoOverlayImage) -> some View {
        let picture = isVideo ? VideoOverlayClipStill.poster(path: image.path) : VideoBackgroundRenderer.thumbnail(path: image.path, maxPixel: 120)
        ZStack {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(ShotnixTheme.ink(0.06))
            if let picture {
                Image(nsImage: picture)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .padding(3)
            } else {
                Image(systemName: isVideo ? "film" : "photo")
                    .foregroundStyle(VideoEditorTheme.textTertiary)
            }
        }
        .frame(width: 52, height: 40)
    }
}
