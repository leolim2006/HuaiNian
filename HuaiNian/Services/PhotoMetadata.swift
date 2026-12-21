import Foundation
import ImageIO
import Photos

/// Finds when a photo was originally taken. Never falls back to the import date.
enum PhotoMetadata {
    enum Source {
        case exif, photoLibrary

        var caption: String {
            switch self {
            case .exif: return "Read from the photo's EXIF data"
            case .photoLibrary: return "Read from your Photos library"
            }
        }
    }

    /// EXIF DateTimeOriginal, then DateTimeDigitized, then TIFF DateTime.
    static func exifCaptureDate(from data: Data) -> Date? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else {
            return nil
        }
        let exif = props[kCGImagePropertyExifDictionary] as? [CFString: Any]
        let tiff = props[kCGImagePropertyTIFFDictionary] as? [CFString: Any]

        let candidates: [(String?, String?)] = [
            (exif?[kCGImagePropertyExifDateTimeOriginal] as? String, exif?[kCGImagePropertyExifOffsetTimeOriginal] as? String),
            (exif?[kCGImagePropertyExifDateTimeDigitized] as? String, exif?[kCGImagePropertyExifOffsetTimeDigitized] as? String),
            (tiff?[kCGImagePropertyTIFFDateTime] as? String, exif?[kCGImagePropertyExifOffsetTime] as? String)
        ]
        for (value, offset) in candidates {
            if let value, let date = parse(value, offset: offset) { return date }
        }
        return nil
    }

    /// Creation date stored by the Photos library for a picked asset.
    static func libraryCreationDate(localIdentifier: String) async -> Date? {
        var status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        if status == .notDetermined {
            status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        }
        guard status == .authorized || status == .limited else { return nil }
        let result = PHAsset.fetchAssets(withLocalIdentifiers: [localIdentifier], options: nil)
        return result.firstObject?.creationDate
    }

    private static func parse(_ value: String, offset: String?) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        if let offset, !offset.isEmpty {
            formatter.dateFormat = "yyyy:MM:dd HH:mm:ssZZZZZ"
            if let date = formatter.date(from: value + offset) { return date }
        }
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy:MM:dd HH:mm:ss"
        guard let date = formatter.date(from: value) else { return nil }
        // Cameras with an unset clock write 0000 or 1970 dates; ignore those.
        return date.timeIntervalSince1970 > 86_400 ? date : nil
    }
}
