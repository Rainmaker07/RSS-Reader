import Foundation
import WebKit

struct FullArticle: Sendable {
    var html: String
    var image: String?
    var words: Int
}

/// Reads the whole story from the publisher's own page, for feeds that only send
/// the first few lines. Pages load with the sign-ins made inside Horizon.
enum FullText {
    static let settingKey = "fullText"
    /// Raise this when Extract.js improves, so stories already read are cleaned up too.
    static let version = 3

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

    /// Paragraphs that open the feed's version but aren't in the full story, such as
    /// a summary. Without them, text already on screen would vanish when it loads.
    static func missingOpening(of feedHTML: String, title: String, in fullHTML: String) -> [String] {
        func words(_ s: String) -> [String] {
            s.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
        }
        let full = " " + words(HTMLText.plain(fullHTML)).joined(separator: " ") + " "
        let heading = words(title).joined(separator: " ")
        var missing: [String] = []
        for paragraph in HTMLText.paragraphs(feedHTML) {
            // The last word may be cut short, as in "agree …".
            let isCut = paragraph.hasSuffix("…") || paragraph.hasSuffix("...") || paragraph.hasSuffix("]")
            let all = words(paragraph)
            let start = (isCut ? all.dropLast() : all[...]).prefix(8).joined(separator: " ")
            guard all.count >= 6 || HTMLText.unspacedCount(paragraph) >= 12, !heading.hasPrefix(start) else { continue }
            if full.contains(" " + start) { break }
            let isNotice = paragraph.range(of: #"(?i)^(read|continue|see|view)\b.{0,40}\b(full|more|rest|reading)\b|appeared first on"#,
                                           options: .regularExpression) != nil
            if !isNotice { missing.append(paragraph) }
        }
        return missing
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

/// Loads one page off screen and runs Mozilla's Readability over it.
@MainActor
final class PageLoader: NSObject, WKNavigationDelegate {
    private let view: WKWebView
    private var status = 200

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

            guard status < 400,
                  let readability = Bundle.main.url(forResource: "Readability", withExtension: "js"),
                  let extract = Bundle.main.url(forResource: "Extract", withExtension: "js") else { return nil }
            let script = try String(contentsOf: readability, encoding: .utf8) + "\n"
                + String(contentsOf: extract, encoding: .utf8)
            // A separate world, so the page's own scripts can't interfere.
            let result = try await view.callAsyncJavaScript(script, contentWorld: .defaultClient)
            guard let found = result as? [String: Any], let html = found["html"] as? String else { return nil }
            return FullArticle(html: html, image: HTMLText.resolve(found["image"] as? String ?? "", base: nil),
                               words: HTMLText.wordCount(HTMLText.plain(html)))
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

    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse,
                 decisionHandler: @escaping @MainActor (WKNavigationResponsePolicy) -> Void) {
        if response.isForMainFrame { status = (response.response as? HTTPURLResponse)?.statusCode ?? 200 }
        decisionHandler(response.canShowMIMEType ? .allow : .cancel)
    }
}
