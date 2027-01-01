import Foundation
import WebKit

struct FullArticle: Sendable {
    var html: String
    var image: String?
    /// Counts only the page's own text, not lines added back from the feed.
    var words: Int
    var page: String?
}

/// Reads the whole story from the publisher's own page, for feeds that only send
/// the first few lines. Pages load with the sign-ins made inside Horizon.
enum FullText {
    static let settingKey = "fullText"
    /// Raise this when Extract.js improves, so stories already read are cleaned up too.
    static let version = 6

    static func shouldFetch(link: URL, feedWords: Int, siteURL: String) -> Bool {
        guard ["http", "https"].contains(link.scheme?.lowercased()) else { return false }
        // An entry pointing at another site is commentary on that page, not a teaser
        // for it, unless it says next to nothing itself.
        if feedWords <= 15 { return true }
        guard let home = URL(string: siteURL) else { return true }
        return name(of: link) == name(of: home)
    }

    /// "bbc" for both www.bbc.com and feeds.bbci.co.uk's site, www.bbc.co.uk.
    static func name(of url: URL) -> String {
        let labels = (url.host() ?? "").lowercased().split(separator: ".")
        guard labels.count > 1 else { return String(labels.first ?? "") }
        let countryPair = labels.count > 2 && labels[labels.count - 1].count == 2 && labels[labels.count - 2].count <= 3
        return String(labels[labels.count - (countryPair ? 3 : 2)])
    }

    /// Menus and subscription notices add a little text, so the page has to
    /// hold clearly more than the feed did.
    static func isFuller(words: Int, than feedWords: Int) -> Bool {
        words > feedWords * 13 / 10 + 50
    }

    /// Cookie notices, robot checks and home pages can stand in for the story.
    /// The real one repeats at least some of the words the feed used.
    static func isAbout(_ text: String, page: String) -> Bool {
        func words(_ s: String) -> Set<String> {
            Set(s.lowercased().split { !$0.isLetter }.filter { $0.count >= 4 }.map(String.init))
        }
        let expected = words(text)
        // Too little to go on, or a language written without spaces.
        guard expected.count >= 4, HTMLText.unspacedCount(text) == 0 else { return true }
        return expected.intersection(words(page)).count * 10 >= expected.count * 3
    }
}

struct PageState {
    var words: Int
    /// The publisher says the story is for subscribers. Signed-in pages often begin with
    /// a teaser and add the rest later, so those always get the full wait.
    var isPaid: Bool
}

/// Notices when a page has clearly shown its whole story, even while adverts still load.
struct Settled {
    var needed: Int
    private var last = -1
    private var repeats = 0

    init(needed: Int) { self.needed = needed }

    /// True once there is enough text and it has stopped growing for about a second.
    mutating func add(_ state: PageState) -> Bool {
        repeats = state.words == last ? repeats + 1 : 0
        last = state.words
        return !state.isPaid && state.words >= needed && repeats >= 4
    }
}

/// Loads one page off screen and runs Mozilla's Readability over it.
@MainActor
final class PageLoader: NSObject, WKNavigationDelegate {
    private let view: WKWebView
    private var status = 200
    /// When the page itself, rather than what it pulls in, began to arrive.
    private var arrived: ContinuousClock.Instant?
    /// Nothing arrived at all.
    private var isStuck = false

    /// Readability followed by our own clean-up.
    private static let script: String? = {
        let parts = ["Readability", "Extract"].compactMap { name in
            Bundle.main.url(forResource: name, withExtension: "js").flatMap { try? String(contentsOf: $0, encoding: .utf8) }
        }
        return parts.count == 2 ? parts.joined(separator: "\n") : nil
    }()

    /// Nobody sees this page, and only the addresses of its pictures are needed.
    private static let textOnly = Task { @MainActor () -> WKContentRuleList? in
        let rules = #"[{"trigger":{"url-filter":".*","resource-type":["image","media","font"]},"action":{"type":"block"}}]"#
        return try? await WKContentRuleListStore.default()?
            .compileContentRuleList(forIdentifier: "text-only", encodedContentRuleList: rules)
    }

    override init() {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        config.mediaTypesRequiringUserActionForPlayback = .all
        view = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 844), configuration: config)
        super.init()
        view.navigationDelegate = self
    }

    /// `feed` and `title` are what the feed showed, so none of it gets lost.
    static func article(at url: URL, feed: String = "", title: String = "") async -> FullArticle? {
        await attempt(feed: feed, title: title) { $0.load(URLRequest(url: url, timeoutInterval: 20)) }
    }

    static func article(in html: String, baseURL: URL?, feed: String = "", title: String = "") async -> FullArticle? {
        await attempt(feed: feed, title: title) { $0.loadHTMLString(html, baseURL: baseURL) }
    }

    /// Now and then iOS never gets a hidden page going. A fresh one nearly always works.
    private static func attempt(feed: String, title: String, load: (WKWebView) -> Void) async -> FullArticle? {
        for patience in [Duration.seconds(12), .seconds(25)] {
            let loader = PageLoader()
            if let rules = await textOnly.value { loader.view.configuration.userContentController.add(rules) }
            load(loader.view)
            let article = await loader.read(feed: feed, title: title, patience: patience)
            if article != nil || !loader.isStuck { return article }
        }
        return nil
    }

    private func read(feed: String, title: String, patience: Duration) async -> FullArticle? {
        defer { view.stopLoading() }
        do {
            let clock = ContinuousClock()
            let start = clock.now
            var settled = Settled(needed: max(300, HTMLText.wordCount(HTMLText.plain(feed)) * 13 / 10 + 50))
            var isEarly = false
            while view.isLoading {
                try await Task.sleep(for: .milliseconds(200))
                guard let arrived else {
                    // Nothing yet: a slow connection, or the web engine still starting up.
                    if clock.now - start > patience {
                        isStuck = true
                        return nil
                    }
                    continue
                }
                // Some pages never stop loading adverts. The story is there long before.
                let waited = clock.now - arrived
                if waited > .seconds(15) { break }
                guard let state = await pageState() else { continue }
                if waited > .seconds(6) { break }
                if settled.add(state) {
                    isEarly = true
                    break
                }
            }
            // Lets pages that build themselves with scripts finish.
            if !isEarly { try await Task.sleep(for: .seconds(1)) }

            guard status < 400, let script = Self.script else { return nil }
            // A separate world, so the page's own scripts can't interfere.
            let result = try await view.callAsyncJavaScript(script, arguments: ["feed": feed, "title": title],
                                                            contentWorld: .defaultClient)
            guard let found = result as? [String: Any], let html = found["html"] as? String else { return nil }
            let page = found["page"] as? String ?? ""
            return FullArticle(html: html, image: HTMLText.resolve(found["image"] as? String ?? "", base: nil),
                               words: HTMLText.wordCount(page), page: page)
        } catch {
            return nil
        }
    }

    /// Nil until the page itself has been read to its end.
    private func pageState() async -> PageState? {
        let script = """
        if (document.readyState === 'loading') return null;
        const words = [...document.querySelectorAll('p')].reduce((n, p) => n + (p.textContent.match(/\\S+/g) || []).length, 0);
        const isPaid = [...document.querySelectorAll('script[type="application/ld+json"]')]
            .some(s => /"isAccessibleForFree"\\s*:\\s*"?false/i.test(s.textContent));
        return { words, isPaid };
        """
        guard let state = try? await view.callAsyncJavaScript(script, contentWorld: .defaultClient) as? [String: Any],
              let words = state["words"] as? Int else { return nil }
        return PageState(words: words, isPaid: state["isPaid"] as? Bool ?? false)
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) { arrived = .now }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
        // Pages may not open other apps.
        let scheme = action.request.url?.scheme?.lowercased() ?? ""
        decisionHandler(["http", "https", "about", "blob", "data"].contains(scheme) ? .allow : .cancel)
    }

    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse,
                 decisionHandler: @escaping @MainActor (WKNavigationResponsePolicy) -> Void) {
        if response.isForMainFrame { status = (response.response as? HTTPURLResponse)?.statusCode ?? 200 }
        decisionHandler(response.canShowMIMEType ? .allow : .cancel)
    }
}
