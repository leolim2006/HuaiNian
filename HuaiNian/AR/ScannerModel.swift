import SwiftUI
import ARKit
import AVFoundation

/// Turns ScannerEngine events into UI state for the scan screen.
final class ScannerModel: ObservableObject {
    enum Status: Equatable {
        case preparing
        case searching
        case loading(String)
        case found(String)
        case lost(String)
        case interrupted
    }

    enum Blocker: Equatable {
        case unsupported
        case cameraDenied
    }

    @Published var status: Status = .preparing
    @Published var blocker: Blocker?
    @Published var unknownVisible = false
    @Published var unknownImage: UIImage?
    @Published var notice: String?
    @Published var hasMemories = true

    let engine = ScannerEngine()
    private var titles: [UUID: String] = [:]
    private var started = false
    private let haptics = UINotificationFeedbackGenerator()
    private var noticeWork: DispatchWorkItem?

    init() {
        engine.onEvent = { [weak self] event in self?.handle(event) }
    }

    @MainActor
    func start(snapshots: [MemorySnapshot], focus: UUID?) async {
        guard !started else { return }
        guard ARImageTrackingConfiguration.isSupported else {
            blocker = .unsupported
            return
        }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            break
        case .notDetermined:
            let granted = await AVCaptureDevice.requestAccess(for: .video)
            if !granted {
                blocker = .cameraDenied
                return
            }
        default:
            blocker = .cameraDenied
            return
        }
        started = true
        haptics.prepare()
        update(snapshots: snapshots, focus: focus)
    }

    func update(snapshots: [MemorySnapshot], focus: UUID?) {
        titles = Dictionary(snapshots.map { ($0.id, $0.title) }, uniquingKeysWith: { first, _ in first })
        hasMemories = !snapshots.isEmpty
        guard started else { return }
        engine.configure(with: snapshots, focus: focus)
    }

    func pause() { engine.pause() }

    func resume() {
        guard started else { return }
        engine.resume()
    }

    func stop() { engine.pause() }

    func dismissUnknown() {
        withAnimation(.spring(duration: 0.35)) { unknownVisible = false }
        engine.dismissUnknownPrompt()
    }

    private func title(_ id: UUID) -> String { titles[id] ?? "Memory" }

    private func handle(_ event: ScanEvent) {
        withAnimation(.spring(duration: 0.4)) {
            switch event {
            case .searching:
                if case .found = status { return }
                status = .searching
            case .loading(let id):
                status = .loading(title(id))
                unknownVisible = false
            case .found(let id):
                if status != .found(title(id)) { haptics.notificationOccurred(.success) }
                status = .found(title(id))
                unknownVisible = false
            case .lost(let id):
                status = .lost(title(id))
            case .unknownPicture(let image):
                unknownImage = image
                unknownVisible = true
            case .unknownCleared:
                unknownVisible = false
            case .interrupted:
                status = .interrupted
            case .failed(let message):
                show(notice: message)
            case .skippedImages(let count):
                show(notice: count == 1
                     ? "1 photo has too little detail for AR and can't be recognised."
                     : "\(count) photos have too little detail for AR and can't be recognised.")
            }
        }
    }

    private func show(notice text: String) {
        notice = text
        noticeWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            withAnimation { self?.notice = nil }
        }
        noticeWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 5, execute: work)
    }
}
