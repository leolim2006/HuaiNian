import SwiftUI
import SwiftData

struct HomeView: View {
    let onScan: () -> Void
    let onAdd: () -> Void

    @Environment(\.modelContext) private var context
    @Query(sort: \Memory.dateAdded, order: .reverse) private var memories: [Memory]
    @State private var sampleError: String?
    @State private var showStudio = false

    private var greeting: String {
        switch Calendar.current.component(.hour, from: .now) {
        case 5..<12: return "Good morning"
        case 12..<18: return "Good afternoon"
        default: return "Good evening"
        }
    }

    private var hasSample: Bool {
        memories.contains { $0.title == "Happy Birthday Mummy" && $0.physicalWidth == SampleSeeder.sampleWidthMetres }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    header
                    scanHero
                    if memories.isEmpty {
                        emptyState
                    } else {
                        recent
                    }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 32)
            }
            .background(Theme.paper.ignoresSafeArea())
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { showStudio = true } label: {
                        Label("AI Studio", systemImage: "wand.and.stars")
                            .labelStyle(.titleAndIcon)
                            .font(.subheadline.weight(.semibold))
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button(action: onAdd) {
                        Image(systemName: "plus")
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 36, height: 36)
                            .background(Theme.heroGradient, in: Circle())
                    }
                    .accessibilityLabel("Add memory")
                }
            }
            .sheet(isPresented: $showStudio) { AIStudioView() }
            .navigationDestination(for: Memory.self) { memory in
                MemoryDetailView(memory: memory)
            }
            .alert("Sample unavailable", isPresented: Binding(get: { sampleError != nil },
                                                             set: { if !$0 { sampleError = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(sampleError ?? "")
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(greeting.uppercased())
                .font(.caption.weight(.bold))
                .tracking(1.5)
                .foregroundStyle(Theme.accent)
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text("HuaiNian")
                    .font(.display(40, weight: .bold))
                    .foregroundStyle(Theme.ink)
                Text("怀念")
                    .font(.display(24, weight: .regular))
                    .foregroundStyle(Theme.accent)
            }
            Text(memories.isEmpty
                 ? "Every photograph keeps a moment."
                 : "\(memories.count) \(memories.count == 1 ? "memory" : "memories") waiting to come alive.")
                .font(.callout)
                .foregroundStyle(Theme.muted)
        }
        .padding(.top, 4)
    }

    private var scanHero: some View {
        Button(action: onScan) {
            ZStack(alignment: .bottomLeading) {
                RoundedRectangle(cornerRadius: 28, style: .continuous)
                    .fill(Theme.heroGradient)

                // Decorative stacked prints
                ZStack {
                    RoundedRectangle(cornerRadius: 8).fill(.white.opacity(0.18))
                        .frame(width: 92, height: 72).rotationEffect(.degrees(-12)).offset(x: -10, y: 6)
                    RoundedRectangle(cornerRadius: 8).fill(.white.opacity(0.28))
                        .frame(width: 92, height: 72).rotationEffect(.degrees(8))
                    Image(systemName: "sparkles")
                        .font(.system(size: 30, weight: .semibold))
                        .foregroundStyle(.white)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                .padding(28)

                VStack(alignment: .leading, spacing: 8) {
                    Image(systemName: "viewfinder")
                        .font(.system(size: 30, weight: .semibold))
                    Text("Scan a photo")
                        .font(.display(28, weight: .bold))
                    Text("Point your camera at a printed memory and watch it move again.")
                        .font(.subheadline)
                        .opacity(0.85)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .foregroundStyle(.white)
                .padding(24)
            }
            .frame(height: 230)
            .shadow(color: Theme.accentDeep.opacity(0.35), radius: 20, y: 10)
        }
        .buttonStyle(PressableStyle())
        .accessibilityLabel("Scan a photo")
    }

    private var recent: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Recently added")
                .font(.display(22))
                .foregroundStyle(Theme.ink)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 16) {
                    ForEach(Array(memories.prefix(10))) { memory in
                        NavigationLink(value: memory) {
                            PolaroidCard(memory: memory)
                        }
                        .buttonStyle(PressableStyle())
                    }
                }
                .padding(.vertical, 12)
                .padding(.horizontal, 4)
            }
            .scrollClipDisabled()

            if !hasSample {
                Button(action: addSample) {
                    Label("Add the sample birthday memory", systemImage: "gift")
                }
                .buttonStyle(SecondaryButtonStyle())
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 16) {
            Image(systemName: "photo.stack")
                .font(.system(size: 40))
                .foregroundStyle(Theme.accent)
            Text("Your album is empty")
                .font(.display(22))
                .foregroundStyle(Theme.ink)
            Text("Add a photo, attach a GIF, then scan the print. Or start with the sample birthday drawing.")
                .font(.callout)
                .multilineTextAlignment(.center)
                .foregroundStyle(Theme.muted)
            Button(action: onAdd) {
                Label("Add a memory", systemImage: "plus").frame(maxWidth: .infinity)
            }
            .buttonStyle(PrimaryButtonStyle())
            Button(action: addSample) {
                Label("Try the sample memory", systemImage: "gift").frame(maxWidth: .infinity)
            }
            .buttonStyle(SecondaryButtonStyle())
        }
        .padding(24)
        .frame(maxWidth: .infinity)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    private func addSample() {
        do {
            try SampleSeeder.addSample(to: context)
        } catch {
            sampleError = error.localizedDescription
        }
    }
}

/// Small tilted print used on the home screen.
struct PolaroidCard: View {
    let memory: Memory

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ThumbnailView(relativePath: memory.thumbnailPath)
                .frame(width: 140, height: 140)
                .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                .overlay(alignment: .topTrailing) { LiveBadge().padding(6) }
            Text(memory.displayTitle)
                .font(.display(14))
                .foregroundStyle(Color(white: 0.2))
                .lineLimit(1)
            Text(memory.dateText)
                .font(.caption2)
                .foregroundStyle(Color(white: 0.45))
        }
        .padding(10)
        .frame(width: 160, alignment: .leading)
        .background(Color(white: 0.99), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        .shadow(color: .black.opacity(0.14), radius: 10, y: 6)
    }
}
