import SwiftData
import SwiftUI

struct TodayView: View {
    var day: Date
    @Binding var path: NavigationPath
    var showFeeds: () -> Void

    @Environment(Library.self) private var library
    @Query private var articles: [Article]
    /// Unread stories from slow feeds that are too old for the main page.
    @Query private var older: [Article]
    @Query private var feeds: [Feed]
    @AppStorage("todayStyle") private var style = TodayStyle.pictures
    @AppStorage("todayUnreadOnly") private var unreadOnly = false
    /// The folder Today is narrowed to. Empty for all of them.
    @AppStorage("todayFolder") private var chosenFolder = ""

    init(day: Date, slowFeeds: Set<String>, path: Binding<NavigationPath>, showFeeds: @escaping () -> Void) {
        self.day = day
        _path = path
        self.showFeeds = showFeeds
        // Yesterday and today only, so the page has an end.
        let start = Calendar.current.date(byAdding: .day, value: -1, to: day) ?? day
        _articles = Query(FetchDescriptor<Article>.list(#Predicate<Article> { $0.published >= start && !$0.isMuted }))
        let oldest = Calendar.current.date(byAdding: .day, value: -21, to: day) ?? day
        let slow = Array(slowFeeds)
        var worth = FetchDescriptor<Article>.list(#Predicate<Article> {
            $0.published < start && $0.published >= oldest && !$0.isRead && !$0.isMuted && slow.contains($0.feedURL)
        })
        worth.fetchLimit = 40
        _older = Query(worth)
    }

    /// The choice, unless that folder has gone.
    private var folder: String { feeds.contains { $0.folder == chosenFolder } ? chosenFolder : "" }

    private var inFolder: [Article] {
        // Saved stories of a removed feed stay under Saved only.
        let current = articles.filter { $0.feed != nil }
        guard !folder.isEmpty else { return current }
        let urls = feeds.addresses(inFolder: folder)
        return current.filter { urls.contains($0.feedURL) }
    }

    private var page: TodayPage {
        let stories = inFolder.oncePerStory
        return TodayPage(stories: unreadOnly ? stories.filter { !$0.isRead } : stories, older: older.oncePerStory, day: day,
                         folders: Dictionary(feeds.map { ($0.url, $0.folder) }, uniquingKeysWith: { a, _ in a }),
                         hasPictures: style == .pictures, isWhole: folder.isEmpty)
    }

    var body: some View {
        let page = page
        let folders = feeds.folderNames
        NavigationStack(path: $path) {
            Group {
                if feeds.isEmpty {
                    WelcomeView()
                } else if page.uids.isEmpty {
                    empty
                } else {
                    list(page).id(folder)
                }
            }
            .topBar {
                if !folders.isEmpty { folderBar(folders) }
            }
            .navigationTitle("Today")
            // One title that stays put. A large one and a small one took turns, and
            // flickered, while pulling to refresh.
            .toolbarTitleDisplayMode(.inline)
            .navigationSubtitle(Text(day, format: .dateTime.weekday(.wide).day().month(.wide)))
            .navigationDestination(for: ReaderRoute.self) { ReaderView(route: $0).id($0) }
            .navigationDestination(for: StoryScope.self) { StoryListView(scope: $0, feeds: feeds) }
            .toolbar {
                if !feeds.isEmpty {
                    ToolbarItem(placement: .topBarTrailing) { menu }
                }
            }
        }
        // Slow feeds are the ones worth reading in full, so they are fetched ahead.
        .task(id: page.worthYourTime.map(\.uid)) {
            try? await Task.sleep(for: .seconds(4))
            await library.preload(page.worthYourTime)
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

    private func list(_ page: TodayPage) -> some View {
        let positions = Dictionary(page.uids.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
        func route(_ article: Article) -> ReaderRoute { .init(uids: page.uids, index: positions[article.uid] ?? 0) }
        return ScrollViewReader { scroll in
            List {
                if let lead = page.lead {
                    StoryLink(article: lead, route: route(lead)) { LargeStory(article: lead) }
                        .id(lead.uid)
                        .listRowSeparator(.hidden, edges: .top)
                }
                rows(page.today, route)
                if !page.worthYourTime.isEmpty {
                    shelf(page.worthYourTime, route, title: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Worth your time").font(.title3.bold())
                            Text("From feeds that post less often").font(.subheadline).foregroundStyle(.secondary)
                        }
                        .accessibilityElement(children: .combine)
                        .accessibilityAddTraits(.isHeader)
                    })
                    .id("worth")
                }
                ForEach(page.shelves) { shelf in
                    self.shelf(shelf.stories, route, hidden: shelf.hidden,
                               showAll: { path.append(StoryScope.folder(shelf.folder)) }, title: { shelfTitle(shelf.folder) })
                }
                if !page.yesterday.isEmpty {
                    Text("Yesterday").font(.title3.bold()).padding(.top, 14)
                        .listRowSeparator(.hidden, edges: .top)
                        .accessibilityAddTraits(.isHeader)
                    rows(page.yesterday, route)
                }
                ForEach(page.more) { more in
                    NavigationLink(value: StoryScope.feed(url: more.feedURL)) {
                        HStack(spacing: 12) {
                            FeedMark(title: more.feedTitle, url: more.feedURL)
                            Text("\(more.count) more from \(more.feedTitle)").font(.subheadline.weight(.semibold))
                        }
                    }
                }
                Label(page.shelves.isEmpty && page.more.isEmpty ? "That’s everything for today" : "That’s today’s selection",
                      systemImage: "sun.horizon")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 28)
                    .listRowSeparator(.hidden)
                    .id("end")
            }
            .listStyle(.plain)
            .refreshable { await library.refreshAll() }
            #if DEBUG
            .task {
                guard Demo.scrolls else { return }
                try? await Task.sleep(for: .seconds(4))
                scroll.scrollTo(page.shelves.isEmpty ? "end" : page.today.last?.uid ?? "end", anchor: .top)
            }
            #endif
        }
    }

    /// Identified by story, not position, so rows never swap contents as stories arrive.
    private func rows(_ stories: [Article], _ route: @escaping (Article) -> ReaderRoute) -> some View {
        ForEach(Array(stories.enumerated()), id: \.element.uid) { position, article in
            StoryLink(article: article, route: route(article)) {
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

    private func shelf(_ stories: [Article], _ route: @escaping (Article) -> ReaderRoute, hidden: Int = 0,
                       showAll: @escaping () -> Void = {}, @ViewBuilder title: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            title().padding(.horizontal, 20)
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 14) {
                    ForEach(stories, id: \.uid) { article in
                        // Buttons, because a list row only supports one navigation link.
                        Button { path.append(route(article)) } label: { StoryCard(article: article) }
                            .buttonStyle(.plain)
                            .storyMenu(article)
                    }
                    if hidden > 0 {
                        Button(action: showAll) {
                            VStack(spacing: 8) {
                                Image(systemName: "arrow.right.circle").font(.largeTitle)
                                Text("\(hidden) more").font(.subheadline.weight(.semibold))
                            }
                            .frame(width: 120, height: 132)
                            .background(Color(.secondarySystemFill), in: .rect(cornerRadius: 20, style: .continuous))
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .scrollTargetLayout()
            }
            .contentMargins(.horizontal, 20, for: .scrollContent)
            .scrollTargetBehavior(.viewAligned)
            .scrollIndicators(.hidden)
            .frame(height: 244)
        }
        .padding(.vertical, 14)
        .listRowInsets(EdgeInsets())
    }

    private func shelfTitle(_ folder: String) -> some View {
        let name = folder.isEmpty ? "Other" : folder
        return Button { path.append(StoryScope.folder(folder)) } label: {
            HStack(spacing: 5) {
                Text(name).font(.title3.bold())
                Image(systemName: "chevron.right").font(.footnote.bold()).foregroundStyle(.secondary)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("All \(name) stories")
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
            // "Worth your time" too, which is only there when no folder is chosen.
            Button("Mark all as read", systemImage: "checkmark") { library.markAllRead(inFolder + (folder.isEmpty ? older : [])) }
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
        .safeAreaBar(edge: .bottom) {
            VStack(spacing: 10) {
                Button {
                    library.importFeeds(StarterFeed.all.filter { chosen.contains($0.id) }.map(\.entry))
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
        .onChange(of: Router.shared.opened) { isAdding = false }
    }
}
