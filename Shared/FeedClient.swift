import Foundation

enum FeedError: LocalizedError, Equatable {
    case badAddress, noFeed, tooLarge, server(Int)

    var errorDescription: String? {
        switch self {
        case .badAddress: "That doesn’t look like a web address."
        case .noFeed: "No feed found at that address. Try the site’s blog or news page."
        case .tooLarge: "That page is too large to be a feed."
        case .server(404): "Nothing at that address. Check the spelling."
        case .server(let code): "The site answered with error \(code). Try again later."
        }
    }
}

struct FoundFeed: Sendable, Identifiable {
    var url: URL
    var feed: ParsedFeed
    var id: URL { url }
}

/// All networking goes straight to the publisher. No cookies, no middleman.
enum FeedClient {
    enum Result: Sendable {
        case unchanged
        case fresh(ParsedFeed, etag: String?, lastModified: String?)
    }

    static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 20
        c.httpShouldSetCookies = false
        c.httpCookieAcceptPolicy = .never
        c.urlCache = nil
        c.httpAdditionalHeaders = [
            "User-Agent": "Horizon/1.0 (RSS reader; iOS)",
            "Accept": "application/rss+xml, application/atom+xml, application/feed+json, application/xml;q=0.9, text/html;q=0.8, */*;q=0.5",
        ]
        return URLSession(configuration: c)
    }()

    static func refresh(_ url: URL, etag: String?, lastModified: String?) async throws -> Result {
        var request = URLRequest(url: url)
        if let etag { request.setValue(etag, forHTTPHeaderField: "If-None-Match") }
        if let lastModified { request.setValue(lastModified, forHTTPHeaderField: "If-Modified-Since") }
        let (data, response) = try await get(request)
        if response.statusCode == 304 { return .unchanged }
        guard let feed = FeedParser.parse(data, url: response.url ?? url) else { throw FeedError.noFeed }
        return .fresh(feed, etag: response.value(forHTTPHeaderField: "ETag"),
                      lastModified: response.value(forHTTPHeaderField: "Last-Modified"))
    }

    /// The feed at this address and no other.
    static func exact(_ address: String) async throws -> FoundFeed {
        guard let url = URL(string: address) else { throw FeedError.badAddress }
        guard case .fresh(let feed, _, _) = try await refresh(url, etag: nil, lastModified: nil),
              !feed.items.isEmpty else { throw FeedError.noFeed }
        return FoundFeed(url: url, feed: feed)
    }

    /// Accepts a feed address or any page on a site.
    static func discover(_ input: String) async throws -> FoundFeed {
        guard let url = normalize(input) else { throw FeedError.badAddress }
        let (data, response) = try await get(URLRequest(url: url))
        let page = response.url ?? url
        if let feed = FeedParser.parse(data, url: page) { return FoundFeed(url: page, feed: feed) }

        var candidates = links(in: String(decoding: data, as: UTF8.self), base: page)
        for path in ["/feed", "/rss.xml", "/atom.xml", "/feed.xml", "/index.xml", "/rss"] {
            if let guess = URL(string: path, relativeTo: page)?.absoluteURL, !candidates.contains(guess) {
                candidates.append(guess)
            }
        }
        // All at once, or a site without a feed would take minutes to say so. Plain tasks,
        // not a task group, which crashed on iOS 27.2.
        let tries = candidates.prefix(10).map { candidate in
            Task { () -> FoundFeed? in
                guard let (data, response) = try? await get(URLRequest(url: candidate)),
                      let feed = FeedParser.parse(data, url: response.url ?? candidate) else { return nil }
                return FoundFeed(url: candidate, feed: feed)
            }
        }
        defer { tries.forEach { $0.cancel() } }
        // Still the first in line that works, not the first to answer.
        for attempt in tries {
            try Task.checkCancellation()
            if let found = await attempt.value { return found }
        }
        throw FeedError.noFeed
    }

    static func normalize(_ input: String) -> URL? {
        var s = input.trimmingCharacters(in: .whitespacesAndNewlines)
        for prefix in ["feed://", "feed:"] where s.lowercased().hasPrefix(prefix) {
            s = String(s.dropFirst(prefix.count))
        }
        if !s.contains("://") { s = "https://" + s }
        guard let url = URL(string: s), let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = url.host(), host.contains("."), !host.hasSuffix(".") else { return nil }
        return url
    }

    /// Feeds a page advertises, leaving comment feeds until last.
    static func links(in html: String, base: URL) -> [URL] {
        let types = ["application/rss+xml", "application/atom+xml", "application/feed+json"]
        var main: [URL] = [], comments: [URL] = []
        for tag in HTMLText.tags("link", in: html) {
            guard let type = HTMLText.attribute("type", in: tag)?.lowercased(), types.contains(type),
                  let href = HTMLText.attribute("href", in: tag),
                  let url = HTMLText.resolve(href, base: base).flatMap({ URL(string: $0) }) else { continue }
            if url.absoluteString.lowercased().contains("comments") { comments.append(url) } else { main.append(url) }
        }
        return main + comments
    }

    static func get(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw FeedError.badAddress }
        guard (200..<300).contains(http.statusCode) || http.statusCode == 304 else { throw FeedError.server(http.statusCode) }
        guard data.count < 20_000_000 else { throw FeedError.tooLarge }
        return (data, http)
    }
}
