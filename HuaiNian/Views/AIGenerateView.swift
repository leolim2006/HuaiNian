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

    enum Phase: Equatable {
        case idle
        case sending
        case waiting(jobID: String, progress: Double, message: String, position: Int)
        case downloading
        case done(URL, aspect: Double)
        case failed(String)
    }

    private let ideas = [
        "Everyone smiles and waves",
        "Laughing together",
        "Gentle breeze, hair moving softly",
        "Candles flicker and confetti falls",
        "A slow, happy hug",
        "Eyes blink, warm smiles"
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

    private var promptCard: some View {
        CardSection(title: "What should happen?", systemImage: "text.bubble") {
            TextField("e.g. everyone smiles and waves", text: $prompt, axis: .vertical)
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
            var job = try await client.submit(photo: photo, prompt: prompt, seconds: seconds)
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
