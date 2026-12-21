import SwiftUI
import SwiftData
import PhotosUI
import UniformTypeIdentifiers

/// Edit title, date, notes, print size and placement, or replace the GIF.
struct EditMemoryView: View {
    let memory: Memory

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss

    @State private var title = ""
    @State private var notes = ""
    @State private var hasDate = false
    @State private var captureDate = Date()
    @State private var widthCM = 15.2
    @State private var fit: OverlayFit = .fit
    @State private var newGIF: Data?
    @State private var newGIFToken = UUID()
    @State private var newGIFAspect = 1.5
    @State private var gifItem: PhotosPickerItem?
    @State private var showImporter = false
    @State private var errorMessage: String?
    @State private var loaded = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    CardSection(title: "Details", systemImage: "text.book.closed") {
                        TextField("Title", text: $title)
                            .font(.display(20))
                        Divider()
                        CaptureDateEditor(hasDate: $hasDate, date: $captureDate, sourceCaption: nil)
                        Divider()
                        TextField("Notes", text: $notes, axis: .vertical)
                            .lineLimit(2...5)
                    }

                    CardSection(title: "Animation", systemImage: "sparkles") {
                        Group {
                            if let newGIF {
                                GIFPlayerView(source: .data(token: newGIFToken, data: newGIF))
                                    .aspectRatio(newGIFAspect, contentMode: .fit)
                            } else {
                                GIFPlayerView(source: .file(memory.gifFilePath))
                                    .aspectRatio(memory.gifAspect, contentMode: .fit)
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))

                        HStack(spacing: 8) {
                            PhotosPicker(selection: $gifItem, matching: .images, photoLibrary: .shared()) {
                                Label("Replace from Photos", systemImage: "photo.on.rectangle")
                            }
                            .buttonStyle(SecondaryButtonStyle())
                            Button {
                                showImporter = true
                            } label: { Label("Files", systemImage: "folder") }
                                .buttonStyle(SecondaryButtonStyle())
                        }
                        OverlayFitPicker(fit: $fit)
                    }

                    CardSection(title: "Printed size", systemImage: "ruler") {
                        PrintSizeEditor(widthCM: $widthCM, photoAspect: memory.photoAspect)
                    }
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 12)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Theme.paper.ignoresSafeArea())
            .navigationTitle("Edit Memory")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save)
                        .fontWeight(.semibold)
                        .disabled(widthCM < 3)
                }
            }
            .onAppear(perform: load)
            .onChange(of: gifItem) { _, item in
                guard let item else { return }
                Task {
                    if let transfer = try? await item.loadTransferable(type: GIFTransfer.self) {
                        accept(transfer.data)
                    } else {
                        errorMessage = "That item isn't a GIF. Pick an animated GIF."
                    }
                }
            }
            .fileImporter(isPresented: $showImporter, allowedContentTypes: [.gif]) { result in
                switch result {
                case .failure(let error):
                    errorMessage = error.localizedDescription
                case .success(let url):
                    let scoped = url.startAccessingSecurityScopedResource()
                    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                    if let data = try? Data(contentsOf: url) {
                        accept(data)
                    } else {
                        errorMessage = MediaStore.StoreError.unreadable.localizedDescription
                    }
                }
            }
            .alert("Something went wrong", isPresented: Binding(get: { errorMessage != nil },
                                                                set: { if !$0 { errorMessage = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(errorMessage ?? "")
            }
        }
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        title = memory.title
        notes = memory.notes
        hasDate = memory.captureDate != nil
        captureDate = memory.captureDate ?? Date()
        widthCM = (memory.physicalWidthCM * 10).rounded() / 10
        fit = memory.overlayFit
    }

    private func accept(_ data: Data) {
        guard let info = MediaStore.gifInfo(data) else {
            errorMessage = "That file isn't a GIF. Pick an animated GIF."
            return
        }
        newGIF = data
        newGIFAspect = info.aspect
        newGIFToken = UUID()
    }

    private func save() {
        do {
            if let newGIF {
                let result = try MediaStore.replaceGIF(id: memory.id, oldPath: memory.gifFilePath, data: newGIF)
                memory.gifFilePath = result.path
                memory.gifAspect = result.aspect
            }
            memory.title = title
            memory.notes = notes
            memory.captureDate = hasDate ? captureDate : nil
            memory.physicalWidth = widthCM / 100
            memory.overlayFit = fit
            try context.save()
            dismiss()
        } catch {
            errorMessage = "Changes couldn't be saved. \(error.localizedDescription)"
        }
    }
}
