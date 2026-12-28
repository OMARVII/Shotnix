import AppKit

/// The notifications on screen. macOS draws them all in one clear window over
/// the whole display, there only while it shows any, so Capture Window finds
/// each one in that window's picture.
enum NotificationBanners {
    /// `picture` without the faint shadow macOS leaves in its corners.
    static func withoutShadow(_ picture: CGImage) -> CGImage? {
        guard let context = CGContext(
            data: nil, width: picture.width, height: picture.height, bitsPerComponent: 8, bytesPerRow: picture.width * 4,
            space: picture.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ), let data = context.data else { return nil }
        context.draw(picture, in: CGRect(x: 0, y: 0, width: picture.width, height: picture.height))
        let pixels = data.bindMemory(to: UInt32.self, capacity: picture.width * picture.height)
        // Alpha is the last byte in memory: the high one.
        for i in 0..<picture.width * picture.height where pixels[i] >> 24 < 90 { pixels[i] = 0 }
        return context.makeImage()
    }

    /// Where the separate solid shapes in `image` are, in its pixels, top row
    /// first. Shadows are too faint to count.
    static func shapes(in image: CGImage) -> [CGRect] {
        let width = image.width, height = image.height
        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue
        ), let data = context.data else { return [] }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        let alpha = data.bindMemory(to: UInt8.self, capacity: width * height)

        // Cells this wide are narrower than the gap between two notifications.
        let cell = 4
        let columns = (width + cell - 1) / cell, rows = (height + cell - 1) / cell
        var boxes = [(minX: Int, minY: Int, maxX: Int, maxY: Int)?](repeating: nil, count: columns * rows)
        for y in 0..<height {
            for x in 0..<width where alpha[y * width + x] > 128 {
                let index = y / cell * columns + x / cell
                let box = boxes[index] ?? (x, y, x, y)
                boxes[index] = (min(box.minX, x), min(box.minY, y), max(box.maxX, x), max(box.maxY, y))
            }
        }
        var shapes: [CGRect] = []
        for start in boxes.indices {
            guard var shape = boxes[start] else { continue }
            boxes[start] = nil
            var waiting = [start]
            while let index = waiting.popLast() {
                let column = index % columns, row = index / columns
                for nextRow in max(0, row - 1)...min(rows - 1, row + 1) {
                    for nextColumn in max(0, column - 1)...min(columns - 1, column + 1) {
                        let next = nextRow * columns + nextColumn
                        guard let box = boxes[next] else { continue }
                        boxes[next] = nil
                        shape = (min(shape.minX, box.minX), min(shape.minY, box.minY), max(shape.maxX, box.maxX), max(shape.maxY, box.maxY))
                        waiting.append(next)
                    }
                }
            }
            shapes.append(CGRect(x: shape.minX, y: shape.minY, width: shape.maxX - shape.minX + 1, height: shape.maxY - shape.minY + 1))
        }
        return shapes
    }
}
