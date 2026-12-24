import SwiftData
import SwiftUI

enum StoryScope: Hashable {
    case unread, longReads
    case feed(url: String)
    case folder(String)
}

struct FeedsView: View {
    @Environment(Library.self) private var library
    @Query(sort: \Feed.title) private var feeds: [Feed]
    @Query(FetchDescriptor<Article>.list(#Predicate<Article> { !$0.isRead })) private var unread: [Article]
    @State private var path = NavigationPath()
    @State private var isAdding = false
    @State private var showsSettings = false
    @State private var renaming: Feed?
    @State private var newName = ""
    @State private var moving: Feed?
    @State private var removing: Feed?

    var body: some View {
        let counts = Dictionary(grouping: unread, by: \.feedURL).mapValues(\.count)
        let stories = unread.oncePerStory
        let long = stories.count { $0.words >= Article.longReadWords }
        let folders = Dictionary(grouping: feeds, by: \.folder)
        NavigationStack(path: $path) {
            List {
                Section {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible())], spacing: 10) {
                        SmartCard(title: "Unread", symbol: "circle.fill", count: stories.count) { path.append(StoryScope.unread) }
                        SmartCard(title: "Long reads", symbol: "clock", count: long) { path.append(StoryScope.longReads) }
                    }
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                }
                if feeds.isEmpty {
                    ContentUnavailableView {
                        Label("No feeds yet", systemImage: "dot.radiowaves.up.forward")
                    } description: {
                        Text("Add a site to see its stories here.")
                    } actions: {
                        Button("Add a feed") { isAdding = true }.buttonStyle(.glass)
                    }
                    .listRowBackground(Color.clear)
                }
                // Feeds without a folder come last.
                ForEach(feeds.folderNames + (folders[""] == nil ? [] : [""]), id: \.self) { folder in
                    Section {
                        ForEach(folders[folder] ?? []) { row($0, counts[$0.url] ?? 0) }
                    } header: {
                        if !folder.isEmpty {
                            NavigationLink(value: StoryScope.folder(folder)) {
                                HStack(spacing: 5) {
                                    Text(folder).font(.title3.bold()).foregroundStyle(Color.primary)
                                    Image(systemName: "chevron.right").font(.footnote.bold()).foregroundStyle(.secondary)
                                }
                            }
                            .buttonStyle(.plain)
                            .textCase(nil)
                        } else if folders.count > 1 {
                            Text("Other").font(.title3.bold()).foregroundStyle(.primary).textCase(nil)
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .refreshable { await library.refreshAll() }
            .navigationTitle("Feeds")
            .navigationDestination(for: StoryScope.self) { StoryListView(scope: $0) }
            .navigationDestination(for: ReaderRoute.self) { ReaderView(route: $0) }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Settings", systemImage: "gearshape") { showsSettings = true }
                }
                ToolbarSpacer(.fixed, placement: .topBarTrailing)
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Add a feed", systemImage: "plus") { isAdding = true }
                }
            }
        }
        .sheet(isPresented: $isAdding) { AddFeedView() }
        .sheet(isPresented: $showsSettings) { SettingsView() }
        .sheet(item: $moving) { MoveFeedView(feed: $0) }
        .alert("Rename feed", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $newName)
            Button("Cancel", role: .cancel) {}
            Button("Rename") { if let renaming { library.rename(renaming, to: newName) } }
        }
        .alert("Remove \(removing?.title ?? "feed")?",
               isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), presenting: removing) { feed in
            Button("Remove feed", role: .destructive) {
                // Let go of it first: a deleted feed must not be read again.
                removing = nil
                library.unsubscribe(feed)
            }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("Its stories will be deleted from this iPhone. Stories you saved are kept.")
        }
        #if DEBUG
        .task { if Demo.showAdd { isAdding = true } }
        #endif
    }

    private func row(_ feed: Feed, _ count: Int) -> some View {
        NavigationLink(value: StoryScope.feed(url: feed.url)) {
            HStack(spacing: 12) {
                FeedMark(title: feed.title, url: feed.url)
                VStack(alignment: .leading, spacing: 1) {
                    Text(feed.title).lineLimit(1)
                    if let error = feed.lastError {
                        Label(error, systemImage: "exclamationmark.triangle")
                            .font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    }
                }
                Spacer()
                if count > 0 {
                    Text(count, format: .number).monospacedDigit().foregroundStyle(.secondary)
                        .accessibilityLabel("\(count) unread")
                }
            }
        }
        .swipeActions {
            Button("Remove", systemImage: "trash") { removing = feed }.tint(.red)
        }
        .contextMenu {
            Button("Mark all as read", systemImage: "checkmark") { library.markRead(feed.articles ?? []) }
            Button("Rename", systemImage: "pencil") { newName = feed.title; renaming = feed }
            Button("Move to folder", systemImage: "folder") { moving = feed }
            if let site = feed.siteURL.flatMap({ URL(string: $0) }) { ShareLink(item: site) }
            Button("Remove feed", systemImage: "trash", role: .destructive) { removing = feed }
        }
    }
}

private struct SmartCard: View {
    var title: String
    var symbol: String
    var count: Int
    var open: () -> Void

    var body: some View {
        // Buttons, because a list row only supports one navigation link.
        Button(action: open) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Image(systemName: symbol).font(.title3)
                    Spacer()
                    Text(count, format: .number).font(.title2.bold()).monospacedDigit()
                }
                Text(title).font(.subheadline.weight(.semibold))
            }
            .padding(14)
            .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 22, style: .continuous))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
    }
}

struct StoryListView: View {
    var scope: StoryScope

    @Environment(Library.self) private var library
    @Query private var feeds: [Feed]
    @Query private var articles: [Article]

    init(scope: StoryScope) {
        self.scope = scope
        let filter: Predicate<Article>?
        switch scope {
        case .unread:
            filter = #Predicate { !$0.isRead }
        case .longReads:
            let words = Article.longReadWords
            filter = #Predicate { !$0.isRead && $0.words >= words }
        case .feed(let url):
            filter = #Predicate { $0.feedURL == url }
        case .folder:
            filter = nil
        }
        _articles = Query(FetchDescriptor<Article>.list(filter))
    }

    private var stories: [Article] {
        guard case .folder(let name) = scope else { return articles.oncePerStory }
        let urls = feeds.addresses(inFolder: name)
        return articles.filter { urls.contains($0.feedURL) }.oncePerStory
    }

    private var title: String {
        switch scope {
        case .unread: "Unread"
        case .longReads: "Long reads"
        case .folder(let name): name
        case .feed(let url): feeds.first { $0.url == url }?.title ?? "Feed"
        }
    }

    var body: some View {
        let stories = stories
        let uids = stories.map(\.uid)
        List(Array(stories.enumerated()), id: \.element.uid) { index, article in
            StoryLink(article: article, route: .init(uids: uids, index: index)) { StoryRow(article: article) }
        }
        .listStyle(.plain)
        .overlay {
            if stories.isEmpty { ContentUnavailableView("Nothing to read here", systemImage: "sun.horizon") }
        }
        .refreshable { await library.refreshAll() }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Button("Mark all as read", systemImage: "checkmark") { library.markRead(stories) }
                .disabled(!stories.contains { !$0.isRead })
        }
    }
}
