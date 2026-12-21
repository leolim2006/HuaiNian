import UIKit
import SwiftData

/// Adds the bundled "Happy Birthday Mummy" drawing and its GIF so the AR flow can be tried at once.
enum SampleSeeder {
    enum SampleError: LocalizedError {
        case missing
        var errorDescription: String? { "The sample files are missing from the app bundle." }
    }

    /// The sample picture is A4 landscape, so it prints 29.7 cm wide.
    static let sampleWidthMetres = 0.297

    @discardableResult
    static func addSample(to context: ModelContext) throws -> Memory {
        guard let photoURL = Bundle.main.url(forResource: "sample_photo", withExtension: "jpg"),
              let gifURL = Bundle.main.url(forResource: "sample_animation", withExtension: "gif"),
              let photo = UIImage(contentsOfFile: photoURL.path) else {
            throw SampleError.missing
        }
        let gifData = try Data(contentsOf: gifURL)
        let id = UUID()
        let aspect = MediaStore.gifInfo(gifData)?.aspect ?? 1.6
        let files = try MediaStore.save(id: id, photo: photo,
                                        animation: .init(kind: .gif(gifData), aspect: aspect))
        let memory = Memory(id: id,
                            title: "Happy Birthday Mummy",
                            files: files,
                            captureDate: nil,
                            physicalWidth: sampleWidthMetres,
                            notes: "Sample memory. Print the photo on A4 paper in landscape, then scan it.",
                            fit: .fit)
        context.insert(memory)
        try context.save()
        return memory
    }
}
