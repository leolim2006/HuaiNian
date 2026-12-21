import SceneKit
import UIKit
import AVFoundation

/// Plane sizes and texture crops for laying a GIF over a photo.
enum OverlayLayout {
    static func planeSize(photo: CGSize, gifAspect: Double, fit: OverlayFit) -> CGSize {
        switch fit {
        case .fill, .stretch:
            return photo
        case .fit:
            let photoAspect = Double(photo.width / max(photo.height, 0.0001))
            if gifAspect >= photoAspect {
                return CGSize(width: photo.width, height: photo.width / CGFloat(gifAspect))
            } else {
                return CGSize(width: photo.height * CGFloat(gifAspect), height: photo.height)
            }
        }
    }

    /// Texture transform that crops the GIF to the photo's aspect ratio (Fill).
    static func fillTransform(gifAspect: Double, targetAspect: Double) -> SCNMatrix4 {
        if gifAspect > targetAspect {
            let f = Float(targetAspect / gifAspect)
            return SCNMatrix4Mult(SCNMatrix4MakeScale(f, 1, 1), SCNMatrix4MakeTranslation((1 - f) / 2, 0, 0))
        } else {
            let f = Float(gifAspect / max(targetAspect, 0.0001))
            return SCNMatrix4Mult(SCNMatrix4MakeScale(1, f, 1), SCNMatrix4MakeTranslation(0, (1 - f) / 2, 0))
        }
    }
}

/// One memory's animation, anchored to its printed photo.
/// The player outlives the anchor: when tracking drops and returns, playback continues where it paused.
final class OverlayPlayer {
    let id: UUID
    let snapshot: MemorySnapshot
    let root = SCNNode()

    var animation: GIFAnimation?
    var isTracked = false
    private var videoPlayer: AVQueuePlayer?
    private var looper: AVPlayerLooper?
    private(set) var revealed = false

    private let contentNode: SCNNode
    private let glowNode: SCNNode
    private let material = SCNMaterial()
    private var playhead: Double = 0
    private var lastTime: TimeInterval?
    private var lastFrame = -1

    init(snapshot: MemorySnapshot, physicalSize: CGSize) {
        id = snapshot.id
        self.snapshot = snapshot

        let size = OverlayLayout.planeSize(photo: physicalSize, gifAspect: snapshot.gifAspect, fit: snapshot.fit)
        let plane = SCNPlane(width: size.width, height: size.height)
        plane.cornerRadius = 0

        material.lightingModel = .constant
        material.isDoubleSided = true
        material.diffuse.contents = UIColor.clear
        material.diffuse.wrapS = .clamp
        material.diffuse.wrapT = .clamp
        material.diffuse.magnificationFilter = .linear
        material.diffuse.minificationFilter = .linear
        material.diffuse.mipFilter = .none
        material.transparencyMode = .aOne
        material.blendMode = .alpha
        material.writesToDepthBuffer = false
        if snapshot.fit == .fill {
            let target = Double(physicalSize.width / max(physicalSize.height, 0.0001))
            material.diffuse.contentsTransform = OverlayLayout.fillTransform(gifAspect: snapshot.gifAspect, targetAspect: target)
        }
        plane.materials = [material]

        contentNode = SCNNode(geometry: plane)
        contentNode.eulerAngles.x = -.pi / 2
        contentNode.position.y = 0.0008
        contentNode.opacity = 0
        contentNode.renderingOrder = 10

        // Soft light over the whole photo: pulses while loading, flashes once when the memory appears.
        let glowPlane = SCNPlane(width: physicalSize.width, height: physicalSize.height)
        let glowMaterial = SCNMaterial()
        glowMaterial.lightingModel = .constant
        glowMaterial.diffuse.contents = UIColor(red: 1, green: 0.93, blue: 0.82, alpha: 1)
        glowMaterial.writesToDepthBuffer = false
        glowMaterial.isDoubleSided = true
        glowPlane.materials = [glowMaterial]
        glowNode = SCNNode(geometry: glowPlane)
        glowNode.eulerAngles.x = -.pi / 2
        glowNode.position.y = 0.0012
        glowNode.opacity = 0
        glowNode.renderingOrder = 20

        root.addChildNode(contentNode)
        root.addChildNode(glowNode)
    }

    var hasAnimation: Bool { animation != nil || videoPlayer != nil }

    /// Video clips play straight from the file as the plane's texture, looping and muted.
    func prepareVideo(url: URL) {
        let player = AVQueuePlayer()
        player.isMuted = true
        looper = AVPlayerLooper(player: player, templateItem: AVPlayerItem(url: url))
        videoPlayer = player
    }

    func startLoadingPulse() {
        let pulse = SCNAction.repeatForever(.sequence([
            .fadeOpacity(to: 0.28, duration: 0.6),
            .fadeOpacity(to: 0.08, duration: 0.6)
        ]))
        glowNode.runAction(pulse, forKey: "pulse")
    }

    /// First appearance: show frame 0, fade in with a small settle, flash the glow.
    func reveal() {
        guard hasAnimation, !revealed else { return }
        revealed = true
        if let videoPlayer {
            material.diffuse.contents = videoPlayer
            if isTracked { videoPlayer.play() }
        } else if let animation {
            material.diffuse.contents = animation.frames[0]
            lastFrame = 0
        }
        glowNode.removeAction(forKey: "pulse")
        glowNode.runAction(.sequence([
            .fadeOpacity(to: 0.65, duration: 0.12),
            .fadeOpacity(to: 0, duration: 0.7)
        ]), forKey: "flash")
        contentNode.scale = SCNVector3(0.94, 0.94, 0.94)
        let grow = SCNAction.scale(to: 1, duration: 0.5)
        grow.timingMode = .easeOut
        contentNode.runAction(.group([.fadeOpacity(to: isTracked ? 1 : 0, duration: 0.45), grow]), forKey: "fade")
    }

    func setVisible(_ visible: Bool) {
        if !visible {
            lastTime = nil // pause: the playhead stays where it is
            videoPlayer?.pause()
        }
        guard revealed else { return }
        if visible { videoPlayer?.play() }
        contentNode.removeAction(forKey: "fade")
        contentNode.runAction(.fadeOpacity(to: visible ? 1 : 0, duration: visible ? 0.2 : 0.35), forKey: "fade")
    }

    /// Called every rendered frame while the photo is tracked.
    func advance(to time: TimeInterval, animation: GIFAnimation) {
        guard revealed else { return }
        if let lastTime {
            playhead += min(max(time - lastTime, 0), 0.1)
        }
        lastTime = time
        let index = animation.frameIndex(at: playhead)
        if index != lastFrame {
            lastFrame = index
            material.diffuse.contents = animation.frames[index]
        }
    }
}
