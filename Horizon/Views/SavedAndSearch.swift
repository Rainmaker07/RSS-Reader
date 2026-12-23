import SwiftData
import SwiftUI

struct SavedView: View {
    @Query(filter: #Predicate<Article> { $0.isSaved }, sort: \Article.published, order: .reverse)
    private var articles: [Article]

    var body: some View {
        let articles = articles.oncePerStory
        let uids = articles.map(\.uid)
        NavigationStack {
            List(Array(articles.enumerated()), id: \.element.uid) { index, article in
                StoryLink(article: article, route: .init(uids: uids, index: index)) { StoryRow(article: article) }
            }
            .listStyle(.plain)
            .overlay {
                if articles.isEmpty {
                    ContentUnavailableView("Nothing saved yet", systemImage: "bookmark",
                                           description: Text("Swipe left on a story to keep it here."))
                }
            }
            .navigationTitle("Saved")
            .navigationDestination(for: ReaderRoute.self) { ReaderView(route: $0) }
        }
    }
}

struct SearchView: View {
    @State private var text = ""
    @State private var query = ""

    var body: some View {
        NavigationStack {
            SearchResults(query: query)
                .navigationTitle("Search")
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
        var descriptor = FetchDescriptor<Article>(
            predicate: #Predicate {
                $0.title.localizedStandardContains(query) || $0.text.localizedStandardContains(query)
                    || $0.feedTitle.localizedStandardContains(query)
            },
            sortBy: [SortDescriptor(\.published, order: .reverse)])
        descriptor.fetchLimit = query.isEmpty ? 1 : 200
        _articles = Query(descriptor)
    }

    var body: some View {
        let results = query.isEmpty ? [] : articles.oncePerStory
        let uids = results.map(\.uid)
        List(Array(results.enumerated()), id: \.element.uid) { index, article in
            StoryLink(article: article, route: .init(uids: uids, index: index)) { StoryRow(article: article) }
        }
        .listStyle(.plain)
        .overlay {
            if query.isEmpty {
                ContentUnavailableView("Search your stories", systemImage: "magnifyingglass",
                                       description: Text("Finds words in titles, stories and feed names, even offline."))
            } else if results.isEmpty {
                ContentUnavailableView.search(text: query)
            }
        }
    }
}
