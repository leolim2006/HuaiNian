import UIKit
import ImageIO
import UniformTypeIdentifiers
import AVFoundation

/// Copies photos and GIFs into the app's own storage (Application Support/Memories/<id>/).
/// Nothing points back to the Photos library, so memories survive even if the originals are deleted.
enum MediaStore {
    enum StoreError: LocalizedError {
        case encodeFailed, notAGIF, unreadable

        var errorDescription: String? {
            switch self {
            case .encodeFailed: return "The photo couldn't be converted for saving."
            case .notAGIF: return "That file isn't a GIF."
            case .unreadable: return "The file couldn't be read."
            }
        }
    }

    struct SavedFiles {
        let photoPath: String
        let gifPath: String
        let thumbPath: String
        let photoAspect: Double
        let gifAspect: Double
    }

    static let root: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("Memories", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    static func url(for relativePath: String) -> URL {
        root.appendingPathComponent(relativePath)
    }

    static func directory(for id: UUID) -> URL {
        root.appendingPathComponent(id.uuidString, isDirectory: true)
    }

    // MARK: Saving

    /// The animation that plays over a photo: an animated GIF or a video clip (MP4/MOV).
    struct AnimationPayload {
        enum Kind {
            case gif(Data)
            case video(URL)
        }
        let kind: Kind
        let aspect: Double
    }

    static func save(id: UUID, photo: UIImage, animation: AnimationPayload) throws -> SavedFiles {
        let dir = directory(for: id)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let full = normalize(photo, maxPixel: 2048)
        guard let jpeg = full.jpegData(compressionQuality: 0.92) else { throw StoreError.encodeFailed }
        let photoPath = "\(id.uuidString)/photo.jpg"
        try jpeg.write(to: url(for: photoPath), options: .atomic)

        let thumb = normalize(photo, maxPixel: 640)
        guard let thumbData = thumb.jpegData(compressionQuality: 0.85) else { throw StoreError.encodeFailed }
        let thumbPath = "\(id.uuidString)/thumb.jpg"
        try thumbData.write(to: url(for: thumbPath), options: .atomic)

        let written = try writeAnimation(id: id, animation: animation)
        let aspect = full.size.height > 0 ? Double(full.size.width / full.size.height) : 1
        return SavedFiles(photoPath: photoPath, gifPath: written.path, thumbPath: thumbPath,
                          photoAspect: aspect, gifAspect: written.aspect)
    }

    /// Writes a new animation next to the photo and removes the old one.
    static func replaceAnimation(id: UUID, oldPath: String, animation: AnimationPayload) throws -> (path: String, aspect: Double) {
        try FileManager.default.createDirectory(at: directory(for: id), withIntermediateDirectories: true)
        let result = try writeAnimation(id: id, animation: animation)
        if oldPath != result.path {
            try? FileManager.default.removeItem(at: url(for: oldPath))
        }
        return result
    }

    static func deleteFiles(id: UUID) {
        try? FileManager.default.removeItem(at: directory(for: id))
    }

    private static func writeAnimation(id: UUID, animation: AnimationPayload) throws -> (path: String, aspect: Double) {
        // A fresh file name each time keeps caches from showing an old animation.
        let stem = "\(id.uuidString)/animation-\(UUID().uuidString.prefix(8))"
        switch animation.kind {
        case .gif(let data):
            guard let info = gifInfo(data) else { throw StoreError.notAGIF }
            let path = stem + ".gif"
            try data.write(to: url(for: path), options: .atomic)
            return (path, info.aspect)
        case .video(let source):
            let ext = source.pathExtension.isEmpty ? "mp4" : source.pathExtension.lowercased()
            let path = stem + "." + ext
            let destination = url(for: path)
            try? FileManager.default.removeItem(at: destination)
            try FileManager.default.copyItem(at: source, to: destination)
            return (path, animation.aspect)
        }
    }

    static let videoExtensions: Set<String> = ["mp4", "mov", "m4v"]

    static func isVideo(_ relativePath: String) -> Bool {
        videoExtensions.contains((relativePath as NSString).pathExtension.lowercased())
    }

    /// Width / height of a video as it is displayed (rotation applied).
    static func videoAspect(url: URL) async -> Double? {
        let asset = AVURLAsset(url: url)
        guard let track = try? await asset.loadTracks(withMediaType: .video).first,
              let (size, transform) = try? await track.load(.naturalSize, .preferredTransform) else {
            return nil
        }
        let rect = CGRect(origin: .zero, size: size).applying(transform)
        guard abs(rect.height) > 0 else { return nil }
        return Double(abs(rect.width) / abs(rect.height))
    }

    // MARK: Inspection

    struct GIFInfo {
        let frameCount: Int
        let aspect: Double
    }

    /// Returns nil if the data isn't a GIF.
    static func gifInfo(_ data: Data) -> GIFInfo? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let type = CGImageSourceGetType(source),
              (type as String) == UTType.gif.identifier else { return nil }
        let count = CGImageSourceGetCount(source)
        var aspect = 1.0
        if let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
           let w = props[kCGImagePropertyPixelWidth] as? Double,
           let h = props[kCGImagePropertyPixelHeight] as? Double, h > 0 {
            aspect = w / h
        }
        return GIFInfo(frameCount: count, aspect: aspect)
    }

    // MARK: Image helpers

    /// Redraws an image upright (applies EXIF orientation) and caps its longest side.
    static func normalize(_ image: UIImage, maxPixel: CGFloat) -> UIImage {
        let pixelSize = CGSize(width: image.size.width * image.scale, height: image.size.height * image.scale)
        let longest = max(pixelSize.width, pixelSize.height)
        let scale = longest > 0 ? min(1, maxPixel / longest) : 1
        let target = CGSize(width: max(1, floor(pixelSize.width * scale)),
                            height: max(1, floor(pixelSize.height * scale)))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: target, format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: target))
            image.draw(in: CGRect(origin: .zero, size: target))
        }
    }

    static func downsampledCGImage(url: URL, maxPixel: CGFloat) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else {
            return nil
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    static func downsample(url: URL, maxPixel: CGFloat) -> UIImage? {
        downsampledCGImage(url: url, maxPixel: maxPixel).map { UIImage(cgImage: $0) }
    }
}

/// Small in-memory cache for photos and thumbnails read from disk.
final class ImageCache: @unchecked Sendable {
    static let shared = ImageCache()
    private let cache = NSCache<NSString, UIImage>()

    private init() {
        cache.countLimit = 120
    }

    func image(_ relativePath: String, maxPixel: CGFloat? = nil) async -> UIImage? {
        let key = "\(relativePath)#\(Int(maxPixel ?? 0))" as NSString
        if let hit = cache.object(forKey: key) { return hit }
        let loaded = await Task.detached(priority: .userInitiated) { () -> UIImage? in
            let url = MediaStore.url(for: relativePath)
            if let maxPixel {
                return MediaStore.downsample(url: url, maxPixel: maxPixel)
            }
            guard let image = UIImage(contentsOfFile: url.path) else { return nil }
            return image.preparingForDisplay() ?? image
        }.value
        if let loaded { cache.setObject(loaded, forKey: key) }
        return loaded
    }

    func removeAll() {
        cache.removeAllObjects()
    }
}
