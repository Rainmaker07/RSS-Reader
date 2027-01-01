import SwiftUI
import UIKit

enum ReaderTheme: String, CaseIterable, Identifiable {
    case auto, light, soft, dark, black
    var id: Self { self }
    var name: String { self == .auto ? "Auto" : rawValue.capitalized }

    /// Background, text and secondary text.
    private var hex: (String, String, String) {
        switch self {
        case .auto, .light: ("#ffffff", "#14161a", "#5a606c")
        case .soft: ("#e4e8e6", "#26302c", "#4c5a54")
        case .dark: ("#1c1e23", "#ecedf0", "#a7acb8")
        case .black: ("#000000", "#e6e7ea", "#9da2ad")
        }
    }

    var css: String {
        func vars(_ t: (String, String, String)) -> String { "--bg:\(t.0);--ink:\(t.1);--dim:\(t.2)" }
        if self == .auto {
            return ":root{\(vars(hex))}@media(prefers-color-scheme:dark){:root{\(vars(Self.dark.hex))}}"
        }
        return ":root{\(vars(hex))}"
    }

    func isDark(_ system: ColorScheme) -> Bool {
        self == .auto ? system == .dark : self == .dark || self == .black
    }

    func background(_ system: ColorScheme) -> Color {
        Color(hex: (self == .auto && system == .dark ? Self.dark : self).hex.0)
    }
    func ink(_ system: ColorScheme) -> Color {
        Color(hex: (self == .auto && system == .dark ? Self.dark : self).hex.1)
    }
}

enum ReaderFont: String, CaseIterable, Identifiable {
    case serif, sans, rounded, mono
    var id: Self { self }
    var name: String {
        switch self {
        case .serif: "New York"
        case .sans: "SF Pro"
        case .rounded: "Rounded"
        case .mono: "Mono"
        }
    }
    var design: Font.Design {
        switch self {
        case .serif: .serif
        case .sans: .default
        case .rounded: .rounded
        case .mono: .monospaced
        }
    }
    var css: String {
        switch self {
        case .serif: "ui-serif, Georgia, serif"
        case .sans: "-apple-system, system-ui"
        case .rounded: "ui-rounded, -apple-system"
        case .mono: "ui-monospace, Menlo, monospace"
        }
    }
}

extension Color {
    init(hex: String) {
        let value = UInt32(hex.dropFirst(), radix: 16) ?? 0
        self.init(red: Double(value >> 16 & 255) / 255, green: Double(value >> 8 & 255) / 255, blue: Double(value & 255) / 255)
    }
}

/// Builds the page shown in the reader. Publisher scripts never run: the
/// policy below blocks them and the web view has JavaScript turned off.
enum ReaderPage {
    static func css(theme: ReaderTheme, font: ReaderFont, size: Double) -> String {
        let scaled = UIFontMetrics(forTextStyle: .body).scaledValue(for: size)
        return """
        \(theme.css)
        *{box-sizing:border-box}
        html{-webkit-text-size-adjust:100%}
        body{margin:0;background:var(--bg);color:var(--ink);font:\(Int(scaled))px/1.58 \(font.css);overflow-wrap:break-word}
        .hero{display:block;width:100%;aspect-ratio:1.18;max-height:62vh;object-fit:cover;border-radius:0}
        main{padding:22px 24px 140px;max-width:720px;margin:0 auto}
        .meta{font:14px/1.4 -apple-system;color:var(--dim);display:flex;justify-content:space-between;gap:16px;margin:0 0 12px}
        h1{font-size:1.68em;line-height:1.16;letter-spacing:-.018em;margin:0 0 .3em;font-weight:650}
        .by{font:15px/1.4 -apple-system;color:var(--dim);margin:0 0 1.4em}
        h2,h3,h4{line-height:1.25;margin:1.5em 0 .5em}h2{font-size:1.3em}h3,h4{font-size:1.1em}
        p,ul,ol,blockquote,figure,pre,table{margin:0 0 1.05em}
        ul,ol{padding-left:1.3em}li{margin-bottom:.4em}
        a{color:inherit;text-decoration-color:#f26b1d;text-decoration-thickness:2px;text-underline-offset:3px}
        img,video,svg{max-width:100%;height:auto;border-radius:14px}
        figure{margin-left:0;margin-right:0}figcaption,small{font:14px/1.45 -apple-system;color:var(--dim)}
        blockquote{margin-left:0;margin-right:0;padding-left:1.2em;font-style:italic;color:var(--dim)}
        pre,code{font-family:ui-monospace,Menlo,monospace;font-size:.85em}
        pre{overflow-x:auto;padding:14px;border-radius:14px;background:color-mix(in srgb,var(--ink) 8%,transparent)}
        table{display:block;overflow-x:auto;border-collapse:collapse;font-size:.9em}
        td,th{padding:8px 10px;border-bottom:1px solid color-mix(in srgb,var(--ink) 18%,transparent);text-align:left}
        a.mark{background:color-mix(in srgb,#f26b1d 28%,transparent);text-decoration:none;border-radius:4px;padding:.06em 0;-webkit-box-decoration-break:clone}
        a.video{position:relative;display:flex;align-items:flex-end;min-height:96px;margin:0 0 1.05em;border-radius:14px;overflow:hidden;background:#14161a;text-decoration:none}
        a.video img{width:100%;aspect-ratio:16/9;object-fit:cover;border-radius:0;opacity:.82}
        a.video span{position:absolute;left:14px;bottom:12px;padding:8px 14px;border-radius:99px;background:rgba(0,0,0,.68);color:#fff;font:600 15px/1.2 -apple-system}
        hr{border:0;height:1px;background:color-mix(in srgb,var(--ink) 18%,transparent);margin:2em 0}
        """
    }

    /// What the page is made from, so it can be put together away from the main thread.
    struct Story: Sendable {
        var title: String
        var feedTitle: String
        var author: String?
        var published: Date
        var minutes: Int?
        var body: String
        var isFull: Bool
        var image: String?
        var base: URL?
        var isSaved: Bool
    }

    @MainActor
    static func story(_ article: Article, full: Bool) -> Story {
        let fullHTML = full ? article.fullHTML : nil
        return Story(title: article.title, feedTitle: article.feedTitle, author: article.author, published: article.published,
                     minutes: article.minutes, body: fullHTML ?? article.html, isFull: fullHTML != nil,
                     image: article.leadImage(full: fullHTML != nil), base: article.linkURL, isSaved: article.isSaved)
    }

    @MainActor
    static func html(for article: Article, css: String, full: Bool = false) -> String {
        html(story(article, full: full), css: css)
    }

    static func html(_ article: Story, css: String) -> String {
        var body = HTMLText.replace(article.body, #"(?is)<(script|style|form|object)\b.*?</\1\s*>"#, "")
        body = HTMLText.replace(body, #"(?is)<button\b.*?</button\s*>|</?(?:meta|base|link|input)\b[^>]*>"#, "")
        // Colours and sizes meant for the publisher's page can be unreadable on ours.
        body = HTMLText.replace(body, #"(?i)(<[a-z][^>]*?)\sstyle\s*=\s*(?:"[^"]*"|'[^']*')"#, "$1")
        body = videoLinks(removeOpeningHeadline(from: article.isFull ? body : removeOpeningMenus(from: body)))
        if article.title.hasPrefix("APOD") {
            body = HTMLText.replace(body, #"(?i)<(p|div|h[2-6])\b[^>]*>(?:\s|<[^/][^>]*>)*(?:APOD|Astronomy Picture of the Day)(?:\s|</(?!\1\b)[^>]*>)*</\1\s*>"#, "")
        }
        var hero = ""
        if let image = article.image {
            hero = "<img class=\"hero\" alt=\"\" src=\"\(HTMLText.escape(image))\">"
            body = removeImage(image, from: body, base: article.base)
            // A page often repeats the lead picture at another size, under another address.
            if article.isFull { body = removeOpeningImage(from: body) }
        }
        if article.isSaved {
            hero = useStoredPictures(in: hero, base: article.base)
            body = useStoredPictures(in: body, base: article.base)
        }
        // A list may already have this picture, which also shows it without a connection.
        if !hero.contains(SavedPictures.scheme), let url = article.image.flatMap({ URL(string: $0) }),
           let name = ImageStore.storedName(url, pixels: 1200) {
            hero = "<img class=\"hero\" alt=\"\" src=\"\(SavedPictures.scheme)://cache/\(name)\">"
        }
        let date = article.published.formatted(date: .abbreviated, time: .shortened)
        let by = article.author.map { "<p class=\"by\">\(HTMLText.escape($0)), \(date)</p>" } ?? "<p class=\"by\">\(date)</p>"
        return """
        <!doctype html><html><head><meta charset="utf-8">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; img-src http: https: data: \(SavedPictures.scheme):; media-src http: https:; style-src 'unsafe-inline'">
        <meta name="viewport" content="width=device-width,initial-scale=1,viewport-fit=cover">
        <style id="reader">\(css)</style></head><body>\(hero)<main>
        <p class="meta"><span>\(HTMLText.escape(article.feedTitle))</span><span>\(article.minutes.map { "\($0) min read" } ?? "")</span></p>
        <h1>\(HTMLText.escape(article.title))</h1>\(by)
        \(body)</main></body></html>
        """
    }

    /// Every picture the story shows, for reading offline.
    @MainActor
    static func pictures(in article: Article) -> [String] {
        let full = article.fullHTML != nil
        let inside = HTMLText.tags("img", in: article.fullHTML ?? article.html).compactMap { tag in
            HTMLText.attribute("src", in: tag).flatMap { HTMLText.resolve($0, base: article.linkURL) }
        }
        var seen = Set<String>()
        return ([article.leadImage(full: full), article.image].compactMap { $0 } + inside.prefix(30)).filter { seen.insert($0).inserted }
    }

    /// Points pictures of a saved story at the copies on this iPhone.
    private static func useStoredPictures(in html: String, base: URL?) -> String {
        var html = html
        var found = false
        for tag in HTMLText.tags("img", in: html) {
            guard let address = HTMLText.attribute("src", in: tag).flatMap({ HTMLText.resolve($0, base: base) }),
                  let stored = SavedPictures.stored(address) else { continue }
            let alt = HTMLText.escape(HTMLText.attribute("alt", in: tag) ?? "")
            let style = HTMLText.attribute("class", in: tag) == "hero" ? " class=\"hero\"" : ""
            html = html.replacingOccurrences(of: tag, with: "<img\(style) alt=\"\(alt)\" src=\"\(stored)\">")
            found = true
        }
        // Other sizes of the same pictures would be chosen over the stored ones.
        return found ? HTMLText.replace(html, #"(?i)<source\b[^>]*srcset[^>]*>"#, "") : html
    }

    /// Avoids showing the lead picture twice.
    private static func removeImage(_ image: String, from html: String, base: URL?) -> String {
        for tag in HTMLText.tags("img", in: html) {
            if let src = HTMLText.attribute("src", in: tag), HTMLText.resolve(src, base: base) == image {
                guard let range = html.range(of: tag) else { return html }
                return html.replacingCharacters(in: range, with: "")
            }
        }
        return html
    }

    /// The headline is already above the story. NASA's feed even repeats another story's.
    private static func removeOpeningHeadline(from html: String) -> String {
        let html = HTMLText.replace(html, #"(?i)<p\b[^>]*>\s*\d+ min(?:ute)?s? read\s*</p>"#, "")
        guard let range = html.range(of: #"(?is)<h1\b[^>]*>.*?</h1\s*>"#, options: .regularExpression),
              HTMLText.plain(String(html[..<range.lowerBound])).count < 200 else { return html }
        return html.replacingCharacters(in: range, with: "")
    }

    /// NASA's feed includes the site's menu trail: short lists of links above the first
    /// real paragraph. Extract.js does the same for full stories.
    private static func removeOpeningMenus(from html: String) -> String {
        let paragraphs = html.ranges(of: #"(?is)<p\b[^>]*>.*?</p\s*>"#, options: .regularExpression)
        guard let opening = paragraphs.first(where: { HTMLText.wordCount(HTMLText.plain(String(html[$0]))) >= 15 })
        else { return html }
        var top = String(html[..<opening.lowerBound])
        for range in top.ranges(of: #"(?is)<([ou]l)\b[^>]*>.*?</\1\s*>"#, options: .regularExpression).reversed() {
            let list = String(top[range])
            let isShort = list.components(separatedBy: "<li").dropFirst()
                .allSatisfy { HTMLText.wordCount(HTMLText.plain("<li" + $0)) <= 12 }
            if isShort, list.contains("<a "), !list.contains("<img") { top.removeSubrange(range) }
        }
        return top + html[opening.lowerBound...]
    }

    private static func removeOpeningImage(from html: String) -> String {
        guard let tag = HTMLText.tags("img", in: html).first, let range = html.range(of: tag),
              HTMLText.plain(String(html[..<range.lowerBound])).count < 200 else { return html }
        return html.replacingCharacters(in: range, with: "")
    }

    /// Embedded players need scripts, so they become a picture that opens the video.
    private static func videoLinks(_ html: String) -> String {
        var html = html
        for tag in HTMLText.tags("iframe", in: html) {
            let source = HTMLText.attribute("src", in: tag).flatMap { HTMLText.resolve($0, base: URL(string: "https://example.com")) }
            html = html.replacingOccurrences(of: tag, with: source.flatMap { URL(string: $0) }.map(videoLink) ?? "")
        }
        return html
    }

    private static func videoLink(_ url: URL) -> String {
        let host = url.host()?.replacingOccurrences(of: "www.", with: "") ?? ""
        let site = host.hasPrefix("youtube") ? "YouTube" : host.hasSuffix("vimeo.com") ? "Vimeo" : nil
        guard let site else { return "<p><a href=\"\(HTMLText.escape(url.absoluteString))\">Open embedded content from \(HTMLText.escape(host))</a></p>" }
        var address = url.absoluteString
        var picture = ""
        let parts = url.pathComponents
        if site == "YouTube", parts.count == 3, parts[1] == "embed", parts[2].wholeMatch(of: /[\w-]{11}/) != nil {
            address = "https://www.youtube.com/watch?v=\(parts[2])"
            picture = "<img alt=\"\" src=\"https://i.ytimg.com/vi/\(parts[2])/hqdefault.jpg\">"
        }
        return "<a class=\"video\" href=\"\(HTMLText.escape(address))\">\(picture)<span>▶ Watch on \(site)</span></a>"
    }
}

private extension String {
    func ranges(of pattern: String, options: CompareOptions) -> [Range<Index>] {
        var found: [Range<Index>] = []
        var start = startIndex
        while start < endIndex, let range = range(of: pattern, options: options, range: start..<endIndex), !range.isEmpty {
            found.append(range)
            start = range.upperBound
        }
        return found
    }
}
