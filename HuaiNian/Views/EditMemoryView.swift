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
    @State private var newAnimation: PendingAnimation?
    @State private var animationItem: PhotosPickerItem?
    @State private var showAI = false
    @State private var photoForAI: UIImage?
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
                            if let newAnimation {
                                AnimationView(source: newAnimation.source)
                                    .aspectRatio(newAnimation.aspect, contentMode: .fit)
                            } else {
                                AnimationView(source: .file(memory.gifFilePath))
                                    .aspectRatio(memory.gifAspect, contentMode: .fit)
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))

                        Button {
                            Task {
                                photoForAI = await ImageCache.shared.image(memory.originalImagePath)
                                showAI = photoForAI != nil
                            }
                        } label: {
                            Label("Create a new one with AI", systemImage: "wand.and.stars")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(PrimaryButtonStyle(compact: true))

                        HStack(spacing: 8) {
                            PhotosPicker(selection: $animationItem, matching: .any(of: [.images, .videos]), photoLibrary: .shared()) {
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
            .onChange(of: animationItem) { _, item in
                guard let item else { return }
                Task {
                    do {
                        newAnimation = try await AnimationLoader.load(from: item)
                    } catch {
                        errorMessage = error.localizedDescription
                    }
                }
            }
            .fileImporter(isPresented: $showImporter, allowedContentTypes: AnimationLoader.fileTypes) { result in
                switch result {
                case .failure(let error):
                    errorMessage = error.localizedDescription
                case .success(let url):
                    Task {
                        do {
                            newAnimation = try await AnimationLoader.load(fileURL: url)
                        } catch {
                            errorMessage = error.localizedDescription
                        }
                    }
                }
            }
            .sheet(isPresented: $showAI) {
                if let photoForAI {
                    AIGenerateView(photo: photoForAI) { generated in
                        newAnimation = generated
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

    private func save() {
        do {
            if let newAnimation {
                let result = try MediaStore.replaceAnimation(id: memory.id, oldPath: memory.gifFilePath,
                                                             animation: newAnimation.payload)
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
