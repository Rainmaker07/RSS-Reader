import SwiftData
import SwiftUI

struct TodayView: View {
    var day: Date
    var showFeeds: () -> Void

    @Environment(Library.self) private var library
    @Query private var articles: [Article]
    @Query private var feeds: [Feed]
    @AppStorage("todayStyle") private var style = TodayStyle.pictures
    @AppStorage("todayUnreadOnly") private var unreadOnly = false
    /// The folder Today is narrowed to. Empty for all of them.
    @AppStorage("todayFolder") private var chosenFolder = ""
    @State private var path = NavigationPath()

    init(day: Date, showFeeds: @escaping () -> Void) {
        self.day = day
        self.showFeeds = showFeeds
        // Yesterday and today only, so the page has an end.
        let start = Calendar.current.date(byAdding: .day, value: -1, to: day) ?? day
        _articles = Query(FetchDescriptor<Article>.list(#Predicate<Article> { $0.published >= start }))
    }

    /// The choice, unless that folder has gone.
    private var folder: String { feeds.contains { $0.folder == chosenFolder } ? chosenFolder : "" }

    private var inFolder: [Article] {
        guard !folder.isEmpty else { return articles }
        let urls = feeds.addresses(inFolder: folder)
        return articles.filter { urls.contains($0.feedURL) }
    }

    private var visible: [Article] {
        let stories = inFolder.oncePerStory
        return unreadOnly ? stories.filter { !$0.isRead } : stories
    }

    var body: some View {
        let stories = visible
        let folders = feeds.folderNames
        NavigationStack(path: $path) {
            Group {
                if feeds.isEmpty {
                    WelcomeView()
                } else if stories.isEmpty {
                    empty
                } else {
                    list(stories).id(folder)
                }
            }
            .topBar {
                if !folders.isEmpty { folderBar(folders) }
            }
            .navigationTitle("Today")
            .navigationSubtitle(Text(day, format: .dateTime.weekday(.wide).day().month(.wide)))
            .navigationDestination(for: ReaderRoute.self) { ReaderView(route: $0) }
            .toolbar {
                if !feeds.isEmpty {
                    ToolbarItem(placement: .topBarTrailing) { menu }
                }
            }
        }
        #if DEBUG
        .task {
            guard Demo.openFirst else { return }
            while library.isRefreshing || articles.isEmpty { try? await Task.sleep(for: .seconds(1)) }
            let pick = articles.firstIndex { $0.image != nil && $0.words > 150 } ?? 0
            path.append(ReaderRoute(uids: articles.map(\.uid), index: pick))
        }
        #endif
    }

    private func list(_ stories: [Article]) -> some View {
        let uids = stories.map(\.uid)
        // Lead with the newest story that has a picture.
        let lead = style == .pictures ? stories.firstIndex(where: \.hasLargeImage) : nil
        let today = stories.indices.filter { stories[$0].published >= day && $0 != lead }
        let yesterday = stories.indices.filter { stories[$0].published < day && $0 != lead }
        return List {
            if let lead {
                StoryLink(article: stories[lead], route: .init(uids: uids, index: lead)) { LargeStory(article: stories[lead]) }
                    .id(stories[lead].uid)
                    .listRowSeparator(.hidden, edges: .top)
            }
            section(nil, today, stories, uids)
            section("Yesterday", yesterday, stories, uids)
            Label(stories.contains { !$0.isRead } ? "That’s everything for today" : "You’re all caught up",
                  systemImage: "sun.horizon")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 28)
                .listRowSeparator(.hidden)
        }
        .listStyle(.plain)
        .refreshable { await library.refreshAll() }
    }

    @ViewBuilder
    private func section(_ title: String?, _ indices: [Int], _ stories: [Article], _ uids: [String]) -> some View {
        if !indices.isEmpty {
            if let title {
                Text(title).font(.title3.bold()).padding(.top, 14)
                    .listRowSeparator(.hidden, edges: .top)
                    .accessibilityAddTraits(.isHeader)
            }
            // Identified by story, not position, so rows never swap contents as stories arrive.
            ForEach(indices.enumerated().map { (position: $0.offset, index: $0.element, article: stories[$0.element]) },
                    id: \.article.uid) { position, index, article in
                StoryLink(article: article, route: .init(uids: uids, index: index)) {
                    if style == .compact {
                        CompactRow(article: article)
                    } else if position % 6 == 5, article.hasLargeImage {
                        LargeStory(article: article)
                    } else {
                        StoryRow(article: article)
                    }
                }
            }
        }
    }

    private func folderBar(_ folders: [String]) -> some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                folderButton("All", "")
                ForEach(folders, id: \.self) { folderButton($0, $0) }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 6)
        }
        .scrollIndicators(.hidden)
    }

    @ViewBuilder
    private func folderButton(_ title: String, _ value: String) -> some View {
        let button = Button { chosenFolder = value } label: {
            Text(title).font(.subheadline.weight(.semibold))
                .foregroundStyle(folder == value ? Color(.systemBackground) : Color.primary)
        }
        if folder == value {
            button.buttonStyle(.glassProminent).accessibilityAddTraits(.isSelected)
        } else {
            button.buttonStyle(.glass)
        }
    }

    private var empty: some View {
        ScrollView {
            ContentUnavailableView {
                Label(library.isRefreshing ? "Checking your feeds" : folder.isEmpty ? "You’re all caught up" : "Nothing new in \(folder)",
                      systemImage: "sun.horizon")
            } description: {
                Text(library.isRefreshing ? "New stories will appear here." : "Older stories are waiting in Feeds.")
            } actions: {
                if !library.isRefreshing { Button("Go to Feeds", action: showFeeds).buttonStyle(.glass) }
            }
            .containerRelativeFrame(.vertical)
        }
        .refreshable { await library.refreshAll() }
    }

    private var menu: some View {
        Menu("View options", systemImage: "line.3.horizontal.decrease") {
            Picker("Layout", selection: $style) {
                Label("Pictures", systemImage: "photo").tag(TodayStyle.pictures)
                Label("Compact", systemImage: "list.bullet").tag(TodayStyle.compact)
            }
            Toggle("Unread only", systemImage: "circle.fill", isOn: $unreadOnly)
            Button("Mark all as read", systemImage: "checkmark") { library.markRead(inFolder) }
        }
    }
}

private extension View {
    /// On iOS 26 a safe area bar fades out the large title above it.
    @ViewBuilder
    func topBar(@ViewBuilder _ bar: () -> some View) -> some View {
        if #available(iOS 27, *) {
            safeAreaBar(edge: .top, content: bar)
        } else {
            safeAreaInset(edge: .top, spacing: 0, content: bar)
        }
    }
}

enum TodayStyle: String { case pictures, compact }

struct WelcomeView: View {
    @Environment(Library.self) private var library
    @State private var chosen = Set(StarterFeed.all.map(\.id))
    @State private var isAdding = false

    var body: some View {
        List {
            VStack(alignment: .leading, spacing: 8) {
                Text("Your corner of the web, in one calm page.")
                    .font(.system(.title, design: .serif, weight: .semibold))
                Text("Start with a few of these, or add any site you like. You can change them later.")
                    .foregroundStyle(.secondary)
            }
            .listRowSeparator(.hidden)
            .padding(.bottom, 8)
            ForEach(StarterFeed.all) { feed in
                let isOn = chosen.contains(feed.id)
                Button {
                    if isOn { chosen.remove(feed.id) } else { chosen.insert(feed.id) }
                } label: {
                    HStack(spacing: 12) {
                        FeedMark(title: feed.title, url: feed.url, size: 36)
                        VStack(alignment: .leading) {
                            Text(feed.title).font(.headline)
                            Text(feed.about).font(.subheadline).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
                            .font(.title2)
                            .foregroundStyle(isOn ? AnyShapeStyle(.primary) : AnyShapeStyle(.tertiary))
                            .accessibilityHidden(true)
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
        .listStyle(.plain)
        .toolbarVisibility(.hidden, for: .tabBar)
        .safeAreaBar(edge: .bottom) {
            VStack(spacing: 10) {
                Button {
                    _ = library.importFeeds(StarterFeed.all.filter { chosen.contains($0.id) }.map(\.entry))
                    Task { await library.refreshAll() }
                } label: {
                    Text("Start reading").font(.headline).frame(maxWidth: .infinity).padding(.vertical, 8)
                        .foregroundStyle(Color(.systemBackground))
                }
                .buttonStyle(.glassProminent)
                .disabled(chosen.isEmpty)
                Button { isAdding = true } label: {
                    Text("Add your own site").font(.headline).frame(maxWidth: .infinity).padding(.vertical, 8)
                }
                .buttonStyle(.glass)
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 12)
        }
        .sheet(isPresented: $isAdding) { AddFeedView() }
    }
}
