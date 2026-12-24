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
        .hero{display:block;width:100%;aspect-ratio:1.18;object-fit:cover;border-radius:0}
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
        hr{border:0;height:1px;background:color-mix(in srgb,var(--ink) 18%,transparent);margin:2em 0}
        """
    }

    @MainActor
    static func html(for article: Article, css: String, full: Bool = false) -> String {
        let fullHTML = full ? article.fullHTML : nil
        var body = HTMLText.replace(fullHTML ?? article.html, #"(?is)<(script|style|form|object)\b.*?</\1\s*>"#, "")
        body = HTMLText.replace(body, #"(?is)<button\b.*?</button\s*>|</?(?:meta|base|link|input)\b[^>]*>"#, "")
        // Colours and sizes meant for the publisher's page can be unreadable on ours.
        body = HTMLText.replace(body, #"(?i)(<[a-z][^>]*?)\sstyle\s*=\s*(?:"[^"]*"|'[^']*')"#, "$1")
        body = videoLinks(removeOpeningHeadline(from: fullHTML == nil ? removeOpeningMenus(from: body) : body))
        var hero = ""
        if let image = article.leadImage(full: fullHTML != nil) {
            hero = "<img class=\"hero\" alt=\"\" src=\"\(HTMLText.escape(image))\">"
            body = removeImage(image, from: body, base: article.linkURL)
            // A page often repeats the lead picture at another size, under another address.
            if fullHTML != nil { body = removeOpeningImage(from: body) }
        }
        let date = article.published.formatted(date: .abbreviated, time: .shortened)
        let by = article.author.map { "<p class=\"by\">\(HTMLText.escape($0)), \(date)</p>" } ?? "<p class=\"by\">\(date)</p>"
        return """
        <!doctype html><html><head><meta charset="utf-8">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; img-src http: https: data:; media-src http: https:; style-src 'unsafe-inline'">
        <meta name="viewport" content="width=device-width,initial-scale=1,viewport-fit=cover">
        <style id="reader">\(css)</style></head><body>\(hero)<main>
        <p class="meta"><span>\(HTMLText.escape(article.feedTitle))</span><span>\(article.minutes) min read</span></p>
        <h1>\(HTMLText.escape(article.title))</h1>\(by)
        \(body)</main></body></html>
        """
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

    /// Embedded players need scripts, so they become plain links.
    private static func videoLinks(_ html: String) -> String {
        var html = html
        for tag in HTMLText.tags("iframe", in: html) {
            let source = HTMLText.attribute("src", in: tag).flatMap { HTMLText.resolve($0, base: URL(string: "https://example.com")) }
            let link = source.map { "<p><a href=\"\(HTMLText.escape($0))\">Open embedded content</a></p>" } ?? ""
            html = html.replacingOccurrences(of: tag, with: link)
        }
        return html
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
