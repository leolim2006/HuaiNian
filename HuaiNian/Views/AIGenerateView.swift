import SwiftUI

/// Sends a photo to the laptop's AI server and brings back a moving clip.
struct AIGenerateView: View {
    let photo: UIImage
    let onUse: (PendingAnimation) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var prompt = ""
    @State private var seconds: Double = 4
    @State private var phase: Phase = .idle
    @State private var health: AIHealth?
    @State private var showStudio = false
    @State private var client: AIClient?
    @State private var markFaces = false
    @State private var marks: [FaceMark] = []
    @State private var markSize: Double = 0.16

    /// A face the user tapped: centre and size as fractions of the photo width/height.
    struct FaceMark: Identifiable {
        let id = UUID()
        var x: Double
        var y: Double
    }

    private var photoAspect: Double {
        photo.size.height > 0 ? Double(photo.size.width / photo.size.height) : 1
    }

    /// Boxes sent to the server: [x, y, w, h] in fractions of the photo.
    private var faceBoxes: [[Double]] {
        guard markFaces else { return [] }
        let w = markSize
        let h = markSize * photoAspect
        return marks.map { [max(0, $0.x - w / 2), max(0, $0.y - h / 2), w, h] }
    }

    enum Phase: Equatable {
        case idle
        case sending
        case waiting(jobID: String, progress: Double, message: String, position: Int)
        case downloading
        case done(URL, aspect: Double)
        case failed(String)
    }

    private let ideas = [
        "Laughing together",
        "Sweet, shy smile",
        "Wink",
        "Talking and singing",
        "Surprised, wow",
        "Shaking head no"
    ]

    private var isBusy: Bool {
        switch phase {
        case .sending, .waiting, .downloading: return true
        default: return false
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    preview
                    if case .done = phase {
                        resultActions
                    } else {
                        promptCard
                        facesCard
                        progressCard
                        generateButton
                    }
                }
                .padding(18)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Theme.paper.ignoresSafeArea())
            .navigationTitle("Create with AI")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(isBusy ? "Close" : "Cancel") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showStudio = true } label: { Image(systemName: "gearshape") }
                        .accessibilityLabel("AI Studio settings")
                }
            }
            .sheet(isPresented: $showStudio, onDismiss: { Task { await connect() } }) {
                AIStudioView()
            }
            .task { await connect() }
            .onChange(of: isBusy) { _, busy in
                UIApplication.shared.isIdleTimerDisabled = busy
            }
            .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
            .interactiveDismissDisabled(isBusy)
        }
    }

    // MARK: Pieces

    private var preview: some View {
        Group {
            if case .done(let url, let aspect) = phase {
                LoopingVideoView(url: url)
                    .aspectRatio(aspect, contentMode: .fit)
            } else if markFaces && !isBusy {
                markablePhoto
            } else {
                Image(uiImage: photo)
                    .resizable()
                    .scaledToFit()
                    .overlay {
                        if isBusy {
                            ZStack {
                                Color.black.opacity(0.25)
                                Image(systemName: "sparkles")
                                    .font(.system(size: 40))
                                    .foregroundStyle(.white)
                                    .symbolEffect(.pulse)
                            }
                        }
                    }
            }
        }
        .frame(maxWidth: .infinity)
        .frame(maxHeight: 320)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .shadow(color: .black.opacity(0.12), radius: 10, y: 5)
    }

    /// Tap to add a face, tap a circle to remove it.
    private var markablePhoto: some View {
        Color.clear
            .aspectRatio(photoAspect, contentMode: .fit)
            .overlay {
                Image(uiImage: photo).resizable().scaledToFill()
            }
            .overlay {
                GeometryReader { geo in
                    ZStack {
                        ForEach(marks) { mark in
                            Circle()
                                .stroke(Theme.accentLight, lineWidth: 3)
                                .background(Circle().fill(Theme.accent.opacity(0.18)))
                                .frame(width: geo.size.width * markSize, height: geo.size.width * markSize)
                                .position(x: geo.size.width * mark.x, y: geo.size.height * mark.y)
                                .onTapGesture { marks.removeAll { $0.id == mark.id } }
                        }
                    }
                    .frame(width: geo.size.width, height: geo.size.height)
                    .contentShape(Rectangle())
                    .gesture(SpatialTapGesture().onEnded { value in
                        guard marks.count < 8 else { return }
                        marks.append(FaceMark(x: value.location.x / geo.size.width,
                                              y: value.location.y / geo.size.height))
                    })
                }
            }
            .clipped()
    }

    private var facesCard: some View {
        CardSection(title: "Faces", systemImage: "face.smiling") {
            Toggle("Mark the faces myself", isOn: $markFaces.animation())
                .disabled(isBusy)
            Text(markFaces
                 ? "Tap the middle of each face in the picture above. Tap a circle to remove it. Use this for drawings and cartoons."
                 : "Faces in real photos are found automatically. For drawings or cartoons, turn this on and tap each face.")
                .font(.footnote)
                .foregroundStyle(Theme.muted)
            if markFaces {
                HStack {
                    Image(systemName: "circle").font(.caption)
                    Slider(value: $markSize, in: 0.05...0.4)
                    Image(systemName: "circle").font(.title3)
                }
                .foregroundStyle(Theme.muted)
                Text(marks.isEmpty ? "No faces marked yet" : "\(marks.count) face\(marks.count == 1 ? "" : "s") marked")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(marks.isEmpty ? .orange : Theme.ink)
            }
        }
    }

    private var promptCard: some View {
        CardSection(title: "What should happen?", systemImage: "text.bubble") {
            TextField("e.g. laughing together", text: $prompt, axis: .vertical)
                .lineLimit(2...4)
                .disabled(isBusy)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(ideas, id: \.self) { idea in
                        Button(idea) { prompt = idea }
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(Theme.placeholder, in: Capsule())
                            .foregroundStyle(Theme.ink)
                            .buttonStyle(.plain)
                    }
                }
            }
            .disabled(isBusy)
            Picker("Length", selection: $seconds) {
                Text("3 s").tag(3.0)
                Text("4 s").tag(4.0)
                Text("5 s").tag(5.0)
                Text("6 s").tag(6.0)
            }
            .pickerStyle(.segmented)
            .disabled(isBusy)
            if let health, !health.isAI {
                Text("Your laptop has no NVIDIA graphics card, so this makes a gentle zoom instead of AI motion.")
                    .font(.footnote)
                    .foregroundStyle(.orange)
            }
        }
    }

    @ViewBuilder
    private var progressCard: some View {
        switch phase {
        case .sending:
            StatusRow(text: "Sending the photo to your laptop…", progress: nil)
        case .waiting(_, let progress, let message, let position):
            StatusRow(text: position > 0 ? "\(position) ahead in line · \(message)" : message, progress: progress)
        case .downloading:
            StatusRow(text: "Bringing the clip back…", progress: 1)
        case .failed(let message):
            Label(message, systemImage: "exclamationmark.triangle.fill")
                .font(.footnote)
                .foregroundStyle(.red)
                .frame(maxWidth: .infinity, alignment: .leading)
        default:
            if client == nil && AIServerConfig.saved == nil {
                Button { showStudio = true } label: {
                    Label("Pair with your laptop first", systemImage: "link.badge.plus").frame(maxWidth: .infinity)
                }
                .buttonStyle(SecondaryButtonStyle())
            }
        }
    }

    private var generateButton: some View {
        Button {
            Task { await generate() }
        } label: {
            Label(isBusy ? "Working… keep the app open" : "Bring it to life", systemImage: "wand.and.stars")
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(PrimaryButtonStyle())
        .disabled(isBusy || AIServerConfig.saved == nil)
        .opacity(isBusy || AIServerConfig.saved == nil ? 0.6 : 1)
    }

    private var resultActions: some View {
        VStack(spacing: 12) {
            Text("Happy with it?")
                .font(.display(22))
                .foregroundStyle(Theme.ink)
            Button {
                if case .done(let url, let aspect) = phase {
                    onUse(PendingAnimation(kind: .video(url), aspect: aspect, frameCount: nil))
                    dismiss()
                }
            } label: {
                Label("Use this animation", systemImage: "checkmark").frame(maxWidth: .infinity)
            }
            .buttonStyle(PrimaryButtonStyle())
            Button {
                phase = .idle
            } label: {
                Label("Try again", systemImage: "arrow.clockwise").frame(maxWidth: .infinity)
            }
            .buttonStyle(SecondaryButtonStyle())
        }
    }

    // MARK: Work

    private func connect() async {
        guard let config = AIServerConfig.saved else {
            client = nil
            return
        }
        let newClient = AIClient(config: config)
        client = newClient
        health = try? await newClient.connect()
    }

    private func generate() async {
        guard let client = client ?? (try? AIClient.paired()) else {
            showStudio = true
            return
        }
        self.client = client
        phase = .sending
        do {
            var job = try await client.submit(photo: photo, prompt: prompt, seconds: seconds, faces: faceBoxes)
            while !job.isFinished {
                phase = .waiting(jobID: job.id, progress: job.progress, message: job.message, position: job.position)
                try await Task.sleep(for: .seconds(2))
                job = try await client.job(job.id)
            }
            guard job.status == "done" else {
                phase = .failed(job.message)
                return
            }
            phase = .downloading
            let url = try await client.downloadVideo(job.id)
            let aspect = job.height > 0 ? Double(job.width) / Double(job.height) : Double(photo.size.width / max(photo.size.height, 1))
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            withAnimation(.spring(duration: 0.4)) { phase = .done(url, aspect: aspect) }
        } catch is CancellationError {
            phase = .idle
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }
}

private struct StatusRow: View {
    let text: String
    let progress: Double?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let progress {
                ProgressView(value: progress)
                    .tint(Theme.accent)
            } else {
                ProgressView()
            }
            Text(text)
                .font(.footnote)
                .foregroundStyle(Theme.muted)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}
