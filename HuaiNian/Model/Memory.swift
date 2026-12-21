import Foundation
import SwiftData

/// How the animation is laid over the printed photo.
enum OverlayFit: String, CaseIterable, Identifiable, Codable {
    case fit, fill, stretch

    var id: String { rawValue }

    var label: String {
        switch self {
        case .fit: return "Fit"
        case .fill: return "Fill"
        case .stretch: return "Stretch"
        }
    }

    var explanation: String {
        switch self {
        case .fit: return "Whole animation shown inside the photo."
        case .fill: return "Covers the photo, trimming the edges."
        case .stretch: return "Matches the photo edges exactly."
        }
    }
}

@Model
final class Memory {
    @Attribute(.unique) var id: UUID
    var title: String
    /// Paths are relative to `MediaStore.root`, so they survive app updates.
    var originalImagePath: String
    var gifFilePath: String
    var thumbnailPath: String
    /// When the original photo was taken. `nil` means "Date Unknown".
    var captureDate: Date?
    var dateAdded: Date
    /// Printed width of the photo in metres (ARKit units).
    var physicalWidth: Double
    var notes: String
    var overlayFitRaw: String
    /// width / height of the stored photo and GIF.
    var photoAspect: Double
    var gifAspect: Double

    init(id: UUID = UUID(),
         title: String,
         files: MediaStore.SavedFiles,
         captureDate: Date?,
         physicalWidth: Double,
         notes: String = "",
         fit: OverlayFit = .fit) {
        self.id = id
        self.title = title
        self.originalImagePath = files.photoPath
        self.gifFilePath = files.gifPath
        self.thumbnailPath = files.thumbPath
        self.photoAspect = files.photoAspect
        self.gifAspect = files.gifAspect
        self.captureDate = captureDate
        self.dateAdded = .now
        self.physicalWidth = physicalWidth
        self.notes = notes
        self.overlayFitRaw = fit.rawValue
    }

    var overlayFit: OverlayFit {
        get { OverlayFit(rawValue: overlayFitRaw) ?? .fit }
        set { overlayFitRaw = newValue.rawValue }
    }

    var displayTitle: String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "Untitled memory" : trimmed
    }

    var dateText: String {
        guard let captureDate else { return "Date Unknown" }
        return captureDate.formatted(date: .long, time: .omitted)
    }

    var physicalWidthCM: Double { physicalWidth * 100 }

    /// The animation file is a video clip (MP4/MOV) rather than a GIF.
    var isVideoAnimation: Bool { MediaStore.isVideo(gifFilePath) }
}
