import ARKit
import SceneKit
import Vision
import CoreImage
import CoreImage.CIFilterBuiltins
import UIKit

enum ScanEvent {
    case searching
    case loading(UUID)
    case found(UUID)
    case lost(UUID)
    case unknownPicture(UIImage?)
    case unknownCleared
    case interrupted
    case failed(String)
    case skippedImages(Int)
}

/// Runs the ARKit session: recognises registered photos with ARImageTrackingConfiguration,
/// pins each memory's GIF to its ARImageAnchor, and spots photos that aren't registered yet.
final class ScannerEngine: NSObject, ARSCNViewDelegate, ARSessionDelegate {
    /// Always delivered on the main queue.
    var onEvent: ((ScanEvent) -> Void)?

    /// Images checked at once. ARKit slows down and misses more as this grows,
    /// so large collections are split into batches that take turns.
    static let batchSize = 40
    static let rotationInterval: TimeInterval = 5

    private weak var sceneView: ARSCNView?
    private let lock = NSLock()
    private var snapshots: [UUID: MemorySnapshot] = [:]
    private var players: [UUID: OverlayPlayer] = [:]
    private var trackedIDs: Set<UUID> = []

    private var batches: [Set<ARReferenceImage>] = []
    private var batchIndex = 0
    private var rotationTimer: Timer?
    private var wantsRunning = false
    private var configureGeneration = 0

    // Unregistered-photo detection (main queue state)
    private let visionQueue = DispatchQueue(label: "huainian.vision", qos: .userInitiated)
    private let ciContext = CIContext()
    private var visionBusy = false
    private var lastVisionTime: TimeInterval = 0
    private var rectangleSince: TimeInterval?
    private var rectangleMisses = 0
    private var unknownShown = false

    // MARK: Setup

    func attach(_ view: ARSCNView) {
        sceneView = view
        view.delegate = self
        view.session.delegate = self
        view.scene = SCNScene()
        view.automaticallyUpdatesLighting = false
        view.autoenablesDefaultLighting = false
        view.rendersContinuously = true
        view.antialiasingMode = .multisampling4X
        if wantsRunning { runCurrentBatch(reset: true) }
    }

    /// Builds reference images (off the main thread) and (re)starts the session.
    /// `focus` limits scanning to one memory, which makes recognition fastest.
    func configure(with all: [MemorySnapshot], focus: UUID?) {
        var list = all
        if let focus {
            let only = all.filter { $0.id == focus }
            if !only.isEmpty { list = only }
        }

        lock.lock()
        snapshots = Dictionary(all.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        // Drop players whose memory was deleted or changed.
        for (id, player) in players {
            guard let current = snapshots[id],
                  current.cacheKey == player.snapshot.cacheKey,
                  current.gifPath == player.snapshot.gifPath,
                  current.fit == player.snapshot.fit else {
                player.root.removeFromParentNode()
                players[id] = nil
                trackedIDs.remove(id)
                continue
            }
        }
        lock.unlock()

        wantsRunning = true
        configureGeneration += 1
        let generation = configureGeneration

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var images: [ARReferenceImage] = []
            var skipped = 0
            for snapshot in list {
                if let image = ReferenceImageFactory.referenceImage(for: snapshot) {
                    images.append(image)
                } else {
                    skipped += 1
                }
            }
            var groups: [Set<ARReferenceImage>] = []
            var start = 0
            while start < images.count {
                let end = min(start + ScannerEngine.batchSize, images.count)
                groups.append(Set(images[start..<end]))
                start = end
            }
            DispatchQueue.main.async {
                guard let self, generation == self.configureGeneration, self.wantsRunning else { return }
                self.batches = groups
                self.batchIndex = 0
                self.runCurrentBatch(reset: false)
                self.startRotation()
                if skipped > 0 { self.emit(.skippedImages(skipped)) }
                self.emit(.searching)
            }
        }
    }

    func pause() {
        wantsRunning = false
        rotationTimer?.invalidate()
        rotationTimer = nil
        sceneView?.session.pause()
    }

    func resume() {
        guard !wantsRunning else { return }
        wantsRunning = true
        runCurrentBatch(reset: false)
        startRotation()
    }

    func dismissUnknownPrompt() {
        // Keep it hidden until the camera loses that rectangle and finds one again.
        unknownShown = true
    }

    private func runCurrentBatch(reset: Bool) {
        guard let view = sceneView, ARImageTrackingConfiguration.isSupported else { return }
        let configuration = ARImageTrackingConfiguration()
        let images = batches.isEmpty ? [] : batches[batchIndex % batches.count]
        configuration.trackingImages = images
        configuration.maximumNumberOfTrackedImages = max(1, min(2, images.count))
        configuration.isAutoFocusEnabled = true
        let options: ARSession.RunOptions = reset ? [.resetTracking, .removeExistingAnchors] : []
        view.session.run(configuration, options: options)
    }

    private func startRotation() {
        rotationTimer?.invalidate()
        rotationTimer = nil
        guard batches.count > 1 else { return }
        rotationTimer = Timer.scheduledTimer(withTimeInterval: Self.rotationInterval, repeats: true) { [weak self] _ in
            guard let self, self.wantsRunning else { return }
            self.lock.lock()
            let busy = !self.trackedIDs.isEmpty
            self.lock.unlock()
            guard !busy else { return }
            self.batchIndex = (self.batchIndex + 1) % self.batches.count
            self.runCurrentBatch(reset: false)
        }
    }

    private func emit(_ event: ScanEvent) {
        if Thread.isMainThread {
            onEvent?(event)
        } else {
            DispatchQueue.main.async { [weak self] in self?.onEvent?(event) }
        }
    }

    private func memoryID(of anchor: ARAnchor) -> (ARImageAnchor, UUID)? {
        guard let imageAnchor = anchor as? ARImageAnchor,
              let name = imageAnchor.referenceImage.name,
              let id = UUID(uuidString: name) else { return nil }
        return (imageAnchor, id)
    }

    private func setTracked(_ id: UUID, _ tracked: Bool) {
        lock.lock()
        if tracked { trackedIDs.insert(id) } else { trackedIDs.remove(id) }
        lock.unlock()
    }

    // MARK: ARSCNViewDelegate (SceneKit render thread)

    func renderer(_ renderer: SCNSceneRenderer, didAdd node: SCNNode, for anchor: ARAnchor) {
        guard let (imageAnchor, id) = memoryID(of: anchor) else { return }

        lock.lock()
        var player = players[id]
        let isNew = player == nil
        if player == nil, let snapshot = snapshots[id] {
            let created = OverlayPlayer(snapshot: snapshot, physicalSize: imageAnchor.referenceImage.physicalSize)
            players[id] = created
            player = created
        }
        lock.unlock()
        guard let player else { return }

        // Re-parenting keeps the same player, so a re-found photo resumes instead of restarting.
        node.addChildNode(player.root)
        player.isTracked = imageAnchor.isTracked
        setTracked(id, imageAnchor.isTracked)

        if isNew {
            player.startLoadingPulse()
            load(player)
        } else {
            player.setVisible(imageAnchor.isTracked)
            if player.hasAnimation && imageAnchor.isTracked { emit(.found(id)) }
        }
    }

    func renderer(_ renderer: SCNSceneRenderer, didUpdate node: SCNNode, for anchor: ARAnchor) {
        guard let (imageAnchor, id) = memoryID(of: anchor) else { return }
        lock.lock()
        let player = players[id]
        lock.unlock()
        guard let player else { return }

        let tracked = imageAnchor.isTracked
        guard tracked != player.isTracked else { return }
        player.isTracked = tracked
        player.setVisible(tracked)
        setTracked(id, tracked)
        if tracked {
            emit(player.hasAnimation ? .found(id) : .loading(id))
        } else {
            emit(.lost(id))
        }
    }

    func renderer(_ renderer: SCNSceneRenderer, didRemove node: SCNNode, for anchor: ARAnchor) {
        guard let (_, id) = memoryID(of: anchor) else { return }
        lock.lock()
        let player = players[id]
        lock.unlock()
        player?.isTracked = false
        player?.setVisible(false)
        setTracked(id, false)
    }

    func renderer(_ renderer: SCNSceneRenderer, updateAtTime time: TimeInterval) {
        lock.lock()
        let active = players.values.compactMap { player -> (OverlayPlayer, GIFAnimation)? in
            guard player.isTracked, let animation = player.animation else { return nil }
            return (player, animation)
        }
        lock.unlock()
        for (player, animation) in active {
            player.advance(to: time, animation: animation)
        }
    }

    private func load(_ player: OverlayPlayer) {
        emit(.loading(player.id))
        let path = player.snapshot.gifPath
        if player.snapshot.isVideo {
            let url = MediaStore.url(for: path)
            guard FileManager.default.fileExists(atPath: url.path) else {
                emit(.failed("The animation for “\(player.snapshot.title)” couldn't be loaded."))
                return
            }
            let tracked = lock.withLock { () -> Bool in
                player.prepareVideo(url: url)
                return player.isTracked
            }
            player.reveal()
            if tracked { emit(.found(player.id)) }
            return
        }
        Task { [weak self] in
            let animation = await GIFCache.shared.animation(forRelativePath: path)
            guard let self else { return }
            guard let animation else {
                self.emit(.failed("The animation for “\(player.snapshot.title)” couldn't be loaded."))
                return
            }
            let tracked = self.lock.withLock { () -> Bool in
                player.animation = animation
                return player.isTracked
            }
            player.reveal()
            if tracked { self.emit(.found(player.id)) }
        }
    }

    // MARK: ARSessionObserver

    func sessionWasInterrupted(_ session: ARSession) {
        emit(.interrupted)
    }

    func sessionInterruptionEnded(_ session: ARSession) {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.wantsRunning else { return }
            self.runCurrentBatch(reset: true)
            self.emit(.searching)
        }
    }

    func session(_ session: ARSession, didFailWithError error: Error) {
        emit(.failed(error.localizedDescription))
    }

    // MARK: ARSessionDelegate — unregistered photo detection (main queue)

    func session(_ session: ARSession, didUpdate frame: ARFrame) {
        let now = frame.timestamp
        lock.lock()
        let anyTracked = !trackedIDs.isEmpty
        lock.unlock()

        if anyTracked {
            resetUnknown(notify: true)
            return
        }
        guard !visionBusy, now - lastVisionTime >= 0.5 else { return }
        lastVisionTime = now
        visionBusy = true

        let buffer = frame.capturedImage
        visionQueue.async { [weak self] in
            let request = VNDetectRectanglesRequest()
            request.minimumAspectRatio = 0.3
            request.maximumAspectRatio = 1.0
            request.minimumSize = 0.25
            request.quadratureTolerance = 25
            request.minimumConfidence = 0.75
            request.maximumObservations = 1
            let handler = VNImageRequestHandler(cvPixelBuffer: buffer, orientation: .up, options: [:])
            try? handler.perform([request])
            let observation = request.results?.first
            DispatchQueue.main.async {
                self?.handleRectangle(observation, buffer: buffer, time: now)
            }
        }
    }

    private var unknownDelay: TimeInterval {
        // With several batches, wait one full rotation so a registered photo gets its turn first.
        batches.count > 1 ? Double(batches.count) * Self.rotationInterval + 1 : 3.5
    }

    private func handleRectangle(_ observation: VNRectangleObservation?, buffer: CVPixelBuffer, time: TimeInterval) {
        visionBusy = false
        lock.lock()
        let anyTracked = !trackedIDs.isEmpty
        lock.unlock()
        guard !anyTracked else { return }

        guard let observation else {
            rectangleMisses += 1
            if rectangleMisses >= 4 { resetUnknown(notify: true) }
            return
        }
        rectangleMisses = 0
        if rectangleSince == nil { rectangleSince = time }
        guard !unknownShown, let since = rectangleSince, time - since >= unknownDelay else { return }

        unknownShown = true
        visionQueue.async { [weak self] in
            let image = self?.perspectiveCrop(buffer, observation)
            DispatchQueue.main.async {
                guard let self, self.unknownShown else { return }
                self.emit(.unknownPicture(image))
            }
        }
    }

    private func resetUnknown(notify: Bool) {
        if unknownShown && notify { emit(.unknownCleared) }
        unknownShown = false
        rectangleSince = nil
        rectangleMisses = 0
    }

    /// Flattens the detected photo so it can be saved as a new memory.
    private func perspectiveCrop(_ buffer: CVPixelBuffer, _ observation: VNRectangleObservation) -> UIImage? {
        let image = CIImage(cvPixelBuffer: buffer)
        let width = image.extent.width
        let height = image.extent.height
        func point(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x * width, y: p.y * height) }

        let filter = CIFilter.perspectiveCorrection()
        filter.inputImage = image
        filter.topLeft = point(observation.topLeft)
        filter.topRight = point(observation.topRight)
        filter.bottomLeft = point(observation.bottomLeft)
        filter.bottomRight = point(observation.bottomRight)
        // The camera buffer is landscape; the app is portrait.
        guard let output = filter.outputImage?.oriented(.right),
              let cgImage = ciContext.createCGImage(output, from: output.extent) else { return nil }
        return UIImage(cgImage: cgImage)
    }
}
