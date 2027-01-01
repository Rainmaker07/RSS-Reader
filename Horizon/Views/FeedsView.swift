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
    @State private var path = NavigationPath()
    @State private var isAdding = false
    @State private var showsSettings = false
    @State private var renaming: Feed?
    @State private var newName = ""
    @State private var moving: Feed?
    @State private var removing: Feed?

    var body: some View {
        let counts = library.counts
        let folders = Dictionary(grouping: feeds, by: \.folder)
        NavigationStack(path: $path) {
            List {
                Section {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible())], spacing: 10) {
                        SmartCard(title: "Unread", symbol: "circle.fill", count: counts.unread) { path.append(StoryScope.unread) }
                        SmartCard(title: "Long reads", symbol: "clock", count: counts.longReads) { path.append(StoryScope.longReads) }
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
                        ForEach(folders[folder] ?? []) { row($0, counts.perFeed[$0.url] ?? 0) }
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
            .toolbarTitleDisplayMode(.inline)
            .navigationDestination(for: StoryScope.self) { StoryListView(scope: $0, feeds: feeds) }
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
        .onChange(of: Router.shared.opened) {
            isAdding = false
            showsSettings = false
            moving = nil
        }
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
                if feed.notifies {
                    Image(systemName: "bell.fill").font(.caption).foregroundStyle(.secondary).accessibilityLabel("Notifications on")
                }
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
            Button("Mark all as read", systemImage: "checkmark") { library.markAllRead(feed.articles ?? []) }
            Button(feed.notifies ? "Stop notifying me" : "Notify me about new stories",
                   systemImage: feed.notifies ? "bell.slash" : "bell") { toggleNotifications(feed) }
            Button("Rename", systemImage: "pencil") { newName = feed.title; renaming = feed }
            Button("Move to folder", systemImage: "folder") { moving = feed }
            if let site = feed.siteURL.flatMap({ URL(string: $0) }) { ShareLink(item: site) }
            Button("Remove feed", systemImage: "trash", role: .destructive) { removing = feed }
        }
    }
}

private extension FeedsView {
    func toggleNotifications(_ feed: Feed) {
        if feed.notifies {
            feed.notifies = false
            library.save()
            return
        }
        let title = feed.title
        Task {
            guard await BackgroundRefresh.askToNotify() else {
                library.notice = .init(text: "Allow notifications for Horizon in Settings first.")
                return
            }
            guard feed.modelContext != nil, !feed.isDeleted else { return }
            feed.notifies = true
            library.save()
            library.notice = .init(text: "You’ll hear about new stories from \(title).")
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
    var feeds: [Feed]

    @Environment(Library.self) private var library
    @Query private var articles: [Article]

    init(scope: StoryScope, feeds: [Feed]) {
        self.scope = scope
        self.feeds = feeds
        var stories = Self.stories(scope, feeds)
        // More than anyone scrolls through. The rest is still found by Search.
        stories.fetchLimit = 600
        _articles = Query(stories)
    }

    private static func stories(_ scope: StoryScope, _ feeds: [Feed]) -> FetchDescriptor<Article> {
        switch scope {
        case .unread:
            return .list(#Predicate { !$0.isRead && !$0.isMuted })
        case .longReads:
            let words = Article.longReadWords
            return .list(#Predicate { !$0.isRead && !$0.isMuted && ($0.words >= words || $0.fullWords >= words) })
        case .feed(let url):
            return .list(#Predicate { $0.feedURL == url && !$0.isMuted })
        case .folder(let name):
            let urls = Array(feeds.addresses(inFolder: name))
            return .list(#Predicate { urls.contains($0.feedURL) && !$0.isMuted })
        }
    }

    /// Everything here, including what is further down than the list goes.
    private func markAll() {
        library.markAllRead((try? library.context.fetch(Self.stories(scope, feeds))) ?? [])
    }

    private var title: String {
        switch scope {
        case .unread: "Unread"
        case .longReads: "Long reads"
        case .folder(let name): name.isEmpty ? "Other" : name
        case .feed(let url): feeds.first { $0.url == url }?.title ?? "Feed"
        }
    }

    var body: some View {
        let stories = articles.oncePerStory
        StoryList(stories: stories) {
            ContentUnavailableView {
                Label("Nothing to read here", systemImage: "sun.horizon")
            } description: {
                if scope == .longReads { Text("Horizon learns how long a story is once it has loaded all of it.") }
            }
        }
        .refreshable { await library.refreshAll() }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Button("Mark all as read", systemImage: "checkmark") { markAll() }
                .disabled(!stories.contains { !$0.isRead })
        }
    }
}
