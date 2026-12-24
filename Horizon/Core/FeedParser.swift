import Foundation

struct ParsedItem: Sendable {
    var id = ""
    var title = ""
    var author: String?
    var link: String?
    var html = ""
    /// The words in `html`, worked out while still off the main thread.
    var text: String?
    var image: String?
    var imageWidth = 0
    var published: Date?
}

struct ParsedFeed: Sendable {
    var title = ""
    var siteURL: String?
    var items: [ParsedItem] = []
}

/// Reads RSS 0.9x/1.0/2.0, Atom and JSON Feed. Returns nil if the data is none of them.
enum FeedParser {
    static func parse(_ data: Data, url: URL) -> ParsedFeed? {
        // A blank line before the XML declaration is common, and the parser rejects it.
        let data = Data(data.drop { [0x20, 0x09, 0x0A, 0x0D, 0xEF, 0xBB, 0xBF].contains($0) })
        let feed = data.first == UInt8(ascii: "{") ? parseJSON(data) : parseXML(data)
        guard var feed else { return nil }

        let base = feed.siteURL.flatMap { URL(string: $0, relativeTo: url)?.absoluteURL } ?? url
        feed.siteURL = feed.siteURL.flatMap { HTMLText.resolve($0, base: url) }
        feed.title = HTMLText.plain(feed.title)
        if feed.title.isEmpty { feed.title = url.host() ?? url.absoluteString }
        feed.items = feed.items.compactMap { item in
            var item = item
            item.link = item.link.flatMap { HTMLText.resolve($0, base: base) }
            item.title = HTMLText.plain(item.title)
            let text = HTMLText.plain(item.html)
            item.text = text
            if item.title.isEmpty { item.title = String(text.prefix(90)) }
            if item.id.isEmpty { item.id = item.link ?? item.title }
            guard !item.id.isEmpty, !item.title.isEmpty else { return nil }
            let itemBase = item.link.flatMap { URL(string: $0) } ?? base
            item.image = item.image.flatMap { HTMLText.resolve($0, base: itemBase) }
                ?? HTMLText.firstImage(in: item.html, base: itemBase)
            item.author = item.author.map(HTMLText.plain).flatMap { $0.isEmpty ? nil : $0 }
            return item
        }
        // Some publishers list one story twice under different identifiers.
        var seen = Set<String>()
        feed.items = feed.items.filter { item in item.link.map { seen.insert($0 + "|" + item.title).inserted } ?? true }
        return feed
    }

    private static func parseXML(_ data: Data) -> ParsedFeed? {
        let first = XMLFeedReader().read(data)
        if let first, first.isComplete { return first.feed }
        // One bare "&" or "&nbsp;" stops the parser, so mend those and see if more comes out.
        guard let mended = mend(data), let second = XMLFeedReader().read(mended),
              second.feed.items.count > first?.feed.items.count ?? 0 else { return first?.feed }
        return second.feed
    }

    private static func mend(_ data: Data) -> Data? {
        guard let text = String(data: data, encoding: .utf8) else { return nil }
        let clean = HTMLText.replace(text, #"[\x00-\x08\x0B\x0C\x0E-\x1F]"#, "")
        let known: Set = ["amp", "lt", "gt", "quot", "apos"]
        var out = ""
        var rest = clean[...]
        while let start = rest.firstIndex(of: "&") {
            out += rest[..<start]
            rest = rest[start...].dropFirst()
            guard let end = rest.prefix(12).firstIndex(of: ";"), let value = HTMLText.character(rest[..<end]) else {
                out += "&amp;"
                continue
            }
            let name = rest[..<end]
            out += name.hasPrefix("#") || known.contains(String(name)) ? "&\(name);" : value
            rest = rest[end...].dropFirst()
        }
        return Data((out + rest).utf8)
    }

    // MARK: JSON Feed

    private struct JSONFeed: Decodable {
        struct Author: Decodable { var name: String? }
        struct Item: Decodable {
            var id: String?
            var url: String?
            var external_url: String?
            var title: String?
            var content_html: String?
            var content_text: String?
            var summary: String?
            var image: String?
            var date_published: String?
            var author: Author?
            var authors: [Author]?

            enum Keys: String, CodingKey {
                case id, url, external_url, title, content_html, content_text, summary, image
                case date_published, author, authors
            }
            init(from decoder: Decoder) throws {
                let c = try decoder.container(keyedBy: Keys.self)
                // The spec asks for a string, but plenty of feeds send a number.
                id = (try? c.decode(String.self, forKey: .id)) ?? (try? c.decode(Int.self, forKey: .id)).map(String.init)
                url = try? c.decode(String.self, forKey: .url)
                external_url = try? c.decode(String.self, forKey: .external_url)
                title = try? c.decode(String.self, forKey: .title)
                content_html = try? c.decode(String.self, forKey: .content_html)
                content_text = try? c.decode(String.self, forKey: .content_text)
                summary = try? c.decode(String.self, forKey: .summary)
                image = try? c.decode(String.self, forKey: .image)
                date_published = try? c.decode(String.self, forKey: .date_published)
                author = try? c.decode(Author.self, forKey: .author)
                authors = try? c.decode([Author].self, forKey: .authors)
            }
        }
        var version: String
        var title: String?
        var home_page_url: String?
        var items: [Item]
    }

    private static func parseJSON(_ data: Data) -> ParsedFeed? {
        guard let json = try? JSONDecoder().decode(JSONFeed.self, from: data),
              json.version.contains("jsonfeed.org") else { return nil }
        let items = json.items.map { i in
            let text = i.content_text ?? i.summary ?? ""
            let html = i.content_html ?? text.components(separatedBy: "\n\n")
                .filter { !$0.isEmpty }.map { "<p>\(HTMLText.escape($0))</p>" }.joined()
            return ParsedItem(id: i.id ?? "", title: HTMLText.escape(i.title ?? ""),
                              author: i.authors?.first?.name ?? i.author?.name,
                              link: i.url ?? i.external_url, html: html, image: i.image,
                              published: i.date_published.flatMap(FeedDate.parse))
        }
        return ParsedFeed(title: HTMLText.escape(json.title ?? ""), siteURL: json.home_page_url, items: items)
    }
}

enum FeedDate {
    /// Slow to create, so made once.
    private static let email = formatters(
        "EEE, d MMM yyyy HH:mm:ss Z", "EEE, d MMM yyyy HH:mm:ss zzz", "EEE, d MMM yyyy HH:mm Z",
        "d MMM yyyy HH:mm:ss Z", "d MMM yyyy HH:mm:ss zzz")
    private static let iso = formatters(
        "yyyy-MM-dd'T'HH:mm:ssXXXXX", "yyyy-MM-dd'T'HH:mm:ss.SSSXXXXX", "yyyy-MM-dd'T'HH:mm:ssZ",
        "yyyy-MM-dd'T'HH:mmXXXXX", "yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd")

    private static func formatters(_ formats: String...) -> [DateFormatter] {
        formats.map {
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.timeZone = TimeZone(identifier: "UTC")
            f.dateFormat = $0
            return f
        }
    }

    static func parse(_ string: String) -> Date? {
        let s = string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return nil }
        let isISO = s.prefix(4).allSatisfy(\.isNumber) && s.dropFirst(4).first == "-"
        for formatter in isISO ? iso : email {
            if let date = formatter.date(from: s) { return date }
        }
        return nil
    }
}

private final class XMLFeedReader: NSObject, XMLParserDelegate {
    private var feed = ParsedFeed()
    private var item: ParsedItem?
    private var isFeed = false
    private var stack: [String] = []
    private var buffer = ""
    private var summary = ""
    private var content = ""
    /// Depth inside an Atom xhtml block, whose markup arrives as real elements.
    private var xhtmlDepth = 0

    func read(_ data: Data) -> (feed: ParsedFeed, isComplete: Bool)? {
        let parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        parser.delegate = self
        let complete = parser.parse()
        // A feed that breaks off halfway still has usable stories.
        guard isFeed, complete || !feed.items.isEmpty else { return nil }
        return (feed, complete)
    }

    func parser(_ parser: XMLParser, didStartElement el: String, namespaceURI: String?,
                qualifiedName: String?, attributes a: [String: String] = [:]) {
        if xhtmlDepth > 0 {
            xhtmlDepth += 1
            let attrs = a.map { " \($0.key)=\"\(HTMLText.escape($0.value))\"" }.joined()
            buffer += "<\(el)\(attrs)>"
            return
        }
        let name = el.lowercased()
        let parent = stack.last
        if stack.isEmpty { isFeed = ["rss", "feed", "rdf:rdf"].contains(name) }
        stack.append(name)
        buffer = ""

        switch name {
        case "item", "entry":
            item = ParsedItem()
            summary = ""
            content = ""
            if let about = a["rdf:about"] { item?.id = about }
        case "link", "atom:link":
            // An Atom entry can also name the feed it was copied from.
            guard let href = a["href"], parent != "source" else { break }
            let rel = a["rel"] ?? "alternate"
            if rel == "enclosure", item != nil, a["type"]?.hasPrefix("image/") == true {
                if item?.image == nil { item?.image = href }
            } else if rel == "alternate" {
                if item != nil {
                    if item?.link == nil { item?.link = href }
                } else if parent == "feed" || parent == "channel", feed.siteURL == nil {
                    feed.siteURL = href
                }
            }
        case "enclosure":
            if a["type"]?.hasPrefix("image/") == true, item?.image == nil { item?.image = a["url"] }
        case "media:content":
            // The Guardian and others don't say what kind of file it is.
            let isUnlabelled = a["medium"] == nil && a["type"] == nil
            let ending = a["url"].flatMap { URL(string: $0)?.pathExtension.lowercased() } ?? ""
            let isImage = a["medium"] == "image" || a["type"]?.hasPrefix("image/") == true
                || isUnlabelled && ["jpg", "jpeg", "png", "webp", "gif", "avif"].contains(ending)
            if isImage { offer(a) }
        case "media:thumbnail":
            offer(a)
        case "content", "summary":
            if a["type"] == "xhtml" { xhtmlDepth = 1 }
        default:
            break
        }
    }

    /// Keeps the widest picture when a story lists several sizes.
    private func offer(_ a: [String: String]) {
        guard let url = a["url"] else { return }
        let width = a["width"].flatMap { Int($0) } ?? 0
        guard item?.image == nil || width > item?.imageWidth ?? 0 else { return }
        item?.image = url
        item?.imageWidth = width
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        buffer += xhtmlDepth > 0 ? HTMLText.escape(string) : string
    }

    func parser(_ parser: XMLParser, foundCDATA data: Data) {
        buffer += String(decoding: data, as: UTF8.self)
    }

    func parser(_ parser: XMLParser, didEndElement el: String, namespaceURI: String?, qualifiedName: String?) {
        if xhtmlDepth > 1 {
            xhtmlDepth -= 1
            buffer += "</\(el)>"
            return
        }
        xhtmlDepth = 0
        let name = el.lowercased()
        stack.removeLast()
        let parent = stack.last
        let value = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
        buffer = ""

        if item == nil {
            guard parent == "channel" || parent == "feed" else { return }
            if name == "title", feed.title.isEmpty { feed.title = value }
            if name == "link", !value.isEmpty { feed.siteURL = value }
            return
        }

        if name == "item" || name == "entry" {
            // Some feeds put the full story in the description and a teaser in the content.
            item?.html = content.count >= summary.count ? content : summary
            if let item { feed.items.append(item) }
            item = nil
            return
        }
        if name == "name", parent == "author" {
            item?.author = value
            return
        }
        if name == "media:description", summary.isEmpty, content.isEmpty {
            // YouTube puts its plain-text description here.
            summary = value.components(separatedBy: "\n").filter { !$0.isEmpty }
                .map { "<p>\(HTMLText.escape($0))</p>" }.joined()
            return
        }
        guard parent == "item" || parent == "entry", !value.isEmpty else { return }
        switch name {
        case "title": item?.title = value
        case "link": item?.link = value
        case "guid", "id": item?.id = value
        case "description", "summary": summary = value
        case "content:encoded", "content": content = value
        case "pubdate", "published", "dc:date": item?.published = FeedDate.parse(value) ?? item?.published
        case "updated": if item?.published == nil { item?.published = FeedDate.parse(value) }
        case "dc:creator": item?.author = value
        case "author": if item?.author == nil { item?.author = value }
        default: break
        }
    }
}
