import SwiftUI
import PhotosUI
import CoreTransferable
import UniformTypeIdentifiers

/// Imports the original GIF bytes from the Photos picker (a plain image import would flatten it to one frame).
struct GIFTransfer: Transferable {
    let data: Data

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(importedContentType: .gif) { data in
            GIFTransfer(data: data)
        }
    }
}

/// Imports a video from the Photos picker as a file copy we own.
struct VideoTransfer: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { video in
            SentTransferredFile(video.url)
        } importing: { received in
            let ext = received.file.pathExtension.isEmpty ? "mov" : received.file.pathExtension
            let copy = FileManager.default.temporaryDirectory
                .appendingPathComponent("import-\(UUID().uuidString).\(ext)")
            try FileManager.default.copyItem(at: received.file, to: copy)
            return VideoTransfer(url: copy)
        }
    }
}

/// An animation that has been picked or generated but not saved yet.
struct PendingAnimation: Identifiable {
    enum Kind {
        case gif(Data)
        case video(URL)
    }

    let id = UUID()
    let kind: Kind
    let aspect: Double
    let frameCount: Int?

    var source: AnimationSource {
        switch kind {
        case .gif(let data): return .gifData(token: id, data: data)
        case .video(let url): return .videoURL(url)
        }
    }

    var payload: MediaStore.AnimationPayload {
        switch kind {
        case .gif(let data): return .init(kind: .gif(data), aspect: aspect)
        case .video(let url): return .init(kind: .video(url), aspect: aspect)
        }
    }

    var summary: String {
        switch kind {
        case .gif:
            if let frameCount, frameCount > 1 { return "GIF · \(frameCount) frames, loops forever" }
            return "This GIF has a single frame, so it won't move."
        case .video:
            return "Video clip · loops silently over the photo"
        }
    }

    var isStill: Bool {
        if case .gif = kind, let frameCount { return frameCount <= 1 }
        return false
    }
}

enum AnimationLoader {
    enum LoadError: LocalizedError {
        case unsupported
        var errorDescription: String? { "Pick an animated GIF or a video." }
    }

    static let fileTypes: [UTType] = [.gif, .movie, .mpeg4Movie, .quickTimeMovie]

    static func load(from item: PhotosPickerItem) async throws -> PendingAnimation {
        if item.supportedContentTypes.contains(where: { $0.conforms(to: .gif) }),
           let gif = try? await item.loadTransferable(type: GIFTransfer.self),
           let pending = fromGIF(gif.data) {
            return pending
        }
        if item.supportedContentTypes.contains(where: { $0.conforms(to: .movie) }),
           let video = try await item.loadTransferable(type: VideoTransfer.self) {
            return try await fromVideo(video.url)
        }
        throw LoadError.unsupported
    }

    /// Loads a file picked in the Files app (security-scoped URL).
    static func load(fileURL: URL) async throws -> PendingAnimation {
        let scoped = fileURL.startAccessingSecurityScopedResource()
        defer { if scoped { fileURL.stopAccessingSecurityScopedResource() } }
        if MediaStore.videoExtensions.contains(fileURL.pathExtension.lowercased()) {
            let copy = FileManager.default.temporaryDirectory
                .appendingPathComponent("import-\(UUID().uuidString).\(fileURL.pathExtension.lowercased())")
            try FileManager.default.copyItem(at: fileURL, to: copy)
            return try await fromVideo(copy)
        }
        let data = try Data(contentsOf: fileURL)
        guard let pending = fromGIF(data) else { throw LoadError.unsupported }
        return pending
    }

    static func fromGIF(_ data: Data) -> PendingAnimation? {
        guard let info = MediaStore.gifInfo(data) else { return nil }
        return PendingAnimation(kind: .gif(data), aspect: info.aspect, frameCount: info.frameCount)
    }

    static func fromVideo(_ url: URL, knownAspect: Double? = nil) async throws -> PendingAnimation {
        var aspect = knownAspect
        if aspect == nil { aspect = await MediaStore.videoAspect(url: url) }
        guard let aspect else { throw LoadError.unsupported }
        return PendingAnimation(kind: .video(url), aspect: aspect, frameCount: nil)
    }
}

/// Common print sizes. Values are the long and short sides in cm.
struct PrintPreset: Identifiable {
    let name: String
    let long: Double
    let short: Double
    var id: String { name }

    static let all: [PrintPreset] = [
        PrintPreset(name: "4R", long: 15.2, short: 10.2),
        PrintPreset(name: "5R", long: 17.8, short: 12.7),
        PrintPreset(name: "A5", long: 21.0, short: 14.8),
        PrintPreset(name: "A4", long: 29.7, short: 21.0)
    ]

    func width(landscape: Bool) -> Double { landscape ? long : short }
}

/// Lets the user set how wide the printed photo is. ARKit needs this to size and track the overlay.
struct PrintSizeEditor: View {
    @Binding var widthCM: Double
    let photoAspect: Double

    private var landscape: Bool { photoAspect >= 1 }
    private var heightCM: Double { photoAspect > 0 ? widthCM / photoAspect : widthCM }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                TextField("Width", value: $widthCM, format: .number.precision(.fractionLength(0...1)))
                    .keyboardType(.decimalPad)
                    .font(.display(28))
                    .frame(maxWidth: 110)
                Text("cm wide")
                    .foregroundStyle(Theme.muted)
                Spacer()
                Stepper("Width", value: $widthCM, in: 3...200, step: 0.5)
                    .labelsHidden()
            }
            Text("Printed size about \(widthCM, specifier: "%.1f") × \(heightCM, specifier: "%.1f") cm. Measure the picture itself, not the frame.")
                .font(.footnote)
                .foregroundStyle(Theme.muted)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(PrintPreset.all) { preset in
                        let value = preset.width(landscape: landscape)
                        Button {
                            widthCM = value
                        } label: {
                            VStack(spacing: 2) {
                                Text(preset.name).font(.subheadline.weight(.semibold))
                                Text("\(value, specifier: "%.1f") cm").font(.caption2)
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .foregroundStyle(abs(widthCM - value) < 0.05 ? Color.white : Theme.ink)
                            .background(abs(widthCM - value) < 0.05 ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(Theme.placeholder),
                                        in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }
}

/// Date the photo was taken, or "Date Unknown".
struct CaptureDateEditor: View {
    @Binding var hasDate: Bool
    @Binding var date: Date
    var sourceCaption: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle("I know when it was taken", isOn: $hasDate.animation())
            if hasDate {
                DatePicker("Taken on", selection: $date, in: ...Date(), displayedComponents: .date)
            } else {
                Label("Date Unknown", systemImage: "calendar.badge.exclamationmark")
                    .foregroundStyle(Theme.muted)
            }
            if let sourceCaption {
                Text(sourceCaption)
                    .font(.footnote)
                    .foregroundStyle(Theme.muted)
            }
        }
    }
}

struct OverlayFitPicker: View {
    @Binding var fit: OverlayFit

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker("Animation placement", selection: $fit) {
                ForEach(OverlayFit.allCases) { option in
                    Text(option.label).tag(option)
                }
            }
            .pickerStyle(.segmented)
            Text(fit.explanation)
                .font(.footnote)
                .foregroundStyle(Theme.muted)
        }
    }
}

struct QualityLabel: View {
    let quality: TrackingQuality?
    let checking: Bool

    var body: some View {
        if checking {
            HStack(spacing: 8) {
                ProgressView()
                Text("Checking how well ARKit can track this photo…")
            }
            .font(.footnote)
            .foregroundStyle(Theme.muted)
        } else if let quality {
            switch quality {
            case .good:
                Label("Great for scanning", systemImage: "checkmark.seal.fill")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.green)
            case .boosted:
                Label("Low contrast, but it should scan. Print it sharp and in good light.", systemImage: "checkmark.circle")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.orange)
            case .poor(let reason):
                Label("ARKit can't track this photo: \(reason) You can still save it to your gallery.", systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.red)
            }
        }
    }
}
