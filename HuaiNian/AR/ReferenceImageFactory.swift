import ARKit
import CoreImage
import CoreImage.CIFilterBuiltins

/// Plain copy of the Memory fields the AR scanner needs. Safe to use off the main thread.
struct MemorySnapshot: Sendable {
    let id: UUID
    let title: String
    let photoPath: String
    let gifPath: String
    let physicalWidth: Double
    let photoAspect: Double
    let gifAspect: Double
    let fit: OverlayFit
    let isVideo: Bool

    init(_ memory: Memory) {
        id = memory.id
        title = memory.displayTitle
        photoPath = memory.originalImagePath
        gifPath = memory.gifFilePath
        physicalWidth = memory.physicalWidth
        photoAspect = memory.photoAspect
        gifAspect = memory.gifAspect
        fit = memory.overlayFit
        isVideo = memory.isVideoAnimation
    }

    var cacheKey: String { "\(id.uuidString)|\(physicalWidth)|\(photoPath)" }
}

enum TrackingQuality: Equatable {
    case good
    /// Passed only after a contrast boost (faint prints, pencil or line drawings).
    case boosted
    case poor(String)
}

/// Builds ARKit reference images from stored photos and checks that ARKit can track them.
enum ReferenceImageFactory {
    private static let ciContext = CIContext()
    private static let lock = NSLock()
    private static var cache: [String: ARReferenceImage] = [:]
    private static var rejected: Set<String> = []

    /// Returns a validated reference image, or nil if ARKit can't track this photo.
    /// Blocking: call from a background queue.
    static func referenceImage(for snapshot: MemorySnapshot) -> ARReferenceImage? {
        lock.lock()
        if let hit = cache[snapshot.cacheKey] { lock.unlock(); return hit }
        if rejected.contains(snapshot.cacheKey) { lock.unlock(); return nil }
        lock.unlock()

        let url = MediaStore.url(for: snapshot.photoPath)
        guard let cgImage = MediaStore.downsampledCGImage(url: url, maxPixel: 1024) else { return nil }
        let result = bestReference(cgImage, width: snapshot.physicalWidth)

        lock.lock()
        if let image = result.image {
            image.name = snapshot.id.uuidString
            cache[snapshot.cacheKey] = image
        } else {
            rejected.insert(snapshot.cacheKey)
        }
        lock.unlock()
        return result.image
    }

    /// Used by the Add Memory screen to tell the user how well a photo will scan.
    static func quality(of cgImage: CGImage, widthMetres: Double) async -> TrackingQuality {
        await Task.detached(priority: .userInitiated) {
            ReferenceImageFactory.bestReference(cgImage, width: widthMetres).quality
        }.value
    }

    private static func bestReference(_ cgImage: CGImage, width: Double) -> (image: ARReferenceImage?, quality: TrackingQuality) {
        let metres = CGFloat(max(0.02, width))
        let plain = ARReferenceImage(cgImage, orientation: .up, physicalWidth: metres)
        let firstError = validate(plain)
        if firstError == nil { return (plain, .good) }

        // Faint photos and line drawings often fail. Darken mid-tones and raise contrast, then try again.
        if let boostedImage = contrastBoost(cgImage) {
            let boosted = ARReferenceImage(boostedImage, orientation: .up, physicalWidth: metres)
            if validate(boosted) == nil { return (boosted, .boosted) }
        }
        return (nil, .poor(firstError?.localizedDescription ?? "This photo has too little detail to track."))
    }

    private static func validate(_ image: ARReferenceImage) -> Error? {
        let semaphore = DispatchSemaphore(value: 0)
        var failure: Error?
        image.validate { error in
            failure = error
            semaphore.signal()
        }
        if semaphore.wait(timeout: .now() + 8) == .timedOut { return nil }
        return failure
    }

    private static func contrastBoost(_ cgImage: CGImage) -> CGImage? {
        let input = CIImage(cgImage: cgImage)
        let gamma = CIFilter.gammaAdjust()
        gamma.inputImage = input
        gamma.power = 2.2
        let controls = CIFilter.colorControls()
        controls.inputImage = gamma.outputImage
        controls.saturation = 0
        controls.contrast = 1.4
        guard let output = controls.outputImage else { return nil }
        return ciContext.createCGImage(output, from: input.extent)
    }
}
