import SwiftUI
import SwiftData

/// All memories, newest first, grouped by the month the photo was taken.
struct GalleryView: View {
    let onAdd: () -> Void

    @Query(sort: \Memory.dateAdded, order: .reverse) private var memories: [Memory]
    @State private var search = ""
    @State private var filter: DateFilter = .all

    enum DateFilter: Hashable {
        case all
        case year(Int)
        case unknown
    }

    struct GallerySection: Identifiable {
        let id: String
        let title: String
        let items: [Memory]
    }

    private let columns = [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)]

    private var years: [Int] {
        let set = Set(memories.compactMap { $0.captureDate.map { Calendar.current.component(.year, from: $0) } })
        return set.sorted(by: >)
    }

    private var filtered: [Memory] {
        memories.filter { memory in
            let matchesSearch = search.isEmpty || memory.displayTitle.localizedCaseInsensitiveContains(search)
            let matchesDate: Bool
            switch filter {
            case .all:
                matchesDate = true
            case .year(let year):
                matchesDate = memory.captureDate.map { Calendar.current.component(.year, from: $0) == year } ?? false
            case .unknown:
                matchesDate = memory.captureDate == nil
            }
            return matchesSearch && matchesDate
        }
    }

    private var sections: [GallerySection] {
        let calendar = Calendar.current
        let dated = filtered
            .compactMap { memory in memory.captureDate.map { (memory, $0) } }
            .sorted { $0.1 > $1.1 }

        var result: [GallerySection] = []
        var currentKey = ""
        var currentTitle = ""
        var bucket: [Memory] = []
        for (memory, date) in dated {
            let parts = calendar.dateComponents([.year, .month], from: date)
            let key = "\(parts.year ?? 0)-\(parts.month ?? 0)"
            if key != currentKey {
                if !bucket.isEmpty { result.append(GallerySection(id: currentKey, title: currentTitle, items: bucket)) }
                currentKey = key
                currentTitle = date.formatted(.dateTime.month(.wide).year())
                bucket = []
            }
            bucket.append(memory)
        }
        if !bucket.isEmpty { result.append(GallerySection(id: currentKey, title: currentTitle, items: bucket)) }

        let undated = filtered.filter { $0.captureDate == nil }.sorted { $0.dateAdded > $1.dateAdded }
        if !undated.isEmpty {
            result.append(GallerySection(id: "unknown", title: "Date Unknown", items: undated))
        }
        return result
    }

    private var filterLabel: String {
        switch filter {
        case .all: return "All dates"
        case .year(let year): return String(year)
        case .unknown: return "Date Unknown"
        }
    }

    var body: some View {
        NavigationStack {
            Group {
                if memories.isEmpty {
                    ContentUnavailableView {
                        Label("No memories yet", systemImage: "photo.stack")
                    } description: {
                        Text("Add a photograph and the GIF that brings it to life.")
                    } actions: {
                        Button(action: onAdd) { Label("Add a memory", systemImage: "plus") }
                            .buttonStyle(PrimaryButtonStyle(compact: true))
                    }
                } else if sections.isEmpty {
                    ContentUnavailableView.search(text: search)
                } else {
                    grid
                }
            }
            .background(Theme.paper.ignoresSafeArea())
            .navigationTitle("Memories")
            .searchable(text: $search, prompt: "Search by title")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Menu {
                        Picker("Date", selection: $filter) {
                            Text("All dates").tag(DateFilter.all)
                            ForEach(years, id: \.self) { year in
                                Text(String(year)).tag(DateFilter.year(year))
                            }
                            Text("Date Unknown").tag(DateFilter.unknown)
                        }
                    } label: {
                        Label(filterLabel, systemImage: filter == .all
                              ? "line.3.horizontal.decrease.circle"
                              : "line.3.horizontal.decrease.circle.fill")
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button(action: onAdd) { Image(systemName: "plus") }
                        .accessibilityLabel("Add memory")
                }
            }
            .navigationDestination(for: Memory.self) { memory in
                MemoryDetailView(memory: memory)
            }
        }
    }

    private var grid: some View {
        ScrollView {
            LazyVGrid(columns: columns, spacing: 18, pinnedViews: [.sectionHeaders]) {
                ForEach(sections) { section in
                    Section {
                        ForEach(section.items) { memory in
                            NavigationLink(value: memory) {
                                MemoryCard(memory: memory)
                            }
                            .buttonStyle(PressableStyle())
                        }
                    } header: {
                        HStack(alignment: .firstTextBaseline) {
                            Text(section.title)
                                .font(.display(20))
                                .foregroundStyle(Theme.ink)
                            Spacer()
                            Text("\(section.items.count)")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(Theme.muted)
                        }
                        .padding(.vertical, 8)
                        .background(Theme.paper)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 24)
        }
    }
}

struct MemoryCard: View {
    let memory: Memory

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Color.clear
                .aspectRatio(0.85, contentMode: .fit)
                .overlay { ThumbnailView(relativePath: memory.thumbnailPath) }
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(alignment: .topTrailing) { LiveBadge().padding(8) }
            VStack(alignment: .leading, spacing: 2) {
                Text(memory.displayTitle)
                    .font(.display(15))
                    .foregroundStyle(Theme.ink)
                    .lineLimit(1)
                Text(memory.dateText)
                    .font(.caption)
                    .foregroundStyle(Theme.muted)
            }
            .padding(.horizontal, 4)
            .padding(.bottom, 4)
        }
        .padding(8)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .shadow(color: .black.opacity(0.07), radius: 10, y: 5)
    }
}
