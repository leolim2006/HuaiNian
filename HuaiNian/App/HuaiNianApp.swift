import SwiftUI
import SwiftData
import AVFoundation

@main
struct HuaiNianApp: App {
    init() {
        // Silent animations shouldn't stop the music someone is listening to.
        try? AVAudioSession.sharedInstance().setCategory(.ambient, options: [.mixWithOthers])
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .tint(Theme.accent)
        }
        .modelContainer(for: Memory.self)
    }
}

enum AppTab: Hashable {
    case home, scan, memories
}

struct RootView: View {
    @State private var tab: AppTab = .home
    @State private var showScanner = false
    @State private var showAdd = false

    var body: some View {
        TabView(selection: $tab) {
            HomeView(onScan: { showScanner = true }, onAdd: { showAdd = true })
                .tabItem { Label("Home", systemImage: "house.fill") }
                .tag(AppTab.home)

            Theme.paper
                .ignoresSafeArea()
                .tabItem { Label("Scan", systemImage: "viewfinder") }
                .tag(AppTab.scan)

            GalleryView(onAdd: { showAdd = true })
                .tabItem { Label("Memories", systemImage: "photo.stack.fill") }
                .tag(AppTab.memories)
        }
        // The Scan tab opens the full-screen camera and returns to the tab you were on.
        .onChange(of: tab) { oldValue, newValue in
            if newValue == .scan {
                showScanner = true
                tab = oldValue == .scan ? .home : oldValue
            }
        }
        .fullScreenCover(isPresented: $showScanner) {
            ARScanScreen(focusID: nil)
        }
        .sheet(isPresented: $showAdd) {
            AddMemoryView()
        }
    }
}
