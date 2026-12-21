import SwiftUI
import SwiftData
import PhotosUI
import UniformTypeIdentifiers

/// Register a photo, link a GIF to it, and save it as a memory.
struct AddMemoryView: View {
    var prefillPhoto: UIImage? = nil

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss

    // Photo
    @State private var photo: UIImage?
    @State private var photoItem: PhotosPickerItem?
    @State private var loadingPhoto = false
    @State private var showCamera = false

    // Animation (GIF or video)
    @State private var animation: PendingAnimation?
    @State private var animationItem: PhotosPickerItem?
    @State private var loadingAnimation = false
    @State private var showAI = false

    // Details
    @State private var title = ""
    @State private var notes = ""
    @State private var hasDate = false
    @State private var captureDate = Date()
    @State private var dateCaption: String?
    @State private var widthCM: Double = 15.2
    @State private var fit: OverlayFit = .fit
    @State private var quality: TrackingQuality?
    @State private var checkingQuality = false

    // Files app
    @State private var importTarget: ImportTarget = .photo
    @State private var showImporter = false

    @State private var errorMessage: String?
    @State private var saving = false

    enum ImportTarget { case photo, animation }

    private var photoAspect: Double {
        guard let photo, photo.size.height > 0 else { return 1.5 }
        return Double(photo.size.width / photo.size.height)
    }

    private var canSave: Bool { photo != nil && animation != nil && !saving && widthCM >= 3 }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    photoSection
                    gifSection
                    if photo != nil {
                        detailsSection
                        sizeSection
                    }
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 12)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Theme.paper.ignoresSafeArea())
            .navigationTitle("New Memory")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if saving {
                        ProgressView()
                    } else {
                        Button("Save", action: save)
                            .fontWeight(.semibold)
                            .disabled(!canSave)
                    }
                }
            }
            .onAppear {
                if photo == nil, let prefillPhoto {
                    acceptPhoto(prefillPhoto, date: nil, caption: "Captured from the camera. Add the original date if you know it.")
                }
            }
            .onChange(of: photoItem) { _, item in
                guard let item else { return }
                Task { await loadPhoto(from: item) }
            }
            .onChange(of: animationItem) { _, item in
                guard let item else { return }
                Task { await loadAnimation(from: item) }
            }
            .sheet(isPresented: $showAI) {
                if let photo {
                    AIGenerateView(photo: photo) { generated in
                        withAnimation(.spring(duration: 0.35)) { animation = generated }
                    }
                }
            }
            .onChange(of: widthCM) { _, _ in checkQuality() }
            .fullScreenCover(isPresented: $showCamera) {
                CameraPicker { image in
                    acceptPhoto(image, date: nil, caption: "New camera shot. Add the date the original was taken if you know it.")
                }
                .ignoresSafeArea()
            }
            .fileImporter(isPresented: $showImporter,
                          allowedContentTypes: importTarget == .animation ? AnimationLoader.fileTypes : [.image]) { result in
                handleImport(result)
            }
            .alert("Something went wrong", isPresented: Binding(get: { errorMessage != nil },
                                                                set: { if !$0 { errorMessage = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(errorMessage ?? "")
            }
        }
    }

    // MARK: Sections

    private var photoSection: some View {
        CardSection(title: "1  The photograph", systemImage: "photo") {
            if let photo {
                Image(uiImage: photo)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: .infinity)
                    .frame(maxHeight: 280)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .shadow(color: .black.opacity(0.12), radius: 8, y: 4)
            } else if loadingPhoto {
                ProgressView("Loading photo…").frame(maxWidth: .infinity, minHeight: 120)
            } else {
                Text("Pick the photo you'll print or already have printed.")
                    .font(.callout)
                    .foregroundStyle(Theme.muted)
            }
            HStack(spacing: 8) {
                PhotosPicker(selection: $photoItem, matching: .images, photoLibrary: .shared()) {
                    Label(photo == nil ? "Photos" : "Change", systemImage: "photo.on.rectangle")
                }
                .buttonStyle(SecondaryButtonStyle())
                if UIImagePickerController.isSourceTypeAvailable(.camera) {
                    Button { showCamera = true } label: { Label("Camera", systemImage: "camera") }
                        .buttonStyle(SecondaryButtonStyle())
                }
                Button {
                    importTarget = .photo
                    showImporter = true
                } label: { Label("Files", systemImage: "folder") }
                    .buttonStyle(SecondaryButtonStyle())
            }
            .labelStyle(.titleAndIcon)
            QualityLabel(quality: quality, checking: checkingQuality)
        }
    }

    private var gifSection: some View {
        CardSection(title: "2  The animation", systemImage: "sparkles") {
            if let animation {
                AnimationView(source: animation.source)
                    .aspectRatio(animation.aspect, contentMode: .fit)
                    .frame(maxWidth: .infinity)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                Text(animation.summary)
                    .font(.footnote)
                    .foregroundStyle(animation.isStill ? .orange : Theme.muted)
            } else if loadingAnimation {
                ProgressView("Loading animation…").frame(maxWidth: .infinity, minHeight: 100)
            } else {
                Text("Choose a GIF or video that plays on top of the photo, or let your AI create one.")
                    .font(.callout)
                    .foregroundStyle(Theme.muted)
            }
            if photo != nil {
                Button { showAI = true } label: {
                    Label(animation == nil ? "Create with AI" : "Create a new one with AI", systemImage: "wand.and.stars")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(PrimaryButtonStyle(compact: true))
            }
            HStack(spacing: 8) {
                PhotosPicker(selection: $animationItem, matching: .any(of: [.images, .videos]), photoLibrary: .shared()) {
                    Label(animation == nil ? "Photos" : "Change", systemImage: "photo.on.rectangle")
                }
                .buttonStyle(SecondaryButtonStyle())
                Button {
                    importTarget = .animation
                    showImporter = true
                } label: { Label("Files", systemImage: "folder") }
                    .buttonStyle(SecondaryButtonStyle())
            }
            if animation != nil {
                OverlayFitPicker(fit: $fit)
            }
        }
    }

    private var detailsSection: some View {
        CardSection(title: "3  About this memory", systemImage: "text.book.closed") {
            TextField("Title (optional)", text: $title)
                .font(.display(20))
                .textInputAutocapitalization(.sentences)
            Divider()
            CaptureDateEditor(hasDate: $hasDate, date: $captureDate, sourceCaption: dateCaption)
            Divider()
            TextField("Notes (optional)", text: $notes, axis: .vertical)
                .lineLimit(2...5)
        }
    }

    private var sizeSection: some View {
        CardSection(title: "4  Printed size", systemImage: "ruler") {
            PrintSizeEditor(widthCM: $widthCM, photoAspect: photoAspect)
        }
    }

    // MARK: Loading

    private func loadPhoto(from item: PhotosPickerItem) async {
        loadingPhoto = true
        defer { loadingPhoto = false }
        do {
            guard let data = try await item.loadTransferable(type: Data.self),
                  let image = UIImage(data: data) else {
                errorMessage = "That photo couldn't be opened."
                return
            }
            if let date = PhotoMetadata.exifCaptureDate(from: data) {
                acceptPhoto(image, date: date, caption: PhotoMetadata.Source.exif.caption)
            } else if let id = item.itemIdentifier,
                      let date = await PhotoMetadata.libraryCreationDate(localIdentifier: id) {
                acceptPhoto(image, date: date, caption: PhotoMetadata.Source.photoLibrary.caption)
            } else {
                acceptPhoto(image, date: nil, caption: "No original date found in this photo.")
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func acceptPhoto(_ image: UIImage, date: Date?, caption: String?) {
        withAnimation(.spring(duration: 0.35)) {
            photo = image
            hasDate = date != nil
            captureDate = date ?? Date()
            dateCaption = caption
        }
        let aspect = image.size.height > 0 ? image.size.width / image.size.height : 1
        widthCM = aspect >= 1 ? 15.2 : 10.2
        checkQuality()
    }

    private func loadAnimation(from item: PhotosPickerItem) async {
        loadingAnimation = true
        defer { loadingAnimation = false }
        do {
            let loaded = try await AnimationLoader.load(from: item)
            withAnimation(.spring(duration: 0.35)) { animation = loaded }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func handleImport(_ result: Result<URL, Error>) {
        switch result {
        case .failure(let error):
            errorMessage = error.localizedDescription
        case .success(let url):
            if importTarget == .animation {
                loadingAnimation = true
                Task {
                    defer { loadingAnimation = false }
                    do {
                        animation = try await AnimationLoader.load(fileURL: url)
                    } catch {
                        errorMessage = error.localizedDescription
                    }
                }
                return
            }
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            guard let data = try? Data(contentsOf: url) else {
                errorMessage = MediaStore.StoreError.unreadable.localizedDescription
                return
            }
            switch importTarget {
            case .animation:
                break
            case .photo:
                guard let image = UIImage(data: data) else {
                    errorMessage = "That file isn't an image."
                    return
                }
                if let date = PhotoMetadata.exifCaptureDate(from: data) {
                    acceptPhoto(image, date: date, caption: PhotoMetadata.Source.exif.caption)
                } else {
                    acceptPhoto(image, date: nil, caption: "No original date found in this file.")
                }
            }
        }
    }

    private func checkQuality() {
        guard let photo, let cgImage = MediaStore.normalize(photo, maxPixel: 1024).cgImage else { return }
        let width = widthCM / 100
        checkingQuality = true
        Task {
            let result = await ReferenceImageFactory.quality(of: cgImage, widthMetres: width)
            // Ignore stale answers if the width changed meanwhile.
            guard abs(width - widthCM / 100) < 0.0001 else { return }
            quality = result
            checkingQuality = false
        }
    }

    // MARK: Save

    private func save() {
        guard let photo, let animation else { return }
        saving = true
        let id = UUID()
        let titleValue = title
        let notesValue = notes
        let date = hasDate ? captureDate : nil
        let width = widthCM / 100
        let fitValue = fit
        let payload = animation.payload
        Task {
            do {
                let files = try await Task.detached(priority: .userInitiated) {
                    try MediaStore.save(id: id, photo: photo, animation: payload)
                }.value
                let memory = Memory(id: id, title: titleValue, files: files, captureDate: date,
                                    physicalWidth: width, notes: notesValue, fit: fitValue)
                context.insert(memory)
                try context.save()
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                dismiss()
            } catch {
                MediaStore.deleteFiles(id: id)
                errorMessage = "The memory couldn't be saved. \(error.localizedDescription)"
                saving = false
            }
        }
    }
}
