import SwiftUI
import SwiftData

/// One memory, laid out like a page in a photo album.
struct MemoryDetailView: View {
    let memory: Memory

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var showScanner = false
    @State private var showEdit = false
    @State private var confirmDelete = false
    @State private var showFullPhoto = false
    @State private var isDeleting = false

    var body: some View {
        ScrollView {
            if !isDeleting {
                content
            }
        }
        .background(Theme.paper.ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button { showEdit = true } label: { Label("Edit", systemImage: "pencil") }
                    ShareLink(item: MediaStore.url(for: memory.originalImagePath)) {
                        Label("Share photo for printing", systemImage: "printer")
                    }
                    Button(role: .destructive) { confirmDelete = true } label: {
                        Label("Delete", systemImage: "trash")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }
        }
        .fullScreenCover(isPresented: $showScanner) {
            ARScanScreen(focusID: memory.id)
        }
        .fullScreenCover(isPresented: $showFullPhoto) {
            FullScreenPhotoView(relativePath: memory.originalImagePath)
        }
        .sheet(isPresented: $showEdit) {
            EditMemoryView(memory: memory)
        }
        .confirmationDialog("Delete this memory?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete Memory", role: .destructive, action: delete)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The photo and its animation will be removed from HuaiNian. This can't be undone.")
        }
    }

    private var content: some View {
        VStack(spacing: 26) {
            // Polaroid-style print
            Button {
                showFullPhoto = true
            } label: {
                VStack(spacing: 14) {
                    ThumbnailView(relativePath: memory.originalImagePath, maxPixel: 1600)
                        .aspectRatio(memory.photoAspect, contentMode: .fit)
                    Text(memory.displayTitle)
                        .font(.display(17, weight: .regular))
                        .italic()
                        .foregroundStyle(Color(white: 0.25))
                        .lineLimit(1)
                        .padding(.bottom, 4)
                }
                .padding(12)
                .background(Color(white: 0.99))
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                .shadow(color: .black.opacity(0.18), radius: 18, y: 10)
                .rotationEffect(.degrees(-1.2))
            }
            .buttonStyle(PressableStyle())
            .accessibilityLabel("View photo full screen")
            .padding(.top, 8)

            VStack(spacing: 6) {
                Text(memory.displayTitle)
                    .font(.display(30))
                    .multilineTextAlignment(.center)
                    .foregroundStyle(Theme.ink)
                Label(memory.dateText, systemImage: memory.captureDate == nil ? "calendar.badge.exclamationmark" : "calendar")
                    .font(.subheadline)
                    .foregroundStyle(Theme.muted)
            }

            Button {
                showScanner = true
            } label: {
                Label("Scan this memory", systemImage: "viewfinder")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(PrimaryButtonStyle())

            VStack(alignment: .leading, spacing: 12) {
                Label("Comes alive as", systemImage: "sparkles")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.muted)
                GIFPlayerView(source: .file(memory.gifFilePath))
                    .aspectRatio(memory.gifAspect, contentMode: .fit)
                    .frame(maxWidth: .infinity)
                    .background(Theme.placeholder)
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .shadow(color: .black.opacity(0.08), radius: 10, y: 4)
            }

            if !memory.notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text(memory.notes)
                    .font(.display(17, weight: .regular))
                    .foregroundStyle(Theme.ink)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(18)
                    .background(Theme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            }

            VStack(spacing: 4) {
                Text("Printed \(memory.physicalWidthCM, specifier: "%.1f") cm wide · \(memory.overlayFit.label) placement")
                Text("Added \(memory.dateAdded.formatted(date: .abbreviated, time: .omitted))")
            }
            .font(.caption)
            .foregroundStyle(Theme.muted)

            HStack(spacing: 12) {
                Button { showEdit = true } label: {
                    Label("Edit", systemImage: "pencil").frame(maxWidth: .infinity)
                }
                .buttonStyle(SecondaryButtonStyle())
                Button { confirmDelete = true } label: {
                    Label("Delete", systemImage: "trash").frame(maxWidth: .infinity)
                }
                .buttonStyle(SecondaryButtonStyle(tint: .red))
            }
        }
        .padding(.horizontal, 22)
        .padding(.bottom, 32)
    }

    private func delete() {
        let id = memory.id
        isDeleting = true
        dismiss()
        // Delete after the page has gone so nothing reads the removed record.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            context.delete(memory)
            try? context.save()
            MediaStore.deleteFiles(id: id)
            ImageCache.shared.removeAll()
        }
    }
}
