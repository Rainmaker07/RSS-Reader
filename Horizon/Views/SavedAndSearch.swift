import SwiftData
import SwiftUI

struct SavedView: View {
    enum Part: String { case stories, highlights }

    @Query(FetchDescriptor<Article>(predicate: #Predicate { $0.isSaved },
                                    sortBy: [SortDescriptor(\.savedAt, order: .reverse), SortDescriptor(\.published, order: .reverse)]))
    private var articles: [Article]
    @Query(sort: \Highlight.created, order: .reverse) private var highlights: [Highlight]
    @State private var part = Part.stories

    var body: some View {
        NavigationStack {
            Group {
                switch part {
                case .stories:
                    StoryList(stories: articles.oncePerStory) {
                        ContentUnavailableView("Nothing saved yet", systemImage: "bookmark",
                                               description: Text("Swipe left on a story to keep it here, even offline."))
                    }
                case .highlights:
                    HighlightList(highlights: highlights)
                }
            }
            .topBar {
                Picker("Show", selection: $part) {
                    Text("Stories").tag(Part.stories)
                    Text("Highlights").tag(Part.highlights)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 20)
                .padding(.vertical, 6)
            }
            .navigationTitle("Saved")
            .toolbarTitleDisplayMode(.inline)
            .navigationDestination(for: ReaderRoute.self) { ReaderView(route: $0) }
            .toolbar {
                if part == .highlights, !highlights.isEmpty {
                    ShareLink(item: highlights.map(\.asText).joined(separator: "\n\n"))
                }
            }
        }
    }
}

private struct HighlightList: View {
    var highlights: [Highlight]
    @Environment(Library.self) private var library

    var body: some View {
        // The highlighted stories, each once, to move between.
        var seen = Set<String>()
        let uids = highlights.map(\.articleUID).filter { seen.insert($0).inserted }
        return List(highlights) { highlight in
            NavigationLink(value: ReaderRoute(uids: uids, index: uids.firstIndex(of: highlight.articleUID) ?? 0)) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(highlight.quote).font(.system(.body, design: .serif)).lineLimit(8)
                        .padding(.leading, 12)
                        .overlay(alignment: .leading) { Capsule().fill(Color.signal).frame(width: 3) }
                    if !highlight.note.isEmpty { Text(highlight.note).font(.subheadline) }
                    Text("\(highlight.articleTitle) · \(highlight.feedTitle)")
                        .font(.footnote).foregroundStyle(.secondary).lineLimit(2)
                }
                .padding(.vertical, 6)
            }
            .navigationLinkIndicatorVisibility(.hidden)
            .swipeActions {
                Button("Remove", systemImage: "trash") { library.remove(highlight) }.tint(.red)
            }
            .contextMenu {
                ShareLink(item: highlight.asText)
                Button("Remove highlight", systemImage: "trash", role: .destructive) { library.remove(highlight) }
            }
        }
        .listStyle(.plain)
        .overlay {
            if highlights.isEmpty {
                ContentUnavailableView("No highlights yet", systemImage: "highlighter",
                                       description: Text("Select text in a story, then choose Highlight."))
            }
        }
    }
}

extension Highlight {
    var asText: String {
        "“\(quote)”" + (note.isEmpty ? "" : "\n\(note)") + "\n— \(articleTitle), \(feedTitle)"
    }
}

/// Opened by tapping a highlight in a story.
struct HighlightView: View {
    @Bindable var highlight: Highlight
    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss
    @State private var isRemoving = false

    var body: some View {
        NavigationStack {
            Form {
                Section { Text(highlight.quote).font(.system(.body, design: .serif)) }
                Section("Note") {
                    TextField("Add a note", text: $highlight.note, axis: .vertical).lineLimit(3...10)
                }
                Section {
                    ShareLink(item: highlight.asText)
                    Button("Remove highlight", systemImage: "trash", role: .destructive) {
                        // Once the sheet has let go of it.
                        isRemoving = true
                        dismiss()
                    }
                }
            }
            .navigationTitle("Highlight")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done", systemImage: "checkmark") { dismiss() } }
            }
        }
        .presentationDetents([.medium, .large])
        .onDisappear { if isRemoving { library.remove(highlight) } else { library.save() } }
    }
}

struct SearchView: View {
    @State private var text = ""
    @State private var query = ""

    var body: some View {
        NavigationStack {
            SearchResults(query: query)
                .navigationTitle("Search")
                .toolbarTitleDisplayMode(.inline)
                .navigationDestination(for: ReaderRoute.self) { ReaderView(route: $0) }
        }
        .searchable(text: $text, prompt: "Search your stories")
        .task(id: text) {
            // Wait for a pause in typing.
            try? await Task.sleep(for: .milliseconds(250))
            if !Task.isCancelled { query = text.trimmingCharacters(in: .whitespaces) }
        }
    }
}

private struct SearchResults: View {
    var query: String
    @Query private var articles: [Article]

    init(query: String) {
        self.query = query
        var descriptor = FetchDescriptor<Article>.list(#Predicate<Article> {
            $0.title.localizedStandardContains(query) || $0.text.localizedStandardContains(query)
                || $0.feedTitle.localizedStandardContains(query)
        })
        descriptor.fetchLimit = query.isEmpty ? 1 : 200
        _articles = Query(descriptor)
    }

    var body: some View {
        StoryList(stories: query.isEmpty ? [] : articles.oncePerStory) {
            if query.isEmpty {
                ContentUnavailableView("Search your stories", systemImage: "magnifyingglass",
                                       description: Text("Finds words in titles, stories and feed names, even offline."))
            } else {
                ContentUnavailableView.search(text: query)
            }
        }
    }
}
