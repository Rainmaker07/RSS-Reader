import SafariServices
import SwiftData
import SwiftUI

/// One story at a time, with the ones before and after a swipe away.
struct ReaderView: View {
    private let uids: [String]
    @State private var index: Int
    @State private var scroll = ReaderScroll()

    init(route: ReaderRoute) {
        uids = route.uids
        _index = State(initialValue: route.index)
    }

    var body: some View {
        ReaderScreen(uids: uids, index: $index, scroll: scroll)
            .toolbarVisibility(.hidden, for: .tabBar)
    }
}

/// How far down each open story is. Kept apart from the views, because it changes many
/// times a second while scrolling.
@MainActor
@Observable
final class ReaderScroll {
    var progress: [String: Double] = [:]
    /// Scrolling down hides the buttons, and scrolling up brings them back.
    var hidesButtons = false
    /// The paragraph at the top of the screen.
    @ObservationIgnored var places: [String: Int] = [:]
    @ObservationIgnored var current = ""
}

private struct ReaderScreen: View {
    var uids: [String]
    @Binding var index: Int
    var scroll: ReaderScroll

    @Environment(Library.self) private var library
    @Environment(\.colorScheme) private var scheme
    @Environment(\.scenePhase) private var phase
    @Query private var matches: [Article]
    @AppStorage("readerTheme") private var theme = ReaderTheme.auto
    @AppStorage("readerFont") private var font = ReaderFont.serif
    @AppStorage("readerSize") private var size = 19.0
    @AppStorage(FullText.settingKey) private var showsFull = true
    @State private var isLoading = false
    @State private var hasFailed = false
    @State private var opened: String?
    @State private var signIn: WebLink?
    @State private var showsText = false

    private var uid: String { uids[index] }

    init(uids: [String], index: Binding<Int>, scroll: ReaderScroll) {
        self.uids = uids
        _index = index
        self.scroll = scroll
        let uid = uids[index.wrappedValue]
        _matches = Query(filter: #Predicate<Article> { $0.uid == uid })
    }

    var body: some View {
        let article = matches.first
        StoryPager(uids: uids, index: $index) { uid in
            AnyView(ReaderPageView(uid: uid, scroll: scroll)
                .environment(library)
                .modelContainer(library.container))
        }
        .overlay(alignment: .bottom) { if !scroll.hidesButtons { fade } }
        .ignoresSafeArea()
        .overlay(alignment: .bottom) { status(article) }
        .overlay(alignment: .bottom) { ProgressLine(uid: uid, scroll: scroll) }
        .animation(.smooth(duration: 0.25), value: scroll.hidesButtons)
        .background(theme.background(scheme).ignoresSafeArea())
        .toolbarColorScheme(theme.isDark(scheme) ? .dark : .light, for: .navigationBar, .bottomBar)
        .toolbarVisibility(scroll.hidesButtons ? .hidden : .visible, for: .bottomBar)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { buttons(article) }
        .task(id: "\(uid)|\(showsFull)|\(article?.fullVersion ?? -1)") { await load(article) }
        .onChange(of: uid, initial: true) { old, new in open(new, after: old) }
        .onChange(of: phase) { if phase != .active { rememberPlaces() } }
        .onDisappear {
            rememberPlaces()
            library.openStory = nil
            // So the widget stops showing what has just been read.
            Task { await WidgetFeed.publish(library) }
        }
        .onAppear {
            library.openStory = uid
            #if DEBUG
            if Demo.showText { showsText = true }
            #endif
        }
        .onChange(of: Router.shared.opened) {
            showsText = false
            signIn = nil
        }
        .sheet(isPresented: $showsText) {
            TextOptionsView(theme: $theme, font: $font, size: $size)
        }
        .fullScreenCover(item: $signIn, onDismiss: {
            guard showsFull, let article = matches.first else { return }
            Task { await load(article, again: true) }
        }) { SignInView(url: $0.url) }
    }

    /// Fades the text out so the glass buttons stay readable.
    private var fade: some View {
        let paper = theme.background(scheme)
        return LinearGradient(stops: [.init(color: paper.opacity(0), location: 0), .init(color: paper.opacity(0.94), location: 0.5),
                                      .init(color: paper, location: 1)], startPoint: .top, endPoint: .bottom)
            .frame(height: 130)
            .allowsHitTesting(false)
            .transition(.opacity)
    }

    @ViewBuilder
    private func status(_ article: Article?) -> some View {
        if isLoading || hasFailed {
            HStack(spacing: 10) {
                if isLoading {
                    ProgressView()
                    Text("Getting the full story")
                } else {
                    Text("Couldn’t get the full story")
                    Button("Try again") { Task { await load(article, again: true) } }.fontWeight(.semibold)
                }
            }
            .font(.subheadline)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .glassEffect()
            .padding(.bottom, 8)
        }
    }

    @ToolbarContentBuilder
    private func buttons(_ article: Article?) -> some ToolbarContent {
        ToolbarItemGroup(placement: .topBarTrailing) {
            if let url = article?.linkURL { ShareLink(item: url) }
            if let article {
                Menu("More", systemImage: "ellipsis") {
                    ReadButton(article: article)
                    if let url = article.linkURL {
                        Button("Open in browser", systemImage: "arrow.up.forward.app") { UIApplication.shared.open(url) }
                    }
                }
            }
        }
        ToolbarItemGroup(placement: .bottomBar) {
            if let article {
                SaveButton(article: article).sensoryFeedback(.selection, trigger: article.isSaved)
                if let url = article.linkURL {
                    // For subscriptions: sign in once and full stories load.
                    Button("Open page or sign in", systemImage: "globe") { signIn = WebLink(url: url) }
                }
            }
            Button("Text options", systemImage: "textformat.size") { showsText = true }
        }
        ToolbarSpacer(.flexible, placement: .bottomBar)
        ToolbarItemGroup(placement: .bottomBar) {
            Button("Previous story", systemImage: "chevron.left") { index -= 1 }.disabled(index == 0)
            Button("Next story", systemImage: "chevron.right") { index += 1 }.disabled(index + 1 >= uids.count)
        }
    }

    private func open(_ uid: String, after old: String) {
        if old != uid { rememberPlaces() }
        scroll.current = uid
        scroll.hidesButtons = false
        library.openStory = uid
        isLoading = false
        hasFailed = false
        // Not again after switching tabs, or "Mark as unread" would be undone.
        guard opened != uid else { return }
        opened = uid
        if let article = library.article(uid) { library.markRead([article]) }
    }

    private func load(_ article: Article?, again: Bool = false) async {
        guard showsFull, let article, article.uid == uid else { return }
        let uid = article.uid
        hasFailed = false
        isLoading = again || article.fullHTML == nil && !library.isSettled(article)
        let result = await library.loadFullText(for: article, again: again)
        // Someone may have moved on to another story by now.
        guard uid == self.uid, !Task.isCancelled else { return }
        isLoading = false
        hasFailed = result == .failed && article.fullHTML == nil
        // The next one is ready by the time this one has been read.
        guard index + 1 < uids.count, let next = library.article(uids[index + 1]) else { return }
        await library.preload([next])
    }

    private func rememberPlaces() {
        for (uid, place) in scroll.places {
            guard let article = library.article(uid) else { continue }
            // A finished story starts from the top next time.
            article.set(\.place, to: scroll.progress[uid] ?? 0 > 0.97 ? 0 : place)
        }
        scroll.places = [:]
        library.save()
    }
}

/// A thin line that shows how much is left, while the buttons are out of the way.
private struct ProgressLine: View {
    var uid: String
    var scroll: ReaderScroll

    var body: some View {
        if scroll.hidesButtons {
            let progress = scroll.progress[uid] ?? 0
            Capsule().fill(Color.primary.opacity(0.14))
                .overlay(alignment: .leading) {
                    GeometryReader { area in
                        Capsule().fill(Color.signal).frame(width: max(3, area.size.width * progress))
                    }
                }
                .frame(height: 3)
                .padding(.horizontal, 28)
                .padding(.bottom, 2)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
                .transition(.opacity)
        }
    }
}

/// One story. The pager also makes the pages next to the one on screen, so nothing here
/// may count as reading it.
private struct ReaderPageView: View {
    var scroll: ReaderScroll

    @Environment(Library.self) private var library
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var typeSize
    @Query private var matches: [Article]
    @Query private var highlights: [Highlight]
    @AppStorage("readerTheme") private var theme = ReaderTheme.auto
    @AppStorage("readerFont") private var font = ReaderFont.serif
    @AppStorage("readerSize") private var size = 19.0
    @AppStorage(FullText.settingKey) private var showsFull = true
    @State private var link: WebLink?
    @State private var chosen: Highlight?

    init(uid: String, scroll: ReaderScroll) {
        self.scroll = scroll
        _matches = Query(filter: #Predicate<Article> { $0.uid == uid })
        _highlights = Query(filter: #Predicate<Highlight> { $0.articleUID == uid }, sort: \Highlight.created)
    }

    var body: some View {
        if let article = matches.first {
            page(article)
        } else {
            ContentUnavailableView("This story is no longer available", systemImage: "doc")
        }
    }

    private func page(_ article: Article) -> some View {
        // Reading the type size here rebuilds the styles when it changes.
        let _ = typeSize
        let full = showsFull && article.fullHTML != nil
        return ArticleWebView(
            story: article.uid,
            version: full ? article.fullHTML?.utf8.count ?? 0 : 0,
            css: ReaderPage.css(theme: theme, font: font, size: size),
            content: { ReaderPage.story(article, full: full) },
            base: article.linkURL,
            hasHero: article.leadImage(full: full) != nil,
            place: { article.place },
            marks: highlights.map { .init(key: $0.key, quote: $0.quote, occurrence: $0.occurrence) },
            scroll: scroll,
            onLink: open,
            onHighlight: { quote, occurrence in library.highlight(article, quote: quote, occurrence: occurrence) })
        .overlay(alignment: .top) {
            // White buttons need something darker behind them when the lead picture is pale.
            if article.image != nil, theme.isDark(scheme) {
                LinearGradient(colors: [.black.opacity(0.6), .black.opacity(0.4), .clear], startPoint: .top, endPoint: .bottom)
                    .frame(height: 170)
                    .allowsHitTesting(false)
            }
        }
        .background(theme.background(scheme))
        .ignoresSafeArea()
        .fullScreenCover(item: $link) { SafariView(link: $0).ignoresSafeArea() }
        .sheet(item: $chosen) { HighlightView(highlight: $0) }
        .onChange(of: Router.shared.opened) {
            link = nil
            chosen = nil
        }
    }

    private func open(_ url: URL) {
        switch url.scheme?.lowercased() {
        case "http", "https": link = WebLink(url: url)
        case "mailto": UIApplication.shared.open(url)
        case ArticleWebView.markScheme:
            let key = url.absoluteString.dropFirst(ArticleWebView.markScheme.count + 1)
            chosen = highlights.first { $0.key == key }
        default: break
        }
    }
}

struct TextOptionsView: View {
    @Binding var theme: ReaderTheme
    @Binding var font: ReaderFont
    @Binding var size: Double
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                HStack {
                    Text("Text options").font(.title3.bold()).accessibilityAddTraits(.isHeader)
                    Spacer()
                    Button("Close", systemImage: "xmark") { dismiss() }
                        .labelStyle(.iconOnly).buttonStyle(.glass).buttonBorderShape(.circle).controlSize(.large)
                }
                HStack(spacing: 14) {
                    Text("A").font(.system(size: 16, design: .serif)).accessibilityHidden(true)
                    Slider(value: $size, in: 15...27, step: 1) { Text("Text size") }.tint(.signal)
                    Text("A").font(.system(size: 27, design: .serif)).accessibilityHidden(true)
                }
                HStack(spacing: 6) {
                    ForEach(ReaderFont.allCases) { option in
                        Button { font = option } label: {
                            VStack(spacing: 2) {
                                Text("Aa").font(.system(.title2, design: option.design, weight: .semibold))
                                Text(option.name).font(.caption).lineLimit(1).minimumScaleFactor(0.7)
                            }
                            .frame(maxWidth: .infinity, minHeight: 62)
                            .background(font == option ? Color.primary.opacity(0.12) : .clear, in: .rect(cornerRadius: 16))
                            .contentShape(.rect)
                        }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("\(option.name) font")
                        .accessibilityAddTraits(font == option ? [.isButton, .isSelected] : .isButton)
                    }
                }
                HStack(spacing: 8) {
                    ForEach(ReaderTheme.allCases) { option in
                        Button { theme = option } label: {
                            Text(option.name).font(.subheadline.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7)
                                .foregroundStyle(option.ink(scheme))
                                .frame(maxWidth: .infinity, minHeight: 48)
                                .background(option.background(scheme), in: .rect(cornerRadius: 16))
                                .overlay {
                                    RoundedRectangle(cornerRadius: 16)
                                        .strokeBorder(theme == option ? Color.signal : Color.primary.opacity(0.15),
                                                      lineWidth: theme == option ? 2.5 : 1)
                                }
                        }
                        .accessibilityLabel("\(option.name) theme")
                        .accessibilityAddTraits(theme == option ? .isSelected : [])
                    }
                }
            }
            .buttonStyle(.plain)
            .padding(20)
        }
        .scrollBounceBehavior(.basedOnSize)
        .presentationDetents([.height(320), .medium])
        .presentationBackgroundInteraction(.enabled(upThrough: .height(320)))
    }
}

struct WebLink: Identifiable {
    var url: URL
    var id: String { url.absoluteString }
}

private struct SafariView: UIViewControllerRepresentable {
    var link: WebLink
    func makeUIViewController(context: Context) -> SFSafariViewController {
        SFSafariViewController(url: link.url)
    }
    func updateUIViewController(_ controller: SFSafariViewController, context: Context) {}
}
