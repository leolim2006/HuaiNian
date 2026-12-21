import SwiftUI
import SwiftData
import ARKit

/// Full-screen AR camera. Point at a printed memory and its GIF plays on top of it.
struct ARScanScreen: View {
    /// When set, only this memory is scanned (fastest recognition).
    let focusID: UUID?

    @Environment(\.dismiss) private var dismiss
    @Query(sort: \Memory.dateAdded, order: .reverse) private var memories: [Memory]
    @StateObject private var model = ScannerModel()
    @State private var addRequest: AddRequest?

    struct AddRequest: Identifiable {
        let id = UUID()
        let image: UIImage?
    }

    private var snapshots: [MemorySnapshot] { memories.map(MemorySnapshot.init) }

    private var signature: String {
        memories.map { "\($0.id)\($0.physicalWidth)\($0.gifFilePath)\($0.overlayFitRaw)\($0.title)" }.joined(separator: "|")
    }

    private var focusTitle: String? {
        guard let focusID else { return nil }
        return memories.first { $0.id == focusID }?.displayTitle
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            if let blocker = model.blocker {
                BlockerView(blocker: blocker, onClose: { dismiss() })
            } else {
                ARSceneContainer(engine: model.engine)
                    .ignoresSafeArea()
                overlay
            }
        }
        .statusBarHidden()
        .preferredColorScheme(.dark)
        .task {
            await model.start(snapshots: snapshots, focus: focusID)
        }
        .onChange(of: signature) { _, _ in
            model.update(snapshots: snapshots, focus: focusID)
        }
        .onDisappear { model.stop() }
        .sheet(item: $addRequest, onDismiss: { model.resume() }) { request in
            AddMemoryView(prefillPhoto: request.image)
        }
    }

    // MARK: Overlay

    private var overlay: some View {
        VStack(spacing: 0) {
            topBar
            Spacer()
            centre
            Spacer()
            bottom
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
    }

    private var topBar: some View {
        HStack {
            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 17, weight: .semibold))
                    .frame(width: 44, height: 44)
                    .background(.ultraThinMaterial, in: Circle())
            }
            .accessibilityLabel("Back to home")

            Spacer()

            if let focusTitle {
                Label(focusTitle, systemImage: "scope")
                    .font(.footnote.weight(.semibold))
                    .lineLimit(1)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(.ultraThinMaterial, in: Capsule())
            }
        }
        .foregroundStyle(.white)
    }

    @ViewBuilder
    private var centre: some View {
        switch model.status {
        case .preparing:
            StatusPill(icon: "camera.aperture", text: "Getting the camera ready…", showsProgress: true)
        case .searching:
            if !model.unknownVisible {
                ScanFrame(text: model.hasMemories ? "Point at a printed memory" : "No memories to look for yet")
            }
        case .loading(let title):
            VStack(spacing: 12) {
                FoundBadge(title: title)
                StatusPill(icon: "sparkles", text: "Bringing it to life…", showsProgress: true)
            }
        case .found(let title):
            FoundBadge(title: title)
                .frame(maxHeight: .infinity, alignment: .top)
                .padding(.top, 8)
        case .lost:
            StatusPill(icon: "hand.raised", text: "Keep the photo in view", showsProgress: false)
        case .interrupted:
            StatusPill(icon: "pause.circle", text: "Camera paused", showsProgress: false)
        }
    }

    @ViewBuilder
    private var bottom: some View {
        VStack(spacing: 12) {
            if let notice = model.notice {
                Text(notice)
                    .font(.footnote)
                    .multilineTextAlignment(.center)
                    .padding(12)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            if model.unknownVisible {
                UnknownPhotoCard(image: model.unknownImage,
                                 onUseThis: { openAdd(with: model.unknownImage) },
                                 onPickInstead: { openAdd(with: nil) },
                                 onDismiss: { model.dismissUnknown() })
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            } else if !model.hasMemories && model.status == .searching {
                EmptyScanCard(onAdd: { openAdd(with: nil) })
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .foregroundStyle(.white)
    }

    private func openAdd(with image: UIImage?) {
        model.pause()
        addRequest = AddRequest(image: image)
    }
}

// MARK: - ARSCNView bridge

struct ARSceneContainer: UIViewRepresentable {
    let engine: ScannerEngine

    func makeUIView(context: Context) -> ARSCNView {
        let view = ARSCNView(frame: .zero)
        engine.attach(view)
        return view
    }

    func updateUIView(_ uiView: ARSCNView, context: Context) {}

    static func dismantleUIView(_ uiView: ARSCNView, coordinator: ()) {
        uiView.session.pause()
    }
}

// MARK: - Overlay pieces

private struct ScanFrame: View {
    let text: String
    @State private var animate = false

    var body: some View {
        VStack(spacing: 22) {
            ZStack {
                CornerBrackets()
                    .stroke(.white.opacity(0.9), style: StrokeStyle(lineWidth: 4, lineCap: .round))
                    .frame(width: 260, height: 190)
                    .scaleEffect(animate ? 1.03 : 0.97)

                Rectangle()
                    .fill(LinearGradient(colors: [.clear, Theme.accent.opacity(0.75), .clear],
                                         startPoint: .leading, endPoint: .trailing))
                    .frame(width: 230, height: 2)
                    .offset(y: animate ? 80 : -80)
                    .blur(radius: 0.5)
            }
            Text(text)
                .font(.headline)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(.ultraThinMaterial, in: Capsule())
        }
        .foregroundStyle(.white)
        .onAppear {
            withAnimation(.easeInOut(duration: 1.6).repeatForever(autoreverses: true)) { animate = true }
        }
    }
}

private struct CornerBrackets: Shape {
    func path(in rect: CGRect) -> Path {
        let length: CGFloat = 34
        var path = Path()
        // top left
        path.move(to: CGPoint(x: rect.minX, y: rect.minY + length))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.minX + length, y: rect.minY))
        // top right
        path.move(to: CGPoint(x: rect.maxX - length, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + length))
        // bottom right
        path.move(to: CGPoint(x: rect.maxX, y: rect.maxY - length))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.maxX - length, y: rect.maxY))
        // bottom left
        path.move(to: CGPoint(x: rect.minX + length, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY - length))
        return path
    }
}

private struct StatusPill: View {
    let icon: String
    let text: String
    let showsProgress: Bool

    var body: some View {
        HStack(spacing: 10) {
            if showsProgress {
                ProgressView().tint(.white)
            } else {
                Image(systemName: icon)
            }
            Text(text).font(.subheadline.weight(.semibold))
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .background(.ultraThinMaterial, in: Capsule())
    }
}

private struct FoundBadge: View {
    let title: String
    @State private var shine = false

    var body: some View {
        VStack(spacing: 4) {
            Label("Memory Found", systemImage: "sparkles")
                .font(.caption.weight(.bold))
                .textCase(.uppercase)
                .tracking(1.2)
                .foregroundStyle(Theme.accentLight)
            Text(title)
                .font(.display(20))
                .lineLimit(1)
                .foregroundStyle(.white)
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 12)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(Theme.accentLight.opacity(shine ? 0.9 : 0.2), lineWidth: 1.5)
        )
        .scaleEffect(shine ? 1 : 0.9)
        .onAppear {
            withAnimation(.spring(duration: 0.5, bounce: 0.4)) { shine = true }
        }
    }
}

private struct UnknownPhotoCard: View {
    let image: UIImage?
    let onUseThis: () -> Void
    let onPickInstead: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 14) {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 64, height: 64)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("This memory hasn't been added yet")
                        .font(.headline)
                    Text("Save this photo with a GIF and it will come alive next time you scan it.")
                        .font(.footnote)
                        .foregroundStyle(.white.opacity(0.75))
                }
                Spacer(minLength: 0)
                Button(action: onDismiss) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.title3)
                        .foregroundStyle(.white.opacity(0.6))
                }
                .accessibilityLabel("Dismiss")
            }
            HStack(spacing: 10) {
                if image != nil {
                    Button(action: onUseThis) {
                        Label("Use this photo", systemImage: "camera.viewfinder")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(PrimaryButtonStyle(compact: true))
                }
                Button(action: onPickInstead) {
                    Label("Choose photo", systemImage: "photo.on.rectangle")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(GlassButtonStyle())
            }
        }
        .padding(18)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }
}

private struct EmptyScanCard: View {
    let onAdd: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            Text("Add a memory first, then scan its printed photo.")
                .font(.subheadline)
                .multilineTextAlignment(.center)
            Button(action: onAdd) {
                Label("Add a memory", systemImage: "plus")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(PrimaryButtonStyle(compact: true))
        }
        .padding(18)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }
}

private struct BlockerView: View {
    let blocker: ScannerModel.Blocker
    let onClose: () -> Void

    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: blocker == .unsupported ? "arkit" : "camera.badge.ellipsis")
                .font(.system(size: 48))
                .foregroundStyle(Theme.accentLight)
            Text(blocker == .unsupported ? "AR isn't available on this device" : "Camera access is off")
                .font(.display(24))
            Text(blocker == .unsupported
                 ? "Scanning memories needs ARKit image tracking, which this device doesn't support. Your gallery still works."
                 : "HuaiNian needs the camera to recognise your printed photos. You can turn it on in Settings.")
                .font(.callout)
                .multilineTextAlignment(.center)
                .foregroundStyle(.white.opacity(0.75))
            if blocker == .cameraDenied {
                Button {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        UIApplication.shared.open(url)
                    }
                } label: {
                    Text("Open Settings").frame(maxWidth: .infinity)
                }
                .buttonStyle(PrimaryButtonStyle())
            }
            Button("Back", action: onClose)
                .buttonStyle(GlassButtonStyle())
        }
        .foregroundStyle(.white)
        .padding(32)
    }
}
