import Foundation
import ImageIO
import CoreGraphics

/// A decoded GIF: every frame plus its own delay, so playback keeps the original timing.
/// Frames are downsampled to a memory budget so long GIFs stay smooth in AR.
final class GIFAnimation: @unchecked Sendable {
    let frames: [CGImage]
    let durations: [Double]
    let totalDuration: Double
    let pixelSize: CGSize
    let byteCost: Int
    /// End time of each frame inside one loop.
    private let frameEnds: [Double]

    convenience init?(url: URL, maxPixelSize: Int = 720) {
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return nil }
        self.init(data: data, maxPixelSize: maxPixelSize)
    }

    init?(data: Data, maxPixelSize: Int = 720, memoryBudget: Int = 48 * 1024 * 1024) {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else {
            return nil
        }
        let count = CGImageSourceGetCount(source)
        guard count > 0 else { return nil }

        var width = 0.0, height = 0.0
        if let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] {
            width = props[kCGImagePropertyPixelWidth] as? Double ?? 0
            height = props[kCGImagePropertyPixelHeight] as? Double ?? 0
        }

        // Pick a size that keeps all decoded frames under the memory budget.
        var target = Double(maxPixelSize)
        let longest = max(width, height)
        if longest > 0 {
            target = min(target, longest)
            let scale = target / longest
            let total = width * scale * height * scale * 4 * Double(count)
            if total > Double(memoryBudget) {
                target = max(160, target * (Double(memoryBudget) / total).squareRoot())
            }
        }

        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: Int(target),
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true
        ]

        var frames: [CGImage] = []
        var durations: [Double] = []
        frames.reserveCapacity(count)
        for index in 0..<count {
            let frame = CGImageSourceCreateThumbnailAtIndex(source, index, options as CFDictionary)
                ?? CGImageSourceCreateImageAtIndex(source, index, nil)
            guard let frame else { continue }
            frames.append(frame)
            durations.append(GIFAnimation.delay(source: source, index: index))
        }
        guard let first = frames.first else { return nil }

        var ends: [Double] = []
        var running = 0.0
        for duration in durations {
            running += duration
            ends.append(running)
        }

        self.frames = frames
        self.durations = durations
        self.frameEnds = ends
        self.totalDuration = running
        self.pixelSize = CGSize(width: first.width, height: first.height)
        self.byteCost = frames.reduce(0) { $0 + $1.bytesPerRow * $1.height }
    }

    var isAnimated: Bool { frames.count > 1 }

    var aspect: Double {
        pixelSize.height > 0 ? Double(pixelSize.width / pixelSize.height) : 1
    }

    /// Frame to show at `time` seconds since playback started. Loops forever.
    func frameIndex(at time: Double) -> Int {
        guard frames.count > 1, totalDuration > 0 else { return 0 }
        let t = time.truncatingRemainder(dividingBy: totalDuration)
        var low = 0
        var high = frameEnds.count - 1
        while low < high {
            let mid = (low + high) / 2
            if frameEnds[mid] <= t { low = mid + 1 } else { high = mid }
        }
        return low
    }

    private static func delay(source: CGImageSource, index: Int) -> Double {
        guard let props = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any],
              let gif = props[kCGImagePropertyGIFDictionary] as? [CFString: Any] else {
            return 0.1
        }
        let unclamped = gif[kCGImagePropertyGIFUnclampedDelayTime] as? Double ?? 0
        let clamped = gif[kCGImagePropertyGIFDelayTime] as? Double ?? 0
        let value = unclamped > 0 ? unclamped : clamped
        // Browsers treat 0 / 10 ms delays as 100 ms. Do the same so GIFs play at the expected speed.
        return value < 0.011 ? 0.1 : value
    }
}

/// Decodes each GIF once and keeps it while memory allows.
final class GIFCache: @unchecked Sendable {
    static let shared = GIFCache()
    private let cache = NSCache<NSString, GIFAnimation>()

    private init() {
        cache.totalCostLimit = 160 * 1024 * 1024
    }

    func animation(forRelativePath path: String) async -> GIFAnimation? {
        if let hit = cache.object(forKey: path as NSString) { return hit }
        let decoded = await Task.detached(priority: .userInitiated) {
            GIFAnimation(url: MediaStore.url(for: path))
        }.value
        if let decoded {
            cache.setObject(decoded, forKey: path as NSString, cost: decoded.byteCost)
        }
        return decoded
    }
}
