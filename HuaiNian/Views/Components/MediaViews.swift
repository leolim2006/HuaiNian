import SwiftUI
import UIKit
import AVFoundation

/// Loads a stored photo or thumbnail from disk without blocking scrolling.
struct ThumbnailView: View {
    let relativePath: String
    var maxPixel: CGFloat? = nil
    var fill = true

    @State private var image: UIImage?

    var body: some View {
        Rectangle()
            .fill(Theme.placeholder)
            .overlay {
                if let image {
                    if fill {
                        Image(uiImage: image).resizable().scaledToFill()
                    } else {
                        Image(uiImage: image).resizable().scaledToFit()
                    }
                }
            }
            .clipped()
            .task(id: relativePath) {
                let loaded = await ImageCache.shared.image(relativePath, maxPixel: maxPixel)
                withAnimation(.easeOut(duration: 0.25)) { image = loaded }
            }
    }
}

/// Where a GIF comes from: a saved memory file, or data picked but not saved yet.
enum GIFSource: Equatable {
    case file(String)
    case data(token: UUID, data: Data)

    var key: String {
        switch self {
        case .file(let path): return path
        case .data(let token, _): return token.uuidString
        }
    }

    static func == (lhs: GIFSource, rhs: GIFSource) -> Bool { lhs.key == rhs.key }
}

/// Plays a GIF with its original per-frame timing, looping forever.
struct GIFPlayerView: View {
    let source: GIFSource
    var fill = false

    @State private var animation: GIFAnimation?
    @State private var failed = false

    var body: some View {
        ZStack {
            GIFLayerView(animation: animation, fill: fill)
            if animation == nil && !failed {
                ProgressView()
            }
            if failed {
                Label("Can't play this GIF", systemImage: "exclamationmark.triangle")
                    .font(.footnote)
                    .foregroundStyle(Theme.muted)
            }
        }
        .task(id: source.key) {
            failed = false
            let loaded: GIFAnimation?
            switch source {
            case .file(let path):
                loaded = await GIFCache.shared.animation(forRelativePath: path)
            case .data(_, let data):
                loaded = await Task.detached(priority: .userInitiated) { GIFAnimation(data: data) }.value
            }
            animation = loaded
            failed = loaded == nil
        }
    }
}

private struct GIFLayerView: UIViewRepresentable {
    let animation: GIFAnimation?
    let fill: Bool

    func makeUIView(context: Context) -> GIFPlayerUIView {
        let view = GIFPlayerUIView()
        view.clipsToBounds = true
        return view
    }

    func updateUIView(_ view: GIFPlayerUIView, context: Context) {
        view.layer.contentsGravity = fill ? .resizeAspectFill : .resizeAspect
        if view.animation !== animation {
            view.animation = animation
        }
    }
}

/// Draws GIF frames into its layer on a display link. Stops when off screen.
final class GIFPlayerUIView: UIView {
    var animation: GIFAnimation? {
        didSet {
            startTime = CACurrentMediaTime()
            lastIndex = -1
            layer.contents = animation?.frames.first
            updateDisplayLink()
        }
    }

    private var displayLink: CADisplayLink?
    private var startTime: CFTimeInterval = 0
    private var lastIndex = -1

    override func didMoveToWindow() {
        super.didMoveToWindow()
        updateDisplayLink()
    }

    private func updateDisplayLink() {
        displayLink?.invalidate()
        displayLink = nil
        guard window != nil, let animation, animation.isAnimated else { return }
        let link = CADisplayLink(target: self, selector: #selector(step))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 10, maximum: 30, preferred: 30)
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    @objc private func step(_ link: CADisplayLink) {
        guard let animation else { return }
        let index = animation.frameIndex(at: link.timestamp - startTime)
        guard index != lastIndex else { return }
        lastIndex = index
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.contents = animation.frames[index]
        CATransaction.commit()
    }
}

/// Any animation the app can show: a saved file (GIF or video), GIF data, or a video file not yet saved.
enum AnimationSource: Equatable {
    case file(String)
    case gifData(token: UUID, data: Data)
    case videoURL(URL)

    static func == (lhs: AnimationSource, rhs: AnimationSource) -> Bool {
        switch (lhs, rhs) {
        case (.file(let a), .file(let b)): return a == b
        case (.gifData(let a, _), .gifData(let b, _)): return a == b
        case (.videoURL(let a), .videoURL(let b)): return a == b
        default: return false
        }
    }
}

/// Plays a memory's animation, picking the GIF or video player as needed.
struct AnimationView: View {
    let source: AnimationSource
    var fill = false

    var body: some View {
        switch source {
        case .file(let path):
            if MediaStore.isVideo(path) {
                LoopingVideoView(url: MediaStore.url(for: path), fill: fill)
            } else {
                GIFPlayerView(source: .file(path), fill: fill)
            }
        case .gifData(let token, let data):
            GIFPlayerView(source: .data(token: token, data: data), fill: fill)
        case .videoURL(let url):
            LoopingVideoView(url: url, fill: fill)
        }
    }
}

/// Silent, endlessly looping video.
struct LoopingVideoView: UIViewRepresentable {
    let url: URL
    var fill = false

    func makeUIView(context: Context) -> LoopingPlayerUIView {
        LoopingPlayerUIView()
    }

    func updateUIView(_ view: LoopingPlayerUIView, context: Context) {
        view.playerLayer.videoGravity = fill ? .resizeAspectFill : .resizeAspect
        view.url = url
    }

    static func dismantleUIView(_ view: LoopingPlayerUIView, coordinator: ()) {
        view.stop()
    }
}

final class LoopingPlayerUIView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }

    private let player = AVQueuePlayer()
    private var looper: AVPlayerLooper?

    var url: URL? {
        didSet {
            guard url != oldValue else { return }
            configure()
        }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        player.isMuted = true
        player.preventsDisplaySleepDuringVideoPlayback = false
        playerLayer.player = player
        playerLayer.videoGravity = .resizeAspect
        clipsToBounds = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    private func configure() {
        looper?.disableLooping()
        looper = nil
        player.removeAllItems()
        guard let url else { return }
        looper = AVPlayerLooper(player: player, templateItem: AVPlayerItem(url: url))
        if window != nil { player.play() }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil { player.pause() } else { player.play() }
    }

    func stop() {
        player.pause()
        looper?.disableLooping()
        looper = nil
        player.removeAllItems()
    }
}

/// Small "comes alive" marker shown on thumbnails.
struct LiveBadge: View {
    var body: some View {
        Image(systemName: "sparkles")
            .font(.system(size: 11, weight: .bold))
            .foregroundStyle(.white)
            .padding(7)
            .background(.black.opacity(0.35), in: Circle())
            .background(.ultraThinMaterial, in: Circle())
    }
}

/// UIKit camera for photographing a print directly.
struct CameraPicker: UIViewControllerRepresentable {
    let onPick: (UIImage) -> Void
    @Environment(\.dismiss) private var dismiss

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let parent: CameraPicker

        init(_ parent: CameraPicker) { self.parent = parent }

        func imagePickerController(_ picker: UIImagePickerController,
                                   didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let image = info[.originalImage] as? UIImage {
                parent.onPick(image)
            }
            parent.dismiss()
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            parent.dismiss()
        }
    }
}

/// Full-screen photo with pinch to zoom and double-tap.
struct FullScreenPhotoView: View {
    let relativePath: String
    @Environment(\.dismiss) private var dismiss
    @State private var image: UIImage?
    @State private var scale: CGFloat = 1
    @State private var baseScale: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var baseOffset: CGSize = .zero

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color.black.ignoresSafeArea()

            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .scaleEffect(scale)
                    .offset(offset)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .gesture(zoom.simultaneously(with: pan))
                    .onTapGesture(count: 2) {
                        withAnimation(.spring(duration: 0.35)) {
                            if scale > 1 {
                                reset()
                            } else {
                                scale = 2.5
                                baseScale = 2.5
                            }
                        }
                    }
            } else {
                ProgressView().tint(.white)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 42, height: 42)
                    .background(.ultraThinMaterial, in: Circle())
            }
            .padding(20)
            .accessibilityLabel("Close")
        }
        .statusBarHidden()
        .task { image = await ImageCache.shared.image(relativePath) }
    }

    private var zoom: some Gesture {
        MagnifyGesture()
            .onChanged { value in
                scale = min(5, max(1, baseScale * value.magnification))
            }
            .onEnded { _ in
                baseScale = scale
                if scale <= 1.01 { withAnimation(.spring(duration: 0.3)) { reset() } }
            }
    }

    private var pan: some Gesture {
        DragGesture()
            .onChanged { value in
                guard scale > 1 else { return }
                offset = CGSize(width: baseOffset.width + value.translation.width,
                                height: baseOffset.height + value.translation.height)
            }
            .onEnded { _ in baseOffset = offset }
    }

    private func reset() {
        scale = 1
        baseScale = 1
        offset = .zero
        baseOffset = .zero
    }
}
