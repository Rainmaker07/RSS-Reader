import SwiftUI
import WebKit

/// Shows a story's text. Nothing in it can run; the small scripts here are Horizon's own.
struct ArticleWebView: UIViewRepresentable {
    static let markScheme = "horizon-mark"
    /// Shared by every page, so a picture is only fetched once. Nothing is kept on the iPhone.
    private static let pictures = WKWebsiteDataStore.nonPersistent()

    struct Mark: Equatable {
        var key: String
        var quote: String
        var occurrence: Int
    }

    var story: String
    /// Changes when the full story replaces the feed's text.
    var version: Int
    var css: String
    var content: () -> ReaderPage.Story
    var base: URL?
    var hasHero: Bool
    /// The paragraph to carry on from.
    var place: () -> Int
    var marks: [Mark]
    var scroll: ReaderScroll
    var onLink: (URL) -> Void
    var onHighlight: (String, Int) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(scroll: scroll) }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = Self.pictures
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        config.setURLSchemeHandler(SavedPictures.Handler(), forURLScheme: SavedPictures.scheme)
        let view = SelectableWebView(frame: .zero, configuration: config)
        view.isOpaque = false
        view.backgroundColor = .clear
        view.navigationDelegate = context.coordinator
        view.onHighlight = { [weak coordinator = context.coordinator, weak view] in
            if let view { coordinator?.highlightSelection(in: view) }
        }
        context.coordinator.follow(view)
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {
        let c = context.coordinator
        c.onLink = onLink
        c.onHighlight = onHighlight
        // Lead pictures run up behind the glass buttons.
        view.scrollView.contentInsetAdjustmentBehavior = hasHero ? .never : .always
        c.content = content
        c.base = base
        c.savedPlace = place
        let hasNewMarks = c.marks != marks
        c.marks = marks
        if c.story != story || c.version != version {
            c.keepPlace = c.story == story
            c.story = story
            c.version = version
            c.css = css
            c.load(view)
        } else {
            if c.css != css {
                c.css = css
                if !c.isLoading { c.applyStyles(view) }
            }
            if hasNewMarks, !c.isLoading { c.applyMarks(view) }
        }
    }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate {
        var story = ""
        var version = 0
        var css = ""
        var content: (() -> ReaderPage.Story)?
        private var building: Task<Void, Never>?
        var base: URL?
        var marks: [Mark] = []
        var savedPlace: () -> Int = { 0 }
        var keepPlace = false
        var isLoading = false
        var onLink: (URL) -> Void = { _ in }
        var onHighlight: (String, Int) -> Void = { _, _ in }
        private let scroll: ReaderScroll
        private var offset: CGFloat = 0
        private var watch: NSKeyValueObservation?
        private var lastY: CGFloat = 0
        private var settling: Task<Void, Never>?

        init(scroll: ReaderScroll) { self.scroll = scroll }

        func load(_ view: WKWebView) {
            let area = view.scrollView
            offset = keepPlace ? area.contentOffset.y + area.adjustedContentInset.top : 0
            isLoading = true
            guard let story = content?() else { return }
            let css = css
            building?.cancel()
            building = Task { [weak self, weak view] in
                let html = await Task.detached(priority: .userInitiated) { ReaderPage.html(story, css: css) }.value
                guard !Task.isCancelled, let self, let view else { return }
                // The page before may have finished while this one was being made.
                isLoading = true
                view.loadHTMLString(html, baseURL: story.base)
            }
        }

        // MARK: Scrolling

        func follow(_ view: WKWebView) {
            watch = view.scrollView.observe(\.contentOffset) { [weak self, weak view] _, _ in
                MainActor.assumeIsolated {
                    if let self, let view { self.didScroll(view) }
                }
            }
        }

        private func didScroll(_ view: WKWebView) {
            let area = view.scrollView
            // Only a finger counts, not the page moving itself.
            guard area.isTracking || area.isDecelerating, !isLoading, scroll.current == story else { return }
            let y = area.contentOffset.y
            let length = area.contentSize.height - area.bounds.height
            let progress = length > 0 ? min(1, max(0, y / length)) : 1
            if abs(progress - (scroll.progress[story] ?? 0)) > 0.003 { scroll.progress[story] = progress }

            let isAtEdge = y < 60 || progress > 0.985
            if isAtEdge || UIAccessibility.isVoiceOverRunning {
                setHidden(false)
                lastY = y
            } else if abs(y - lastY) > 14 {
                setHidden(y > lastY)
                lastY = y
            }

            settling?.cancel()
            settling = Task { [weak self, weak view] in
                try? await Task.sleep(for: .milliseconds(400))
                guard !Task.isCancelled, let self, let view else { return }
                await self.notePlace(view)
            }
        }

        private func setHidden(_ hidden: Bool) {
            if scroll.hidesButtons != hidden { scroll.hidesButtons = hidden }
        }

        private static let blocks = "[...document.querySelectorAll('main p, main h2, main h3, main h4, main li, main blockquote, main figure, main pre')]"

        /// Paragraphs, not distances: those change with the text size.
        private func notePlace(_ view: WKWebView) async {
            let story = story
            let script = "return \(Self.blocks).findIndex(e => e.getBoundingClientRect().bottom > 110)"
            guard let place = try? await view.callAsyncJavaScript(script, contentWorld: .defaultClient) as? Int else { return }
            scroll.places[story] = max(0, place)
        }

        // MARK: Highlights

        func highlightSelection(in view: WKWebView) {
            let script = """
            const selection = getSelection();
            if (!selection.rangeCount || selection.isCollapsed) return null;
            const quote = selection.toString().trim();
            const bare = text => text.replace(/\\s+/g, '');
            const wanted = bare(quote);
            if (!wanted) return null;
            const range = selection.getRangeAt(0);
            const before = document.createRange();
            before.selectNodeContents(document.querySelector('main'));
            before.setEnd(range.startContainer, range.startOffset);
            const start = bare(before.toString()).length;
            const all = bare(document.querySelector('main').textContent);
            let occurrence = 0;
            for (let at = all.indexOf(wanted); at >= 0 && at < start; at = all.indexOf(wanted, at + 1)) occurrence++;
            selection.removeAllRanges();
            return { quote, occurrence };
            """
            Task {
                guard let found = try? await view.callAsyncJavaScript(script, contentWorld: .defaultClient) as? [String: Any],
                      let quote = found["quote"] as? String, let occurrence = found["occurrence"] as? Int else { return }
                onHighlight(quote, occurrence)
            }
        }

        func applyMarks(_ view: WKWebView) {
            let script = """
            const main = document.querySelector('main');
            main.querySelectorAll('a.mark').forEach(mark => mark.replaceWith(...mark.childNodes));
            main.normalize();
            for (const { key, quote, occurrence } of marks) {
                const walker = document.createTreeWalker(main, NodeFilter.SHOW_TEXT);
                let text = '';
                const spots = [];
                while (walker.nextNode()) {
                    const node = walker.currentNode;
                    for (let i = 0; i < node.data.length; i++) {
                        if (/\\s/.test(node.data[i])) continue;
                        text += node.data[i];
                        spots.push([node, i]);
                    }
                }
                const wanted = quote.replace(/\\s+/g, '');
                let at = -1;
                for (let i = 0; i <= occurrence; i++) {
                    const next = text.indexOf(wanted, at + 1);
                    if (next < 0) break;
                    at = next;
                }
                if (at < 0 || !wanted) continue;
                // A passage can run through links and across paragraphs.
                const pieces = new Map();
                for (const [node, i] of spots.slice(at, at + wanted.length)) {
                    pieces.set(node, [pieces.has(node) ? pieces.get(node)[0] : i, i]);
                }
                for (const [node, [from, to]] of pieces) {
                    const range = document.createRange();
                    range.setStart(node, from);
                    range.setEnd(node, to + 1);
                    const mark = document.createElement('a');
                    mark.className = 'mark';
                    mark.href = scheme + ':' + key;
                    range.surroundContents(mark);
                }
            }
            """
            let list = marks.map { ["key": $0.key, "quote": $0.quote, "occurrence": $0.occurrence] as [String: Any] }
            run(script, ["marks": list, "scheme": ArticleWebView.markScheme], in: view)
        }

        // MARK: Page

        /// Swaps the stylesheet in place so changing text size keeps your spot.
        func applyStyles(_ view: WKWebView) {
            run("document.getElementById('reader').textContent = css", ["css": css], in: view)
        }

        private func run(_ script: String, _ arguments: [String: Any], in view: WKWebView) {
            view.callAsyncJavaScript(script, arguments: arguments, in: nil, in: .defaultClient)
        }

        /// iOS ends the web process when memory runs low, which leaves a blank page.
        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            keepPlace = true
            load(webView)
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            isLoading = false
            applyStyles(webView)
            if !marks.isEmpty { applyMarks(webView) }
            let place = savedPlace()
            if keepPlace {
                if offset > 40 { run("window.scrollTo(0, y)", ["y": offset], in: webView) }
            } else if place > 2, webView.scrollView.contentOffset.y < 60 {
                run("const e = \(Self.blocks)[place]; if (e) window.scrollTo(0, e.getBoundingClientRect().top + scrollY - 110)",
                    ["place": place], in: webView)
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

/// Adds Highlight to the menu that appears over selected text.
private final class SelectableWebView: WKWebView {
    var onHighlight: () -> Void = {}

    override func buildMenu(with builder: any UIMenuBuilder) {
        super.buildMenu(with: builder)
        let highlight = UIAction(title: "Highlight", image: UIImage(systemName: "highlighter")) { [weak self] _ in self?.onHighlight() }
        builder.insertSibling(UIMenu(options: .displayInline, children: [highlight]), beforeMenu: .standardEdit)
    }
}
