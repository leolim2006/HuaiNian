import SwiftUI
import VisionKit

/// Pair the phone with the HuaiNian AI Server running on the laptop.
struct AIStudioView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var config = AIServerConfig.saved
    @State private var health: AIHealth?
    @State private var checking = false
    @State private var errorText: String?
    @State private var showScanner = false
    @State private var showManual = false
    @State private var manualAddress = ""
    @State private var manualCode = ""

    private var scannerAvailable: Bool {
        DataScannerViewController.isSupported && DataScannerViewController.isAvailable
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    header
                    statusCard
                    pairingCard
                    howCard
                }
                .padding(18)
            }
            .background(Theme.paper.ignoresSafeArea())
            .navigationTitle("AI Studio")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .task { await check() }
            .fullScreenCover(isPresented: $showScanner) {
                QRScannerSheet { text in
                    showScanner = false
                    if let parsed = AIServerConfig.parse(qr: text) {
                        save(parsed)
                    } else {
                        errorText = "That QR code isn't a HuaiNian pairing code."
                    }
                }
            }
            .alert("Enter server details", isPresented: $showManual) {
                TextField("Address, e.g. 192.168.1.20", text: $manualAddress)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                TextField("Pairing code", text: $manualCode)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button("Connect") {
                    if let manual = AIServerConfig.manual(address: manualAddress, token: manualCode) {
                        save(manual)
                    } else {
                        errorText = "Check the address and pairing code."
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Both are shown on the laptop when you choose \"Pair a phone…\" in the HuaiNian AI tray menu.")
            }
        }
    }

    private var header: some View {
        VStack(spacing: 8) {
            Image(systemName: "wand.and.stars")
                .font(.system(size: 40, weight: .semibold))
                .foregroundStyle(Theme.heroGradient)
            Text("Your own AI")
                .font(.display(28))
                .foregroundStyle(Theme.ink)
            Text("HuaiNian AI runs on your laptop. It turns a still photo into a short moving clip, privately, with no subscription.")
                .font(.callout)
                .multilineTextAlignment(.center)
                .foregroundStyle(Theme.muted)
        }
        .padding(.top, 6)
    }

    private var statusCard: some View {
        CardSection(title: "Status", systemImage: "dot.radiowaves.left.and.right") {
            if config == nil {
                Label("Not paired yet", systemImage: "link.badge.plus")
                    .foregroundStyle(Theme.muted)
            } else if checking {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("Connecting to your laptop…")
                }
                .foregroundStyle(Theme.muted)
            } else if let health {
                VStack(alignment: .leading, spacing: 6) {
                    Label(health.ready ? "Connected and ready" : "Connected · loading the model",
                          systemImage: health.ready ? "checkmark.circle.fill" : "hourglass")
                        .font(.headline)
                        .foregroundStyle(health.ready ? Color.green : Color.orange)
                    Text(health.engine).font(.subheadline)
                    Text(health.gpu).font(.caption).foregroundStyle(Theme.muted)
                    if !health.isAI {
                        Text("No NVIDIA graphics card was found, so the server makes a gentle zoom effect instead of AI motion.")
                            .font(.footnote)
                            .foregroundStyle(.orange)
                    }
                }
            } else if let errorText {
                Label(errorText, systemImage: "wifi.exclamationmark")
                    .font(.footnote)
                    .foregroundStyle(.red)
            }
            if config != nil {
                Button {
                    Task { await check() }
                } label: {
                    Label("Check again", systemImage: "arrow.clockwise")
                }
                .buttonStyle(SecondaryButtonStyle())
            }
        }
    }

    private var pairingCard: some View {
        CardSection(title: "Pairing", systemImage: "qrcode") {
            Text("On the laptop, right-click the HuaiNian AI tray icon and choose \"Pair a phone…\". A QR code opens in the browser.")
                .font(.footnote)
                .foregroundStyle(Theme.muted)
            if scannerAvailable {
                Button { showScanner = true } label: {
                    Label("Scan pairing code", systemImage: "qrcode.viewfinder").frame(maxWidth: .infinity)
                }
                .buttonStyle(PrimaryButtonStyle(compact: true))
            }
            Button {
                manualAddress = config?.lan.replacingOccurrences(of: "http://", with: "") ?? ""
                manualCode = ""
                showManual = true
            } label: {
                Label("Enter address and code", systemImage: "keyboard").frame(maxWidth: .infinity)
            }
            .buttonStyle(SecondaryButtonStyle())
            if let config {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Wi-Fi: \(config.lan)")
                    Text("Internet: \(config.web ?? "not shared")")
                }
                .font(.caption.monospaced())
                .foregroundStyle(Theme.muted)
                Button(role: .destructive) {
                    AIServerConfig.saved = nil
                    self.config = nil
                    health = nil
                } label: {
                    Label("Forget this server", systemImage: "trash")
                }
                .font(.footnote)
            }
        }
    }

    private var howCard: some View {
        CardSection(title: "Tips", systemImage: "lightbulb") {
            VStack(alignment: .leading, spacing: 8) {
                Text("• Your AI animates faces: laugh, smile, wink, talk, surprised. The rest of the photo stays still, so it lines up with the print.")
                Text("• Real photos: faces are found automatically. Drawings: turn on \"Mark the faces myself\" and tap each face.")
                Text("• The first clip after the laptop starts is slower while the model loads.")
                Text("• To use it away from home, turn on \"Share over internet\" in the tray menu, then pair again.")
            }
            .font(.footnote)
            .foregroundStyle(Theme.ink)
        }
    }

    private func save(_ new: AIServerConfig) {
        AIServerConfig.saved = new
        config = new
        errorText = nil
        Task { await check() }
    }

    private func check() async {
        guard let config else { return }
        checking = true
        defer { checking = false }
        do {
            health = try await AIClient(config: config).connect()
            errorText = nil
        } catch {
            health = nil
            errorText = error.localizedDescription
        }
    }
}

/// Full-screen QR scanner using VisionKit.
struct QRScannerSheet: View {
    let onCode: (String) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack(alignment: .top) {
            QRScannerView(onCode: onCode)
                .ignoresSafeArea()
            HStack {
                Text("Point at the QR code on your laptop")
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(.ultraThinMaterial, in: Capsule())
                Spacer()
                Button { dismiss() } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 16, weight: .semibold))
                        .frame(width: 40, height: 40)
                        .background(.ultraThinMaterial, in: Circle())
                }
                .accessibilityLabel("Close")
            }
            .foregroundStyle(.white)
            .padding()
        }
        .background(Color.black)
    }
}

struct QRScannerView: UIViewControllerRepresentable {
    let onCode: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onCode: onCode) }

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(
            recognizedDataTypes: [.barcode(symbologies: [.qr])],
            qualityLevel: .balanced,
            recognizesMultipleItems: false,
            isHighFrameRateTrackingEnabled: false,
            isHighlightingEnabled: true
        )
        scanner.delegate = context.coordinator
        DispatchQueue.main.async { try? scanner.startScanning() }
        return scanner
    }

    func updateUIViewController(_ controller: DataScannerViewController, context: Context) {}

    static func dismantleUIViewController(_ controller: DataScannerViewController, coordinator: Coordinator) {
        controller.stopScanning()
    }

    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        let onCode: (String) -> Void
        private var delivered = false

        init(onCode: @escaping (String) -> Void) { self.onCode = onCode }

        func dataScanner(_ dataScanner: DataScannerViewController, didAdd addedItems: [RecognizedItem], allItems: [RecognizedItem]) {
            guard !delivered else { return }
            for item in addedItems {
                if case .barcode(let barcode) = item, let text = barcode.payloadStringValue {
                    delivered = true
                    UINotificationFeedbackGenerator().notificationOccurred(.success)
                    onCode(text)
                    return
                }
            }
        }
    }
}
