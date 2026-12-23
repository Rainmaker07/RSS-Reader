import Foundation
import WebKit

struct FullArticle: Sendable {
    var html: String
    var words: Int
}

/// Reads the whole story from the publisher's own page, for feeds that only send
/// the first few lines. Pages load with the sign-ins made inside Horizon.
enum FullText {
    static let settingKey = "fullText"

    static func shouldFetch(link: URL, feedWords: Int, siteURL: String) -> Bool {
        guard ["http", "https"].contains(link.scheme?.lowercased()) else { return false }
        // A long entry pointing somewhere else is commentary on that page, not a
        // teaser for it, so it stays as written.
        if feedWords <= 60 { return true }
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
}

/// Loads one page off screen and runs Mozilla's Readability over it.
@MainActor
final class PageLoader: NSObject, WKNavigationDelegate {
    private let view: WKWebView

    override init() {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        config.mediaTypesRequiringUserActionForPlayback = .all
        view = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 844), configuration: config)
        super.init()
        view.navigationDelegate = self
    }

    static func article(at url: URL) async -> FullArticle? {
        let loader = PageLoader()
        loader.view.load(URLRequest(url: url, timeoutInterval: 20))
        return await loader.read()
    }

    static func article(in html: String, baseURL: URL?) async -> FullArticle? {
        let loader = PageLoader()
        loader.view.loadHTMLString(html, baseURL: baseURL)
        return await loader.read()
    }

    private func read() async -> FullArticle? {
        defer { view.stopLoading() }
        do {
            // Some pages never stop loading adverts, so give up waiting after 15 seconds.
            var waited = 0
            repeat {
                try await Task.sleep(for: .milliseconds(250))
                waited += 1
            } while view.isLoading && waited < 60
            // Lets pages that build themselves with scripts finish.
            try await Task.sleep(for: .seconds(1))

            guard let url = Bundle.main.url(forResource: "Readability", withExtension: "js") else { return nil }
            let script = try String(contentsOf: url, encoding: .utf8) + """

            const page = document.cloneNode(true);
            // Readability can mistake a site's menu trail for the start of the story.
            page.querySelectorAll('nav, select, [role="navigation"], [class*="breadcrumb" i], [id*="breadcrumb" i], [aria-label*="breadcrumb" i]')
                .forEach(e => { if (e !== page.body && !e.querySelector('article, h1')) e.remove(); });
            const found = new Readability(page).parse();
            return found ? found.content : null;
            """
            // A separate world, so the page's own scripts can't interfere.
            let result = try await view.callAsyncJavaScript(script, contentWorld: .defaultClient)
            guard let html = result as? String else { return nil }
            return FullArticle(html: html, words: HTMLText.wordCount(HTMLText.plain(html)))
        } catch {
            return nil
        }
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
        // Pages may not open other apps.
        let scheme = action.request.url?.scheme?.lowercased() ?? ""
        decisionHandler(["http", "https", "about", "blob", "data"].contains(scheme) ? .allow : .cancel)
    }
}
