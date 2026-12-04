import CoreImage
import Foundation
import ImageIO

/// An animated picture placed on the video (a GIF, an animated PNG or HEIC
/// sequence): how long each frame shows, read once from the file, and which
/// frame is on screen a given time after the picture appears. The time is
/// the finished video's, so a GIF plays at its own speed in a sped-up clip.
struct VideoAnimation: Equatable {
    /// Seconds each frame shows.
    let delays: [Double]
    /// How many times the file asks to be played (0: forever).
    let fileLoopCount: Int

    var frameCount: Int { delays.count }
    var duration: Double { delays.reduce(0, +) }

    /// Whether the file asks to play once (a sticker that ends on a pose)
    /// rather than over and over.
    var playsOnceByDefault: Bool { fileLoopCount == 1 }

    /// The frame `elapsed` seconds after the picture appears: around and
    /// around, or held on the last frame once played through.
    func frameIndex(at elapsed: Double, loops: Bool) -> Int {
        guard frameCount > 1, duration > 0 else { return 0 }
        var t = max(elapsed, 0)
        if loops {
            t = t.truncatingRemainder(dividingBy: duration)
        } else if t >= duration {
            return frameCount - 1
        }
        var end = 0.0
        for (index, delay) in delays.enumerated() {
            end += delay
            if t < end { return index }
        }
        return frameCount - 1
    }

    /// Browsers show a frame that asks for less than 0.02 s for 0.1 s, and
    /// GIFs are made to look right there: Shotnix does the same.
    static func delay(_ raw: Double?) -> Double {
        guard let raw, raw >= 0.011 else { return 0.1 }
        return raw
    }

    /// The animation in `source`, nil for a still picture.
    static func read(_ source: CGImageSource) -> VideoAnimation? {
        let count = CGImageSourceGetCount(source)
        guard count > 1 else { return nil }
        var delays: [Double] = []
        delays.reserveCapacity(count)
        for index in 0..<count {
            let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any] ?? [:]
            delays.append(delay(frameDelay(in: properties)))
        }
        let container = CGImageSourceCopyProperties(source, nil) as? [CFString: Any] ?? [:]
        return VideoAnimation(delays: delays, fileLoopCount: loopCount(in: container))
    }

    private static func frameDelay(in properties: [CFString: Any]) -> Double? {
        let families: [(CFString, CFString, CFString)] = [
            (kCGImagePropertyGIFDictionary, kCGImagePropertyGIFUnclampedDelayTime, kCGImagePropertyGIFDelayTime),
            (kCGImagePropertyPNGDictionary, kCGImagePropertyAPNGUnclampedDelayTime, kCGImagePropertyAPNGDelayTime),
            (kCGImagePropertyHEICSDictionary, kCGImagePropertyHEICSUnclampedDelayTime, kCGImagePropertyHEICSDelayTime),
        ]
        for (dictionary, unclamped, clamped) in families {
            guard let values = properties[dictionary] as? [CFString: Any] else { continue }
            if let value = (values[unclamped] as? NSNumber)?.doubleValue, value > 0 { return value }
            if let value = (values[clamped] as? NSNumber)?.doubleValue { return value }
        }
        return nil
    }

    private static func loopCount(in properties: [CFString: Any]) -> Int {
        let families: [(CFString, CFString)] = [
            (kCGImagePropertyGIFDictionary, kCGImagePropertyGIFLoopCount),
            (kCGImagePropertyPNGDictionary, kCGImagePropertyAPNGLoopCount),
            (kCGImagePropertyHEICSDictionary, kCGImagePropertyHEICSLoopCount),
        ]
        for (dictionary, key) in families {
            if let values = properties[dictionary] as? [CFString: Any], let count = (values[key] as? NSNumber)?.intValue {
                return max(count, 0)
            }
        }
        // No loop count written: browsers play it once.
        return 1
    }
}

// MARK: - Frames

extension VideoImageOverlayRenderer {
    /// Frames decoded so far, by picture and frame: playback asks for the
    /// same few again and again. Bounded, so a long GIF can't fill memory.
    private static let frames: NSCache<NSString, CIImage> = {
        let cache = NSCache<NSString, CIImage>()
        cache.totalCostLimit = 192 * 1024 * 1024
        return cache
    }()

    private final class AnimationBox {
        let animation: VideoAnimation?
        init(_ animation: VideoAnimation?) { self.animation = animation }
    }

    private static let animations = NSCache<NSString, AnimationBox>()
    private static let sources = NSCache<NSString, CGImageSource>()
    /// The preview and an export can draw at once: one decode at a time.
    private static let decodeLock = NSLock()

    private static func source(path: String) -> CGImageSource? {
        let key = path as NSString
        if let cached = sources.object(forKey: key) { return cached }
        guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        sources.setObject(source, forKey: key)
        return source
    }

    /// The picture's animation, nil for a still one (read once per file).
    static func animation(path: String) -> VideoAnimation? {
        let key = path as NSString
        if let box = animations.object(forKey: key) { return box.animation }
        decodeLock.lock()
        defer { decodeLock.unlock() }
        if let box = animations.object(forKey: key) { return box.animation }
        let animation = source(path: path).flatMap(VideoAnimation.read)
        animations.setObject(AnimationBox(animation), forKey: key)
        return animation
    }

    /// What the picture at `path` shows `elapsed` seconds (finished video
    /// time) after it appears: the still picture, or the animation's frame.
    static func picture(path: String, elapsed: Double, loops: Bool) -> CIImage? {
        guard let animation = animation(path: path) else { return picture(path: path) }
        return frame(path: path, index: animation.frameIndex(at: elapsed, loops: loops))
    }

    /// One frame, whole (ImageIO puts each GIF frame together with the ones
    /// it builds on), at most 2048 px on its long side.
    static func frame(path: String, index: Int) -> CIImage? {
        let key = "\(path)#\(index)" as NSString
        if let cached = frames.object(forKey: key) { return cached }
        decodeLock.lock()
        defer { decodeLock.unlock() }
        if let cached = frames.object(forKey: key) { return cached }
        guard let source = source(path: path), index < CGImageSourceGetCount(source),
              let cgImage = CGImageSourceCreateImageAtIndex(source, index, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary) else { return nil }
        var image = CIImage(cgImage: cgImage)
        let long = max(image.extent.width, image.extent.height)
        if long > 2048 {
            let scale = 2048 / long
            image = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        }
        frames.setObject(image, forKey: key, cost: cgImage.width * cgImage.height * 4)
        return image
    }
}
