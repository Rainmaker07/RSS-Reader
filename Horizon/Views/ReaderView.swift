import SafariServices
import SwiftData
import SwiftUI
import WebKit

struct ReaderView: View {
    @State private var route: ReaderRoute
    init(route: ReaderRoute) { _route = State(initialValue: route) }

    var body: some View {
        ReaderPageView(uid: route.uids[route.index],
                       next: route.index + 1 < route.uids.count ? { route.index += 1 } : nil)
            .id(route.index)
    }
}

private struct ReaderPageView: View {
    var next: (() -> Void)?

    @Environment(Library.self) private var library
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var typeSize
    @Query private var matches: [Article]
    @AppStorage("readerTheme") private var theme = ReaderTheme.auto
    @AppStorage("readerFont") private var font = ReaderFont.serif
    @AppStorage("readerSize") private var size = 19.0
    @AppStorage(FullText.settingKey) private var showsFull = true
    @State private var isLoadingFull = false
    @State private var hasOpened = false
    @State private var signIn: WebLink?
    @State private var showsText = false
    @State private var link: WebLink?

    init(uid: String, next: (() -> Void)?) {
        self.next = next
        _matches = Query(filter: #Predicate<Article> { $0.uid == uid })
    }

    var body: some View {
        Group {
            if let article = matches.first {
                page(article)
            } else {
                ContentUnavailableView("This story is no longer available", systemImage: "doc")
            }
        }
        .toolbarVisibility(.hidden, for: .tabBar)
    }

    private func page(_ article: Article) -> some View {
        // Reading the type size here rebuilds the styles when it changes.
        let _ = typeSize
        let full = showsFull && article.fullHTML != nil
        return ArticleWebView(story: article.uid, version: full ? article.fullHTML?.utf8.count ?? 0 : 0,
                              css: ReaderPage.css(theme: theme, font: font, size: size),
                              html: { ReaderPage.html(for: article, css: $0, full: full) },
                              base: article.linkURL, hasHero: article.leadImage(full: full) != nil) { url in
            if ["http", "https"].contains(url.scheme?.lowercased()) {
                link = WebLink(url: url)
            } else if url.scheme == "mailto" {
                UIApplication.shared.open(url)
            }
        }
        .overlay(alignment: .bottom) {
            // Fades the text out so the glass buttons stay readable.
            let paper = theme.background(scheme)
            LinearGradient(stops: [.init(color: paper.opacity(0), location: 0), .init(color: paper.opacity(0.94), location: 0.5),
                                   .init(color: paper, location: 1)], startPoint: .top, endPoint: .bottom)
                .frame(height: 130)
                .allowsHitTesting(false)
        }
        .overlay(alignment: .top) {
            // White buttons need something darker behind them when the lead picture is pale.
            if article.image != nil, theme.isDark(scheme) {
                LinearGradient(colors: [.black.opacity(0.6), .black.opacity(0.4), .clear], startPoint: .top, endPoint: .bottom)
                    .frame(height: 170)
                    .allowsHitTesting(false)
            }
        }
        .ignoresSafeArea()
        .overlay(alignment: .bottom) {
            if isLoadingFull {
                HStack(spacing: 8) {
                    ProgressView()
                    Text("Getting the full story").font(.subheadline)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .glassEffect()
                .padding(.bottom, 8)
            }
        }
        .task(id: "\(showsFull)|\(article.fullVersion)") { await loadFull(article) }
        .background(theme.background(scheme).ignoresSafeArea())
        .toolbarColorScheme(theme.isDark(scheme) ? .dark : .light, for: .navigationBar, .bottomBar)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu("More", systemImage: "ellipsis") {
                    Button(article.isRead ? "Mark as unread" : "Mark as read",
                           systemImage: article.isRead ? "circle.fill" : "checkmark") {
                        library.markRead([article], !article.isRead)
                    }
                    if let url = article.linkURL {
                        Button("Open website", systemImage: "safari") { link = WebLink(url: url) }
                    }
                }
            }
            ToolbarItemGroup(placement: .bottomBar) {
                Button(article.isSaved ? "Remove from Saved" : "Save", systemImage: article.isSaved ? "bookmark.fill" : "bookmark") {
                    library.toggleSaved(article)
                }
                .sensoryFeedback(.selection, trigger: article.isSaved)
                if let url = article.linkURL {
                    // For subscriptions: sign in once and full stories load.
                    Button("Open page or sign in", systemImage: "globe") { signIn = WebLink(url: url) }
                }
                Button("Text options", systemImage: "textformat.size") { showsText = true }
                if let url = article.linkURL { ShareLink(item: url) }
            }
            ToolbarSpacer(.flexible, placement: .bottomBar)
            ToolbarItem(placement: .bottomBar) {
                Button("Next story", systemImage: "chevron.right") { next?() }.disabled(next == nil)
            }
        }
        .sheet(isPresented: $showsText) {
            TextOptionsView(theme: $theme, font: $font, size: $size)
        }
        .fullScreenCover(item: $link) { SafariView(link: $0).ignoresSafeArea() }
        .fullScreenCover(item: $signIn, onDismiss: {
            if showsFull { Task { await loadFull(article, again: true) } }
        }) { SignInView(url: $0.url) }
        .onAppear {
            // Not again after switching tabs, or "Mark as unread" would be undone.
            if !hasOpened { library.markRead([article]) }
            hasOpened = true
            #if DEBUG
            if Demo.showText { showsText = true }
            #endif
        }
    }

    private func loadFull(_ article: Article, again: Bool = false) async {
        guard showsFull else { return }
        isLoadingFull = article.fullHTML == nil || again
        await library.loadFullText(for: article, again: again)
        isLoadingFull = false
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

private struct ArticleWebView: UIViewRepresentable {
    var story: String
    /// Changes when the full story replaces the feed's text.
    var version: Int
    var css: String
    var html: (String) -> String
    var base: URL?
    var hasHero: Bool
    var onLink: (URL) -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        let view = WKWebView(frame: .zero, configuration: config)
        view.isOpaque = false
        view.backgroundColor = .clear
        view.navigationDelegate = context.coordinator
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {
        let c = context.coordinator
        c.onLink = onLink
        // Lead pictures run up behind the glass buttons.
        view.scrollView.contentInsetAdjustmentBehavior = hasHero ? .never : .always
        c.html = html
        c.base = base
        if c.story != story || c.version != version {
            c.keepPlace = c.story == story
            c.story = story
            c.version = version
            c.css = css
            c.load(view)
        } else if c.css != css {
            c.css = css
            if !c.isLoading { c.applyStyles(view) }
        }
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        var story: String?
        var version = 0
        var css = ""
        var html: (String) -> String = { _ in "" }
        var base: URL?
        var keepPlace = false
        var isLoading = false
        var onLink: (URL) -> Void = { _ in }
        private var place: CGFloat = 0

        func load(_ view: WKWebView) {
            let scroll = view.scrollView
            place = keepPlace ? scroll.contentOffset.y + scroll.adjustedContentInset.top : 0
            isLoading = true
            view.loadHTMLString(html(css), baseURL: base)
        }

        /// iOS ends the web process when memory runs low, which leaves a blank page.
        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            keepPlace = true
            load(webView)
        }

        /// Swaps the stylesheet in place so changing text size keeps your spot.
        func applyStyles(_ view: WKWebView) {
            view.callAsyncJavaScript("document.getElementById('reader').textContent = css",
                                     arguments: ["css": css], in: nil, in: .defaultClient)
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            isLoading = false
            applyStyles(webView)
            if place > 40 {
                webView.callAsyncJavaScript("window.scrollTo(0, y)", arguments: ["y": place], in: nil, in: .defaultClient)
            }
        }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
            if action.navigationType == .linkActivated {
                guard let url = action.request.url else { return decisionHandler(.cancel) }
                // Footnotes and other jumps within the story.
                if url.fragment() != nil, let base, bare(url) == bare(base) { return decisionHandler(.allow) }
                onLink(url)
                decisionHandler(.cancel)
            } else {
                // Only the page we built may load; redirects and frames may not.
                decisionHandler(isLoading && action.targetFrame?.isMainFrame == true ? .allow : .cancel)
            }
        }

        private func bare(_ url: URL) -> String {
            String(url.absoluteString.prefix { $0 != "#" })
        }
    }
}
